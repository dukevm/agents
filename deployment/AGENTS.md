# Deployment Agent Workspace

This folder centralizes deployment orchestration, rules, and skills for **Emerge (`em`)** and **Sugir (`sg`)**.

## Folder Structure

```text
<AGENTS_ROOT>\deployment\
├── AGENTS.md                          # Workspace overview & folder map (this file)
├── rules.md                           # Mandatory deployment safety & security rules
├── .gitignore                         # Excludes .env, logs, and build artifacts
├── .env.example                       # Template of required config & credential keys
├── .env                               # Local-only secrets (NEVER commit or print)
├── emerge/
│   └── README.md                      # Emerge (TFS) branches, components & script map
├── sugir/
│   └── README.md                      # Sugir (Git) branches, components & script map
└── .agents/
    └── skills/
        └── deploy/
            ├── SKILL.md               # /deploy em|sg dev|staging|prod [component]
            └── scripts/
                ├── load-env.ps1       # Loads .env into process env (redacted)
                ├── precheck.ps1       # Checks TFS / Git pending changes & branch
                └── deploy.ps1         # Unified deploy dispatcher & dry-run planner
```

## Projects Overview

| Alias | Project | Source Path | VCS | Branches |
|---|---|---|---|---|
| `em` | **Emerge** | `%USERPROFILE%\Desktop\emerge\repos` (configurable in `.env`) | TFS (`tf.exe`) | `Emerge-DEV` (dev), `Emerge-Release-*` (release, latest e.g. `Emerge-Release-14.4`) |
| `sg` | **Sugir** | `%USERPROFILE%\Desktop\emerge\sugir` (configurable in `.env`) | Git (`git`) | Feature/dev branches, `master` (prod) |

Standalone PowerShell pipelines live in `emerge/deploy-emerge.ps1` and `sugir/deploy-sugir.ps1`. Run `.\setup.ps1` at the repo root to configure `.env` on a new machine.

## Mandatory Safety Rules

**Read and enforce [rules.md](./rules.md) before EVERY deployment.** Key non-negotiables:

1. **Always run pre-check first:** Before any deployment, run `precheck.ps1` to verify the target branch and inspect pending/uncommitted changes (`tf status .` for Emerge, `git status` for Sugir).
2. **Never expose secrets:**
   - Never print, echo, log, or paste values from `.env`, `staging-deploypwd.txt`, `deploypwd.txt`, or hardcoded script passwords into chat or logs.
   - Only `.env.example` (with blank secret values) may be committed or shared.
3. **Production guardrail:**
   - **Never** execute a `prod` deployment without explicit user confirmation after showing the exact dry-run plan (project, branch, pending changes, target server/script, and backup status).
   - `deploy.ps1` requires `-ForceProd` for `prod` targets.
4. **Always dry-run first when unsure:** Run `deploy.ps1 ... -DryRun` to show the exact target branch, component, and underlying script before executing.
5. **TFS scoping:** When checking Emerge status via `tf.exe`, always scope to the specific branch folder (`.`) with `/recursive /format:brief /noprompt`.
