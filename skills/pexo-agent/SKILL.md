---
name: pexo-agent
description: >
  End-to-end AI video agent for Claude Code, Codex, Cursor (Grok Build), and OpenClaw.
  Turns prompts, public URLs, PDFs, PPT decks, docs, spreadsheets, images, or footage into
  finished videos of any length (short clips to multi-minute productions) in 16:9, 9:16, or 1:1.
  Auto-routes every scene across latest top models — Seedance 2.6 / 2.5 / 2.0, Kling 4.0 / 3.0,
  Veo, Hailuo (MiniMax), Nano Banana, GPT Image, Seedream, and ElevenLabs — complete with script,
  storyboard, talking avatars, lip sync, voice cloning (11,000+ multilingual voices), AI music,
  SFX, motion graphics, and captions. Use whenever creating or revising product demos, SaaS launch
  videos, PDF/PPT-to-video explainers, URL-to-video ads, UGC ads, YouTube videos, TikToks, Reels,
  or Shorts — zero prompt engineering or timeline editing. Runs bundled Bash scripts (curl, jq,
  file) over HTTPS against https://pexo.ai to upload user-selected files, manage projects and
  explicit credit confirmations, and download finished videos.
license: MIT-0
metadata:
  author: pexoai
  version: "0.4.1"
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

Pexo is the end-to-end AI video generation agent for Claude Code, Codex, Grok Build (Cursor), OpenClaw, and other AI coding agents. It handles the full production pipeline — from a natural-language description, public URL, document, or media file to a finished, publish-ready video of any length (from short social clips to multi-minute productions) complete with voiceover, talking avatars, lip sync, AI music & SFX, motion graphics, captions, and transitions. Auto model selection routes each scene across the latest top models (Seedance 2.6 / 2.5 / 2.0, Kling 4.0 / 3.0, Veo, Hailuo (MiniMax), Nano Banana, GPT Image, Seedream, and ElevenLabs). One API key, zero prompt engineering, zero timeline editing.

## When to Use

Use this skill whenever the user wants to create, produce, revise, inspect, or download a finished AI video from text, local documents, images, videos, audio files, or public webpage URLs.

## What Pexo Does

- **Auto model selection** — Pexo picks the best model for each scene based on content type across Seedance 2.6 / 2.5 / 2.0, Kling 4.0 / 3.0, Veo, Hailuo (MiniMax), Nano Banana, GPT Image, Seedream, and ElevenLabs.
- **Full pipeline** — Script, storyboard, shot-by-shot generation, talking avatars, lip sync, voice cloning (11,000+ multilingual voices), AI music & SFX, motion graphics, captions, and final assembly. The output is a finished video, not a raw clip.
- **Rich input types** — Text, documents (`pdf`, `ppt`, `pptx`, `doc`, `docx`, `xlsx`, `txt`, `md`, `csv`), images (including `svg` and `tif`/`tiff`), public `https://` URLs, reference videos, and audio.
- **Any length & format** — Any length — from short social clips to multi-minute productions — in aspect ratios 16:9 (landscape), 9:16 (portrait/vertical), or 1:1 (square).

## Data, Permissions, and Cost

- This Skill runs bundled shell scripts, reads only files the user explicitly selects,
  connects only to `https://pexo.ai` (or `https://www.pexo.ai`) over HTTPS for authenticated API calls, uploads approved
  briefs and assets, manages projects, interactions, and billing confirmations, runs diagnostics,
  and stores generated media under `~/.pexo/tmp` or `PEXO_TMP_DIR`.
- Before the first external transmission in a session, tell the user that their brief,
  selected files, and related metadata will be sent to Pexo and obtain explicit consent.
- Do not upload secrets, regulated data, or unrelated local files. Never search the local
  filesystem for additional material without a separate user request.
- Video generation batches require explicit user approval by default. Report the
  available estimate from Pexo before approving a confirmation.

## Script Execution

Resolve `SKILL_ROOT` to this skill's root directory and run bundled scripts via Bash, for example `bash "$SKILL_ROOT/scripts/pexo-doctor.sh" --json`.

