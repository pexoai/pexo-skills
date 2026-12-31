#!/usr/bin/env bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"

usage() {
  cat <<'EOF'
Usage:
  pexo-asset-get.sh <project_id> <asset_id> [--with-watermark]
  pexo-asset-get.sh -h | --help

Description:
  Fetch asset details and download the asset into ~/.pexo/tmp/ (or
  $PEXO_TMP_DIR when set). Downloads are watermark-free by default. Pass
  --with-watermark when the user explicitly requests a watermarked copy.

Returns:
  Asset JSON from /api/biz/projects/:project_id/assets/:asset_id
  plus:
    - url: signed download URL selected by the watermark option
    - localPath: downloaded local cache path, or null when the asset is not ready
    - withWatermark: whether the selected URL contains a watermark

Common errors:
  401  Invalid API key or auth failure
  403  DOWNLOAD_REQUIRES_PAID_PLAN (Free plan), permission denied, or SIGNED_URL_EXPIRED_OR_DENIED
  404  Asset not found, or asset does not belong to the project/user
  412  Asset derivative is still processing
  500  Backend/internal failure
EOF
}

source "$(dirname "$0")/_common.sh"

with_watermark=false
positionals=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --with-watermark)
      with_watermark=true
      ;;
    --)
      shift
      positionals+=("$@")
      break
      ;;
    -* )
      printf 'unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
    *)
      positionals+=("$1")
      ;;
  esac
  shift
done

if [[ ${#positionals[@]} -ne 2 ]]; then
  usage >&2
  exit 2
fi

pid="${positionals[0]}"
aid="${positionals[1]}"

# Stage 1: Fetch asset metadata (passes through standard 401/403/404 errors)
asset=$(pexo_get "/api/biz/projects/${pid}/assets/${aid}")

if [[ "$(echo "$asset" | jq -r '.assetStatus // empty')" == "UPLOADING" ]]; then
  echo "$asset" | jq '. + {url:null, localPath:null, withWatermark:null}'
  exit 0
fi

remove_watermark=true
if [[ "$with_watermark" == true ]]; then
  remove_watermark=false
fi

download_endpoint="/api/biz/projects/${pid}/assets/${aid}/download-url?remove_watermark=${remove_watermark}"

# Stage 2: Request signed download URL; distinguish paid-plan entitlement 403 from other 403s
fetch_download_meta() {
  local dl_err_file dl_out dl_err
  dl_err_file=$(mktemp)
  if ! dl_out=$(pexo_get "$download_endpoint" 2>"$dl_err_file"); then
    dl_err=$(cat "$dl_err_file")
    rm -f "$dl_err_file"
    if jq -e '.httpCode == 403 and (((.error // "") | ascii_downcase) == "download requires paid plan" or ((.message // "") | ascii_downcase | contains("download requires paid plan")))' >/dev/null 2>&1 <<<"$dl_err"; then
      jq -nc \
        --arg pid "$pid" \
        --arg base "$PEXO_BASE_URL" \
        '{
          ok: false,
          httpCode: 403,
          code: "DOWNLOAD_REQUIRES_PAID_PLAN",
          error: "DOWNLOAD_REQUIRES_PAID_PLAN",
          projectUrl: ($base + "/project/" + $pid),
          upgradeUrl: ($base + "/project/" + $pid + "?billing=pricing"),
          message: ("Downloading watermark-free HD videos and project assets requires an active Pro, Elite, or Max subscription. Sign in to preview online at " + $base + "/project/" + $pid + " or upgrade your plan at " + $base + "/project/" + $pid + "?billing=pricing")
        }' >&2
    else
      printf '%s\n' "$dl_err" >&2
    fi
    return 1
  fi
  rm -f "$dl_err_file"
  printf '%s\n' "$dl_out"
}

download=$(fetch_download_meta) || exit 1
download_url=$(echo "$download" | jq -r '.url // empty')
with_watermark_result=$(echo "$download" | jq -c 'if has("withWatermark") then .withWatermark else null end')

if [[ -z "$download_url" ]]; then
  echo "$asset" | jq --argjson withWatermark "$with_watermark_result" '. + {url:null, localPath:null, withWatermark:$withWatermark}'
  exit 0
fi

tmp_dir=$(pexo_tmp_dir)
file_name=$(echo "$asset" | jq -r '.fileName // .assetName // empty')
[[ -n "$file_name" && "$file_name" != "null" ]] || file_name="${aid}.bin"

safe_name=$(printf '%s' "$file_name" | sed 's#[/[:space:]]#_#g')
variant="clean"
if [[ "$with_watermark" == true ]]; then
  variant="watermarked"
fi
local_path="${tmp_dir}/${aid}-${variant}-${safe_name}"
part_path="${local_path}.part.$$"
err_file=$(mktemp)

download_from_storage() {
  local target_url="$1"
  local rc=0 code=""
  code=$(curl -sS -L \
    --connect-timeout "$_PEXO_CONNECT_TIMEOUT" \
    --max-time "$_PEXO_REQUEST_TIMEOUT" \
    -o "$part_path" \
    -w '%{http_code}' \
    "$target_url" 2>"$err_file") || rc=$?
  printf '%s:%s' "$rc" "${code:-000}"
}

# Stage 3: Download from signed storage URL; on 403 auto-refresh signed URL once
status_pair=$(download_from_storage "$download_url")
curl_status="${status_pair%%:*}"
http_code="${status_pair#*:}"

if [[ "$http_code" == "403" ]]; then
  rm -f "$part_path"
  if refreshed=$(fetch_download_meta); then
    fresh_url=$(echo "$refreshed" | jq -r '.url // empty')
    if [[ -n "$fresh_url" ]]; then
      download_url="$fresh_url"
      with_watermark_result=$(echo "$refreshed" | jq -c 'if has("withWatermark") then .withWatermark else null end')
      : > "$err_file"
      status_pair=$(download_from_storage "$download_url")
      curl_status="${status_pair%%:*}"
      http_code="${status_pair#*:}"
    fi
  else
    rm -f "$err_file"
    exit 1
  fi
fi

if [[ "$http_code" == "403" ]]; then
  rm -f "$part_path" "$err_file"
  jq -nc \
    --arg pid "$pid" \
    --arg base "$PEXO_BASE_URL" \
    '{
      ok: false,
      httpCode: 403,
      code: "SIGNED_URL_EXPIRED_OR_DENIED",
      error: "SIGNED_URL_EXPIRED_OR_DENIED",
      projectUrl: ($base + "/project/" + $pid),
      message: ("Signed download URL expired or was denied by storage after refresh. Open " + $base + "/project/" + $pid + " or request a fresh link.")
    }' >&2
  exit 1
fi

if [[ $curl_status -ne 0 && "${http_code:-000}" == "000" ]]; then
  err_text=$(cat "$err_file")
  rm -f "$part_path" "$err_file"
  _pexo_emit_error 0 "" "${err_text:-Failed to download asset from signed URL}"
fi

if [[ ! "${http_code:-}" =~ ^2 ]]; then
  err_text=$(cat "$err_file")
  rm -f "$part_path" "$err_file"
  _pexo_emit_error "${http_code:-0}" "" "${err_text:-Failed to download asset from signed URL}"
fi

mv -f "$part_path" "$local_path"
rm -f "$err_file"

echo "$asset" | jq \
  --arg url "$download_url" \
  --arg localPath "$local_path" \
  --arg projectUrl "${PEXO_BASE_URL}/project/${pid}" \
  --argjson withWatermark "$with_watermark_result" \
  '. + {url:$url, localPath:$localPath, projectUrl:$projectUrl, withWatermark:$withWatermark}'
