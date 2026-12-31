#!/usr/bin/env bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"

# Snapshot host environment variables BEFORE sourcing _common.sh so config-file
# values exported by _common.sh are never misidentified as host env overrides.
_HOST_HAD_API_KEY="${PEXO_API_KEY+1}"
_HOST_API_KEY="${PEXO_API_KEY-}"
_HOST_HAD_BASE_URL="${PEXO_BASE_URL+1}"
_HOST_BASE_URL="${PEXO_BASE_URL-}"

_PEXO_SKIP_AUTO_INIT=1
source "$(dirname "$0")/_common.sh"

usage() {
  cat <<'EOF'
Usage:
  pexo-configure.sh --stdin [--client <claude-code|codex|grok|openclaw|cli>] [--base-url <origin>] [--allow-custom-base-url] [--json]
  pexo-configure.sh --prompt [--client <claude-code|codex|grok|openclaw|cli>] [--base-url <origin>] [--allow-custom-base-url] [--json]
  pexo-configure.sh -h | --help

Description:
  Atomically configure PEXO_API_KEY (and PEXO_CLIENT attribution / optional official PEXO_BASE_URL)
  in ~/.pexo/config (or $PEXO_CONFIG) with 0600 permissions while preserving comments and other PEXO_* settings.
  Never pass API keys as positional arguments or command-line flags.

Options:
  --stdin                    Read single-line API key from standard input
  --prompt                   Prompt interactively without terminal echo
  --client <id>              Persist PEXO_CLIENT (claude-code | codex | grok | openclaw | cli)
  --base-url <origin>        Persist an official Pexo origin (https://pexo.ai or https://test<N>.pexo.ai)
  --allow-custom-base-url    Allow an existing non-production official PEXO_BASE_URL (alias: --allow-non-prod)
  --allow-non-prod           Alias for --allow-custom-base-url
  --json                     Emit a single JSON summary object on stdout

Exit codes:
  0  Configuration saved
  1  Filesystem / permission failure
  2  Invalid CLI usage, unsupported --base-url, or malformed API key input
  3  Conflicting exported PEXO_API_KEY / PEXO_BASE_URL or unconfirmed non-production PEXO_BASE_URL override
EOF
}

validate_client_id() {
  case "${1:-}" in
    claude-code|codex|grok|openclaw|cli) return 0 ;;
    *)
      printf "Error: invalid --client '%s' (expected claude-code, codex, grok, openclaw, or cli).\n" "${1:-}" >&2
      return 1
      ;;
  esac
}

validate_official_base_url() {
  local normalized="${1%/}"
  if [[ -n "$normalized" ]] && pexo_is_official_base_url "$normalized"; then
    return 0
  fi
  printf "Error: invalid --base-url '%s' (expected https://pexo.ai, https://www.pexo.ai, or https://test<N>.pexo.ai).\n" "${1:-}" >&2
  return 1
}

input_mode=""
requested_client=""
requested_base_url=""
allow_custom_base_url=false
json_output=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --stdin)
      if [[ -n "$input_mode" ]]; then
        echo "Error: specify either --stdin or --prompt, not both." >&2
        exit 2
      fi
      input_mode="stdin"
      ;;
    --prompt)
      if [[ -n "$input_mode" ]]; then
        echo "Error: specify either --stdin or --prompt, not both." >&2
        exit 2
      fi
      input_mode="prompt"
      ;;
    --client)
      if [[ $# -lt 2 ]]; then
        echo "Error: --client requires a value (claude-code, codex, grok, openclaw, or cli)." >&2
        exit 2
      fi
      validate_client_id "$2" || exit 2
      requested_client="$2"
      shift
      ;;
    --client=*)
      client_val="${1#--client=}"
      validate_client_id "$client_val" || exit 2
      requested_client="$client_val"
      ;;
    --base-url)
      if [[ $# -lt 2 ]]; then
        echo "Error: --base-url requires an official Pexo origin value." >&2
        exit 2
      fi
      validate_official_base_url "$2" || exit 2
      requested_base_url="${2%/}"
      shift
      ;;
    --base-url=*)
      base_url_val="${1#--base-url=}"
      validate_official_base_url "$base_url_val" || exit 2
      requested_base_url="${base_url_val%/}"
      ;;
    --allow-custom-base-url|--allow-non-prod)
      allow_custom_base_url=true
      ;;
    --json)
      json_output=true
      ;;
    *)
      echo "Error: unexpected argument or unknown option (never pass API keys in CLI flags)." >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if [[ -z "$input_mode" ]]; then
  echo "Error: specify --stdin or --prompt." >&2
  usage >&2
  exit 2
fi

