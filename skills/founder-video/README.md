# Founder Video — Pexo

Turn your founder story or pitch into a publish-ready video. Describe it (or paste your site), and
Pexo writes the script, generates the shots, and assembles a finished video with music — for
fundraising, Product Hunt, or your personal brand.

## Install

```bash
npx -y skills add https://github.com/pexoai/pexo-skills --skill founder-video -g -a claude-code -y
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

> Make a 30-second founder pitch video for my solo SaaS that turns notes into flashcards.

Pexo writes the script, picks the right model per shot, generates everything, and returns a
finished video with music and subtitles. See `SKILL.md` for the full workflow; run
`scripts/pexo-doctor.sh` if setup fails.

## What this is

A thin wrapper that delegates to the hosted Pexo video agent — the same backend as the
`pexo-agent` skill, scoped to the founder-video scenario. All creative work (scriptwriting,
model selection, prompts, music, subtitles) happens server-side.
