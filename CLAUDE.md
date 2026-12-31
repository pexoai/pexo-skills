# CLAUDE.md — pexo-skills (`v0.4.0`)

Runtime contract for the Pexo skills. Claude Code reads this automatically; other
agents should fetch it before using any skill.

## What this is

Open-source agent skills for AI video production. Two categories:

**Pexo agent (the product wrapper)** — delegates to the hosted Pexo video agent:

```
pexo-agent  →  create project → chat (relay the user's words) → poll (20s first check) → interact / confirm → deliver finished video
```

You are a delivery worker. Upload assets, relay the user's request **verbatim**, poll for
status, relay clarifying interactions or credit estimates for explicit user consent, and return
the finished video. Pexo's backend does all creative work — scriptwriting, model selection,
prompt engineering, music, subtitles. Do **not** add your own creative direction; it lowers quality.

**Creative studios & prompters (core assets)** — self-contained skills:

```
videoagent-video-studio  →  text/image-to-video across 7 models (hosted proxy, no keys)
videoagent-image-studio  →  image generation across 8 models
videoagent-audio-studio  →  TTS, music, SFX, voice cloning
videoagent-director      →  storyboard → generates images, clips, and audio shot by shot
seedance-2.0-prompter    →  expert Seedance 2.0 prompts
veo-3.2-prompter         →  expert Google Veo 3.2 prompts
```

## Hard rules (pexo-agent)

1. Reply to the user in their language.
2. Relay the user's message to Pexo verbatim; only add `<original-image|video|audio|file>` tags for uploaded files (bare asset IDs are rejected).
3. During `WAIT`, only poll (`pexo-project-get.sh`). Never call `pexo-chat.sh` during `WAIT` — it triggers duplicate production.
4. On `INTERACT`, present `pendingInteraction` verbatim, stop polling, wait for the user's explicit answer, and reply via `pexo-interact.sh`.
5. When the user asks to confirm before every credit charge, pass `--billing-confirmation-mode always` and confirm the user has selected and saved **`Ask every time`** in Pexo web `Settings → Preferences` (`Ask for large costs` / `threshold` and `Never ask` do not qualify).
6. Deliver the full asset URL as plain text (all query params); never truncate or markdown-wrap it.

## Config

Save credentials safely via `pexo-configure.sh` (`~/.pexo/config`, shared across local agents on the same computer):

```bash
# Agent-driven via stdin (never pass keys in CLI flags or echo in chat):
printf '%s\n' "$pexo_key" | bash "$SKILL_ROOT/scripts/pexo-configure.sh" --stdin

# Or manual interactive terminal prompt:
bash "$SKILL_ROOT/scripts/pexo-configure.sh" --prompt
```

First-time setup or config errors → run `bash "$SKILL_ROOT/scripts/pexo-doctor.sh" --json`.
Get a setup message or API key at `https://pexo.ai/home?account=agents` (Guide: `https://pexo.ai/guide/ai-agents`).

## Repository structure

```
pexo-skills/
├── README.md                     # public-facing description
├── INSTALL.md                    # human-facing install
├── INSTALL_FOR_AGENTS.md         # agent-driven install runbook
├── CONTRIBUTING.md               # PR workflow + quality bar + slug convention
├── CLAUDE.md                     # this file — runtime contract
├── LICENSE                       # MIT
├── VERSION                       # repo-wide version (0.4.0)
├── scripts/
│   ├── sync-agent-client.py      # sync canonical client across all 14 client skills
│   └── update-check.sh           # opt-in version check
├── .claude-plugin/marketplace.json   # Claude Code
├── .codex-plugin/plugin.json         # OpenAI Codex
├── .cursor-plugin/plugin.json        # Grok Build (Cursor)
├── .github/workflows/                # validate, publish, quality check
└── skills/
    ├── pexo-agent/                   # canonical product wrapper (shell → Pexo API)
    ├── <13 scenario skills>/         # focused entry points synced from pexo-agent
    ├── videoagent-video-studio/
    ├── videoagent-image-studio/
    ├── videoagent-audio-studio/
    ├── videoagent-director/
    ├── seedance-2.0-prompter/
    └── veo-3.2-prompter/
```

## Updates

`scripts/update-check.sh` compares the local `VERSION` to the remote and prints
`UPGRADE_AVAILABLE <old> <new>` when a newer release exists. Failures are always silent.
