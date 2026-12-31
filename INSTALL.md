# Install Pexo Skills (`v0.4.1`)

## Recommended: Quick Setup from Pexo

1. Open **Settings → Agents & API** at <https://pexo.ai/home?account=agents> (click **Create key** first if you have no API keys yet).
2. Select your agent (**Claude Code**, **Codex**, **Grok Build (Cursor)**, or **OpenClaw**) and click **Copy** in the setup prompt box.
3. Paste the message into a **private chat** with your trusted agent. Your agent will install or update Pexo, save your key safely via `pexo-configure.sh --stdin --client <agent>`, and run `pexo-doctor.sh --json`.

Full guide & troubleshooting: <https://pexo.ai/guide/ai-agents>

---

## Manual Terminal Setup

Run all 3 steps in the **same terminal session** (requires `bash`, `curl`, `jq`, `file`). Local agents on the same computer share `~/.pexo/config`.

### 1. Install or update the skill

- **Claude Code:**
  ```bash
  unset dir && npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a claude-code -y && dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills/pexo-agent" && test -f "$dir/SKILL.md" && test -f "$dir/scripts/pexo-configure.sh" && test -f "$dir/scripts/pexo-doctor.sh"
  ```
- **Codex:**
  ```bash
  unset dir && npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a codex -y && dir="$HOME/.agents/skills/pexo-agent" && test -f "$dir/SKILL.md" && test -f "$dir/scripts/pexo-configure.sh" && test -f "$dir/scripts/pexo-doctor.sh"
  ```
- **Grok Build (Cursor):**
  ```bash
  unset dir && npx -y skills add https://github.com/pexoai/pexo-skills --skill pexo-agent -g -a grok -y && dir="$HOME/.agents/skills/pexo-agent" && test -f "$dir/SKILL.md" && test -f "$dir/scripts/pexo-configure.sh" && test -f "$dir/scripts/pexo-doctor.sh"
  ```
- **OpenClaw (via ClawHub `@pexo/pexo-video-agent`, handles first install, key rotation, and upgrades):**
  ```bash
  unset dir && info_out=$(openclaw skills info pexo-agent --json 2>&1) && info_rc=0 || info_rc=$?; if [ "$info_rc" -eq 0 ]; then if ! base=$(printf "%s" "$info_out" | jq -er 'select(.clawhub.ownerHandle == "pexo" and .clawhub.slug == "pexo-video-agent") | .baseDir') || [ -z "$base" ]; then echo "Conflicting non-official pexo-agent skill source" >&2; false; elif [ -f "$base/scripts/pexo-configure.sh" ] && [ -f "$base/scripts/pexo-doctor.sh" ]; then dir="$base"; else dir=$(openclaw skills update @pexo/pexo-video-agent --json | jq -er 'select(.ok == true and .results[0].ok == true) | .results[0].targetDir'); fi; elif printf "%s" "$info_out" | grep -qi "not found"; then dir=$(openclaw skills install @pexo/pexo-video-agent --json | jq -er 'select(.ok == true) | .targetDir'); else printf "%s\n" "$info_out" >&2; false; fi && test -n "${dir:-}" && test -f "$dir/SKILL.md" && test -f "$dir/scripts/pexo-configure.sh" && test -f "$dir/scripts/pexo-doctor.sh"
  ```

### 2. Save your raw API key privately

In **Settings → Agents & API** (<https://pexo.ai/home?account=agents>), click **Copy** on a key row in the **API keys** card (or **Create key** if you have no keys yet) and paste *only* the raw `sk-...` key when prompted:

```bash
test -n "${dir:-}" && bash "$dir/scripts/pexo-configure.sh" --prompt
```

### 3. Verify connection and open a new chat

```bash
test -n "${dir:-}" && bash "$dir/scripts/pexo-doctor.sh"
```

Once checks pass, start a **new conversation** in your agent so it loads the installed skill.

## Via Claude Code plugin marketplace

```text
/plugin marketplace add pexoai/pexo-skills
/plugin install pexo@pexo
```
