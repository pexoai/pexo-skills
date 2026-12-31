#!/usr/bin/env bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
source "$(dirname "$0")/_common.sh"

usage() {
  cat <<'HELP'
Usage: pexo-chat.sh <project_id> <message> [--choice <asset_id>]
       [--billing-confirmation-mode always|threshold|never] [--request-id <id>]
       [--cancel-pending-confirmation <confirmation_id>] [--timeout <seconds>]

Select the protocol from the project. Legacy returns an SSE acknowledgement;
native returns a durable JSON admission receipt. Wait 20 seconds, then poll
with pexo-project-get.sh.

When the user asks to confirm before every credit charge:
  1. Always pass --billing-confirmation-mode always explicitly.
  2. Require the user to confirm they selected and saved "Ask every time" in
     Pexo web chat toolbar or Settings -> Preferences ("Ask for large costs" /
     threshold and "Never ask" do NOT satisfy this). Stop before submitting
     paid generation if unconfirmed.

Native only: reuse --request-id and identical content after an uncertain submission.
Legacy: check project state after an uncertain acknowledgement; do not retry without user instruction.
        When a legacy project is awaiting billing confirmation, pass --cancel-pending-confirmation <id>
        only after the user explicitly asks to cancel that pending confirmation and revise.
Reference uploaded files with <original-image>, <original-video>, <original-audio> or <original-file> tags.
HELP
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[[ $# -ge 2 ]] || { usage >&2; exit 2; }
pid="$1"; message="$2"; shift 2
timeout="${PEXO_CHAT_ACK_TIMEOUT:-}"
choice=""; mode=""; request_id=""; has_request_id=false; cancel_confirmation_id=""; has_cancel_confirmation=false
while [[ $# -gt 0 ]]; do
  [[ $# -ge 2 ]] || { usage >&2; exit 2; }
  case "$1" in
    --choice) choice="$2" ;;
    --billing-confirmation-mode) mode="$2" ;;
    --request-id) request_id="$2"; has_request_id=true ;;
    --cancel-pending-confirmation) cancel_confirmation_id="$2"; has_cancel_confirmation=true ;;
    --timeout) timeout="$2" ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
  esac
  shift 2
done
[[ -n "$pid" && -n "$message" ]] || { usage >&2; exit 2; }
if [[ "$has_request_id" == true && ( -z "$request_id" || ${#request_id} -gt 128 ) ]]; then
  usage >&2; exit 2
fi
if [[ "$has_cancel_confirmation" == true && ( -z "$cancel_confirmation_id" || ${#cancel_confirmation_id} -gt 128 ) ]]; then
  usage >&2; exit 2
fi
mode=$(pexo_resolve_billing_confirmation_mode "$mode")
validate_message_asset_references "$message" || exit 2
project=$(pexo_get_project "$pid")
if [[ "$(jq -r '.agentRuntime' <<<"$project")" == legacy ]]; then
  [[ "$has_request_id" == false ]] || { echo '--request-id is only valid on native projects; check project state before retrying.' >&2; exit 2; }
  source "$(dirname "$0")/_legacy.sh"
  pexo_legacy_chat "$project" "$pid" "$message" "$choice" "$mode" "${timeout:-20}" "$cancel_confirmation_id"
  exit 0
fi
[[ "$has_cancel_confirmation" == false ]] || { echo '--cancel-pending-confirmation is only valid on legacy projects; on native projects use pexo-billing-confirm.sh --decline.' >&2; exit 2; }

_PEXO_REQUEST_TIMEOUT="${timeout:-$_PEXO_REQUEST_TIMEOUT}"
if [[ "$has_request_id" == false ]]; then
  request_id=$(pexo_request_id)
fi
body=$(jq -nc --arg project "$pid" --arg text "$message" --arg choice "$choice" --arg id "$request_id" --arg mode "$mode" '
  [$text | match("<original-(image|video|audio|file)>([^<>]+)</original-\\1>"; "g") | .captures[1].string] +
  (if $choice == "" then [] else [$choice] end) | unique as $assets |
  {projectId: $project, requestId: $id,
   message: {messageId: $id, billingPolicy: $mode,
             content: ([{type: "text", text: $text}] + ($assets | map({type: "asset", assetId: .})))}}
')
# Print the identity before transport so a lost acknowledgement can be retried safely.
printf 'Request ID: %s\n' "$request_id" >&2
receipt=$(pexo_post "$_PEXO_NATIVE_CHAT_PATH" "$body")
jq -e --arg id "$request_id" --arg project "$pid" '
  if (.executionId | type) != "string" or .executionId == "" or .projectId != $project then
    error("Missing or invalid native Agent admission receipt")
  else . + {requestId: $id, submissionMode: "async", pollAfterSeconds: 20} end
' <<<"$receipt"
