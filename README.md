<p align="center">
  <b>pexo-skills</b>
</p>

<p align="center">
  <a href="https://github.com/pexoai/pexo-skills/stargazers"><img src="https://img.shields.io/github/stars/pexoai/pexo-skills?style=flat" alt="GitHub stars"></a>
  <a href="#supported-models"><img src="https://img.shields.io/badge/video_models-10+-brightgreen?style=flat" alt="10+ models"></a>
  <a href="#skills"><img src="https://img.shields.io/badge/skills-20-blue?style=flat" alt="20 skills"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/pexoai/pexo-skills?style=flat" alt="License"></a>
</p>

<p align="center"><b>AI video generation skills for Claude Code, Codex, Grok Build (Cursor), and OpenClaw.</b><br>Auto model selection across 10+ models. Text, documents, images, URLs, scripts, or audio in — finished video out.</p>

---

[Pexo](https://pexo.ai) is a set of open-source agent skills for AI video production. You describe what you want — Pexo selects the best model (Seedance 2, Kling 3.0, HappyHorse, and others), writes the prompts, generates every asset, and assembles a finished, multi-shot video with music and subtitles. One API key, no prompt engineering, no video editing.

Compatible with [Claude Code](https://claude.ai/code), [OpenAI Codex](https://openai.com), [Grok Build (Cursor)](https://cursor.com), [OpenClaw](https://openclaw.ai), and any agent supporting the [Agent Skills](https://agentskills.io) standard.

## Quick Start

### Recommended: Quick Setup from Pexo

Open **[Settings → Agents & API](https://pexo.ai/home?account=agents)** (click **Create key** first if you do not have an API key yet), select your agent (`Claude Code`, `Codex`, `Grok Build (Cursor)`, or `OpenClaw`), click **Copy** in the setup prompt box, and paste it into a private chat with your agent.

Full guide & troubleshooting: **[pexo.ai/guide/ai-agents](https://pexo.ai/guide/ai-agents)**

### CLI Install (`skills.sh` & ClawHub)

```bash
# Claude Code
npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a claude-code -y

# Codex
npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a codex -y

# Grok Build (Cursor)
npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a grok -y

# OpenClaw (via ClawHub @pexo/pexo-video-agent)
openclaw skills install @pexo/pexo-video-agent --json
```

Browse on skills.sh: [skills.sh/pexoai/pexo-skills](https://www.skills.sh/pexoai/pexo-skills/pexo-agent) · Browse on ClawHub: [clawhub.ai/pexo/pexo-video-agent](https://clawhub.ai/pexo/pexo-video-agent)

## Example Prompts

Copy any of these into your connected agent:

**Deck or PDF to launch video**

> Turn `./launch-deck.pptx` and `./logo.svg` into a 45-second 16:9 launch video with an energetic English voiceover and beat-synced captions.

**Social content from a URL**

> Turn `https://example.com/product` into a 30-second 9:16 promo using the page’s own photos and key facts, ending with a Start free trial callout.

**Reference video remake & voice cloning**

> Use `./reference.mp4` for the hook and pacing, rebuild it around our coffee brand with `./beans.jpg`, and clone my voice from `./voice-45s.m4a` for narration.

**Brand narrative**

> Create a 60-second brand story video for a coffee subscription service. Cinematic mood, warm color grading, 4 shots with smooth transitions. Add a gentle acoustic background track.

The agent handles model selection, prompt engineering, generation, and assembly. You describe the result you want, not the technical steps.

## Why Pexo

| | **Pexo** | **Single-model skills** | **Generic wrappers** |
|---|---|---|---|
| Models | 10+ (Seedance 2, Kling 3.0, HappyHorse, and more) | 1 | 2–3 |
| Auto model selection | Yes — routes per shot by content type | No | No |
| Input types | Text, documents (`pdf/pptx/docx/xlsx`), images (`svg/tif/png/jpg`), URLs, video, audio | 1–2 | 1–2 |
| Output | Finished multi-shot video with music, subtitles, transitions | Raw clip | Raw clip |
| Prompt engineering | Internal — describe intent, not parameters | Manual | Manual |
| Multi-shot sequencing | Yes — script, storyboard, shot-by-shot, assembly | No | No |
| Lip sync and voice | Built in (TTS, voice cloning, lip sync) | No | No |
| Setup | 1 API key (`pexo-configure.sh`), shared account credits | 1 API key per provider | 1 API key per provider |

## Skills

A general agent, scenario-specific shortcuts, and lower-level creative and studio skills. Every skill works standalone — no dependencies between them.

### Agent

| Skill | Description |
|-------|-------------|
| [pexo-agent](skills/pexo-agent/) | End-to-end video production agent (`v0.4.0`). Turns prompts, URLs, PDFs, PPT decks, docs, images, or footage into finished videos of any length (short clips to multi-minute productions) in 16:9, 9:16, or 1:1 across Seedance 2.6/2.5/2.0, Kling 4.0/3.0, Veo, Hailuo (MiniMax), Nano Banana, GPT Image, Seedream, and ElevenLabs. |

### Scenario skills

Focused entry points to the same Pexo agent (`v0.4.0`):

| Skill | For |
|-------|-----|
| [text-to-video](skills/text-to-video/) | A finished video from a text prompt or script |
| [image-to-video](skills/image-to-video/) | Animate a still image into a moving video |
| [make-a-video](skills/make-a-video/) | A complete video from a plain-language idea |
| [video-ad](skills/video-ad/) | A scroll-stopping video ad from a product or brief |
| [tiktok-video-ad](skills/tiktok-video-ad/) | A native, vertical TikTok ad |
| [youtube-short-maker](skills/youtube-short-maker/) | A vertical, hook-first YouTube Short |
| [product-video](skills/product-video/) | A product video from photos or a store URL |
| [explainer-video](skills/explainer-video/) | A narrated explainer with shot-by-shot visuals |
| [ai-video-generation](skills/ai-video-generation/) | AI video from text, documents, image, or script |
| [launch-video](skills/launch-video/) | A launch video for Product Hunt, your landing page, or launch day |
| [startup-video](skills/startup-video/) | A brand or intro video for your startup |
| [saas-video](skills/saas-video/) | A SaaS demo or explainer video |
| [founder-video](skills/founder-video/) | A founder pitch or story video |

Install any scenario skill by replacing `pexo-agent` with `<name>`:
`npx -y skills add https://github.com/pexoai/pexo-skills --skill <name> -g -a <claude-code|codex|grok> -y`.

### Creative

| Skill | Description |
|-------|-------------|
| [videoagent-director](skills/videoagent-director/) | AI creative director. Takes your idea, builds a shot-by-shot storyboard, writes all prompts, and generates all assets. |
| [seedance-2.0-prompter](skills/seedance-2.0-prompter/) | Expert prompt engineering for Seedance 2.0. |
| [veo-3.2-prompter](skills/veo-3.2-prompter/) | Expert prompt engineering for Google Veo 3.2 (Artemis engine). |

### Studios

| Skill | Description | Models |
|-------|-------------|--------|
| [videoagent-image-studio](skills/videoagent-image-studio/) | Image generation — photos, illustrations, logos, artwork. | Midjourney, Flux, Ideogram, Recraft, Gemini |
| [videoagent-video-studio](skills/videoagent-video-studio/) | Video clip generation — text-to-video, image-to-video, reference-based. | Kling, Veo, Grok, Seedance, MiniMax, Hunyuan, PixVerse |
| [videoagent-audio-studio](skills/videoagent-audio-studio/) | Audio generation — TTS, music, sound effects, voice cloning. | ElevenLabs, CassetteAI |

## Platform Compatibility

| Platform | Install |
|----------|---------|
| [Claude Code](https://claude.ai/code) | `npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a claude-code -y` |
| [OpenAI Codex](https://openai.com) | `npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a codex -y` |
| [Grok Build (Cursor)](https://cursor.com) | `npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a grok -y` |
| [OpenClaw](https://openclaw.ai) / [ClawHub](https://clawhub.ai) | `openclaw skills install @pexo/pexo-video-agent --json` |
| Any agent | Follows the [Agent Skills](https://agentskills.io) standard |

## Supported Models

**Video** — Seedance 2, Kling 3.0, HappyHorse, Grok, and more

**Image** — Midjourney, Flux, Ideogram, Recraft, Gemini

**Audio** — ElevenLabs, CassetteAI

---

Built by [@pexoai](https://github.com/pexoai) · [pexo.ai](https://pexo.ai) · [Guide](https://pexo.ai/guide/ai-agents) · [Issues & Feedback](https://github.com/pexoai/pexo-skills/issues)
