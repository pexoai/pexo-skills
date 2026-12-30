#!/usr/bin/env bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
source "$(dirname "$0")/_common.sh"

usage() {
  cat <<'HELP'
Usage:
  pexo-interact.sh <project_id> <execution_id> <interaction_id> --answers '<json_object>'
  pexo-interact.sh <project_id> <execution_id> <interaction_id> --answer <question_id>=<value> [--answer ...]
  pexo-interact.sh <project_id> <execution_id> <interaction_id> (--decline | --preempt | --approve | --deny)

Description:
  Respond to a pending Native interaction after presenting it verbatim to the user
  and receiving their explicit answer or approval.
  - Question interactions accept --answers/--answer (action: accept), --decline, or --preempt.
  - Approval interactions accept --approve, --deny, or --preempt (only after explaining the operation).
  - Use --preempt ONLY when the user explicitly abandons the current direction for a new video request;
    confirm the previous execution has stopped before calling pexo-chat.sh.
HELP
}

case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[[ $# -ge 4 ]] || { usage >&2; exit 2; }

pid="$1"
eid="$2"
iid="$3"
shift 3

[[ -n "$pid" && -n "$eid" && -n "$iid" ]] || { usage >&2; exit 2; }

action=""
answers_json=""
kv_pairs=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --answers)
      [[ $# -ge 2 ]] || { usage >&2; exit 2; }
      if [[ -n "$action" && "$action" != "accept" ]] || [[ -n "$answers_json" ]]; then
        echo "Error: conflicting interaction response options." >&2
        exit 2
      fi
      action="accept"
      answers_json="$2"
      shift 2
      ;;
    --answer)
      [[ $# -ge 2 && "$2" == *=* ]] || { echo "Error: --answer expects <question_id>=<value>" >&2; exit 2; }
      if [[ -n "$action" && "$action" != "accept" ]]; then
        echo "Error: conflicting interaction response options." >&2
        exit 2
      fi
      action="accept"
      kv_pairs+=("$2")
      shift 2
      ;;
    --decline)
      [[ -z "$action" ]] || { echo "Error: conflicting interaction response options." >&2; exit 2; }
      action="decline"
      shift
      ;;
    --preempt)
      [[ -z "$action" ]] || { echo "Error: conflicting interaction response options." >&2; exit 2; }
      action="preempt"
      shift
      ;;
    --approve)
      [[ -z "$action" ]] || { echo "Error: conflicting interaction response options." >&2; exit 2; }
      action="approve"
      shift
      ;;
    --deny)
      [[ -z "$action" ]] || { echo "Error: conflicting interaction response options." >&2; exit 2; }
      action="deny"
      shift
      ;;
    *)
      printf 'Error: unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

[[ -n "$action" ]] || { usage >&2; exit 2; }

