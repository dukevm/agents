# Deployment Safety & Security Rules

> **Mandatory:** Every agent must follow these rules before and during any deployment for **Emerge (`em`)** or **Sugir (`sg`)**.

---

## 1. Environment Risk Tiers & Approval Gates

| Tier | Pre-Check (`precheck.ps1`) | Dry-Run (`-DryRun`) | Backup | Security Scan | User Confirmation |
|---|---|---|---|---|---|
| **`dev`** | Required | Recommended | Not needed | Ignored for now | Proceed if user explicitly requested `/deploy ... dev` |
| **`staging`** | **Required** | **Required** | Not needed | Ignored for now | Ask only if wrong branch or unexpected pending files |
| **`prod`** | **Required** | **Required** | **Required** | **Required** | **MANDATORY hard stop** — never pass `-ForceProd` without explicit user confirmation |

---

## 2. Branch & Source Integrity Rules

1. **Correct branch per environment:**
   - `em dev` → `Emerge-DEV`
   - `em staging` / `em prod` → Latest `Emerge-Release-*` (e.g., `Emerge-Release-14.4`). **Never** deploy `Emerge-DEV` to `staging` or `prod` unless the user explicitly overrides.
   - `sg prod` → `master` branch only (must be clean and up-to-date unless user explicitly approves otherwise).
2. **Inspect pending changes before deploy:**
   - Run `precheck.ps1` (`tf status . /recursive /format:brief /noprompt` for `em`, `git status --short` for `sg`).
   - Show pending changes clearly so nothing unexpected gets shipped.
3. **Never alter source control state silently:**
   - `/deploy` must **never** run `tf checkin`, `tf undo`, `git commit`, `git push`, or `git reset --hard` automatically.

---

## 3. Production Security & Config Red Flags (`prod` Only)

Before deploying to **`prod`**, inspect the diff of pending/recent changes (`tf diff` or `git diff`). **STOP and alert the user immediately** if any of the following appear:

- Hardcoded passwords, API keys, JWT secrets, private keys, or production DB connection strings.
- Unintended `[AllowAnonymous]`, disabled auth/SSL validation, or wildcard CORS (`*`).
- Debug settings left enabled (`<compilation debug="true">`, `customErrors mode="Off"`).
- Local/dev URLs (`localhost`, `127.0.0.1`, `192.168.*`, `DEV-*`) in production config files.
- Unexpected edits to `Web.config` or `appsettings*.json`.

*(Security scan is intentionally skipped for `dev` and `staging` for now.)*

---

## 4. Credential Hygiene

1. Load credentials from local `.env` (via `load-env.ps1`) or DPAPI-encrypted files (`*deploypwd*.txt`).
2. **Never** print, echo, log, or paste secret values from `.env`, `*deploypwd*.txt`, or legacy scripts into chat or logs.
3. **Never** commit `.env` or password files to TFS or Git.

---

## 5. Backup & Rollback Readiness

- **`dev` & `staging`:** No backup needed (leave `-BackupBE` off by default).
- **`prod`:** Confirm backup step runs before overwriting live files, and record the deployed **branch + TFS changeset / Git commit SHA** for rollback.

---

## 6. Post-Deploy Verification

After any deployment finishes:
1. Verify the script exited with code `0` and check for build/upload/IIS warnings.
2. Summarize: project, environment, component, branch, and changeset/commit SHA.
