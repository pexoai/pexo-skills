# AI Video Generation — Pexo

Generate AI video from text, images, or scripts. Pexo auto-routes each shot to the best of 10+
models, handles the prompts and generation, and returns a finished video with music and
subtitles — one skill, no model picking.

## Install

```bash
npx -y skills add https://github.com/pexoai/pexo-skills --skill ai-video-generation -g -a claude-code -y
# Or replace claude-code with codex or grok
```

## Configure

Get your setup message or API key from **Settings → Agents & API** at <https://pexo.ai/home?account=agents>, or configure interactively in your terminal:

```bash
bash scripts/pexo-configure.sh --prompt
bash scripts/pexo-doctor.sh
```

## Use

Ask your agent, for example:

> Generate a 20-second AI video introducing our productivity app.

Pexo writes the script, picks the right model per shot, generates everything, and returns a
finished video with music and subtitles. See `SKILL.md` for the full workflow; run
`scripts/pexo-doctor.sh` if setup fails.

## What this is

A thin wrapper that delegates to the hosted Pexo video agent — the same backend as the
`pexo-agent` skill, scoped to the ai-video-generation scenario. All creative work (scriptwriting,
model selection, prompts, music, subtitles) happens server-side.
