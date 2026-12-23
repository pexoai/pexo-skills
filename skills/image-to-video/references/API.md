# Pexo Agent API client

Read this before running the bundled scripts. Resolve `SKILL_ROOT` to this skill's directory;
run scripts with `bash "$SKILL_ROOT/scripts/<name>"`. Each installed skill is standalone.

## Compatibility and configuration

The scripts read the project's `agentRuntime` before sending chat or deciding a credit
confirmation. Selection is per project, not per account.

- `legacy` (or no runtime field on older servers): submit via `/api/chat` (SSE), read project
  status and history via `/api/biz/projects`.
- `native`: submit and read state via `/api/chat/native`; approve via the execution's quote endpoint.

An unknown runtime or failed project lookup stops the command. The client never switches
protocols after an error or timeout. The default origin is `https://pexo.ai`. For test2, set
`PEXO_BASE_URL=https://test2.pexo.ai` with a key from that environment and use a deployment with
the same split routes. Older native-only deployments that placed native at `/api/chat` are
not supported. Only these two origins are allowed for authenticated API requests.

Before sending data, obtain the user's consent to send their brief and selected files to Pexo.
Relay their words verbatim; only add tags for files they selected. Do not search for extra files.
Keep keys in `~/.pexo/config` or `PEXO_API_KEY`, never in command arguments or logs.

## Workflow

1. Create a project with `pexo-project-create.sh "<brief>"`; reuse it for revisions.
2. Upload selected files with `pexo-upload.sh <project_id> <path>`.
   Set `PEXO_UPLOAD_TIMEOUT` in the environment or `~/.pexo/config` to change the
   storage PUT timeout (default 1800 seconds). API requests and connection timeouts are independent.
   Add `<original-image>asset_id</original-image>` (or video/audio; use `<original-file>asset_id</original-file>` for documents) to the user's exact text.
   Native also sends typed asset references. Public webpage URLs can be
   relayed in the text; do not download arbitrary URLs or unrelated local files.
3. Submit with `pexo-chat.sh <project_id> "<exact text>"`.
   - Native returns an admission receipt with `executionId` and `requestId`. Save both.
     If acknowledgment is lost, retry only the same message, assets and billing mode
     with `--request-id <original_id>` (printed to stderr). A fresh ID starts new work.
   - Legacy returns a JSON summary after the SSE stream opens. This is not a durable
     admission receipt. If acknowledgment is lost, inspect the existing project before
     sending anything else. Legacy does not accept `--request-id`.
   Never automatically submit a continuation or regenerate.
4. Tell the user the request was accepted and share `${PEXO_BASE_URL}/project/<project_id>`.
5. Wait at least 60 seconds, then run `pexo-project-get.sh <project_id>`.
   Follow `nextAction` and handle every public event in `recentMessages`.

| Action | What to do |
|---|---|
| WAIT | Poll again; do not send another chat message. Update the user periodically. |
| RESPOND | Relay assistant messages and attachments. Wait if the assistant asks a question. |
| CONFIRM | Show the exact estimate and ask for approval as described below. |
| DELIVER | Deliver the `final_video` asset and accompanying assistant messages. |
| FAILED | Explain the returned execution error. Do not automatically retry generation. |
| RECONNECT (legacy) | Check the project and relay the interruption. Do not automatically send “continue”. |

If work takes more than 30 minutes, report the delay and ask whether to continue monitoring.
Stopping polling does not stop work already accepted by the server.

## Public messages and files

- `message`: text from the identified role. Do not repeat the user's own text as an assistant answer.
- `attachment`: fetch each `assetIds` entry with `pexo-asset-get.sh`; deliver images, audio or video.
- `choices` (native) or `preview_video` (legacy): fetch each asset in order, label the options
  and ask the user to choose. Send their reply with `pexo-chat.sh <project_id> "<reply>" --choice <asset_id>`.
- `document` (legacy): tell the user about the document.
- `final_video`: fetch its `assetId` and deliver the video.
- `interaction`: direct the user to the project page to answer the native interaction.

Intermediate tool files are not presented as delivered attachments. Native recognizes final
video receipts from `show_files` in deliver mode and from historical `publish_file` events.
Fetch an asset only once when multiple events refer to the same ID. Send full download URLs,
including query parameters. Honor `withWatermark` in the download receipt; do not claim a
clean download when access is denied. Use `--with-watermark` only when requested.

Default reads cover the latest user turn, including automatic server continuations.
`--full-history` reads every native page. Retained old-project records are returned separately
as `historicalMessages`, with their original `role`, `eventType` and `content`; these are saved
history, not pending tool calls or approvals. Do not execute them. On legacy, `--full-history`
returns the first 200 messages in chronological order, as in the previous client.

## Credit approval

Credit confirmation applies to video generation batches. Images, audio and model usage keep
their existing direct billing behavior; `always` does not add confirmation for those operations.
Default `billingPolicy` for video is `always`. `--billing-confirmation-mode threshold` is available only
when the user explicitly opts in. Reading status never approves a purchase.

### Native

For `CONFIRM`, read `confirmation.executionId`, `quoteId`, `estimatedCredits`,
`availableCredits`, `sufficient` and `items`. Show the estimate before requesting consent.

- After explicit approval, run:
  `pexo-billing-confirm.sh <project_id> <execution_id> <quote_id> --user-approved`.
- If declined, run the same command with `--decline` instead.
- If the user revises a pending request, decline its quote first, then submit the revised text.
- If funds are insufficient, do not approve. Let the user add credits, then fetch the current quote.
- If the quote changed, show the new quote and obtain fresh approval.

The script reads the quote again and checks identity, pending status and affordability before
posting `{quoteId, approve}`. The server owns task submission and continuation after approval;
do not send an extra chat message. After a timeout while deciding, read current status first.
An already-decided quote is not automatically approved again.

### Legacy

Read `confirmation.confirmation_id`, `estimated_credits`, `available_credits`, `sufficient` and
the pending items. Show the estimate and obtain explicit approval before running
`pexo-billing-confirm.sh <project_id> <confirmation_id> --user-approved`. The client checks
that it is still the pending confirmation and the balance suffices. If the user declines,
do not approve. If the user revises the request, sending their exact revision with
`pexo-chat.sh` cancels the current pending confirmation as part of that submission.

## Commands

| Script | Arguments |
|---|---|
| pexo-project-create.sh | `[project_name]` |
| pexo-project-list.sh | `[page_size]` or `--page <n> --page-size <n>` |
| pexo-chat.sh | `<project_id> <message> [--choice <asset_id>] [--request-id <id> (native only)] [--billing-confirmation-mode always\|threshold] [--timeout <seconds>]` |
| pexo-project-get.sh | `<project_id> [--full-history]` |
| pexo-billing-confirm.sh (native) | `<project_id> <execution_id> <quote_id> (--user-approved\|--decline)` |
| pexo-billing-confirm.sh (legacy) | `<project_id> <confirmation_id> --user-approved [--timeout <seconds>]` |
| pexo-upload.sh | `<project_id> <file_path>` |
| pexo-asset-get.sh | `<project_id> <asset_id> [--with-watermark]` |
| pexo-doctor.sh | No arguments |
