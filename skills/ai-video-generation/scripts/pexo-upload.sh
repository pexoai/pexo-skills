#!/usr/bin/env bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"

usage() {
  cat <<'EOF'
Usage:
  pexo-upload.sh <project_id> <file_path>
  pexo-upload.sh -h | --help

Description:
  Upload a local media file or document to a project in three steps:
  1. Request upload credential
  2. PUT bytes to the presigned URL
  3. Finalize the asset

Supported file types:
  Documents (up to 50 MB each): pdf, ppt, pptx, doc, docx, xlsx, txt, md, csv
  Images (up to 50 MB; svg up to 5 MB): jpg, jpeg, png, webp, bmp, tif, tiff, heic, heif, svg
  Videos (up to 500 MB each): mp4, mov, webm, m4v, avi
  Audio (up to 50 MB each): mp3, wav, aac, m4a, ogg, flac

Returns:
  asset_id string on stdout

Common errors:
  400  Invalid file metadata or unsupported media type
  401  Invalid API key or auth failure
  404  Asset not found during finalize
  412  Asset is no longer in UPLOADING state during finalize
  500  Upload credential/finalize backend failure
EOF
}

source "$(dirname "$0")/_common.sh"

case "${1:-}" in
  -h|--help)
    usage
    exit 0
    ;;
esac

if [[ $# -ne 2 ]]; then
  usage >&2
  exit 2
fi

pid="$1"
filepath="$2"

[[ -f "$filepath" ]] || { echo "Error: file not found: $filepath" >&2; exit 1; }

filename="${filepath##*/}"
lower_name=$(printf '%s' "$filename" | LC_ALL=C tr '[:upper:]' '[:lower:]')
filesize=$(wc -c < "$filepath" | tr -d '[:space:]')
[[ "$filesize" =~ ^[0-9]+$ && "$filesize" -gt 0 ]] || { echo "Error: empty or unreadable file" >&2; exit 2; }

asset_type=$(detect_asset_type "$lower_name")
case "$asset_type" in
  UNKNOWN)
    echo "Error: unsupported file type: $filename (see pexo-upload.sh --help)" >&2
    exit 2 ;;
  FILE)
    if (( filesize > 50 * 1024 * 1024 )); then
      echo "Error: document exceeds the 50 MB limit" >&2
      exit 2
    fi
    mime_type=$(document_mime "$lower_name")
    finalize_mime_type="$mime_type" ;;
  IMAGE)
    if [[ "$lower_name" == *.svg ]]; then
      if (( filesize > 5 * 1024 * 1024 )); then
        echo "Error: SVG image exceeds the 5 MB limit" >&2
        exit 2
      fi
      mime_type="image/svg+xml"
      finalize_mime_type="image/svg+xml"
    else
      if (( filesize > 50 * 1024 * 1024 )); then
        echo "Error: image exceeds the 50 MB limit" >&2
        exit 2
      fi
      mime_type=$(detect_mime "$filepath")
      finalize_mime_type=""
      if mime_supported_for_asset_type "$mime_type" "$asset_type"; then
        finalize_mime_type="$mime_type"
      fi
    fi ;;
  VIDEO)
    if (( filesize > 500 * 1024 * 1024 )); then
      echo "Error: video exceeds the 500 MB limit" >&2
      exit 2
    fi
    mime_type=$(detect_mime "$filepath")
    finalize_mime_type=""
    if mime_supported_for_asset_type "$mime_type" "$asset_type"; then
      finalize_mime_type="$mime_type"
    elif [[ "$lower_name" == *.m4v ]]; then
      mime_type="video/x-m4v"
      finalize_mime_type="video/x-m4v"
    fi ;;
  AUDIO)
    if (( filesize > 50 * 1024 * 1024 )); then
      echo "Error: audio exceeds the 50 MB limit" >&2
      exit 2
    fi
    mime_type=$(detect_mime "$filepath")
    finalize_mime_type=""
    if mime_supported_for_asset_type "$mime_type" "$asset_type"; then
      finalize_mime_type="$mime_type"
    fi ;;
esac

# Phase 1: get upload credential
request=$(jq -nc --arg name "$filename" --argjson size "$filesize" '{file_name:$name,file_size:$size}')
cred=$(pexo_post "/api/biz/projects/${pid}/assets/upload-credential" "$request")
upload_url=$(jq -r '.uploadUrl // empty' <<<"$cred")
asset_id=$(jq -r '.assetId // empty' <<<"$cred")
storage_path=$(jq -r '.storagePath // empty' <<<"$cred")
signed_type=$(jq -r '.contentType // empty' <<<"$cred")
if [[ -z "$upload_url" || -z "$asset_id" || -z "$storage_path" ]]; then
  echo "Error: incomplete upload credential" >&2
  exit 1
fi

# Phase 2: curl also expands braces and brackets in --upload-file paths.
if ! http_code=$(curl -sS --globoff -X PUT \
  --connect-timeout "$_PEXO_CONNECT_TIMEOUT" --max-time "$_PEXO_UPLOAD_TIMEOUT" \
  -H "Content-Type: ${signed_type:-$mime_type}" --upload-file "$filepath" \
  -o /dev/null -w '%{http_code}' "$upload_url" 2>/dev/null); then
  echo "Error: upload transfer failed" >&2
  exit 1
fi

[[ "$http_code" =~ ^2[0-9][0-9]$ ]] || { echo "Error: upload failed with HTTP $http_code" >&2; exit 1; }

# Phase 3: finalize
finalize_body=$(jq -nc \
  --arg name "$filename" \
  --arg type "$asset_type" \
  --arg fname "$filename" \
  --argjson size "$filesize" \
  --arg mime "$finalize_mime_type" \
  --arg spath "$storage_path" \
  '{
    asset_name:$name,
    asset_type:$type,
    file_name:$fname,
    file_size:$size,
    storage_path:$spath
  } + (if $mime != "" then {mime_type:$mime} else {} end)')

pexo_post "/api/biz/projects/${pid}/assets/${asset_id}/finalize" "$finalize_body" > /dev/null

printf '%s\n' "$asset_id"
