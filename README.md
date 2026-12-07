# Emerge & Sugir Engineering Agent Hub

A modular workspace of AI agent rules, skills, and standalone automation scripts for **Emerge** (TFS) and **Sugir** (Git) engineering workflows — starting with hands-off multi-environment deployment (`dev`/`staging`/`prod`) and expanding to Discord/ops integrations, QC checks, and automated testing.

---

## Repository Structure

```text
agents/
├── setup.ps1                                      # One-command onboarding wizard (.env + global skill)
├── AGENTS.md                                      # Top-level agent instructions
├── README.md                                      # User guide (this file)
├── .gitignore                                     # Blocks .env, credentials, logs, _build/, *.rar
├── deployment/
│   ├── AGENTS.md                                  # Deployment workspace overview
│   ├── rules.md                                   # Mandatory deployment rules
│   ├── .env.example                               # Config & credentials template
│   ├── emerge/
│   │   ├── README.md                              # Emerge branch/component reference
│   │   ├── deploy-emerge.ps1                      # Standalone non-interactive Emerge pipeline
│   │   └── deploy-emerge-hotfix.ps1               # Prod hotfix packager + remote backup puller
│   ├── sugir/
│   │   ├── README.md                              # Sugir component reference
│   │   └── deploy-sugir.ps1                       # Standalone non-interactive Sugir pipeline
│   └── .agents/skills/deploy/
│       ├── SKILL.md                               # /deploy skill instructions
│       └── scripts/
│           ├── load-env.ps1                       # Loads .env into process env (hidden values)
│           ├── precheck.ps1                       # TFS / Git status & recent history check
│           └── deploy.ps1                         # Unified dispatcher (precheck -> pull -> deploy)
└── discord/
    └── README.md                                  # Discord / notification workflows (upcoming)
```

---

## 1. One-Time Setup (New Machine / Teammate)

### A. Clone & Run the Setup Wizard
```powershell
git clone https://github.com/dukevm/agents.git
cd agents
.\setup.ps1
```
`setup.ps1` will:
- Prompt for your local repo paths (`EMERGE_REPOS_ROOT`, `SUGIR_REPO_ROOT`), server IPs, and masked passwords, then write `deployment/.env` (gitignored).
- Check required CLI tools (`git`, `tf`, `dotnet`, `npm`, WinRAR).
- Optionally register the global `/deploy` skill in Antigravity (`~/.gemini/config/skills/deploy/`) and/or Claude Code (`~/.claude/commands/deploy.md`) so `/deploy` works from **any workspace**.

*(You can re-run `.\setup.ps1` anytime to update a single value — press `Enter` to keep existing settings.)*

### B. TFS CLI (`tf.exe`) for Emerge
1. Ensure Visual Studio Team Explorer's folder is on your Windows User `PATH` so `tf` works in any terminal.
2. Store your TFS Windows credential once (persists across reboots):
   ```powershell
   cmdkey /add:192.168.8.222 /user:"<YOUR_TFS_USERNAME>" /pass
   ```
   *(Must use `/add:`, not `/generic:`.)*

---

## 2. Using `/deploy` with Antigravity (Recommended)

The `deploy` skill is registered globally (`~/.gemini/config/skills/deploy/SKILL.md`), so you can run it from **any workspace**:

```text
/deploy <project> <env> [component]
```

