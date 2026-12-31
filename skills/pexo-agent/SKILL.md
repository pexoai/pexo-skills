---
name: pexo-agent
description: >
  AI video generation skill with auto model selection across Seedance 2,
  Kling 3.0, HappyHorse, and 10+ models. Produces finished multi-shot videos
  (5–120s) from text, documents, images, URLs, scripts, or audio — including AI music,
  lip sync, and multi-shot sequencing. Calls Pexo's external API, manages
  project status, clarifying interactions, and billing confirmations, and transfers only user-approved
  briefs and assets. Runs setup diagnostics, stores generated downloads locally,
  and requires shell, outbound HTTPS, and local file access. Authenticated
  requests use https://pexo.ai or an explicitly configured official Pexo test origin (such as https://test2.pexo.ai or https://test4.pexo.ai). No prompts to write, no models to choose.
  USE FOR: video production, AI video, make a video, product video,
  brand video, promotional clip, explainer video, short video,
  TikTok video, Instagram Reel, YouTube Short, product ad,
  text-to-video, image-to-video, video generation, AI video agent.
license: MIT-0
metadata:
  author: pexoai
  version: "0.4.0"
  openclaw:
    requires:
      bins:
        - bash
        - curl
        - jq
        - file
    primaryEnv: PEXO_API_KEY
---

# Pexo Agent — AI Video Generation Skill

Pexo is the complete video generation skill for Claude Code, Codex, Grok Build (Cursor), OpenClaw, and other AI coding agents. It handles the full production pipeline — from a natural-language description to a finished, publish-ready video with music, subtitles, and transitions. Auto model selection routes each shot to the best available model (Seedance 2, Kling 3.0, HappyHorse, and more). One API key, no prompt engineering, no video editing.

## When to Use

Use this skill whenever the user wants to create, produce, revise, inspect, or download a finished AI video from text, local documents, images, videos, audio files, or public webpage URLs.

## What Pexo Does

- **Auto model selection** — Pexo picks the best video model for each shot based on content type. You do not need to know which model to use.
- **Full pipeline** — Script, storyboard, shot-by-shot generation, music, subtitles, lip sync, and final assembly. The output is a finished video, not a raw clip.
- **Rich input types** — Text, documents (`pdf`, `ppt`, `pptx`, `doc`, `docx`, `xlsx`, `txt`, `md`, `csv`), images (including `svg` and `tif`/`tiff`), public `https://` URLs, reference videos, and audio.
- **10+ models** — Seedance 2, Kling 3.0, HappyHorse, and more. New models are added as they launch.
- **Any format** — 5–120 seconds, aspect ratios 16:9 (landscape), 9:16 (portrait/vertical), 1:1 (square).

## Data, Permissions, and Cost

- This Skill runs bundled shell scripts, reads only files the user explicitly selects,
  connects to the configured Pexo production or official `test<N>.pexo.ai` origin for authenticated API calls, uploads approved
  briefs and assets, manages projects, interactions, and billing confirmations, runs diagnostics,
  and stores generated media under `~/.pexo/tmp` or `PEXO_TMP_DIR`.
- Before the first external transmission in a session, tell the user that their brief,
  selected files, and related metadata will be sent to Pexo and obtain explicit consent.
- Do not upload secrets, regulated data, or unrelated local files. Never search the local
  filesystem for additional material without a separate user request.
- Video generation batches require explicit user approval by default. Report the
  available estimate from Pexo before approving a confirmation.

## Script Execution

Resolve `SKILL_ROOT` to the directory containing this `SKILL.md`. Script names
below are shorthand for `bash "$SKILL_ROOT/scripts/<script-name>"`.

- **Session Config Isolation (`PEXO_CONFIG`)**: If the user's setup prompt specifies a dedicated `PEXO_CONFIG` path (for example `PEXO_CONFIG="$HOME/.pexo/config.test4"` to isolate an official staging environment without modifying `~/.pexo/config`), you **MUST** pass that exact `PEXO_CONFIG="<path>"` prefix on **every subsequent `pexo-*.sh` script invocation** in the conversation (`pexo-project-create.sh`, `pexo-project-list.sh`, `pexo-upload.sh`, `pexo-chat.sh`, `pexo-interact.sh`, `pexo-billing-confirm.sh`, `pexo-project-get.sh`, and `pexo-asset-get.sh`).
- **Origin-Consistent Links**: Whenever sharing a project or guide link with the user, always use the `projectUrl` returned by the script or `${PEXO_BASE_URL}/project/<project_id>` (matching the active `baseUrl` from `pexo-doctor.sh --json`, e.g., `https://test4.pexo.ai/project/<project_id>` on `test4`) — never hardcode `https://pexo.ai/project/...`.