if [[ "$action" == "accept" ]]; then
  if [[ -n "$answers_json" && ${#kv_pairs[@]} -gt 0 ]]; then
    echo "Error: pass either --answers '<json>' or --answer key=value, not both." >&2
    exit 2
  fi
  if [[ -n "$answers_json" ]]; then
    if ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$answers_json"; then
      echo "Error: --answers must be a JSON object mapping questionId to string or string array." >&2
      exit 2
    fi
  else
    answers_json="{}"
    for pair in "${kv_pairs[@]}"; do
      qk="${pair%%=*}"
      qv="${pair#*=}"
      [[ -n "$qk" ]] || { echo "Error: empty question_id in --answer" >&2; exit 2; }
      answers_json=$(jq -nc --argjson cur "$answers_json" --arg k "$qk" --arg v "$qv" '
        $cur | if has($k) then
          if (.[$k] | type) == "array" then .[$k] += [$v] else .[$k] = [.[$k], $v] end
        else
          .[$k] = $v
        end
      ')
    done
  fi
fi

project=$(pexo_get_project "$pid")
if [[ "$(jq -r '.agentRuntime' <<<"$project")" != "native" ]]; then
  echo "Error: pexo-interact.sh is only supported for native projects." >&2
  exit 2
fi

path="$_PEXO_NATIVE_CHAT_PATH?projectId=$(pexo_query_value "$pid")"
state=$(pexo_get "$path")
jq -e '.items | type == "array"' >/dev/null <<<"$state"
items=$(jq -c '.items' <<<"$state")

previous_page() {
  jq -r 'if .nextBefore != null then "&before=\(.nextBefore)"
         elif .nextHistoryCursor != null then "&historyCursor=\(.nextHistoryCursor | @uri)"
         else empty end'
}
cursor=$(previous_page <<<"$state")
while [[ -n "$cursor" ]]; do
  if jq -e 'any(.[]; .kind == "message" and .payload.role == "user" and (.payload.message.purpose | IN("media_confirmation", "media_completion") | not))' >/dev/null <<<"$items"; then break; fi
  page=$(pexo_get "$path$cursor")
  jq -e '.items | type == "array"' >/dev/null <<<"$page"
  items=$(jq -nc --argjson older "$page" --argjson newer "$items" '$older.items + $newer')
  cursor=$(previous_page <<<"$page")
done

project_url="${PEXO_BASE_URL}/project/${pid}"
live_status=$(jq -r '.execution.status // "idle"' <<<"$state")
live_eid=$(jq -r '.execution.executionId // empty' <<<"$state")

if [[ "$live_status" != "paused" || "$live_eid" != "$eid" ]]; then
  printf 'Error: execution %s is not paused (current execution=%s, status=%s). Inspect %s before acting.\n' \
    "$eid" "${live_eid:-none}" "$live_status" "$project_url" >&2
  exit 1
fi

pending_list=$(jq -cn --arg eid "$eid" --argjson items "$items" '
  [ $items[]? |
    select(
      .kind == "interaction" and
      .status == "pending" and
      .executionId == $eid and
      (.payload.response == null) and
      (.payload.interaction.interactionId | type == "string" and length > 0)
    ) |
    {
      executionId: .executionId,
      interactionId: .payload.interaction.interactionId,
      kind: .payload.interaction.kind,
      interaction: .payload.interaction
    }
  ] | unique_by(.interactionId)
')

pending_count=$(jq 'length' <<<"$pending_list")
if [[ "$pending_count" -eq 0 ]]; then
  printf 'Error: no pending interaction found for execution %s. Inspect %s on the web.\n' "$eid" "$project_url" >&2
  exit 1
fi
if [[ "$pending_count" -gt 1 ]]; then
  printf 'Error: multiple (%d) pending interactions found for execution %s. Please resolve on the web at %s.\n' "$pending_count" "$eid" "$project_url" >&2
  exit 1
fi

current_interaction=$(jq -c '.[0]' <<<"$pending_list")
current_iid=$(jq -r '.interactionId' <<<"$current_interaction")
if [[ "$current_iid" != "$iid" ]]; then
  printf 'Error: pending interactionId is %s (does not match requested %s). Read the latest interaction first.\n' "$current_iid" "$iid" >&2
  exit 1
fi

interaction_kind=$(jq -r '.kind' <<<"$current_interaction")
response_obj=""

case "$interaction_kind" in
  question)
    case "$action" in
      accept)
        if [[ ${#kv_pairs[@]} -gt 0 ]]; then
          answers_json=$(jq -c --argjson ans "$answers_json" '
            (.interaction.questions // []) as $qs |
            reduce $qs[] as $q ($ans;
              if $q.kind == "multi_select" and has($q.questionId) and ((.[$q.questionId] | type) == "string") then
                .[$q.questionId] = [.[$q.questionId]]
              else
                .
              end
            )
          ' <<<"$current_interaction")
        fi
        validation_err=""
        if ! validation_err=$(jq -er --argjson ans "$answers_json" '
          .interaction.questions as $qs |
          if ($qs | type) != "array" or ($qs | length) == 0 then
            "Interaction contains no questions" | error
          elif ([ $ans | keys_unsorted[] | select(. as $k | ($qs | map(.questionId) | index($k)) == null) ] | length) > 0 then
            "Unknown questionId in answers" | error
          else
            reduce $qs[] as $q (true;
              . and (
                if ($ans | has($q.questionId) | not) then
                  ("Missing answer for questionId: " + $q.questionId) | error
                else
                  $ans[$q.questionId] as $val |
                  if $q.kind == "multi_select" then
                    if ($val | type) == "array" and ($val | length) > 0 and
                       ($val | all(type == "string" and (gsub("^\\s+|\\s+$"; "") | length > 0))) then
                      true
                    else
                      ("Question " + $q.questionId + " (multi_select) requires a non-empty array of non-empty strings") | error
                    end
                  elif ($q.kind == "single_select" or $q.kind == "text") then
                    if ($val | type) == "string" and ($val | gsub("^\\s+|\\s+$"; "") | length > 0) then
                      true
                    else
                      ("Question " + $q.questionId + " (" + $q.kind + ") requires a non-empty string") | error
                    end
                  else
                    ("Unsupported question kind: " + ($q.kind | tostring)) | error
                  end
                end
              )
            )
          end
        ' <<<"$current_interaction" 2>&1); then
          printf 'Error: invalid question answers: %s\n' "$validation_err" >&2
          exit 2
        fi
        # Normalize multi_select answers if --answer was provided once for a multi_select question
        response_obj=$(jq -nc --argjson ans "$answers_json" '{action: "accept", answers: $ans}')
        ;;
      decline|preempt)
        response_obj=$(jq -nc --arg act "$action" '{action: $act}')
        ;;
      *)
        echo "Error: question interactions only accept --answers/--answer, --decline, or --preempt." >&2
        exit 2
        ;;
    esac
    ;;
  approval)
    case "$action" in
      approve|deny|preempt)
        response_obj=$(jq -nc --arg act "$action" '{action: $act}')
        ;;
      *)
        echo "Error: approval interactions only accept --approve, --deny, or --preempt." >&2
        exit 2
        ;;
    esac
    ;;
  *)
    printf 'Error: unsupported interaction kind: %s\n' "$interaction_kind" >&2
    exit 1
    ;;
esac

post_body=$(jq -nc \
  --arg pid "$pid" \
  --arg eid "$eid" \
  --arg iid "$iid" \
  --argjson resp "$response_obj" \
  '{projectId: $pid, executionId: $eid, interactionId: $iid, response: $resp}')

raw_reply=$(pexo_post "$_PEXO_NATIVE_CHAT_PATH" "$post_body")

if [[ -n "$raw_reply" ]] && _pexo_is_json "$raw_reply" && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$raw_reply"; then
  jq --arg pid "$pid" --arg eid "$eid" --arg iid "$iid" --arg act "$action" '
    {
      projectId: (.projectId // $pid),
      executionId: (.executionId // $eid),
      interactionId: $iid,
      action: $act,
      status: (.status // "submitted"),
      submissionMode: "async",
      pollAfterSeconds: 20,
      nextActionHint: "Wait 20 seconds, then run pexo-project-get.sh to poll for progress."
    } + .
    | .pollAfterSeconds = 20
  ' <<<"$raw_reply"
else
  jq -nc --arg pid "$pid" --arg eid "$eid" --arg iid "$iid" --arg act "$action" '{
    projectId: $pid,
    executionId: $eid,
    interactionId: $iid,
    action: $act,
    status: "submitted",
    submissionMode: "async",
    pollAfterSeconds: 20,
    nextActionHint: "Wait 20 seconds, then run pexo-project-get.sh to poll for progress."
  }'
fi