| Command | What It Does |
|---|---|
| `/deploy em dev` | Pulls latest `Emerge-DEV`, builds BE (`Release`, `bin/` only) + FE, deploys to DEV |
| `/deploy em dev be` | Pulls latest `Emerge-DEV`, builds BE (`Release`, `bin/` only), deploys to `DEV-EmergeApi` |
| `/deploy em staging be` | Pulls latest `Emerge-Release-*` (e.g. `14.4`), builds BE (`Release`, `bin/` only), deploys to `EmergeApi` |
| `/deploy em staging fe` | Pulls latest `Emerge-Release-*`, builds FE, deploys to `EmergeWeb` |
| `/deploy em staging` | Full Emerge BE + FE deploy to Staging |
| `/deploy sg dev api` | Pulls latest `sugir`, builds API, deploys to `SugirApi-DEV` |
| `/deploy sg staging` | Pulls latest `sugir`, builds API + Web, deploys to Staging |
| `/deploy sg staging mailfetcher` | Pulls latest `sugir`, builds & restarts `SugirMailFetcher` service |
| `/deploy em prod hotfix 19863,19864` | Inspects TFS changesets, builds changed BE `.dll`/`.pdb` + stages changed FE files into `deployment\emerge\_hotfix\yyyyMMdd\`, pulls live backups from ASIA/CHINA/EU, then **stops for manual review & upload** |
| `/deploy em prod` / `/deploy sg prod` | Runs pre-check + dry-run and **pauses for explicit confirmation** before packing/deploying |

---

## 3. Running Directly from PowerShell

You can also invoke `deploy.ps1` directly without an agent:

```powershell
# From the root of this repo (or replace with your local path, e.g. $env:USERPROFILE\Desktop\emerge\agents\...)
$deploy = ".\deployment\.agents\skills\deploy\scripts\deploy.ps1"

# Dry-run (pre-check + plan only, no build or deploy)
& $deploy -Project em -Env staging -Component be -DryRun

# Real deploy (pre-check -> pull latest -> build -> deploy)
& $deploy -Project em -Env staging -Component be

# Deploy a specific Emerge branch override
& $deploy -Project em -Env staging -Component be -Branch "Emerge-Release-14.3"

# Emerge Production Hotfix (dry-run preview from one or multiple TFS changesets)
& $deploy -Project em -Env prod -Component hotfix -Changesets 19863,19864 -DryRun

# Emerge Production Hotfix (stage BE/FE + pull live backups from ASIA/CHINA/EU -> stops for manual upload)
& $deploy -Project em -Env prod -Component hotfix -Changesets 19863,19864

# Sugir staging API + Web
& $deploy -Project sg -Env staging -Component all

# Production (requires -ForceProd)
& $deploy -Project sg -Env prod -Component all -ForceProd
```

### Useful Flags
| Flag | Description |
|---|---|
| `-DryRun` | Shows branch, pending changes, and target script without pulling or deploying |
| `-Branch <name>` | Overrides auto-detected Emerge branch (`Emerge-DEV` or latest `Emerge-Release-*`) |
| `-SkipPull` | Skips `tf get` / `git pull` (use only when intentionally testing local unpushed code) |
| `-SkipPrecheck` | Skips `precheck.ps1` |
| `-BackupBE` | Enables remote BE backup on Emerge staging |
| `-FullBE` | Forces full Emerge BE deploy (NuGet restore + full `bin/` including `.pdb`) on `dev`/`staging` |
| `-FullFE` | Forces full Emerge FE deploy (`npm install` + static vendor/media folders) on `dev`/`staging` |
| `-Changesets <ids>` | Comma-separated TFS changeset IDs for `em prod hotfix` (e.g. `19863,19864`) |
| `-Regions <list>` | Prod regions for hotfix backup pull (default: `asia,china,eu`) |
| `-SkipRemoteBackup` | Skips pulling live backups from prod servers during hotfix staging |
| `-ForceProd` | Required safety switch for `prod` deployments |

---

## 4. Key Rules Enforced (`deployment/rules.md`)

1. **Always pull latest code before build** (`tf get . /recursive /noprompt` for Emerge, `git pull` for Sugir).
2. **Emerge BE (`dev`/`staging`)** builds in `Release` mode and deploys **only the `bin/` folder**.
3. **`dev` & `staging`** do not take backups by default; **`prod`** always requires explicit confirmation.
4. **Never commit or print secrets** from `.env` or `*deploypwd*.txt`.
5. **`/deploy` never runs** `tf checkin`, `tf undo`, `git commit`, or `git push` automatically.

---

## 5. Planned Domains

- `discord/` — Deploy notifications (post start/success/failure + changeset/commit to Discord webhook) & bot triggers
- `qc/` — Automated QC checks & pre-release verification reports
- `test/` — Smoke tests & API/UI automated test runners after deploy
