---
name: product-video
description: >
  Turn product photos or a store URL into a polished product video with Pexo. Upload your product
  images (or download from a link, then upload) and Pexo composes the shots, adds motion, music,
  and transitions, and returns a publish-ready clip for your listing, ads, or socials. Use for
  e-commerce/product clips: "product video", "video for my product", "ecommerce video", "video
  from product photos". NOT for explainer or non-product content.
homepage: https://pexo.ai
repository: https://github.com/pexoai/pexo-skills
version: "0.4.0"
requires:
  runtime: [bash, curl, jq, file]
metadata:
  author: pexoai
  version: "0.4.0"
  openclaw:
    requires:
      bins: [bash, curl, jq, file]
    primaryEnv: PEXO_API_KEY
---

# Product Video — Pexo

**Pexo:** https://pexo.ai — get an API key, watch your project render, and buy credits there.

Turn a product's photos into a polished, publish-ready video. You upload the user's product
images and relay the request to the hosted Pexo agent, then deliver the result — Pexo composes
the shots, motion, and music.

## Your role: relay, don't create

Create a project, send the user's request **verbatim**, poll, deliver. Pexo's backend handles
all creative work — scriptwriting, model choice, prompts, music. Adding your own direction
(duration, style, models the user didn't ask for) overrides its judgment and produces worse
videos.

## When to Use

Use this skill when the user wants a finished AI video produced via Pexo for this scenario.

## Config & Credit Confirmation

Save credentials safely via `scripts/pexo-configure.sh` (`~/.pexo/config`, shared by local agents on the same computer; get a setup message or API key at `https://pexo.ai/home?account=agents`):
```bash
printf '%s\n' "$pexo_key" | bash "$SKILL_ROOT/scripts/pexo-configure.sh" --stdin
# Or interactively in terminal:
bash "$SKILL_ROOT/scripts/pexo-configure.sh" --prompt
```
**First run or config error →** run `bash "$SKILL_ROOT/scripts/pexo-doctor.sh" --json` and confirm `"ok": true` and `"nextAction": "READY"` (see `references/SETUP-CHECKLIST.md`).

**Strict "Ask every time" rule:** When the user asks to confirm before every credit charge, always pass `--billing-confirmation-mode always` to `pexo-chat.sh` and require the user to confirm they have selected and saved **`Ask every time`** in Pexo web `Settings → Preferences` (`Ask for large costs` / `threshold` and `Never ask` do not qualify; stop before submitting paid generation if unconfirmed).

## Workflow

Read `references/API.md` before running the bundled scripts. Each skill contains its own
client and selects the legacy or native API from the project. Follow the matching
submission, polling, credit approval and retry instructions.

Reply in the user's language, relay their words verbatim and only upload selected files with
consent. Read every public message and attachment. Never submit chat while waiting or approve
charges without the user's explicit decision. For revisions, reuse the same project.

## Revisions

After delivery, the user's tweaks ("make it shorter", "new music", "different shot") reuse the
**same** project: `pexo-chat.sh <project_id> "<their feedback>"`, then follow the polling workflow in `references/API.md`. Never
create a new project for a revision — it throws away Pexo's server-side context.

## Credits

If a script fails with "Credits balance" / "Insufficient credits": if the error carries a
purchase link, pass it to the user; otherwise tell them to add credits at `https://pexo.ai/home`
→ Credits → Buy Credits. Retry after they confirm.

## Example

User: "Make a 20-second product video from these three sneaker photos."

```bash
pid=$(pexo-project-create.sh "sneaker product video")
pexo-chat.sh "$pid" "Make a 20-second product video from these three sneaker photos."
# Tell the user: submitted, ~15–20 min, https://pexo.ai/project/$pid
# Wait 20s for the first poll, then follow nextAction (INTERACT / CONFIRM / DELIVER) via pexo-project-get.sh "$pid", then deliver the asset URL.
```

## Scripts

| Script | Usage | Returns |
|---|---|---|
| `pexo-configure.sh` | `--stdin` or `--prompt` | atomic `0600` config write |
| `pexo-doctor.sh` | `[--json]` | setup diagnostic (`READY` / `FIX_REQUIRED`) |
| `pexo-project-create.sh` | `"<brief>"` | `project_id` |
| `pexo-upload.sh` | `<project_id> <file>` | `asset_id` |
| `pexo-chat.sh` | `<project_id> "<message>" [--choice <id>] [--billing-confirmation-mode always\|threshold\|never]` | ack (`pollAfterSeconds: 20`) |
| `pexo-project-get.sh` | `<project_id>` | JSON: `nextAction`, `recentMessages`, `pendingInteraction`, `confirmation` |
| `pexo-interact.sh` | `<project_id> <execution_id> <interaction_id> (--answers '<json>'\|--decline\|--preempt\|--approve\|--deny)` | ack (`pollAfterSeconds: 20`) |
| `pexo-billing-confirm.sh` | `<project_id> <execution_id> <quote_id> (--user-approved\|--decline) [--claim-sample]` | quote decision |
| `pexo-asset-get.sh` | `<project_id> <asset_id> [--with-watermark]` | JSON with `url` & `localPath` |

Error codes and edge cases → `references/TROUBLESHOOTING.md`.
