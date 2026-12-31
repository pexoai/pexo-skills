# Pexo Agent API client

Read this before running the bundled scripts. Resolve `SKILL_ROOT` to this skill's directory;
run scripts with `bash "$SKILL_ROOT/scripts/<name>"`. Each installed skill is standalone.

## Compatibility and configuration

The scripts read the project's `agentRuntime` before sending chat, answering interactions, or
deciding a credit confirmation. Selection is per project, not per account.

- `legacy` (or no runtime field on older servers): submit via `/api/chat` (SSE), read project
  status and history via `/api/biz/projects`.
- `native`: submit, answer interactions, and read state via `/api/chat/native`; read and decide quotes via `/api/biz/projects/<pid>/executions/<eid>/media-confirmation`.

An unknown runtime or failed project lookup stops the command. The client never switches
protocols after an error or timeout. The default origin is `https://pexo.ai` (`https://www.pexo.ai`
is also accepted). If the setup command specifies a custom `PEXO_CONFIG` path (and optional
official `--base-url`), pass that same `PEXO_CONFIG` on every `pexo-*.sh` call in the session and
always surface the exact `projectUrl`, `upgradeUrl`, and `topUpUrl` returned by the scripts.

Before sending data, obtain the user's consent to send their brief and selected files to Pexo.
Relay their words verbatim; only add tags for files they selected. Do not search for extra files.
Save keys via `pexo-configure.sh --stdin` (or `--prompt` in an interactive terminal), never in
CLI arguments, chat transcripts, or logs.

## Workflow

1. Create a project with `pexo-project-create.sh "<brief>"`; reuse it for revisions.
2. Upload selected files with `pexo-upload.sh <project_id> <path>`.
   - Documents (`<= 50 MB`): `pdf`, `ppt`, `pptx`, `doc`, `docx`, `xlsx`, `txt`, `md`, `csv`
   - Images (`<= 50 MB`; `svg <= 5 MB`): `jpg`, `jpeg`, `png`, `webp`, `bmp`, `tif`, `tiff`, `heic`, `heif`, `svg`
   - Video (`<= 500 MB`): `mp4`, `mov`, `webm`, `m4v`, `avi`
   - Audio (`<= 50 MB`): `mp3`, `wav`, `aac`, `m4a`, `ogg`, `flac`
   Wrap every uploaded asset ID in `<original-image>`, `<original-video>`, `<original-audio>`, or
   `<original-file>` tags. Unwrapped bare asset IDs in `<message>` are rejected (`exit 2`) in both
   Native and Legacy protocols.
3. Submit with `pexo-chat.sh <project_id> "<exact text>"`.
   - Native returns an admission receipt with `executionId`, `requestId`, and `pollAfterSeconds: 20`.
     Save `executionId` and `requestId`. If acknowledgment is lost, retry only the exact same
     message, assets, and billing mode with `--request-id <original_id>` (printed to stderr).
   - Legacy returns a JSON summary (`pollAfterSeconds: 20`) after the SSE stream opens. If
     acknowledgment is lost, inspect the existing project before sending anything else.
   Never automatically submit a continuation or regenerate.
4. Tell the user the request was accepted and share `${PEXO_BASE_URL}/project/<project_id>`.
5. Wait **20 seconds** after initial chat submission or interaction reply (`60 seconds` once a
   credit quote is approved and media rendering is running), then run `pexo-project-get.sh <project_id>`.
   Follow `nextAction` and handle every public event in `recentMessages`.

| Action | What to do |
|---|---|
| `WAIT` | Poll again; do not send another chat message. Update the user periodically. |
| `INTERACT` | Present `pendingInteraction` verbatim, **stop polling**, wait for explicit user input, and submit via `pexo-interact.sh`. Never answer automatically. |
| `AMBIGUOUS_INTERACTION` | Multiple pending interactions exist in the active execution. Stop CLI polling and direct the user to `${PEXO_BASE_URL}/project/<project_id>`. |
| `RESPOND` | Relay assistant messages and attachments. Wait if the assistant asks a question or if an execution is paused on the web. |
| `CONFIRM` | Show the exact estimate and ask for approval as described below. |
| `DELIVER` | Deliver the `final_video` asset and accompanying assistant messages. |
| `FAILED` | Explain the returned execution error. Do not automatically retry generation. |
| `RECONNECT` (legacy) | Check the project and relay the interruption. Do not automatically send “continue”. |