new_key=""
if [[ "$input_mode" == "stdin" ]]; then
  if [[ -t 0 ]]; then
    echo "Error: --stdin expects piped input; use --prompt for interactive terminal input." >&2
    exit 2
  fi
  line1=""
  line2=""
  IFS= read -r line1 || true
  if IFS= read -r line2 || [[ -n "$line2" ]]; then
    echo "Error: API key input must be a single line." >&2
    exit 2
  fi
  new_key="$line1"
else
  if [[ ! -t 0 ]]; then
    echo "Error: --prompt requires an interactive terminal (/dev/tty)." >&2
    exit 2
  fi
  if { : </dev/tty >/dev/tty; } 2>/dev/null; then
    IFS= read -rsp "Pexo API key: " new_key </dev/tty || true
    printf '\n' >/dev/tty
  else
    IFS= read -rsp "Pexo API key: " new_key || true
    printf '\n' >&2
  fi
fi

validate_api_key() {
  local candidate="$1"
  local lower

  if [[ -z "$candidate" ]]; then
    echo "Error: API key must not be empty." >&2
    return 1
  fi
  if [[ "$candidate" =~ [[:space:]] ]]; then
    echo "Error: API key must not contain whitespace or control characters." >&2
    return 1
  fi
  local bslash='\'
  if [[ "$candidate" == *'"'* || "$candidate" == *"'"* || "$candidate" == *'`'* || "$candidate" == *'$('* || "$candidate" == *';'* || "$candidate" == *"$bslash"* ]]; then
    echo "Error: API key contains invalid characters." >&2
    return 1
  fi
  if [[ "$candidate" == *'•'* || "$candidate" == *'●'* || "$candidate" == *'*'* || "$candidate" == *'…'* || "$candidate" == *'...'* ]]; then
    echo "Error: API key looks masked. Copy the full key from Settings -> Agents & API." >&2
    return 1
  fi
  if [[ "$candidate" == *'<'* || "$candidate" == *'>'* ]]; then
    echo "Error: API key looks like a placeholder." >&2
    return 1
  fi
  if [[ "$candidate" != sk-* ]]; then
    echo "Error: Pexo API keys must start with 'sk-'." >&2
    return 1
  fi
  if (( ${#candidate} < 20 )); then
    echo "Error: API key is too short (expected at least 20 characters)." >&2
    return 1
  fi
  lower=$(printf '%s' "$candidate" | LC_ALL=C tr '[:upper:]' '[:lower:]')
  case "$lower" in
    sk-your-key*|sk-example*|sk-placeholder*|sk-replace*|sk-xxx*|sk-api-key*|sk-demo-key*)
      echo "Error: placeholder API key rejected; paste your real Pexo API key." >&2
      return 1
      ;;
  esac
  return 0
}

validate_api_key "$new_key" || exit 2

target_path="${PEXO_CONFIG:-$HOME/.pexo/config}"
if [[ -z "$target_path" || "$target_path" == "/dev/null" || -d "$target_path" ]]; then
  echo "Error: invalid PEXO_CONFIG target path: $target_path" >&2
  exit 1
fi

if [[ -L "$target_path" ]]; then
  echo "Error: refusing to write through symlink config path: $target_path" >&2
  exit 1
fi

if [[ -e "$target_path" && ! -r "$target_path" ]]; then
  echo "Error: existing config file is not readable: $target_path" >&2
  exit 1
fi

# Inspect existing config file syntax and any configured PEXO_BASE_URL / PEXO_CLIENT before touching disk.
file_base_url=""
file_base_url_line=0
file_client=""
if [[ -f "$target_path" ]]; then
  line_no=0
  while IFS= read -r raw_line || [[ -n "$raw_line" ]]; do
    line_no=$((line_no + 1))
    trimmed=$(_pexo_trim "$raw_line")
    [[ -z "$trimmed" || "$trimmed" == \#* ]] && continue
    [[ "$trimmed" == export[[:space:]]* ]] && trimmed=$(_pexo_trim "${trimmed#export}")

    if [[ ! "$trimmed" =~ ^(PEXO_[A-Z0-9_]+)[[:space:]]*=(.*)$ ]]; then
      printf 'Error: invalid config syntax in %s at line %d\n' "$target_path" "$line_no" >&2
      exit 2
    fi

    cfg_key="${BASH_REMATCH[1]}"
    cfg_val=$(_pexo_trim "${BASH_REMATCH[2]}")
    if [[ -n "$cfg_val" ]]; then
      c_first="${cfg_val:0:1}"
      c_last="${cfg_val: -1}"
      if [[ "$c_first" == '"' || "$c_first" == "'" ]]; then
        if [[ "$c_last" != "$c_first" || ${#cfg_val} -lt 2 ]]; then
          printf 'Error: unterminated quoted value in %s at line %d\n' "$target_path" "$line_no" >&2
          exit 2
        fi
        cfg_val="${cfg_val:1:${#cfg_val}-2}"
      elif [[ "$cfg_val" == *'`'* || "$cfg_val" == *'$('* || "$cfg_val" == *';'* ]]; then
        printf 'Error: unsafe unquoted value in %s at line %d\n' "$target_path" "$line_no" >&2
        exit 2
      fi
    fi

    case "$cfg_key" in
      PEXO_BASE_URL)
        if [[ -z "$file_base_url" && -n "$cfg_val" ]]; then
          file_base_url="$cfg_val"
          file_base_url_line="$line_no"
        fi
        ;;
      PEXO_CLIENT)
        case "$cfg_val" in
          claude-code|codex|grok|openclaw|cli)
            [[ -n "$file_client" ]] || file_client="$cfg_val"
            ;;
        esac
        ;;
      PEXO_API_KEY|PEXO_BILLING_CONFIRMATION_MODE|PEXO_CONNECT_TIMEOUT|PEXO_REQUEST_TIMEOUT|PEXO_UPLOAD_TIMEOUT|PEXO_CHAT_ACK_TIMEOUT|PEXO_BILLING_CONFIRMATION_HISTORY_MAX_ATTEMPTS|PEXO_BILLING_CONFIRMATION_HISTORY_RETRY_DELAY|PEXO_TMP_DIR)
        ;;
      *)
        printf 'Error: unsupported config key in %s at line %d: %s\n' "$target_path" "$line_no" "$cfg_key" >&2
        exit 2
        ;;
    esac
  done < "$target_path"
fi

# 1. Host environment PEXO_API_KEY shadow check (empty export or different key).
if [[ -n "$_HOST_HAD_API_KEY" && "$_HOST_API_KEY" != "$new_key" ]]; then
  printf "Error: PEXO_API_KEY is exported in your current environment and would override %s. Run 'unset PEXO_API_KEY' in your environment and retry.\n" "$target_path" >&2
  exit 3
fi

# 2. Effective PEXO_BASE_URL verification (explicit --base-url, else host env, else file, else default).
effective_base_url="https://pexo.ai"
base_url_source="default"
if [[ -n "$requested_base_url" ]]; then
  if [[ -n "$_HOST_HAD_BASE_URL" && -n "$_HOST_BASE_URL" && "${_HOST_BASE_URL%/}" != "$requested_base_url" ]]; then
    printf "Error: PEXO_BASE_URL (%s) is exported in your current environment and would override %s (%s). Run 'unset PEXO_BASE_URL' in your environment and retry.\n" "$_HOST_BASE_URL" "$target_path" "$requested_base_url" >&2
    exit 3
  fi
  effective_base_url="$requested_base_url"
  base_url_source="--base-url"
else
  if [[ -n "$_HOST_HAD_BASE_URL" && -n "$_HOST_BASE_URL" ]]; then
    effective_base_url="${_HOST_BASE_URL%/}"
    base_url_source="environment variable PEXO_BASE_URL"
  elif [[ -n "$file_base_url" ]]; then
    effective_base_url="${file_base_url%/}"
    base_url_source="${target_path}:${file_base_url_line}"
  fi

  is_official_prod_url=false
  case "$effective_base_url" in
    https://pexo.ai|https://www.pexo.ai)
      is_official_prod_url=true
      ;;
  esac

  if [[ "$is_official_prod_url" != true ]]; then
    if [[ "$allow_custom_base_url" != true ]]; then
      if [[ "$base_url_source" == "environment variable PEXO_BASE_URL" ]]; then
        printf "Error: effective PEXO_BASE_URL (%s) from environment variable PEXO_BASE_URL is not official production (https://pexo.ai). Run 'unset PEXO_BASE_URL' or pass --allow-custom-base-url.\n" "$effective_base_url" >&2
      else
        printf "Error: effective PEXO_BASE_URL (%s) in %s (line %d) is not official production (https://pexo.ai). Remove or update that line in %s, or pass --allow-custom-base-url.\n" "$effective_base_url" "$target_path" "$file_base_url_line" "$target_path" >&2
      fi
      exit 3
    fi
    if ! pexo_is_official_base_url "$effective_base_url"; then
      printf "Error: custom PEXO_BASE_URL must be an official Pexo https:// origin: %s\n" "$effective_base_url" >&2
      exit 3
    fi
  fi
fi

# 3. Parent directory handling: chmod 700 ONLY when creating a non-existent directory.
parent_dir="$(dirname "$target_path")"
if [[ ! -e "$parent_dir" ]]; then
  (umask 077 && mkdir -p "$parent_dir" && chmod 700 "$parent_dir")
else
  if [[ ! -d "$parent_dir" ]]; then
    printf 'Error: parent path is not a directory: %s\n' "$parent_dir" >&2
    exit 1
  fi
  if [[ ! -w "$parent_dir" || ! -x "$parent_dir" ]]; then
    printf 'Error: parent directory is not writable: %s\n' "$parent_dir" >&2
    exit 1
  fi
  parent_mode=$(stat -f '%Lp' "$parent_dir" 2>/dev/null || stat -c '%a' "$parent_dir" 2>/dev/null || echo "")
  if [[ -n "$parent_mode" && "$parent_mode" =~ ^[0-7]+$ ]]; then
    other_digit=$(( 8#${parent_mode: -1} ))
    sticky_bit=0
    if (( ${#parent_mode} >= 4 )); then
      lead_digit=$(( 8#${parent_mode:0:${#parent_mode}-3} ))
      sticky_bit=$(( lead_digit & 1 ))
    fi
    if (( (other_digit & 2) != 0 && sticky_bit == 0 )); then
      printf 'Error: refusing to store API key inside world-writable directory without sticky bit (%s, mode %s).\n' "$parent_dir" "$parent_mode" >&2
      exit 1
    fi
  fi
fi

# 4. Atomic rewrite via awk + mktemp + chmod 600 + mv.
tmp_file=""
cleanup_tmp() {
  if [[ -n "${tmp_file:-}" && -e "$tmp_file" ]]; then
    rm -f "$tmp_file"
  fi
}
trap cleanup_tmp EXIT

resolved_client=""
if [[ -n "$requested_client" ]]; then
  resolved_client="$requested_client"
else
  inferred_client="$(_pexo_infer_client_from_path "$0")"
  if [[ "$inferred_client" != "cli" ]]; then
    resolved_client="$inferred_client"
  elif [[ -n "$file_client" ]]; then
    resolved_client="$file_client"
  else
    resolved_client="cli"
  fi
fi

tmp_file=$(umask 077 && mktemp "${target_path}.tmp.XXXXXX")
replacement_line="PEXO_API_KEY=\"${new_key}\""
client_line="PEXO_CLIENT=\"${resolved_client}\""
base_url_line=""
if [[ -n "$requested_base_url" ]]; then
  base_url_line="PEXO_BASE_URL=\"${requested_base_url}\""
fi

if [[ -f "$target_path" ]]; then
  awk -v repl="$replacement_line" -v crepl="$client_line" -v brepl="$base_url_line" '
    /^[[:space:]]*(export[[:space:]]+)?PEXO_API_KEY[[:space:]]*=/ {
      if (!replaced) {
        print repl
        replaced = 1
      }
      next
    }
    /^[[:space:]]*(export[[:space:]]+)?PEXO_CLIENT[[:space:]]*=/ {
      if (!client_replaced) {
        print crepl
        client_replaced = 1
      }
      next
    }
    brepl != "" && /^[[:space:]]*(export[[:space:]]+)?PEXO_BASE_URL[[:space:]]*=/ {
      if (!base_replaced) {
        print brepl
        base_replaced = 1
      }
      next
    }
    { print $0 }
    END {
      if (!replaced) {
        print repl
      }
      if (!client_replaced) {
        print crepl
      }
      if (brepl != "" && !base_replaced) {
        print brepl
      }
    }
  ' "$target_path" > "$tmp_file"
else
  if [[ -n "$base_url_line" ]]; then
    printf '%s\n%s\n%s\n' "$replacement_line" "$client_line" "$base_url_line" > "$tmp_file"
  else
    printf '%s\n%s\n' "$replacement_line" "$client_line" > "$tmp_file"
  fi
fi

chmod 600 "$tmp_file"
if [[ ! -s "$tmp_file" ]]; then
  echo "Error: failed to write configuration to temporary file." >&2
  exit 1
fi

mv -f "$tmp_file" "$target_path"
tmp_file=""

key_len=${#new_key}
unset new_key replacement_line

if [[ "$json_output" == true ]]; then
  jq -nc \
    --arg configPath "$target_path" \
    --arg effectiveBaseUrl "$effective_base_url" \
    --arg client "$resolved_client" \
    --arg apiKey "configured (len=${key_len})" \
    '{ok: true, configPath: $configPath, effectiveBaseUrl: $effectiveBaseUrl, client: $client, apiKey: $apiKey}'
else
  printf 'Configured PEXO_API_KEY (len=%d, client=%s) in %s (origin: %s)\n' "$key_len" "$resolved_client" "$target_path" "$effective_base_url"
fi