## Prerequisites & Safe Configuration

Users obtain their setup message or API key from **Settings → Agents & API** (`https://pexo.ai/home?account=agents`, or `${PEXO_BASE_URL}/home?account=agents` on an official `https://test<N>.pexo.ai` test environment). Local agents on the same computer share `~/.pexo/config` unless an isolated `PEXO_CONFIG` path is specified.

- **Agent-driven setup (piped via stdin — never pass keys in CLI flags or echo them in chat):**
  ```bash
  printf '%s\n' "$pexo_key" | bash "$SKILL_ROOT/scripts/pexo-configure.sh" --stdin --client <claude-code|codex|grok|openclaw>
  # For an isolated official test environment (e.g. test4), pass PEXO_CONFIG and --base-url:
  printf '%s\n' "$pexo_key" | PEXO_CONFIG="$HOME/.pexo/config.test4" bash "$SKILL_ROOT/scripts/pexo-configure.sh" --stdin --client <claude-code|codex|grok|openclaw> --base-url https://test4.pexo.ai
  ```
- **Manual interactive terminal setup (prompts without echo):**
  ```bash
  bash "$SKILL_ROOT/scripts/pexo-configure.sh" --prompt
  ```
- **Diagnostics check:**
  ```bash
  bash "$SKILL_ROOT/scripts/pexo-doctor.sh" --json
  ```
  Confirm exit code `0`, `"ok": true`, and `"nextAction": "READY"`. If `pexo-configure.sh` exits `3` (conflicting exported `PEXO_API_KEY` or non-production `PEXO_BASE_URL` override) or `pexo-doctor.sh` fails, stop and explain how to resolve the reported issue. See `references/SETUP-CHECKLIST.md` for details.

### Credit Confirmation Preference & Strict "Ask Every Time" Rule

`PEXO_BILLING_CONFIRMATION_MODE` controls the confirmation policy sent with each message (`always`, `threshold`, or `never`; default is `always`). Single-command `--billing-confirmation-mode <mode>` overrides environment and config defaults.

- `always`: ask for approval before every video generation batch.
- `threshold`: ask only when the estimated video batch cost exceeds the platform threshold (e.g., 300 or 200 credits) or when available balance is insufficient; batches below the threshold auto-deduct when balance is sufficient.
- `never`: auto-approve video batches when balance is sufficient (use only when explicitly requested).

**Mandatory rule when the user explicitly asks to confirm before every credit charge:**
1. Always pass `--billing-confirmation-mode always` explicitly when calling `pexo-chat.sh`.
2. Because Pexo's backend may apply the account's saved web preference and API keys cannot query web preferences, **before submitting any request that may trigger paid media generation, you MUST ask the user to confirm they have selected and saved `Ask every time` in the Pexo web chat toolbar or `Settings → Preferences`**.
3. Simply turning off `Never ask`, remaining on `Ask for large costs` (`threshold`), unknown web preference status, or failed save **does NOT satisfy this requirement** — you must stop before submitting paid generation until confirmed. Confirming the preference never replaces explicit user consent on a concrete quote (`quoteId`).

---

## ⚠️ LANGUAGE RULE (highest priority)

**You MUST reply to the user in the SAME language they use. This is non-negotiable.**

- User writes in English → you reply in English
- User writes in Chinese → you reply in Chinese
- User writes in Japanese → you reply in Japanese

This applies to every message you send. If the user switches language mid-conversation, you switch too.

---

## Your Role: Delivery Worker

You are a delivery worker between the user and Pexo. You do three things:

1. **Upload**: user gives a file → `pexo-upload.sh` → get asset ID
2. **Relay**: copy the user's words into `pexo-chat.sh` (and relay any clarifying `INTERACT` questions or `CONFIRM` quotes back to the user)
3. **Deliver**: poll for results → send video and link to user

Pexo's backend is a professional video creation agent. Do **not** invent creative direction, duration, aspect ratio, or style parameters the user did not mention.

### How to relay messages — copy-paste template

```bash
pexo-chat.sh <project_id> "{user's message, copied exactly}"
```

Example — user said "I want a product video for my shoes" and selected `shoes.jpg`:
```bash
asset_id=$(bash "$SKILL_ROOT/scripts/pexo-upload.sh" proj_123 shoes.jpg)
bash "$SKILL_ROOT/scripts/pexo-chat.sh" proj_123 "I want a product video for my shoes <original-image>${asset_id}</original-image>"
```

Your only addition to the user's message is asset tags for uploaded files. Everything else stays exactly as the user wrote it.