If work takes more than 30 minutes, report the delay and ask whether to continue monitoring.
Stopping polling does not stop work already accepted by the server.

## Clarifying interactions (`pexo-interact.sh`, Native)

When `execution.status == "paused"`, `pexo-project-get.sh` filters unanswered interactions strictly
by the active `execution.executionId` (ignoring historical cancelled/finished executions) and
deduplicates by `interactionId`.

- **`kind == "question"`**: present every question and option in `pendingInteraction.interaction.questions`
  to the user and wait for their reply. Submit with:
  - `pexo-interact.sh <project_id> <execution_id> <interaction_id> --answers '{"<questionId>": "<optionId or text>"}'` (use a JSON string array for `multi_select`), or repeatable `--answer <questionId>=<value>`
  - `--decline` if the user skips/declines the questionnaire
  - `--preempt` **only** when the user explicitly abandons the current direction for a new video request (poll until the old execution terminates before calling `pexo-chat.sh`)
- **`kind == "approval"`**: explain `interaction.prompt` and the proposed operation to the user
  first, then pass `--approve` or `--deny` after explicit consent.

After `pexo-interact.sh` succeeds (`pollAfterSeconds: 20`), wait 20 seconds and poll with `pexo-project-get.sh`.

## Public messages and files

- `message`: text from the identified role. Do not repeat the user's own text as an assistant answer.
- `attachment`: fetch each `assetIds` entry with `pexo-asset-get.sh`; deliver images, audio or video.
- `choices` (native) or `preview_video` (legacy): fetch each asset in order, label the options
  and ask the user to choose. Send their reply with `pexo-chat.sh <project_id> "<reply>" --choice <asset_id>`.
- `document` (legacy): tell the user about the document.
- `final_video`: fetch its `assetId` and deliver the video.
- `interaction`: handled via `pendingInteraction` and `pexo-interact.sh` when active.

`pexo-asset-get.sh` separates `403` failures across three stages:
1. Metadata lookup failure (`401`/`403`/`404`).
2. `/download-url` returning `403` `"download requires paid plan"` → emits `DOWNLOAD_REQUIRES_PAID_PLAN`
   with both `projectUrl` (`${PEXO_BASE_URL}/project/<project_id>`) for online preview and
   `upgradeUrl` (`${PEXO_BASE_URL}/project/<project_id>?billing=pricing`) to upgrade to `Pro`, `Elite`, or `Max`
   (you MUST display both links to Free-plan users). On `200`, `pexo-asset-get.sh` returns `localPath`
   plus `projectUrl` (share both, and remind the user they can request revisions in chat reusing
   `<project_id>` or refine exact frames on desktop web with **Mark to fix**).
3. Signed object-storage URL returning `403` → automatically refreshes `/download-url` once and
   retries; if still `403`, emits `SIGNED_URL_EXPIRED_OR_DENIED` without echoing the signed URL.

When `pexo-project-get.sh` returns `CONFIRM` with `sufficient == false` (and no eligible free sample)
or `FAILED` with `failureReason == "INSUFFICIENT_CREDITS"`, it includes `topUpUrl`
(`${PEXO_BASE_URL}/project/<project_id>?billing=credits`); always present `topUpUrl` so the user can
upgrade or purchase credits and reply when ready to resume.

## Credit approval and strict "Ask every time" rule

Credit confirmation applies to video generation batches. Allowed modes are `always` (default),
`threshold`, and `never`. Reading status never approves a purchase.

