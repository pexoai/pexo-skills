# Setup Checklist

This guide covers safe API key configuration and environment diagnostics for an installed Pexo agent skill (`v0.4.1`). For initial installation guides across supported agent hosts, see `https://pexo.ai/guide/ai-agents`.

Resolve `SKILL_ROOT` to this skill's directory and invoke bundled scripts through Bash, for example `bash "$SKILL_ROOT/scripts/pexo-doctor.sh" --json`.

## Quick Start

### 1. Get your API key

Open **Settings → Agents & API** at `https://pexo.ai/home?account=agents` (any Free, Pro, Elite, or Max Pexo account can connect).

- **Agent chat setup:** Select your agent (`Claude Code`, `Codex`, `Grok Build (Cursor)`, or `OpenClaw`), click **Copy** in the **Agent Skill** setup prompt box (or **Create key** first if you have no keys yet), and paste it into a private chat with your trusted agent.
- **Interactive terminal setup:** In the **API keys** card, click **Copy** on a key row (or **Create key** first) to copy your raw `sk-...` key, then store it via `scripts/pexo-configure.sh --prompt`.

### 2. Save your API key safely (`scripts/pexo-configure.sh`)

Run this only with explicit user consent to write credentials to `~/.pexo/config` (or a custom `PEXO_CONFIG` file):

- **From an agent script (via stdin — never pass keys in CLI flags or echo them):**
  ```bash
  # client_id: claude-code, codex, grok, or openclaw
  client_id="claude-code"
  printf '%s\n' "$pexo_api_key" | bash "$SKILL_ROOT/scripts/pexo-configure.sh" --stdin --client "$client_id"
  ```
- **From your own interactive terminal (hidden prompt):**
  ```bash
  bash "$SKILL_ROOT/scripts/pexo-configure.sh" --prompt
  ```

`scripts/pexo-configure.sh` writes `PEXO_API_KEY` (and `PEXO_CLIENT`) atomically with owner-only `0600` file permissions, preserves comments and other `PEXO_*` settings, leaves existing parent directory permissions unchanged (setting `0700` only when creating a new directory), and exits with code `3` without modifying the file if an exported `PEXO_API_KEY` or non-production `PEXO_BASE_URL` would conflict. When a custom `PEXO_CONFIG` path is specified for a session, pass the same `PEXO_CONFIG` to `scripts/pexo-doctor.sh` and every subsequent script call.

### 3. Run diagnostics (`scripts/pexo-doctor.sh`)

The next command makes outbound HTTPS requests only to `https://pexo.ai` (connectivity check plus an authenticated project-list check when an API key is configured). Neither `scripts/pexo-doctor.sh` nor `scripts/pexo-project-list.sh` starts a generation or consumes credits. Run after user approval:

```bash
bash "$SKILL_ROOT/scripts/pexo-doctor.sh" --json
```

Confirm exit code `0`, `"ok": true`, and `"nextAction": "READY"`.

## Troubleshooting Setup Issues

### Conflicting environment variable or non-production `PEXO_BASE_URL` (exit 3)

- If `PEXO_API_KEY` is exported in your shell or agent host environment (including `export PEXO_API_KEY=""`), run `unset PEXO_API_KEY` and re-run `scripts/pexo-configure.sh`.
- If `PEXO_BASE_URL` in your environment or existing config file points to a non-production origin, run `unset PEXO_BASE_URL` or remove that line from `~/.pexo/config` and re-run `scripts/pexo-configure.sh`.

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

All scripts parse `~/.pexo/config` strictly as `PEXO_*` key-value data (never executed as shell code). Explicit environment variables take precedence over config file entries.

| Variable | Description | Required |
|---|---|---|
| `PEXO_BASE_URL` | API origin: `https://pexo.ai` (default) | No |
| `PEXO_API_KEY` | Your Pexo API key (starts with `sk-`) | Yes |
| `PEXO_CONFIG` | Custom path to config file (default: `~/.pexo/config`) | No |
| `PEXO_BILLING_CONFIRMATION_MODE` | Credit confirmation mode: `always` (default), `threshold`, or `never`. When the user asks to confirm before every charge, pass `--billing-confirmation-mode always` and confirm `Ask every time` is saved in Pexo web `Settings → Preferences` | No |
