#!/usr/bin/env bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
source "$(dirname "$0")/_common.sh"

usage() {
  cat <<'HELP'
Native: pexo-billing-confirm.sh <project_id> <execution_id> <quote_id> (--user-approved|--approve|--decline|--reject) [--claim-sample]
Legacy: pexo-billing-confirm.sh <project_id> <confirmation_id> (--user-approved|--approve) [--message-id <id>] [--timeout <seconds>]
HELP
}

case "${1:-}" in -h|--help) usage; exit 0 ;; esac

# Legacy protocol branch: 3rd argument is --user-approved or --approve
if [[ "${3:-}" == --user-approved || "${3:-}" == --approve ]]; then
  [[ $# -ge 3 && -n "${1:-}" && -n "${2:-}" ]] || { usage >&2; exit 2; }
  pid="$1"
  cid="$2"
  shift 3
  timeout="${PEXO_CHAT_ACK_TIMEOUT:-20}"
  message_id=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --timeout)
        [[ $# -ge 2 ]] || { usage >&2; exit 2; }
        timeout="$2"
        shift 2
        ;;
      --message-id)
        [[ $# -ge 2 ]] || { usage >&2; exit 2; }
        message_id="$2"
        shift 2
        ;;
      *)
        usage >&2
        exit 2
        ;;
    esac
  done
  project=$(pexo_get_project "$pid")
  [[ "$(jq -r '.agentRuntime' <<<"$project")" == legacy ]] || { usage >&2; exit 2; }
  source "$(dirname "$0")/_legacy.sh"
  pexo_legacy_billing_confirm "$project" "$pid" "$cid" "$timeout" "$message_id"
  exit 0
fi

# Native protocol branch
[[ $# -ge 4 && -n "${1:-}" && -n "${2:-}" && -n "${3:-}" ]] || { usage >&2; exit 2; }
pid="$1"
eid="$2"
qid="$3"
decision_flag="$4"
shift 4

approve=""
case "$decision_flag" in
  --user-approved|--approve) approve=true ;;
  --decline|--reject) approve=false ;;
  *) usage >&2; exit 2 ;;
esac

claim_sample=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --claim-sample)
      if [[ "$approve" != true ]]; then
        echo "Error: --claim-sample can only be used when approving a quote." >&2
        exit 2
      fi
      claim_sample=true
      shift
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

# Step 1: Verify project runtime is native
project=$(pexo_get_project "$pid")
[[ "$(jq -r '.agentRuntime' <<<"$project")" == native ]] || { usage >&2; exit 2; }

# Step 2: Read live native state and verify state.execution.executionId matches
state=$(pexo_get "$_PEXO_NATIVE_CHAT_PATH?projectId=$(pexo_query_value "$pid")")
if ! jq -e --arg eid "$eid" '
  (.execution | type == "object") and
  .execution.executionId == $eid and
  (.execution.status | IN("cancelled", "cancelling", "failed") | not)
' >/dev/null <<<"$state"; then
  echo "Error: active execution does not match $eid or is no longer active. Read current project state before deciding." >&2
  exit 1
fi

# Step 3: Fetch quote from independent media-confirmation endpoint
path=$(pexo_confirmation_path "$pid" "$eid")
current=$(pexo_get "$path")

if ! jq -e --arg id "$qid" --arg execution "$eid" '
  type == "object" and
  .executionId == $execution and
  (.quoteId | type == "string" and length > 0) and
  .quoteId == $id and
  .status == "pending"
' >/dev/null <<<"$current"; then
  echo "Quote is stale, empty, or already decided. Read the current quote before deciding." >&2
  exit 1
fi

if [[ "$approve" == true ]]; then
  if [[ "$claim_sample" == true ]]; then
    if ! jq -e '
      .sufficient == false and
      ((.sampleCredits // 0) | type == "number" and . > 0) and
      ((.estimatedCredits - (.sampleCredits // 0)) <= 0)
    ' >/dev/null <<<"$current"; then
      echo "Error: --claim-sample requires an eligible insufficient-balance quote fully covered by sampleCredits (net 0 credits). Re-read the quote before deciding." >&2
      exit 1
    fi
    sample_credits=$(jq -r '.sampleCredits // 0' <<<"$current")
    printf 'Approving quote %s with first-project sample (%s sample credits; net deduction: 0 credits).\n' "$qid" "$sample_credits" >&2
    body=$(jq -nc --arg quote "$qid" '{quoteId: $quote, approve: true, claimSample: true}')
  else
    if ! jq -e '.sufficient == true' >/dev/null <<<"$current"; then
      echo "Quote is unaffordable (insufficient credits). Top up credits or check sample eligibility before approving." >&2
      exit 1
    fi
    estimated_credits=$(jq -r '.estimatedCredits // 0' <<<"$current")
    printf 'Approving quote %s (estimated deduction: %s credits).\n' "$qid" "$estimated_credits" >&2
    body=$(jq -nc --arg quote "$qid" '{quoteId: $quote, approve: true}')
  fi
else
  body=$(jq -nc --arg quote "$qid" '{quoteId: $quote, approve: false}')
fi

post_err_file=$(mktemp)
if ! result=$(pexo_post "$path" "$body" 2>"$post_err_file"); then
  post_err=$(cat "$post_err_file")
  rm -f "$post_err_file"
  http_code=$(jq -r '.httpCode // 0' <<<"$post_err" 2>/dev/null || echo 0)
  if [[ "$http_code" == "409" || "$http_code" == "412" ]]; then
    printf '%s\n' "$post_err" >&2
    echo "Error: quote changed or sample eligibility expired (HTTP $http_code). Re-read current status via pexo-project-get.sh and obtain fresh user consent; never convert to a full-price approval without explicit consent." >&2
  elif [[ "$http_code" == "0" ]]; then
    printf '%s\n' "$post_err" >&2
    echo "Error: confirmation request timed out or lost connection. Run pexo-project-get.sh first to inspect whether the decision was already recorded." >&2
  else
    printf '%s\n' "$post_err" >&2
  fi
  exit 1
fi
rm -f "$post_err_file"

printf '%s\n' "$result"