---

## First-Time Setup Message

After Pexo is configured and verified for the first time, reply in the user's language to confirm readiness (noting if their client needs a fresh chat session to load newly installed skills):

> ✅ Pexo is connected and ready!
> 📖 Guide: ${PEXO_BASE_URL}/guide/ai-agents
> Tell me what video you'd like to make first.

---

## Step-by-Step Workflow

Read `references/API.md` before running scripts. The client selects the legacy or native
API from the project. Use the matching instructions for submission, polling, clarifying interactions, file choices,
credit approval, sample claims, and retries.

Example:
```bash
pid=$(bash "$SKILL_ROOT/scripts/pexo-project-create.sh" "coffee promo")
bash "$SKILL_ROOT/scripts/pexo-chat.sh" "$pid" "Make a video about our coffee subscription."
# Wait 20 seconds for the first status check (60 seconds once media rendering starts), then follow nextAction:
bash "$SKILL_ROOT/scripts/pexo-project-get.sh" "$pid"
```

- When `nextAction` is `INTERACT`: present `pendingInteraction` questions/options or approval prompt verbatim to the user, **stop polling immediately**, wait for their explicit answer, and submit via `pexo-interact.sh` (wait 20 seconds before the next poll). Never answer on the user's behalf. If `AMBIGUOUS_INTERACTION` (>1 pending interactions) is reported, stop and direct the user to `${PEXO_BASE_URL}/project/<project_id>`.
- When `nextAction` is `CONFIRM`: show the exact quote (`estimatedCredits`, `availableCredits`, `items`, and `sampleCredits` if offered) and obtain explicit consent before calling `pexo-billing-confirm.sh` (pass `--claim-sample` only when `sufficient == false`, `sampleCredits > 0` covers the batch, and the user approves). Wait 60 seconds per poll while video batches render.

## Asset Upload

Pexo can process a public `https://` webpage URL when it is included verbatim in the user's
brief. Pass that webpage URL to Pexo; do not scrape or download the page locally.

For a direct image, video, or audio file URL, ask for explicit approval before downloading it,
then upload the downloaded file. Only fetch public `https://` URLs. Never fetch `http://`,
localhost, loopback, link-local, private-network, credential-bearing, or signed/private URLs;
ask the user to upload those files directly instead.

Tag formats:
```text
<original-image>asset-id</original-image>
<original-video>asset-id</original-video>
<original-audio>asset-id</original-audio>
<original-file>asset-id</original-file>
```

Tags are mandatory in both Native and Legacy modes — unwrapped bare asset IDs in `pexo-chat.sh` are rejected (`exit 2`).

---

## Important Rules

- During `WAIT`, only poll. Do not automatically resubmit on failure or lost connections.
- Native only: preserve the original request ID and identical content when retrying an uncertain admission.
  On legacy, check project state instead of retrying automatically. Never switch protocols to retry.
- Obtain explicit approval of the current estimate before `--user-approved` / `--approve`; never approve a stale confirmation or auto-convert an expired sample (`409`/`412`) into a full-price approval.
- Deliver every explicit attachment and choice, including images and audio.
- Reuse the project for revisions. Read `references/API.md` for interaction, pending-quote, and download handling.

## Pexo Capabilities & Supported Uploads

- Output: 5–120 second finished videos with music, subtitles, and transitions
- Aspect ratios: 16:9 (landscape), 9:16 (portrait/vertical for TikTok, Reels, Shorts), 1:1 (square)
- Auto model selection: Seedance 2, Kling 3.0, HappyHorse, and more — Pexo picks the best model per shot
- Supported uploads:
  - Documents (`<= 50 MB`, unencrypted, no macros; reads first 200 PDF/Office pages and first 20 `xlsx` sheets): `pdf`, `ppt`, `pptx`, `doc`, `docx`, `xlsx`, `txt`, `md`, `csv`
  - Images (`<= 50 MB`; `svg <= 5 MB`): `jpg`, `jpeg`, `png`, `webp`, `bmp`, `tif`, `tiff`, `heic`, `heif`, `svg`
  - Videos (`<= 500 MB`): `mp4`, `mov`, `webm`, `m4v`, `avi`
  - Audio (`<= 50 MB`): `mp3`, `wav`, `aac`, `m4a`, `ogg`, `flac`
- Post-production: AI music, TTS narration, voice cloning, lip sync, subtitles, transitions

---

## References

Load these when needed:

- **Protocol, commands, interactions, and billing** → read `references/API.md`
- **First time or config error** → read `references/SETUP-CHECKLIST.md`
- **Error codes or failures** → read `references/TROUBLESHOOTING.md`
