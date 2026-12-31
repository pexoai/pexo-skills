# YouTube Short Maker — Pexo

Make YouTube Shorts that hold attention — vertical, fast-paced, hook-first. Pexo scripts,
generates, and assembles a finished Short with music and captions — no prompt engineering, no
editing.

## Install

```bash
npx -y skills add https://github.com/pexoai/pexo-skills --skill youtube-short-maker -g -a claude-code -y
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

> Make a YouTube Short on 3 quick tips for better sleep.

Pexo writes the script, picks the right model per shot, generates everything, and returns a
finished video with music and subtitles. See `SKILL.md` for the full workflow; run
`scripts/pexo-doctor.sh` if setup fails.

## What this is

A thin wrapper that delegates to the hosted Pexo video agent — the same backend as the
`pexo-agent` skill, scoped to the youtube-short-maker scenario. All creative work (scriptwriting,
model selection, prompts, music, subtitles) happens server-side.