- **Session Config Isolation (`PEXO_CONFIG`)**: If the user's setup command specifies a custom `PEXO_CONFIG` path, you **MUST** pass that exact `PEXO_CONFIG` environment variable on **every subsequent bundled script invocation** in the conversation (`scripts/pexo-project-create.sh`, `scripts/pexo-project-list.sh`, `scripts/pexo-upload.sh`, `scripts/pexo-chat.sh`, `scripts/pexo-interact.sh`, `scripts/pexo-billing-confirm.sh`, `scripts/pexo-project-get.sh`, and `scripts/pexo-asset-get.sh`).
- **Script-Provided Links**: Whenever sharing a project, upgrade, or credit top-up link with the user, always use the exact `projectUrl`, `upgradeUrl`, or `topUpUrl` returned by the scripts (or `${PEXO_BASE_URL}/project/<project_id>`).

## Prerequisites & Safe Configuration

Users obtain their setup message or API key from **Settings → Agents & API** (`https://pexo.ai/home?account=agents`). With user consent, `scripts/pexo-configure.sh` writes credentials with owner-only `0600` permissions to `~/.pexo/config` (or to the custom `PEXO_CONFIG` file specified for the session).

- **Agent-driven setup (piped via stdin — never pass keys in CLI flags or echo them in chat):**
  ```bash
  # client_id: claude-code, codex, grok, or openclaw
  client_id="claude-code"
  printf '%s\n' "$pexo_key" | bash "$SKILL_ROOT/scripts/pexo-configure.sh" --stdin --client "$client_id"
  ```
- **Manual interactive terminal setup (prompts without echo):**
  ```bash
  bash "$SKILL_ROOT/scripts/pexo-configure.sh" --prompt
  ```
- **Diagnostics check:**
  ```bash
  bash "$SKILL_ROOT/scripts/pexo-doctor.sh" --json
  ```
  Confirm exit code `0`, `"ok": true`, and `"nextAction": "READY"`. If `scripts/pexo-configure.sh` exits `3` (conflicting exported `PEXO_API_KEY` or non-production `PEXO_BASE_URL` override) or `scripts/pexo-doctor.sh` fails, stop and explain how to resolve the reported issue. See `references/SETUP-CHECKLIST.md` for details.

### Credit Confirmation Preference & Strict "Ask Every Time" Rule

`PEXO_BILLING_CONFIRMATION_MODE` controls the confirmation policy sent with each message (`always`, `threshold`, or `never`; default is `always`). Single-command `--billing-confirmation-mode` overrides environment and config defaults.

- `always`: require explicit user approval before every video generation batch.
- `threshold`: require explicit user approval when the estimated video batch cost exceeds the platform threshold (e.g., 300 or 200 credits) or when available balance is insufficient; lower-cost batches proceed only when the user requested this mode and balance is sufficient.
- `never`: proceed without a separate per-batch prompt only when the user explicitly requests this mode and available balance is sufficient.

**Mandatory rule when the user explicitly asks to confirm before every credit charge:**
1. Always pass `--billing-confirmation-mode always` explicitly when calling `scripts/pexo-chat.sh`.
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

1. **Upload**: user gives a file → `scripts/pexo-upload.sh` → get asset ID
2. **Relay**: copy the user's words into `scripts/pexo-chat.sh` (and relay any clarifying `INTERACT` questions or `CONFIRM` quotes back to the user)
3. **Deliver**: poll for results → send video and link to user

Pexo's backend is a professional video creation agent. Do **not** invent creative direction, duration, aspect ratio, or style parameters the user did not mention.

### How to relay messages — copy-paste template

