# Setup Checklist

This guide covers first-time installation, safe API key configuration, and environment diagnostics for the Pexo agent skill (`v0.4.0`).

Run bundled scripts through Bash from the installed skill directory, for example
`bash "$SKILL_ROOT/scripts/pexo-doctor.sh" --json`.

## Quick Start

### 1. Get your setup message or API key

Open **Settings → Agents & API** at `https://pexo.ai/home?account=agents` (any Free, Pro, Elite, or Max Pexo account can connect).

- **Recommended (agent chat setup):** If you have no API keys yet, click **Create key** first; select your agent (`Claude Code`, `Codex`, `Grok Build (Cursor)`, or `OpenClaw`), click **Copy** in the **Agent Skill** setup prompt box, and paste it into a private chat with your agent.
- **Manual terminal setup:** In the **API keys** card, click **Copy** on a key row (or **Create key** if you have no keys yet) to copy only the raw `sk-...` key. Local agents on the same computer share `~/.pexo/config`.

### 2. Install or update the skill

- **Claude Code:**
  ```bash
  npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a claude-code -y
  dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills/pexo-agent"
  ```
- **Codex:**
  ```bash
  npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a codex -y
  dir="$HOME/.agents/skills/pexo-agent"
  ```
- **Grok Build (Cursor):**
  ```bash
  npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a grok -y
  dir="$HOME/.agents/skills/pexo-agent"
  ```
- **OpenClaw (`info -> install / update / reuse`):**
  ```bash
  unset dir
  info_out=$(openclaw skills info pexo-agent --json 2>&1) && info_rc=0 || info_rc=$?
  if [ "$info_rc" -eq 0 ]; then
    if ! base=$(printf "%s" "$info_out" | jq -er 'select(.clawhub.ownerHandle == "pexo" and .clawhub.slug == "pexo-video-agent") | .baseDir') || [ -z "$base" ]; then
      echo "Conflicting non-official pexo-agent skill source" >&2
      false
    elif [ -f "$base/scripts/pexo-configure.sh" ] && [ -f "$base/scripts/pexo-doctor.sh" ]; then
      dir="$base"
    else
      dir=$(openclaw skills update @pexo/pexo-video-agent --json | jq -er 'select(.ok == true and .results[0].ok == true) | .results[0].targetDir')
    fi
  elif printf "%s" "$info_out" | grep -qi "not found"; then
    dir=$(openclaw skills install @pexo/pexo-video-agent --json | jq -er 'select(.ok == true) | .targetDir')
  else
    printf "%s\n" "$info_out" >&2
    false
  fi
  ```

Verify `$dir/SKILL.md`, `$dir/scripts/pexo-configure.sh`, and `$dir/scripts/pexo-doctor.sh` exist before configuring credentials.

### 3. Save your API key safely (`pexo-configure.sh`)

- **From an agent script (via stdin — never pass keys in CLI flags or echo them):**
  ```bash
  printf '%s\n' "$pexo_api_key" | bash "$dir/scripts/pexo-configure.sh" --stdin --client <claude-code|codex|grok|openclaw>
  # For an isolated official test environment (e.g. test4):
  printf '%s\n' "$pexo_api_key" | PEXO_CONFIG="$HOME/.pexo/config.test4" bash "$dir/scripts/pexo-configure.sh" --stdin --client <claude-code|codex|grok|openclaw> --base-url https://test4.pexo.ai
  ```
- **From your own interactive terminal (hidden prompt):**
  ```bash
  bash "$dir/scripts/pexo-configure.sh" --prompt
  ```

`pexo-configure.sh` writes `PEXO_API_KEY` (plus `PEXO_CLIENT` and any explicit official `--base-url`) atomically with `0600` file permissions, preserves comments and other `PEXO_*` settings, leaves existing parent directory permissions unchanged (setting `0700` only when creating a new directory), and exits with code `3` without modifying the file if an exported `PEXO_API_KEY` or unconfirmed non-production `PEXO_BASE_URL` would conflict. When an isolated `PEXO_CONFIG` path is used for a session, pass the same `PEXO_CONFIG` to `pexo-doctor.sh` and every subsequent `pexo-*.sh` script call.

### 4. Run diagnostics (`pexo-doctor.sh`)

```bash
bash "$dir/scripts/pexo-doctor.sh" --json
```

Confirm exit code `0`, `"ok": true`, and `"nextAction": "READY"`. Neither `pexo-doctor.sh` nor `pexo-project-list.sh` consumes generation credits.

## Troubleshooting Setup Issues

### Conflicting environment variable or non-production `PEXO_BASE_URL` (exit 3)

- If `PEXO_API_KEY` is exported in your shell or agent host environment (including `export PEXO_API_KEY=""`), run `unset PEXO_API_KEY` and re-run `pexo-configure.sh`.
- If `PEXO_BASE_URL` in your environment or existing config file points to a non-production origin (such as `https://test2.pexo.ai` or `https://test4.pexo.ai`), clear that override first (or pass `--base-url https://test<N>.pexo.ai` / `--allow-custom-base-url` when intentionally targeting an official test origin).

### API key error (`401`)

- `INVALID_API_KEY`: open `https://pexo.ai/home?account=agents` and copy a valid setup prompt via **Copy** in **Agent Skill** (or raw key via **Copy** on a key row in **API keys** for manual terminal setup — never copy masked `sk-xxx•••` dots).
- `INTERNAL_ERROR` on `401`: temporary proxy/BFF error; wait a moment and retry without rotating your key.

### `curl`, `jq`, or `file` not found

```bash
# macOS (file is usually preinstalled)
brew install curl jq

# Ubuntu/Debian
apt-get install -y curl jq file

# CentOS/RHEL
yum install -y curl jq file
```

## Environment Variables

All scripts read `~/.pexo/config` as data (never executed as shell code). Explicit environment variables take precedence over config file entries.

| Variable | Description | Required |
|---|---|---|
| `PEXO_BASE_URL` | API origin: `https://pexo.ai` (default) or official `https://test<N>.pexo.ai` (e.g. `https://test2.pexo.ai`, `https://test4.pexo.ai`) | No |
| `PEXO_API_KEY` | Your Pexo API key (starts with `sk-`) | Yes |
| `PEXO_CONFIG` | Custom path to config file (default: `~/.pexo/config`; e.g. `~/.pexo/config.test4` for isolated test sessions) | No |
| `PEXO_BILLING_CONFIRMATION_MODE` | Credit confirmation mode: `always` (default), `threshold`, or `never`. When the user asks to confirm before every charge, pass `--billing-confirmation-mode always` and confirm `Ask every time` is saved in Pexo web `Settings → Preferences` | No |
