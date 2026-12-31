#!/usr/bin/env bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"

# Pexo environment diagnostic tool.
# Checks config, dependencies, connectivity, and API key validity.
# Run this when first setting up or when scripts fail unexpectedly.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  pexo-doctor.sh [--json]
  pexo-doctor.sh -h | --help

Description:
  Run environment checks for the Pexo shell scripts:
  - config file presence and owner-only permissions
  - required variables and billing confirmation mode
  - local dependencies (curl, jq, file)
  - network reachability
  - API key/auth check against /api/biz/projects?page_size=1

Exit codes:
  0  All checks passed (nextAction: READY)
  1  One or more checks failed (nextAction: FIX_REQUIRED)
  2  Invalid CLI usage
EOF
}

json_mode=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --json)
      json_mode=true
      ;;
    *)
      printf 'Error: unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

_PEXO_SKIP_AUTO_INIT=1
_PEXO_SKIP_READONLY_BASE_URL=1
source "$(dirname "$0")/_common.sh"

PASS="✓"
FAIL="✗"
WARN="!"
errors=0
checks_names=()
checks_statuses=()
checks_messages=()

log_line() {
  if [[ "$json_mode" != true ]]; then
    printf '%s\n' "$1"
  fi
}

record_check() {
  local name="$1"
  local status="$2"
  local message="$3"
  checks_names+=("$name")
  checks_statuses+=("$status")
  checks_messages+=("$message")
}

extract_message() {
  local payload="${1:-}"
  if command -v jq >/dev/null 2>&1; then
    jq -r '.data.message // .message // .error // "unknown"' <<<"$payload" 2>/dev/null || printf '%s' "unknown"
  else
    printf '%s' "unknown"
  fi
}

extract_error_code() {
  local payload="${1:-}"
  if command -v jq >/dev/null 2>&1; then
    jq -r '.data.error // .error // empty' <<<"$payload" 2>/dev/null || true
  fi
}

classify_http_error() {
  local code="$1"
  local body_file="$2"
  local resp auth_error msg
  resp=$(cat "$body_file" 2>/dev/null || true)
  auth_error=$(extract_error_code "$resp")
  msg=$(extract_message "$resp")
  if [[ "$code" == "401" && "$auth_error" == "INVALID_API_KEY" ]]; then
    printf 'INVALID_API_KEY: %s' "$msg"
  elif [[ "$code" == "401" && "$auth_error" == "INTERNAL_ERROR" ]]; then
    printf 'INTERNAL_ERROR: temporary BFF/proxy error (%s); retry without rotating your key' "$msg"
  elif [[ -n "$auth_error" ]]; then
    printf '%s: %s' "$auth_error" "$msg"
  else
    printf '%s' "$msg"
  fi
}

log_line "=== Pexo Environment Diagnostic ==="
log_line ""

config_path="${PEXO_CONFIG:-$HOME/.pexo/config}"

# 1. Config file check
if [[ "$config_path" == "/dev/null" ]]; then
  if [[ -n "${PEXO_API_KEY:-}" ]]; then
    log_line "$PASS Config file bypassed via /dev/null (using environment variables)"
    record_check "config_file" "pass" "Bypassed via /dev/null"
  else
    log_line "$FAIL Config file is /dev/null and PEXO_API_KEY is not set in environment"
    record_check "config_file" "fail" "Config file not configured and PEXO_API_KEY missing"
    errors=$((errors + 1))
  fi
elif [[ -f "$config_path" ]]; then
  log_line "$PASS Config file found: $config_path"
  config_mode=$(stat -f '%Lp' "$config_path" 2>/dev/null || stat -c '%a' "$config_path" 2>/dev/null || echo unknown)
  if [[ "$config_mode" == "unknown" ]]; then
    log_line "$WARN Could not determine config file permissions"
    record_check "config_file" "warn" "Config file found ($config_path); permissions unknown"
  elif [[ "${config_mode: -2}" != "00" ]]; then
    log_line "$FAIL Config file is accessible by group or other users (mode $config_mode)"
    log_line "  Fix with: chmod 600 $config_path"
    record_check "config_file" "fail" "Insecure permissions on $config_path (mode $config_mode); run chmod 600"
    errors=$((errors + 1))
  else
    log_line "$PASS Config file permissions are owner-only (mode $config_mode)"
    record_check "config_file" "pass" "Owner-only permissions (mode $config_mode)"
  fi
else
  if [[ -n "${PEXO_API_KEY:-}" ]]; then
    log_line "$WARN Config file not found ($config_path); falling back to environment variables"
    record_check "config_file" "warn" "Config file not found ($config_path); using environment variables"
  else
    log_line "$FAIL Config file not found: $config_path"
    log_line "  Configure via pexo-configure.sh or Settings -> Agents & API at https://pexo.ai/home?account=agents"
    record_check "config_file" "fail" "Config file not found: $config_path"
    errors=$((errors + 1))
  fi
