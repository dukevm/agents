# Deployment Rules

> **Mandatory:** Every agent must follow these rules before and during any deployment for **Emerge (`em`)** or **Sugir (`sg`)**.

---

## 1. Environment Risk Tiers & Approval Gates

| Tier | Pre-Check (`precheck.ps1`) | Pull Latest Before Build | Dry-Run (`-DryRun`) | Backup | User Confirmation |
|---|---|---|---|---|---|
| **`dev`** | Required | **Required** | Recommended | Not needed | Proceed if user explicitly requested `/deploy ... dev` |
| **`staging`** | **Required** | **Required** | **Required** | Not needed | Ask only if wrong branch or unexpected pending files |
| **`prod`** | **Required** | **Required** | **Required** | **Required** | **MANDATORY hard stop** — never pass `-ForceProd` without explicit user confirmation |

---

## 2. Always Pull Latest Code Before Build

Before building any component (`dev`, `staging`, or `prod`), always pull the latest code from source control:
- **Emerge (`em`):** `tf get . /recursive /noprompt` inside the target branch folder (`Emerge-DEV` or latest `Emerge-Release-*`).
- **Sugir (`sg`):** `git pull` inside `$env:SUGIR_REPO_ROOT` (default `%USERPROFILE%\Desktop\emerge\sugir`).

*(Handled automatically by `deploy.ps1` before running the build script.)*

---

## 3. Branch & Source Integrity Rules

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

## 4. Build & Packaging Rules

- **Emerge BE (`dev` & `staging`):** Uses **Fast Mode by default** — multi-core single-pass `Release` build (`/m`), skips NuGet restore when `packages/` exists, deploys **only `bin/`** stripped of zero-runtime bloat (`*.pdb`, `*.xml`, `*.dylib`, `arm64\`), and packs with fast WinRAR `-m1`. Pass `-FullBE` to force NuGet restore and full `bin/`.
- **Emerge FE (`dev` & `staging`):** Uses **Fast Mode by default** — skips `npm install` when `node_modules` exists, uses fast WinRAR `-m1`, and excludes static vendor/media folders (`assets\plugins`, `assets\lib\angular`, `assets\lib\Microsoft.AspNet.SignalR.JS`, `assets\img`, `assets\fonts`, `assets\documents`, `assets\video`, `Oauth2LandingPage`, `XeroLandingPage`) while **keeping `assets\lib\base\`** (translation files). Pass `-FullFE` when new images, libraries, or npm packages were added.

---

## 5. Credential Hygiene

1. Load credentials from local `.env` (via `load-env.ps1`) or DPAPI-encrypted files (`*deploypwd*.txt`).
2. **Never** print, echo, log, or paste secret values from `.env`, `*deploypwd*.txt`, or legacy scripts into chat or logs.
3. **Never** commit `.env` or password files to TFS or Git.

---

## 6. Backup & Rollback Readiness

- **`dev` & `staging`:** No backup needed (leave `-BackupBE` off by default).
- **`prod`:** Confirm backup step runs before overwriting live files, and record the deployed **branch + TFS changeset / Git commit SHA** for rollback.

---

## 7. Post-Deploy Verification

After any deployment finishes:
1. Verify the script exited with code `0` and check for build/upload/IIS warnings.
2. Summarize: project, environment, component, branch, and changeset/commit SHA.
