# Troubleshooting

Read `references/API.md` for the protocol and command reference, and see `https://pexo.ai/guide/ai-agents` for the public troubleshooting guide.

- A successful chat or interaction receipt means accepted, not finished. Wait **20 seconds** for the first poll after `scripts/pexo-chat.sh` or `scripts/pexo-interact.sh` (`60 seconds` per poll while approved media batches are rendering).
- HTTP failures are printed to stderr with `httpCode`, `message` and available backend details.
- `scripts/pexo-configure.sh` exit `3`: an exported `PEXO_API_KEY` (including an empty export) or a non-production `PEXO_BASE_URL` in your environment or existing config file would override or redirect your key. Clear the reported override and re-run.
- `401 INVALID_API_KEY`: check that the full key was copied via **Copy** in **Agent Skill** (or **Copy** on a key row in **API keys** for manual terminal setup, never masked dots) from `https://pexo.ai/home?account=agents` and has not been deleted.
- `401 INTERNAL_ERROR`: temporary BFF/proxy failure before authentication finished; wait briefly and retry without rotating your key.
- `401` with “API key authentication is not allowed for this endpoint”: the server's route policy does not allow this operation. Report the endpoint; do not silently switch sessions or rotate keys.
- Unknown project runtime, `project_runtime_mismatch`, or a missing native route/receipt: check the project and deployment routes. Never retry a write on the other protocol.
- A timeout or lost acknowledgment does not prove a message was rejected. Native: reuse the printed request ID and identical content if retrying admission. Legacy: inspect project state before sending anything else.
- `INTERACT` / `AMBIGUOUS_INTERACTION`: present a single pending interaction verbatim and wait for the user before calling `scripts/pexo-interact.sh`. If multiple pending interactions exist (`AMBIGUOUS_INTERACTION`) or an execution remains paused without an answerable interaction after bounded re-reads, stop polling and share `${PEXO_BASE_URL}/project/<project_id>`.
- `CONFIRM`, `INSUFFICIENT_CREDITS`, `409`, and `412`: ask permission for the exact current quote. When `sufficient == false` (without an eligible sample) or `failureReason == "INSUFFICIENT_CREDITS"`, present the returned `topUpUrl` (`${PEXO_BASE_URL}/project/<project_id>?billing=credits`) so the user can upgrade or buy credits, and wait for confirmation before polling again. On `409` (`quote_changed`) or `412` (sample eligibility expired), re-read `scripts/pexo-project-get.sh` and obtain fresh user consent — never convert a failed `--claim-sample` request into a full-price approval without fresh consent. On decision timeout, check `scripts/pexo-project-get.sh` first.
- Asset `403`:
  - `DOWNLOAD_REQUIRES_PAID_PLAN`: always present **both** returned links to Free-plan users — `projectUrl` (`${PEXO_BASE_URL}/project/<project_id>`) to preview online and `upgradeUrl` (`${PEXO_BASE_URL}/project/<project_id>?billing=pricing`) to upgrade to `Pro`, `Elite`, or `Max` and unlock watermark-free HD downloads.
  - `SIGNED_URL_EXPIRED_OR_DENIED`: `scripts/pexo-asset-get.sh` refreshes an expired signed storage link once on `403`; if storage still denies access, open `${PEXO_BASE_URL}/project/<project_id>` or fetch fresh metadata without echoing signed query strings.
- Asset `412`: the requested derivative is still processing; retry later.
- Upload failures (`exit 2` or HTTP `400`): check supported extensions and byte limits (`svg <= 5 MB`, documents/images/audio `<= 50 MB`, videos `<= 500 MB`) and ensure every asset ID in `scripts/pexo-chat.sh` is wrapped in `<original-image|video|audio|file>...</original-...>`.

Do not classify every failure as a credit problem. Preserve the backend error and apply its remediation. Manage plans and credits under **Settings → Plans & credits** on `https://pexo.ai/home`.