**Mandatory rule when the user explicitly asks to be prompted before every credit charge:**
1. Always pass `--billing-confirmation-mode always` explicitly to `pexo-chat.sh`.
2. Because Pexo's backend may apply the account's saved web preference (where `threshold` /
   `Ask for large costs` auto-deducts batches below the 300/200-credit threshold when balance is
   sufficient, and `never` auto-deducts all affordable batches) and API keys cannot query web
   preferences, **you MUST ask the user to confirm they have selected and saved `Ask every time`
   in the Pexo web chat toolbar or `Settings → Preferences` before submitting paid generation**.
3. Merely turning off `Never ask`, staying on `Ask for large costs` (`threshold`), unknown status,
   or save failure **does NOT qualify** — stop before submitting paid generation. Confirming web
   settings never substitutes for explicit consent on a specific `quoteId`.

### Native (`pexo-billing-confirm.sh`)

For `CONFIRM`, read `confirmation.executionId`, `quoteId`, `estimatedCredits`,
`availableCredits`, `sufficient`, `sampleCredits` (when present), and `items`.

`pexo-billing-confirm.sh` verifies three steps before posting:
1. Project runtime is `native` (`GET /api/biz/projects/<pid>`).
2. Active execution still matches `<execution_id>` (`GET /api/chat/native?projectId=<pid>`).
3. Quote is still `pending` with matching non-empty `quoteId` (`GET /api/biz/projects/<pid>/executions/<eid>/media-confirmation`).

- Standard approval (`sufficient == true`): show the actual `estimatedCredits` to be deducted and run:
  `pexo-billing-confirm.sh <project_id> <execution_id> <quote_id> --user-approved` (alias: `--approve`).
- First-project free sample approval (`sufficient == false` and `sampleCredits > 0` covers the batch, net `0` credits):
  show the sample quote and after explicit consent run:
  `pexo-billing-confirm.sh <project_id> <execution_id> <quote_id> --user-approved --claim-sample`.
- Decline: run with `--decline` (alias: `--reject`; works even when `sufficient == false`).
- On `409` (`quote_changed`) or `412` (sample eligibility expired): re-read `pexo-project-get.sh`
  and ask the user for fresh consent on the updated quote; **never** auto-convert a failed sample
  claim into a full-price approval. On timeout, run `pexo-project-get.sh` first.

### Legacy

Read `confirmation.confirmation_id`, `estimated_credits`, `available_credits`, `sufficient` and
the pending items. Show the estimate and obtain explicit approval before running
`pexo-billing-confirm.sh <project_id> <confirmation_id> --user-approved`.

## Commands

| Script | Arguments |
|---|---|
| `pexo-configure.sh` | `(--stdin \| --prompt) [--client <claude-code\|codex\|grok\|openclaw\|cli>] [--base-url <origin>] [--allow-custom-base-url] [--json]` |
| `pexo-doctor.sh` | `[--json]` |
| `pexo-project-create.sh` | `[project_name]` |
| `pexo-project-list.sh` | `[page_size]` or `--page <n> --page-size <n>` |
| `pexo-chat.sh` | `<project_id> <message> [--choice <asset_id>] [--request-id <id> (native only)] [--billing-confirmation-mode always\|threshold\|never] [--timeout <seconds>]` |
| `pexo-project-get.sh` | `<project_id> [--full-history]` |
| `pexo-interact.sh` | `<project_id> <execution_id> <interaction_id> (--answers '<json>' \| --answer k=v \| --decline \| --preempt \| --approve \| --deny)` |
| `pexo-billing-confirm.sh` (native) | `<project_id> <execution_id> <quote_id> (--user-approved\|--approve\|--decline\|--reject) [--claim-sample]` |
| `pexo-billing-confirm.sh` (legacy) | `<project_id> <confirmation_id> (--user-approved\|--approve) [--message-id <id>] [--timeout <seconds>]` |
| `pexo-upload.sh` | `<project_id> <file_path>` |
| `pexo-asset-get.sh` | `<project_id> <asset_id> [--with-watermark]` |
