# SaaS Video — Pexo

Turn your SaaS into a publish-ready demo or explainer video. Describe the product or paste your
app URL, and Pexo writes the script, generates the visuals, and adds narration and captions — for
your landing page, onboarding, or sales.

## Install

```bash
npx -y skills add https://github.com/pexoai/pexo-skills --skill saas-video -g -a claude-code -y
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

> Make a 60-second demo video for our SaaS that automates expense reports.

Pexo writes the script, picks the right model per shot, generates everything, and returns a
finished video with music and subtitles. See `SKILL.md` for the full workflow; run
`scripts/pexo-doctor.sh` if setup fails.

## What this is

A thin wrapper that delegates to the hosted Pexo video agent — the same backend as the
`pexo-agent` skill, scoped to the saas-video scenario. All creative work (scriptwriting,
model selection, prompts, music, subtitles) happens server-side.