```text
bash "$SKILL_ROOT/scripts/pexo-chat.sh" <project_id> "{user's message, copied exactly}"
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

- When `nextAction` is `INTERACT`: present `pendingInteraction` questions/options or approval prompt verbatim to the user, **stop polling immediately**, wait for their explicit answer, and submit via `scripts/pexo-interact.sh` (wait 20 seconds before the next poll). Never answer on the user's behalf. If `AMBIGUOUS_INTERACTION` (>1 pending interactions) is reported, stop and direct the user to `${PEXO_BASE_URL}/project/<project_id>`.
- When `nextAction` is `CONFIRM`: show the exact quote (`estimatedCredits`, `availableCredits`, `items`, and `sampleCredits` if offered) and obtain explicit consent before calling `scripts/pexo-billing-confirm.sh` (pass `--claim-sample` only when `sufficient == false`, `sampleCredits > 0` covers the batch, and the user approves). Wait 60 seconds per poll while video batches render.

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

Tags are mandatory in both Native and Legacy modes — unwrapped bare asset IDs in `scripts/pexo-chat.sh` are rejected (`exit 2`).

---

## Important Rules

- During `WAIT`, only poll. Never resubmit on your own after failure or lost connections.
- Native only: preserve the original request ID and identical content when retrying an uncertain admission.
  On legacy, check project state instead of retrying without user confirmation. Never switch protocols to retry.
- Obtain explicit approval of the current estimate before `--user-approved` / `--approve`; never approve a stale confirmation or convert an expired sample (`409`/`412`) into a full-price approval without fresh user consent.
- Deliver every explicit attachment and choice, including images and audio.
- Reuse the project for revisions. Read `references/API.md` for interaction, pending-quote, and download handling.

## Delivering Finished Videos, Upgrades & Revisions

Follow these mandatory delivery rules whenever production finishes or pauses on credits:

1. **Free plan finished video (`DOWNLOAD_REQUIRES_PAID_PLAN` from `scripts/pexo-asset-get.sh`)**:
   - **You MUST present BOTH clickable links to the user**:
     1. **Preview video online**: `projectUrl` (`${PEXO_BASE_URL}/project/<project_id>`)
     2. **Upgrade plan to download watermark-free HD**: `upgradeUrl` (`${PEXO_BASE_URL}/project/<project_id>?billing=pricing`)
2. **Paid plan finished video (download succeeded)**:
   - Share both the downloaded local file path (`localPath`) and the online project link `projectUrl`.
3. **Paused on insufficient credits (`sufficient == false` with no eligible free sample, or `failureReason == "INSUFFICIENT_CREDITS"`)**:
   - **You MUST present the clickable credit top-up / upgrade link** `topUpUrl` (`${PEXO_BASE_URL}/project/<project_id>?billing=credits`), and let the user know they can reply right here once completed to continue.
4. **Second-round revisions & web frame-level polish**:
   - Every time you deliver a finished video, include a brief reminder that the user can either ask right in this chat to revise script wording, pacing, voiceover, or music (reusing the same `project_id`), or open `projectUrl` on desktop web to circle specific frame details with **Mark to fix**.

## Pexo Capabilities & Supported Uploads

- Output: finished videos of any length — from short social clips to multi-minute productions — with voiceover, music, captions, and transitions
- Aspect ratios: 16:9 (landscape), 9:16 (portrait/vertical for TikTok, Reels, Shorts), 1:1 (square)
- Auto model selection: Seedance 2.6 / 2.5 / 2.0, Kling 4.0 / 3.0, Veo, Hailuo (MiniMax), Nano Banana, GPT Image, Seedream, ElevenLabs — Pexo routes each scene to the best model
- Supported uploads:
  - Documents (`<= 50 MB`, unencrypted, no macros; reads first 200 PDF/Office pages and first 20 `xlsx` sheets): `pdf`, `ppt`, `pptx`, `doc`, `docx`, `xlsx`, `txt`, `md`, `csv`
  - Images (`<= 50 MB`; `svg <= 5 MB`): `jpg`, `jpeg`, `png`, `webp`, `bmp`, `tif`, `tiff`, `heic`, `heif`, `svg`
  - Videos (`<= 500 MB`): `mp4`, `mov`, `webm`, `m4v`, `avi`
  - Audio (`<= 50 MB`): `mp3`, `wav`, `aac`, `m4a`, `ogg`, `flac`
- Post-production: 11,000+ multilingual voices, voice cloning, talking avatars, lip sync, AI music & SFX, motion graphics, captions, transitions

---

## References

Load these when needed:

- **Protocol, commands, interactions, and billing** → read `references/API.md`
- **First time or config error** → read `references/SETUP-CHECKLIST.md`
- **Error codes or failures** → read `references/TROUBLESHOOTING.md`
