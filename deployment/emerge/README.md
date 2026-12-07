# Emerge (`em`) Deployment Reference

- **Source Root:** `C:\Users\minhduc\Desktop\emerge\repos`
- **VCS:** TFS (`tf.exe`)
- **Branches:**
  - `Emerge-DEV` → Development branch (default for `dev`)
  - `Emerge-Release-*` → Release branches (auto-detected latest numeric version, e.g. `Emerge-Release-14.4`, default for `staging` and `prod`)

## Environment & Script Matrix

| Environment | Default Branch | Target IIS / Action | Primary Script |
|---|---|---|---|
| `dev` | `Emerge-DEV` | `DEV-EmergeApi` / `DEV-EmergeWeb` | `C:\Users\minhduc\Desktop\emerge\deployment\staging\_ALL-BUILD-AND-DEPLOY.ps1` (Option 1: DEV) |
| `staging` | Latest `Emerge-Release-*` | `EmergeApi` / `EmergeWeb` (optional BE backup) | `C:\Users\minhduc\Desktop\emerge\deployment\staging\_ALL-BUILD-AND-DEPLOY.ps1` (Option 2: STAGING) |
| `prod` (pack RAR) | Latest `Emerge-Release-*` | Build & pack RAR for manual/controlled deploy | `C:\Users\minhduc\Desktop\emerge\deployment\staging\_ALL-BUILD-AND-DEPLOY.ps1` (Option 3: PRODUCTION) |
| `prod` (push bin) | Latest `Emerge-Release-*` | Push to ASIA / EU / CHINA prod servers | `C:\Users\minhduc\Desktop\emerge\deployment\prod\_PRODUCTION-DEPLOY-BIN.ps1` |
| `prod` (hotpatch) | Latest `Emerge-Release-*` | Targeted hotpatch deploy | `C:\Users\minhduc\Desktop\emerge\deployment\prod\_PROD-HOTPATCH-DEPLOY.ps1` |

## Supported Components (`/deploy em <env> [component]`)

| Component | Behavior |
|---|---|
| `all` *(default)* | Backend API + Frontend UI (`_ALL-BUILD-AND-DEPLOY.ps1`, choice `1`) |
| `be` / `api` | Backend API only (`_ALL-BUILD-AND-DEPLOY.ps1`, choice `2`) |
| `fe` / `web` | Frontend UI only (`_ALL-BUILD-AND-DEPLOY.ps1`, choice `3`) |
| `public-api` | Public API (`staging\_PUBLIC-API-BUILD-AND-DEPLOY.ps1`) |
| `xero` | Xero integration (`staging\_XERO-BUILD-AND-DEPLOY.ps1`) |

## Notes
- **Pull latest before build:** Always run `tf get . /recursive /noprompt` before building (`deploy.ps1` does this automatically).
- **BE `dev` / `staging` packaging:** Build in `Release` mode and copy/deploy **only the `bin` folder** to the server (no other files — matches `_ALL-BUILD-AND-DEPLOY.ps1`).
- Existing staging/dev scripts currently read `C:\Users\minhduc\Desktop\emerge\deployment\staging-deploypwd.txt` (DPAPI-encrypted for your Windows user).
- Always run `precheck.ps1 -Project em -Env <env>` before deploying to verify TFS pending edits (`tf status . /recursive /format:brief /noprompt`).
