#!/usr/bin/env bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
source "$(dirname "$0")/_common.sh"
usage() {
  echo 'Native: pexo-billing-confirm.sh <project_id> <execution_id> <quote_id> (--user-approved|--decline)'
  echo 'Legacy: pexo-billing-confirm.sh <project_id> <confirmation_id> --user-approved [--timeout <seconds>]'
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
if [[ "${3:-}" == --user-approved ]]; then
  timeout="${PEXO_CHAT_ACK_TIMEOUT:-20}"
  if [[ $# == 5 && "$4" == --timeout ]]; then
    timeout="$5"
  elif [[ $# != 3 ]]; then
    usage >&2; exit 2
  fi
  project=$(pexo_get_project "$1")
  [[ "$(jq -r '.agentRuntime' <<<"$project")" == legacy ]] || { usage >&2; exit 2; }
  source "$(dirname "$0")/_legacy.sh"
  pexo_legacy_billing_confirm "$project" "$1" "$2" "$timeout"
  exit 0
fi

[[ $# == 4 && -n "$2" && -n "$3" ]] || { usage >&2; exit 2; }
case "$4" in
  --user-approved) approve=true ;;
  --decline) approve=false ;;
  *) usage >&2; exit 2 ;;
esac
project=$(pexo_get_project "$1")
[[ "$(jq -r '.agentRuntime' <<<"$project")" == native ]] || { usage >&2; exit 2; }

# The explicit execution and quote IDs bind consent to the quote the user saw.
path=$(pexo_confirmation_path "$1" "$2")
current=$(pexo_get "$path")
jq -e --arg id "$3" --arg execution "$2" --argjson approve "$approve" '
  .executionId == $execution and .quoteId == $id and .status == "pending" and
  ($approve == false or .sufficient == true)
' >/dev/null <<<"$current" || { echo 'Quote is stale, already decided, or unaffordable. Read the current quote before deciding.' >&2; exit 1; }
body=$(jq -nc --arg quote "$3" --argjson approve "$approve" '{quoteId: $quote, approve: $approve}')
pexo_post "$path" "$body"