fi

# Load config and base URL safely without terminating before JSON output
cfg_load_err=""
if ! cfg_load_err=$(pexo_load_config "$_PEXO_CONFIG" 2>&1); then
  log_line "$FAIL $cfg_load_err"
  record_check "config_syntax" "fail" "$cfg_load_err"
  errors=$((errors + 1))
else
  pexo_load_config "$_PEXO_CONFIG" >/dev/null 2>&1 || true
fi

_RESOLVED_CLIENT="$(pexo_resolve_client)"
_DOCTOR_USER_AGENT="pexo-agent-skill/${_PEXO_SKILL_VERSION} (doctor; client=${_RESOLVED_CLIENT})"
_PEXO_USER_AGENT_OVERRIDE="$_DOCTOR_USER_AGENT"
_PEXO_USER_AGENT="$_DOCTOR_USER_AGENT"

base_url_ok=false
base_url_err=""
if ! base_url_err=$(pexo_select_base_url 2>&1); then
  log_line "$FAIL $base_url_err"
  record_check "base_url" "fail" "$base_url_err"
  errors=$((errors + 1))
  PEXO_BASE_URL=""
else
  pexo_select_base_url >/dev/null 2>&1
  base_url_ok=true
  log_line "$PASS Authenticated Pexo API origin: $PEXO_BASE_URL"
  record_check "base_url" "pass" "Authenticated Pexo API origin: $PEXO_BASE_URL"
fi

# 2. Billing confirmation mode & API key check (zero secret characters printed!)
confirmation_mode="${PEXO_BILLING_CONFIRMATION_MODE:-always}"
case "$confirmation_mode" in
  always|threshold|never)
    log_line "$PASS Billing confirmation mode: $confirmation_mode"
    record_check "billing_confirmation_mode" "pass" "Mode: $confirmation_mode"
    ;;
  *)
    log_line "$FAIL PEXO_BILLING_CONFIRMATION_MODE must be always, threshold, or never"
    record_check "billing_confirmation_mode" "fail" "Invalid PEXO_BILLING_CONFIRMATION_MODE"
    errors=$((errors + 1))
    ;;
esac

