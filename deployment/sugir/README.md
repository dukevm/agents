# Sugir (`sg`) Deployment Reference

- **Source Root:** `$env:SUGIR_REPO_ROOT` (default `%USERPROFILE%\Desktop\emerge\sugir`)
- **VCS:** Git (`git`)
- **Components:**
  - `src\Sugir.Api\Sugir.Api.csproj` (`api` / `be`)
  - `src\Sugir.Web` (`web` / `fe`)
  - `src\Sugir.MailFetcher\Sugir.MailFetcher.csproj` (`mailfetcher` / `mf` — IMAP poller Windows service)

## Environment & Script Matrix

| Environment | Target IIS / Service | Primary Script |
|---|---|---|
| `dev` | `SugirApi-DEV` / `SugirUI-DEV` (`192.168.8.222`) | `./deploy-sugir.ps1 -Env dev` |
| `staging` | `SugirApi` / `SugirUI` (`192.168.8.222`) | `./deploy-sugir.ps1 -Env staging` |
| `prod` | `SugirAPI` / `SugirUI` / `SugirMailFetcher` (`52.56.146.47`) | `./deploy-sugir.ps1 -Env prod` (packs RAR; SSH script in `$LEGACY_DEPLOY_ROOT\prod\sugir\`) |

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
- Credentials load from `deployment/.env` first, with automatic fallback to `$LEGACY_DEPLOY_ROOT\staging-deploypwd.txt`.
