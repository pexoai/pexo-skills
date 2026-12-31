#!/usr/bin/env bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
source "$(dirname "$0")/_common.sh"
usage() { echo 'Usage: pexo-project-get.sh <project_id> [--full-history]'; }
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[[ $# -ge 1 && $# -le 2 ]] || { usage >&2; exit 2; }
pid="$1"; full=false
if [[ $# == 2 ]]; then
  [[ "$2" == --full-history ]] || { usage >&2; exit 2; }
  full=true
fi
project=$(pexo_get_project "$pid")
if [[ "$(jq -r '.agentRuntime' <<<"$project")" == legacy ]]; then
  source "$(dirname "$0")/_legacy.sh"
  pexo_legacy_project_get "$project" "$pid" "$full"
  exit 0
fi

path="$_PEXO_NATIVE_CHAT_PATH?projectId=$(pexo_query_value "$pid")"

previous_page() {
  jq -r 'if .nextBefore != null then "&before=\(.nextBefore)"
         elif .nextHistoryCursor != null then "&historyCursor=\(.nextHistoryCursor | @uri)"
         else empty end'
}

load_native_snapshot() {
  state=$(pexo_get "$path")
  # Reject an old server explicitly instead of interpreting missing fields as success.
  jq -e '.items | type == "array"' >/dev/null <<<"$state"
  items=$(jq -c '.items' <<<"$state")
  historical=$(jq -c '.historicalMessages // []' <<<"$state")
  cursor=$(previous_page <<<"$state")
  # A native continuation may span executions. Keep the whole latest user turn.
  while [[ -n "$cursor" ]]; do
    if [[ "$full" == false ]] && jq -e 'any(.[]; .kind == "message" and .payload.role == "user" and (.payload.message.purpose | IN("media_confirmation", "media_completion") | not))' >/dev/null <<<"$items"; then break; fi
    page=$(pexo_get "$path$cursor")
    jq -e '.items | type == "array"' >/dev/null <<<"$page"
    items=$(jq -nc --argjson older "$page" --argjson newer "$items" '$older.items + $newer')
    historical=$(jq -nc --argjson older "$page" --argjson newer "$historical" '($older.historicalMessages // []) + $newer')
    cursor=$(previous_page <<<"$page")
  done
  if [[ "$full" == false ]]; then
    items=$(jq -c '([to_entries[] | select(.value.kind == "message" and .value.payload.role == "user" and (.value.payload.message.purpose | IN("media_confirmation", "media_completion") | not)) | .key] | last) as $start | .[($start // 0):]' <<<"$items")
  fi
}

extract_active_pending_interactions() {
  local snap_state="$1"
  local snap_items="$2"
  jq -cn --argjson state "$snap_state" --argjson items "$snap_items" '
    ($state.execution // null) as $exec |
    if ($exec | type == "object") and $exec.status == "paused" and ($exec.executionId | type == "string" and length > 0) then
      ([ $items[]? |
        select(
          .kind == "interaction" and
          .status == "pending" and
          .executionId == $exec.executionId and
          (.payload.response == null) and
          (.payload.interaction.interactionId | type == "string" and length > 0)
        ) |
        {
          executionId: .executionId,
          interactionId: .payload.interaction.interactionId,
          kind: .payload.interaction.kind,
          interaction: .payload.interaction
        }
      ] | unique_by(.interactionId))
    else [] end
  '
}

load_native_snapshot
status=$(jq -r '.execution.status // "idle"' <<<"$state")
execution_id=$(jq -r '.execution.executionId // empty' <<<"$state")
pending_interactions="[]"

if [[ "$full" == false && "$status" == "paused" && -n "$execution_id" ]]; then
  pending_interactions=$(extract_active_pending_interactions "$state" "$items")
  max_rereads="${PEXO_PAUSED_MAX_REREADS:-2}"
  reread_delay="${PEXO_PAUSED_REREAD_DELAY:-1}"
  reread_attempt=0
  while [[ "$(jq 'length' <<<"$pending_interactions")" -eq 0 && "$status" == "paused" && "$reread_attempt" -lt "$max_rereads" ]]; do
    reread_attempt=$((reread_attempt + 1))
    if [[ "$reread_delay" != "0" ]]; then
      sleep "$reread_delay"
    fi
    load_native_snapshot
    status=$(jq -r '.execution.status // "idle"' <<<"$state")
    execution_id=$(jq -r '.execution.executionId // empty' <<<"$state")
    if [[ "$status" == "paused" && -n "$execution_id" ]]; then
      pending_interactions=$(extract_active_pending_interactions "$state" "$items")
    fi
  done
fi

# Public conversation only. Tool internals are not user-visible attachments.
_NATIVE_MESSAGES_JQ='
def assets:
  [.content[]? | select(.type == "resource_link") | .uri |
   capture("^asset://(?<id>[^/?#[:space:]]+)$") | .id] | reduce .[] as $id ([]; if index($id) then . else . + [$id] end);
[.[] |
  if .kind == "message" and .status == "completed" and (.payload.message.purpose | IN("media_confirmation", "media_completion") | not) then
    (.payload.role | ascii_upcase) as $role |
    ([.payload.message.content[] | select(.type == "text") | .text] | join("\n")) as $text |
    ([.payload.message.content[] | select(.type == "asset") | .assetId]) as $assets |
    (if $text != "" then {role: $role, event: "message", text: $text} else empty end),
    (if $assets | length > 0 then {role: $role, event: "attachment", assetIds: $assets} else empty end)
  elif .kind == "tool" and .status == "completed" and .payload.result.isError != true then
    .payload as $tool | $tool.result.structuredContent as $data |
    def final_video:
      select(.mediaType == "video" and .purpose == "deliverable" and (.assetId | type == "string" and length > 0)) |
      {role: "ASSISTANT", event: "final_video", assetId};
    if $data.type == "attachments" and $data.mode == "deliver" then
      select($tool.call.name == "show_files") |
      first($data.files[]? | final_video)
    elif $data.type == "attachments" then
      ($tool.result | assets) as $assets |
      select($assets | length > 0) |
      {role: "ASSISTANT", event: (if $data.mode == "select" then "choices" else "attachment" end), assetIds: $assets}
    elif $tool.call.name == "publish_file" then
      $data | final_video
    else empty end
  elif .kind == "interaction" and .payload.response == null then
    {role: "ASSISTANT", event: "interaction", executionId, interaction: .payload.interaction}
  else empty end
]'
messages=$(jq "$_NATIVE_MESSAGES_JQ" <<<"$items")
confirmation=null
pending_interaction=null
exit_code=0

# The tool result may still say "submitted" when the server has a pending quote.
if [[ "$full" == false && "$status" == completed && -n "$execution_id" ]]; then
  confirmation=$(pexo_get "$(pexo_confirmation_path "$pid" "$execution_id")")
  jq -e --arg execution "$execution_id" '
    if . == null or (.executionId == $execution and (.status | IN("collecting", "pending", "approved", "declined", "empty")))
    then true else error("Invalid native media confirmation state") end
  ' >/dev/null <<<"$confirmation"
fi

project_url="${PEXO_BASE_URL}/project/${pid}"
top_up_url="${PEXO_BASE_URL}/project/${pid}?billing=credits"
failure_reason=""

case "$status" in
  queued|running|cancelling) action=WAIT; hint='Work is running. Poll again; do not submit another message.' ;;
  failed|recovery_required)
    action=FAILED
    hint='Execution stopped. Read error; do not resubmit generation without user instruction.'
    if jq -e '
      (((.execution.error.code? // .execution.error.errorCode? // .execution.error.message? // "") | ascii_downcase) | (contains("insufficient_credits") or contains("insufficient credits")))
    ' >/dev/null 2>&1 <<<"$state" || jq -e '
      any(.[]?; (((.errorCode? // .errorMessage? // "") | ascii_downcase) | (contains("insufficient_credits") or contains("insufficient credits"))))
    ' >/dev/null 2>&1 <<<"$messages"; then
      failure_reason="INSUFFICIENT_CREDITS"
      hint="Production paused due to insufficient credits. Share topUpUrl (${top_up_url}) so the user can upgrade or add credits, then refresh status after they confirm."
    fi ;;
  cancelled) action=RESPOND; hint='Conversation stopped. Already submitted media may still finish.' ;;
  idle) action=RESPOND; hint='Read recentMessages and relay the user response.' ;;
  paused)
    if [[ "$full" == true ]]; then
      action=RESPOND; hint='Full history loaded.'
    else
      pending_count=$(jq 'length' <<<"$pending_interactions")
      if [[ "$pending_count" -eq 1 ]]; then
        pending_interaction=$(jq -c '.[0]' <<<"$pending_interactions")
        action=INTERACT
        hint='Present pendingInteraction to the user verbatim, stop polling, wait for their explicit answer, and submit via pexo-interact.sh. Never answer on the user'\''s behalf.'
      elif [[ "$pending_count" -gt 1 ]]; then
        action=AMBIGUOUS_INTERACTION
        hint="Multiple pending interactions found in active execution ${execution_id}. Stop CLI polling and ask the user to resolve on the web at ${project_url}."
        printf 'Error: %s\n' "$hint" >&2
        exit_code=1
      else
        action=RESPOND
        hint="Execution is paused without a CLI-answerable interaction after bounded re-reads. Stop polling and ask the user to inspect ${project_url}."
      fi
    fi ;;
  completed)
    action=RESPOND; hint='Relay all messages and attachments; ask the user to choose when choices are present.'
    if jq -e 'any(.[]; .event == "final_video")' >/dev/null <<<"$messages"; then
      action=DELIVER; hint='Fetch and deliver the final_video asset.'
    fi
    case "$(jq -r '.status // empty' <<<"$confirmation")" in
      pending)
        if jq -e '.quoteId | type == "string" and length > 0' >/dev/null <<<"$confirmation"; then
          action=CONFIRM; hint='Ask the user to approve this exact quote. Never approve without explicit user consent.'
        else
          action=WAIT; hint='The server is calculating the quote. Poll again.'
        fi ;;
      collecting|approved) action=WAIT; hint='The server is preparing or continuing this media batch. Poll again.' ;;
    esac ;;
  *) printf 'Unknown Agent execution status: %s\n' "$status" >&2; exit 1 ;;
esac

jq -n \
  --argjson project "$project" \
  --argjson state "$state" \
  --argjson messages "$messages" \
  --argjson confirmation "$confirmation" \
  --argjson pendingInteraction "$pending_interaction" \
  --argjson historical "$historical" \
  --arg action "$action" \
  --arg hint "$hint" \
  --arg failureReason "$failure_reason" \
  --arg projectUrl "$project_url" \
  --arg topUpUrl "$top_up_url" '
  ($project | del(.status, .executionStatus, .serviceStatus, .executionProgress, .stepProgress)) +
  (if $historical == [] then {} else {historicalMessages: $historical} end) +
  {execution: $state.execution, nextAction: $action, nextActionHint: $hint, recentMessages: $messages} +
  (if $pendingInteraction == null then {} else {pendingInteraction: $pendingInteraction} end) +
  (if ($action == "AMBIGUOUS_INTERACTION" or $action == "DELIVER") then {projectUrl: $projectUrl} else {} end) +
  (if $confirmation == null then {} else {confirmation: $confirmation} end) +
  (if $failureReason == "" then {} else {failureReason: $failureReason} end) +
  (if (($action == "CONFIRM" and ($confirmation | type == "object") and $confirmation.sufficient == false) or $failureReason == "INSUFFICIENT_CREDITS") then {topUpUrl: $topUpUrl} else {} end) +
  (if $state.execution.error == null then {} else {error: $state.execution.error} end)
'

exit "$exit_code"
