#!/usr/bin/env bash
# Legacy protocol from the published client. Call only after checking project runtime.

pexo_extract_latest_billing_confirmation() {
  local history="$1"
  jq -cer '
    (if type == "array" then . else (.messages // []) end) as $messages |
    ($messages[0] // {}) as $latest |
    select(($latest.content.event // $latest.eventType // "") == "billing_confirmation") |
    ($latest.content.data // $latest.content // empty) |
    select(type == "object" and (.confirmation_id // "") != "")
  ' <<<"$history"
}

pexo_get_pending_billing_confirmation() {
  local project_id="$1"
  local max_attempts="${PEXO_BILLING_CONFIRMATION_HISTORY_MAX_ATTEMPTS:-4}"
  local retry_delay="${PEXO_BILLING_CONFIRMATION_HISTORY_RETRY_DELAY:-1}"
  local attempt history confirmation

  for ((attempt = 1; attempt <= max_attempts; attempt++)); do
    history=$(pexo_get "/api/biz/projects/$(pexo_query_value "$project_id")/history?page=1&page_size=1&sort_order=DESC") || return 2
    if confirmation=$(pexo_extract_latest_billing_confirmation "$history" 2>/dev/null); then
      printf '%s\n' "$confirmation"
      return 0
    fi
    if ((attempt < max_attempts)); then
      sleep $((retry_delay * attempt))
    fi
  done

  return 1
}

_pexo_extract_http_code() {
  local header_file="$1"
  awk '/^HTTP\// { code = $2 } END { print code + 0 }' "$header_file"
}

_pexo_extract_content_type() {
  local header_file="$1"
  awk '
    tolower($1) == "content-type:" {
      value = $0
    }
    END {
      sub(/\r$/, "", value)
      sub(/^[^:]*:[[:space:]]*/, "", value)
      print tolower(value)
    }
  ' "$header_file"
}

# Opening the SSE stream is the legacy acknowledgement, not a durable receipt.
# Authenticated SSE requests strictly target https://pexo.ai (or https://www.pexo.ai).
pexo_post_sse_ack() (
  local path="$1" body="$2" timeout="$3"
  local target_origin="${PEXO_BASE_URL:-https://pexo.ai}"
  local body_file header_file err_file cfg_file response http_code content_type
  pexo_require_config
  case "$target_origin" in
    https://pexo.ai|https://www.pexo.ai) ;;
    *)
      echo "Error: authenticated requests are restricted to https://pexo.ai" >&2
      return 2
      ;;
  esac
  body_file=$(mktemp)
  header_file=$(mktemp)
  err_file=$(mktemp)
  cfg_file=$(mktemp)
  trap 'rm -f "$body_file" "$header_file" "$err_file" "$cfg_file"' EXIT
  _pexo_curl_config > "$cfg_file"

  set +o pipefail
  curl --config "$cfg_file" -sS -N --connect-timeout "$_PEXO_CONNECT_TIMEOUT" --max-time "$timeout" \
    -X POST -H "Content-Type: application/json" \
    -H "Accept: text/event-stream" -D "$header_file" -d "$body" \
    "${target_origin}${path}" 2>"$err_file" | tee "$body_file" | sed '/^: stream opened$/q' >/dev/null

  response=$(<"$body_file")
  http_code=$(_pexo_extract_http_code "$header_file")
  content_type=$(_pexo_extract_content_type "$header_file")
  if [[ "${http_code:-0}" -ge 400 ]]; then
    _pexo_emit_error "$http_code" "$response" "$(<"$err_file")"
  elif [[ "$http_code" == "200" && "$content_type" == text/event-stream* && "$response" == *": stream opened"* ]]; then
    return 0
  else
    _pexo_emit_error 0 "" 'Legacy acknowledgement missing; check project state before sending anything else.'
  fi
)

pexo_legacy_chat() (
  local project="$1" pid="$2" msg="$3" choice="$4" confirmation_mode="$5" timeout="$6" cancel_confirmation_id="${7:-}"
  local cancelled_id=""

  validate_message_asset_references "$msg" || exit 2
  ts=$(date +%s000)
  execution_status=$(jq -r '.executionStatus // ""' <<<"$project")
  replacement_confirmation='null'

  if [[ "$execution_status" != "CONFIRM_REQUIRED" && -n "$cancel_confirmation_id" ]]; then
    echo "Error: project is not waiting for billing confirmation (executionStatus=${execution_status:-unknown}); omit --cancel-pending-confirmation." >&2
    exit 1
  fi

  if [[ "$execution_status" == "CONFIRM_REQUIRED" ]]; then
    pending=$(pexo_get_pending_billing_confirmation "$pid") || {
      echo 'Error: project is waiting for billing confirmation, but the current confirmation event is not available yet. Retry shortly.' >&2
      exit 1
    }
    current_id=$(jq -r '.confirmation_id // ""' <<<"$pending")
    if [[ -z "$cancel_confirmation_id" ]]; then
      printf 'Error: project has a pending billing confirmation (%s). Approve it with pexo-billing-confirm.sh --user-approved, or pass --cancel-pending-confirmation %s only when the user explicitly requests cancelling that pending quote to revise.\n' "$current_id" "$current_id" >&2
      exit 1
    fi
    if [[ "$cancel_confirmation_id" != "$current_id" ]]; then
      printf 'Error: confirmation_id (%s) does not match the current pending confirmation (%s).\n' "$cancel_confirmation_id" "$current_id" >&2
      exit 1
    fi
    cancelled_id="$current_id"
    printf 'Cancelling pending billing confirmation %s at explicit user request before submitting revised message.\n' "$cancelled_id" >&2
    replacement_confirmation=$(jq -c '{
      decision: "cancel",
      confirmation_id: .confirmation_id,
      tool_call_ids: (.tool_call_ids // []),
      items: [(.items // [])[] | {tool_name, tool_call_id}]
    }' <<<"$pending")
  fi

  body=$(jq -nc \
    --arg pid "$pid" \
    --arg msg "$msg" \
    --arg ts "$ts" \
    --arg ch "$choice" \
    --arg mode "$confirmation_mode" \
    --argjson replacement "$replacement_confirmation" '
      {
        project_id: $pid,
        timestamp: $ts,
        user_visible: true,
        native_inputs: {text: $msg},
        billing_confirmation_policy: {mode: $mode}
      }
      + (if $ch != "" then {choices: {preview_id: $ch}} else {} end)
      + (if $replacement != null then {
          action: "message",
          billing_confirmation_response: $replacement
        } else {} end)
    ')

  pexo_post_sse_ack "/api/chat" "$body" "$timeout"

  jq -nc \
    --arg pid "$pid" \
    --arg submitted_at "$ts" \
    --arg cancelled_id "$cancelled_id" \
    '{
      projectId: $pid,
      status: "submitted",
      submissionMode: "async",
      submittedAt: $submitted_at,
      pollAfterSeconds: 20,
      nextActionHint: "Wait 20 seconds, then use pexo-project-get.sh to poll for progress."
    } + (if $cancelled_id != "" then {cancelledConfirmationId: $cancelled_id} else {} end)'
)

pexo_legacy_project_get() (
  local _raw="$1" pid="$2" full_history="$3"

  # jq filter: simplify a raw messages array into actionable-only entries.
  # ASSISTANT events not listed here (planning, progress, thinking, meta, voice…) are dropped.
  _SIMPLIFY_MSGS='[.[] |
    if (.role | ascii_downcase) == "user" then
      {role: "USER", text: (.content.native_inputs.text // null)}
    else
      (.content.event // "") as $evt |
      (.content.data  // {}) as $d  |
      if      $evt == "message"       then {role: "ASSISTANT", event: "message",       text:          ($d.message          // null)}
      elif    $evt == "final_video"   then {role: "ASSISTANT", event: "final_video",   assetId:       ($d.final_video_id   // null)}
      elif    $evt == "preview_video" then {role: "ASSISTANT", event: "preview_video", assetIds:      ($d.preview_video_ids // [])}
      elif    $evt == "document"      then {role: "ASSISTANT", event: "document",      documentType:  ($d.type // null), documentName: ($d.name // null)}
      elif    $evt == "attachment"    then {role: "ASSISTANT", event: "attachment",    assetIds:      ($d.attachment_ids   // [])}
      elif    $evt == "billing_confirmation" then {role: "ASSISTANT", event: "billing_confirmation", confirmation: $d}
      elif    $evt == "error"         then {role: "ASSISTANT", event: "error", errorCode: ($d.error_code // null), errorMessage: ($d.error_message // $d.error // null), toolCallId: ($d.tool_call_id // null), terminal: (if $d.terminal == null then true else $d.terminal end)}
      else empty
      end
    end
  ]'

  # Read status fields needed for nextAction logic before stripping them
  exec_status=$(echo "$_raw" | jq -r '.executionStatus // ""')
  svc_status=$(echo  "$_raw" | jq -r '.serviceStatus  // ""')

  # Strip raw status fields and meaningless progress values from the output project object
  project=$(echo "$_raw" | jq 'del(.status, .executionStatus, .serviceStatus, .executionProgress, .stepProgress)')

  # ── Full history mode (bypass nextAction logic) ───────────────────────────────
  if [[ "$full_history" == "true" ]]; then
    history=$(pexo_get "/api/biz/projects/$(pexo_query_value "$pid")/history?page=1&page_size=200&sort_order=ASC")
    raw_msgs=$(echo "$history" | jq 'if type == "array" then . else (.messages // []) end' 2>/dev/null || echo '[]')
    messages=$(echo "$raw_msgs" | jq "$_SIMPLIFY_MSGS" 2>/dev/null || echo '[]')
    echo "$project" | jq --argjson msgs "$messages" '. + {recentMessages: $msgs}'
    exit 0
  fi

  # ── Determine nextAction from status fields ──────────────────────────────────
  if [[ "$exec_status" == "FAILED" ]]; then
    next_action="FAILED"
    hint="Production failed. Read recentMessages for error details. Do not submit another message without user instruction."
    failure_reason=""
  elif [[ "$exec_status" == "COMPLETED" && "$svc_status" != "PROCESSING" ]]; then
    next_action="DELIVER"
    hint="Production complete. Find assetId in recentMessages[event=final_video], fetch it with pexo-asset-get.sh."
  elif [[ "$exec_status" == "INTERRUPTED" ]]; then
    next_action="RESPOND"
    hint="Pexo is waiting for your input. Read recentMessages to understand what is needed, then call pexo-chat.sh to respond."
  elif [[ "$exec_status" == "CONFIRM_REQUIRED" ]]; then
    if confirmation=$(pexo_get_pending_billing_confirmation "$pid"); then
      next_action="CONFIRM"
      hint="Pexo is waiting for credit approval. Ask the user and call pexo-billing-confirm.sh with --user-approved only after explicit approval."
    else
      [[ $? == 1 ]] || exit 1
      next_action="WAIT"
      hint="Credit confirmation is being persisted. Poll again shortly."
    fi
  elif [[ "$exec_status" == "RUNNING" && "$svc_status" == "IDLE" ]]; then
    next_action="RECONNECT"
    hint="Legacy connection may have been lost. Check the project; do not submit another message without user instruction."
  else
    # IDLE+IDLE, IDLE+PROCESSING, RUNNING+PROCESSING
    next_action="WAIT"
    hint="Production is in progress. Poll again in 60 seconds."
  fi

  # ── Fetch and simplify recentMessages when caller must act ───────────────────
  local project_url="${PEXO_BASE_URL}/project/${pid}"
  local top_up_url="${PEXO_BASE_URL}/project/${pid}?billing=credits"
  if [[ "$next_action" == "CONFIRM" ]]; then
    echo "$project" | jq \
      --arg na "$next_action" \
      --arg hint "$hint" \
      --arg topUpUrl "$top_up_url" \
      --argjson confirmation "$confirmation" \
      '. + {nextAction: $na, nextActionHint: $hint, confirmation: $confirmation}
       + (if ($confirmation | type == "object") and $confirmation.sufficient == false then {topUpUrl: $topUpUrl} else {} end)'
  elif [[ "$next_action" == "RESPOND" || "$next_action" == "DELIVER" || "$next_action" == "FAILED" || "$next_action" == "RECONNECT" ]]; then
    # Paginate DESC (newest first) until we find a page with a user message,
    # then take from that user message to the top and reverse to chronological order.
    page=1
    page_size=50
    accumulated='[]'
    recent_raw='[]'
    while true; do
      resp=$(pexo_get "/api/biz/projects/$(pexo_query_value "$pid")/history?page=${page}&page_size=${page_size}&sort_order=DESC")
      new_msgs=$(echo "$resp" | jq 'if type == "array" then . else (.messages // []) end' 2>/dev/null || echo '[]')
      has_more=$(jq -r 'if type == "array" then false else (.hasMore // false) end' <<<"$resp")
      accumulated=$(jq -n --argjson a "$accumulated" --argjson b "$new_msgs" '$a + $b' 2>/dev/null || echo '[]')
      user_count=$(echo "$accumulated" | jq '[.[] | select((.role | ascii_downcase) == "user")] | length' 2>/dev/null || echo 0)
      if [[ "${user_count:-0}" -gt 0 ]]; then
        recent_raw=$(echo "$accumulated" | jq '
          . as $all |
          [range(length)] | map(select(($all[.].role | ascii_downcase) == "user")) |
          if length > 0 then (first as $idx | $all[0:($idx+1)] | reverse)
          else []
          end
        ' 2>/dev/null || echo '[]')
        break
      fi
      if [[ "$has_more" != "true" ]]; then
        recent_raw=$(jq -c reverse <<<"$accumulated")
        break
      fi
      page=$((page + 1))
    done

    recent=$(echo "$recent_raw" | jq "$_SIMPLIFY_MSGS" 2>/dev/null || echo '[]')

    if [[ "$next_action" == "RESPOND" || "$next_action" == "DELIVER" ]] && jq -e 'any(.[]; .event == "final_video" and (.assetId // "") != "")' >/dev/null 2>&1 <<<"$recent"; then
      next_action="DELIVER"
      hint="Production complete. Find assetId in recentMessages[event=final_video], fetch it with pexo-asset-get.sh."
    elif [[ "$next_action" == "DELIVER" ]]; then
      next_action="RESPOND"
      hint="Read recentMessages; no final video was reported."
    fi

    failure_reason="${failure_reason:-}"
    if [[ "$next_action" == "FAILED" ]]; then
      terminal_error_code=$(echo "$recent" | jq -r '[.[] | select(.event == "error" and .terminal != false)] | last | .errorCode // ""' 2>/dev/null || echo '')
      if [[ "$terminal_error_code" == "credits.insufficient_credits_err" ]]; then
        failure_reason="INSUFFICIENT_CREDITS"
        hint="Production stopped because the account has insufficient credits. Tell the user that more credits are required. Do not retry until credits have been added."
      fi
    fi

    echo "$project" | jq \
      --arg  na   "$next_action" \
      --arg  hint "$hint"        \
      --arg  failureReason "$failure_reason" \
      --arg  projectUrl "$project_url" \
      --arg  topUpUrl "$top_up_url" \
      --argjson msgs "$recent"   \
      '. + {nextAction: $na, nextActionHint: $hint, recentMessages: $msgs}
       + (if $na == "DELIVER" then {projectUrl: $projectUrl} else {} end)
       + (if $failureReason == "" then {} else {failureReason: $failureReason} end)
       + (if $failureReason == "INSUFFICIENT_CREDITS" then {topUpUrl: $topUpUrl} else {} end)'
  else
    echo "$project" | jq \
      --arg na   "$next_action" \
      --arg hint "$hint"        \
      '. + {nextAction: $na, nextActionHint: $hint}'
  fi
)

pexo_legacy_billing_confirm() (
  local project="$1" pid="$2" confirmation_id="$3" timeout="$4" message_id="${5:-}"

  execution_status=$(jq -r '.executionStatus // ""' <<<"$project")
  if [[ "$execution_status" != "CONFIRM_REQUIRED" ]]; then
    echo "Error: project is not waiting for billing confirmation (executionStatus=${execution_status:-unknown})." >&2
    exit 1
  fi

  pending=$(pexo_get_pending_billing_confirmation "$pid") || {
    echo 'Error: current billing confirmation event is not available yet. Retry shortly.' >&2
    exit 1
  }

  current_id=$(jq -r '.confirmation_id // ""' <<<"$pending")
  if [[ "$current_id" != "$confirmation_id" ]]; then
    echo 'Error: confirmation_id does not match the current pending confirmation.' >&2
    exit 1
  fi

  sufficient=$(jq -r '.sufficient == true' <<<"$pending")
  if [[ "$sufficient" != "true" ]]; then
    echo 'Error: available credits are insufficient; this confirmation cannot continue.' >&2
    exit 1
  fi

  confirmation_mode=$(jq -r '.confirmation_mode // ""' <<<"$pending")
  if [[ -z "$confirmation_mode" ]]; then
    echo 'Error: current confirmation is missing its confirmation mode.' >&2
    exit 1
  fi
  confirmation_mode=$(pexo_resolve_billing_confirmation_mode "$confirmation_mode") || exit $?

  ts=$(date +%s000)
  body=$(jq -nc \
    --arg pid "$pid" \
    --arg ts "$ts" \
    --arg confirmation_id "$confirmation_id" \
    --arg mode "$confirmation_mode" \
    --arg mid "$message_id" '
      {
        action: "billing_confirm",
        project_id: $pid,
        timestamp: $ts,
        user_visible: true,
        billing_confirmation_response: (
          {
            decision: "approve",
            confirmation_id: $confirmation_id
          } + (if $mid != "" then {message_id: $mid} else {} end)
        ),
        billing_confirmation_policy: {mode: $mode}
      }
    ')

  printf 'Submitting user-approved billing confirmation for project %s and confirmation %s.\n' \
    "$pid" "$confirmation_id" >&2
  pexo_post_sse_ack "/api/chat" "$body" "$timeout"

  jq -nc --arg pid "$pid" --arg confirmation_id "$confirmation_id" '{
    projectId: $pid,
    confirmationId: $confirmation_id,
    status: "submitted",
    submissionMode: "async",
    pollAfterSeconds: 60,
    nextActionHint: "Use pexo-project-get.sh to poll for progress."
  }'
)
