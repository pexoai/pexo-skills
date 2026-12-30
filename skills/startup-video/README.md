# Startup Video — Pexo

Turn your startup's story into a publish-ready video. Describe your company or paste your site,
and Pexo writes the script, generates the shots, and assembles a finished video with music — for
your homepage, deck, or socials.

## Install

```bash
npx -y skills add https://github.com/pexoai/pexo-skills --skill startup-video -g -a claude-code -y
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

> Make a 30-second intro video for our startup — a marketplace for local farmers.

Pexo writes the script, picks the right model per shot, generates everything, and returns a
finished video with music and subtitles. See `SKILL.md` for the full workflow; run
`scripts/pexo-doctor.sh` if setup fails.

## What this is

A thin wrapper that delegates to the hosted Pexo video agent — the same backend as the
`pexo-agent` skill, scoped to the startup-video scenario. All creative work (scriptwriting,
model selection, prompts, music, subtitles) happens server-side.
