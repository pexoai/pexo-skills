# pexo-skills — Installation Guide for AI Agents (`v0.4.0`)

Read this entire file, then follow the steps. Never echo a user's `sk-...` API key in chat or pass it in CLI flags.

Agent-facing companion to [`INSTALL.md`](./INSTALL.md) (human-facing). Read
[`CLAUDE.md`](./CLAUDE.md) first for the runtime contract (delivery-worker role, hard rules).

If you fetched this file by URL without cloning, the companion files live at:

- `https://raw.githubusercontent.com/pexoai/pexo-skills/main/CLAUDE.md` — runtime contract
- `https://raw.githubusercontent.com/pexoai/pexo-skills/main/skills/pexo-agent/SKILL.md` — the agent skill (workflow, hard rules)
- `https://pexo.ai/guide/ai-agents.md` — concise live guide

## Step 1: Install or update for the current host and verify `$dir`

| Agent host | Default skills directory | Install / update command |
|---|---|---|
| **Claude Code** | `${CLAUDE_CONFIG_DIR:-~/.claude}/skills/pexo-agent` | `npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a claude-code -y` |
| **Codex** | `~/.agents/skills/pexo-agent` | `npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a codex -y` |
| **Grok Build (Cursor)** | `~/.agents/skills/pexo-agent` | `npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a grok -y` |
| **OpenClaw** | Resolved from `--json` output | 3-branch flow below (`@pexo/pexo-video-agent`) |

### OpenClaw 3-branch install / reuse / update check

Do **not** blindly run `openclaw skills install` if `pexo-agent` is already installed (it exits non-zero with `Skill already exists`). Always check `openclaw skills info pexo-agent --json` first:

1. **Not installed** (`not found`): run `openclaw skills install @pexo/pexo-video-agent --json`, verify `.ok == true`, and set `$dir` to `.targetDir`.
2. **Already installed from `@pexo/pexo-video-agent`** (`.clawhub.ownerHandle == "pexo"` and `.clawhub.slug == "pexo-video-agent"`):
   - If `$baseDir/scripts/pexo-configure.sh` and `$baseDir/scripts/pexo-doctor.sh` exist and version `>= 0.4.0`: reuse `.baseDir` directly as `$dir`.
   - If scripts are missing or version `< 0.4.0`: run `openclaw skills update @pexo/pexo-video-agent --json`, verify `.ok == true and .results[0].ok == true`, and set `$dir` to `.results[0].targetDir`.
3. **Source conflict or unexpected error**: stop immediately and report the error — never pipe credentials into an unverified skill directory or pass `--force`.

Before Step 2, verify `$dir/SKILL.md`, `$dir/scripts/pexo-configure.sh`, and `$dir/scripts/pexo-doctor.sh` exist (stop if any is missing), and read `$dir/SKILL.md`.

## Step 2: Save the API key safely (`pexo-configure.sh --stdin`)

If the user has not provided an API key yet, direct them to **Settings → Agents & API** (`https://pexo.ai/home?account=agents`). Once provided, pipe it via standard input:

```bash
printf '%s\n' "$pexo_key" | bash "$dir/scripts/pexo-configure.sh" --stdin --client <claude-code|codex|grok|openclaw>
```

- Never pass the key in command-line arguments, echo it in chat, or overwrite other settings manually.
- Local agents on the same computer share `~/.pexo/config` by default.
- If the user's setup prompt specifies an isolated `PEXO_CONFIG` path and `--base-url` (for example `PEXO_CONFIG="$HOME/.pexo/config.test4"` and `--base-url https://test4.pexo.ai`), pass that exact `PEXO_CONFIG` on Step 2, Step 3 (`pexo-doctor.sh`), and **every subsequent `pexo-*.sh` script call** in the session, and always build project links from `${PEXO_BASE_URL}/project/<project_id>` (or the script's `projectUrl`) so `~/.pexo/config` is untouched and all links match the active environment.
- If `pexo-configure.sh` exits `3` (conflicting exported `PEXO_API_KEY` / `PEXO_BASE_URL` or unconfirmed non-production `PEXO_BASE_URL`), stop and explain how to clear the reported override.

## Step 3: Verify connection (`pexo-doctor.sh --json`)

```bash
bash "$dir/scripts/pexo-doctor.sh" --json
```

Confirm exit code `0`, `"ok": true`, and `"nextAction": "READY"`. If any check fails, explain how to fix it and stop.

## Step 4: Confirm readiness and start

Reply in the user's language to confirm Pexo is connected (mentioning if opening a new chat is needed for their client to detect newly installed skills) and ask what video they want to make first. Follow [`skills/pexo-agent/SKILL.md`](./skills/pexo-agent/SKILL.md) as a **delivery worker**.
