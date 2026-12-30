# Video Ad — Pexo

Turn a product or brief into a scroll-stopping video ad. Pexo writes the hook, sequences the
shots, auto-selects the models, and delivers a finished ad with music — ready to run, no editing
required.

## Install

```bash
npx -y skills add https://github.com/pexoai/pexo-skills --skill video-ad -g -a claude-code -y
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

> Make a 15-second video ad for our new running shoes.

Pexo writes the script, picks the right model per shot, generates everything, and returns a
finished video with music and subtitles. See `SKILL.md` for the full workflow; run
`scripts/pexo-doctor.sh` if setup fails.

## What this is

A thin wrapper that delegates to the hosted Pexo video agent — the same backend as the
`pexo-agent` skill, scoped to the video-ad scenario. All creative work (scriptwriting,
model selection, prompts, music, subtitles) happens server-side.