api_key_ready=false
if [[ -n "${PEXO_API_KEY:-}" ]]; then
  key_len=${#PEXO_API_KEY}
  log_line "$PASS PEXO_API_KEY is set: configured (len=${key_len})"
  if [[ "$PEXO_API_KEY" != sk-* ]]; then
    log_line "$WARN PEXO_API_KEY does not use expected sk- prefix (configured, len=${key_len})"
    record_check "api_key" "warn" "configured (len=${key_len}, missing expected prefix)"
  else
    record_check "api_key" "pass" "configured (len=${key_len})"
  fi
  api_key_ready=true
else
  log_line "$FAIL PEXO_API_KEY is not set"
  log_line "  Get your setup message at: ${PEXO_BASE_URL:-https://pexo.ai}/home?account=agents"
  record_check "api_key" "fail" "PEXO_API_KEY is not set"
  errors=$((errors + 1))
fi

# 3. Dependencies
log_line ""
deps_ok=true
for cmd in curl jq file; do
  if command -v "$cmd" >/dev/null 2>&1; then
    ver=$("$cmd" --version 2>&1 | head -n 1 || true)
    log_line "$PASS $cmd is installed: $ver"
    record_check "dep_${cmd}" "pass" "$ver"
  else
    log_line "$FAIL $cmd is not installed"
    record_check "dep_${cmd}" "fail" "$cmd is not installed"
    errors=$((errors + 1))
    deps_ok=false
  fi
done

# 4. Network connectivity
log_line ""
if [[ "$base_url_ok" == true && -n "$PEXO_BASE_URL" ]] && command -v curl >/dev/null 2>&1; then
  net_rc=0
  net_code=$(printf 'user-agent = "%s"\n' "$(_pexo_escape_curl_cfg "$_DOCTOR_USER_AGENT")" \
    | curl --config - -s -o /dev/null -w "%{http_code}" --connect-timeout 10 --max-time 15 "${PEXO_BASE_URL}" 2>/dev/null) || net_rc=$?
  if [[ "$net_rc" -eq 0 && -n "$net_code" && "$net_code" != "000" ]]; then
    log_line "$PASS Network: can reach $PEXO_BASE_URL (HTTP $net_code)"
    record_check "network" "pass" "Reachable ($PEXO_BASE_URL, HTTP $net_code)"
  else
    log_line "$FAIL Network: cannot reach $PEXO_BASE_URL"
    record_check "network" "fail" "Cannot reach $PEXO_BASE_URL (curl exit $net_rc, HTTP ${net_code:-000})"
    errors=$((errors + 1))
  fi
else
  log_line "$WARN Network: skipped"
  record_check "network" "fail" "Skipped due to missing base URL or curl"
  if [[ "$base_url_ok" != true ]]; then
    : # already counted in errors
  else
    errors=$((errors + 1))
  fi
fi

# 5. Authenticated BFF validation
log_line ""
if [[ "$base_url_ok" == true && "$api_key_ready" == true && "$deps_ok" == true ]]; then
  body_file=$(mktemp)
  err_file=$(mktemp)
  curl_rc=0
  http_code=$(_pexo_curl_config "$_DOCTOR_USER_AGENT" \
    | curl --config - -sS --connect-timeout 10 --max-time 20 \
      -H "Content-Type: application/json" \
      -o "$body_file" -w '%{http_code}' \
      "${PEXO_BASE_URL}/api/biz/projects?page_size=1" 2>"$err_file") || curl_rc=$?

  if [[ "$curl_rc" -ne 0 || "${http_code:-000}" == "000" ]]; then
    curl_err=$(tr '\n' ' ' < "$err_file" | sed -e 's/[[:space:]]*$//')
    errors=$((errors + 1))
    msg="Network error during API validation (curl exit ${curl_rc}${curl_err:+: $curl_err})"
    log_line "$FAIL $msg"
    record_check "api_connectivity" "fail" "$msg"
  elif [[ "$http_code" != "200" ]]; then
    errors=$((errors + 1))
    detail=$(classify_http_error "$http_code" "$body_file")
    msg="HTTP $http_code ($detail)"
    log_line "$FAIL API validation failed: $msg"
    record_check "api_connectivity" "fail" "$msg"
  elif ! jq -es 'length == 1 and (.[0] | type == "object" and .code == 200 and ((.data | type) == "array" or ((.data | type) == "object" and (((.data.projects? | type) == "array") or ((.data.list? | type) == "array")))))' "$body_file" >/dev/null 2>&1; then
    errors=$((errors + 1))
    msg="Unexpected BFF response payload from ${PEXO_BASE_URL}/api/biz/projects"
    log_line "$FAIL $msg"
    record_check "api_connectivity" "fail" "$msg"
  else
    msg="Authenticated to ${PEXO_BASE_URL}"
    log_line "$PASS API key is valid ($msg)"
    record_check "api_connectivity" "pass" "$msg"
  fi
  rm -f "$body_file" "$err_file"
else
  errors=$((errors + 1))
  log_line "$FAIL API key validation skipped (prerequisite check failed)"
  record_check "api_connectivity" "fail" "Skipped due to failed prerequisite check"
fi

ok_bool=false
next_action="FIX_REQUIRED"
exit_code=1
if [[ $errors -eq 0 ]]; then
  ok_bool=true
  next_action="READY"
  exit_code=0
fi

if [[ "$json_mode" == true ]]; then
  if command -v jq >/dev/null 2>&1; then
    checks_json="[]"
    if [[ ${#checks_names[@]} -gt 0 ]]; then
      for i in "${!checks_names[@]}"; do
        checks_json=$(jq -nc \
          --argjson arr "$checks_json" \
          --arg name "${checks_names[$i]}" \
          --arg status "${checks_statuses[$i]}" \
          --arg message "${checks_messages[$i]}" \
          '$arr + [{name: $name, status: $status, message: $message}]')
      done
    fi
    jq -nc \
      --argjson ok "$ok_bool" \
      --arg nextAction "$next_action" \
      --argjson errorCount "$errors" \
      --arg baseUrl "${PEXO_BASE_URL:-}" \
      --arg configPath "$config_path" \
      --arg version "$_PEXO_SKILL_VERSION" \
      --argjson checks "$checks_json" \
      '{
        ok: $ok,
        nextAction: $nextAction,
        errorCount: $errorCount,
        version: $version,
        baseUrl: $baseUrl,
        configPath: $configPath,
        checks: $checks
      }'
  else
    printf '{"ok":false,"nextAction":"FIX_REQUIRED","errorCount":%d,"version":"%s","message":"jq is not installed"}\n' "$errors" "$_PEXO_SKILL_VERSION"
  fi
else
  log_line ""
  log_line "=== Summary ==="
  if [[ $errors -eq 0 ]]; then
    log_line "$PASS All checks passed. Pexo is ready to use (nextAction: READY)."
  else
    log_line "$FAIL $errors issue(s) found (nextAction: FIX_REQUIRED)."
  fi
fi

exit "$exit_code"
