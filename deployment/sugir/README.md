# Sugir (`sg`) Deployment Reference

- **Source Root:** `C:\Users\minhduc\Desktop\emerge\sugir`
- **VCS:** Git (`git`)
- **Components:**
  - `src\Sugir.Api\Sugir.Api.csproj` (`api` / `be`)
  - `src\Sugir.Web` (`web` / `fe`)
  - `src\Sugir.MailFetcher\Sugir.MailFetcher.csproj` (`mailfetcher` / `mf` — IMAP poller Windows service)

## Environment & Script Matrix

| Environment | Target IIS / Service | Primary Script |
|---|---|---|
| `dev` | `SugirApi-DEV` / `SugirUI-DEV` (`192.168.8.222`) | `C:\Users\minhduc\Desktop\emerge\deployment\staging\_SUGIR-ALL-BUILD-AND-DEPLOY.ps1` (Option 1: DEV) |
| `staging` | `SugirApi` / `SugirUI` (`192.168.8.222`) | `C:\Users\minhduc\Desktop\emerge\deployment\staging\_SUGIR-ALL-BUILD-AND-DEPLOY.ps1` (Option 2: STAGING) |
| `prod` | `SugirAPI` / `SugirUI` / `SugirMailFetcher` (`52.56.146.47`) | `C:\Users\minhduc\Desktop\emerge\deployment\prod\sugir\_SUGIR-ALL-BUILD-AND-BACKUP-PROD.ps1` |

## Supported Components (`/deploy sg <env> [component]`)

| Component | Behavior |
|---|---|
| `all` *(default)* | Backend API + Frontend Web (choice `1`) |
| `api` / `be` | Backend API only (choice `2`) |
| `web` / `fe` | Frontend Web only (choice `3`) |
| `mailfetcher` / `mf` | Mail Fetcher Windows service only (choice `4`) |

## Notes
- Always run `precheck.ps1 -Project sg -Env <env>` before deploying to inspect current Git branch and uncommitted changes (`git status --short`).
- `prod` script switches to `master` and deploys over SSH with automatic backup — always confirm with the user and pass `-ForceProd`.
- Recommended cleanup: migrate hardcoded SSH credentials in `_SUGIR-ALL-BUILD-AND-BACKUP-PROD.ps1` to read from `C:\Users\minhduc\Desktop\emerge\agents\deployment\.env`.
