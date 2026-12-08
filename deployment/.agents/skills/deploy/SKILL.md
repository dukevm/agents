---
name: deploy
description: >-
  Usage: /deploy [em|sg] [dev|staging|prod] [all|be|fe|api|web|mailfetcher|hotfix]
  — or type bare /deploy for an interactive menu. Deploys Emerge (em) or Sugir (sg)
  with pre-check, auto-pull, and prod safety gates.
---

# Deploy Skill (`/deploy em|sg dev|staging|prod [component]`)

Orchestrates deployments for **Emerge (`em`)** and **Sugir (`sg`)** from the `deployment/` folder of the `agents` repository.

## Invocation Syntax

```text
/deploy <project> <env> [component]
```

- **`<project>`**:
  - `em` — Emerge (`$env:EMERGE_REPOS_ROOT`, default `%USERPROFILE%\Desktop\emerge\repos`, TFS)
  - `sg` — Sugir (`$env:SUGIR_REPO_ROOT`, default `%USERPROFILE%\Desktop\emerge\sugir`, Git)
- **`<env>`**: `dev` | `staging` | `prod`
- **`[component]`** *(optional, defaults to `all`)*:
  - Emerge (`em`): `all` (BE + FE), `be` (`api`), `fe` (`web`), `hotfix` (prod changeset-based staging + remote backup pull, pass `-Changesets 19863,19864`)
  - Sugir (`sg`): `all` (API + Web), `api` (`be`), `web` (`fe`), `mailfetcher` (`mf`)

## Help Command (`-h` / `--help`)

If the user runs `/deploy -h`, `/deploy --help`, or `/deploy help`, **immediately print the full list of commands and flags** (you can run `deploy.ps1 -h` or render the table directly) and stop — do not open the interactive menu or run any deploy.

## Interactive Menu (When Arguments Are Missing)

If the user types bare `/deploy`, `/deploy ?`, or omits `<project>` / `<env>` / `<component>`, **immediately use `ask_question`** to show a clickable menu for only the missing choices:
- **Project:** `Emerge (em)` | `Sugir (sg)`
- **Environment:** `dev` | `staging` | `prod`
- **Component:**
  - For Emerge (`em`): `be (Fast bin/ only)` | `fe (Fast app code)` | `all (BE + FE)` | `hotfix (Prod changesets + remote backup)`
  - For Sugir (`sg`): `api` | `web` | `all (API + Web)` | `mailfetcher`
- If `em` + `prod` + `hotfix` is chosen and no changeset IDs were provided, ask the user for the TFS changeset ID(s) (e.g. `19863,19864`).

## Procedure

0. **Read [rules.md](../../../rules.md)** and enforce all environment risk tiers, branch checks, and security red-flag blockers before proceeding.

1. **Always run a dry-run + pre-check first** (using `./scripts/deploy.ps1` relative to this skill directory):
   ```powershell
   & "<skill-dir>\scripts\deploy.ps1" -Project <em|sg> -Env <dev|staging|prod> -Component <component> -DryRun
   ```
   - This loads `.env` (without printing secret values), runs `precheck.ps1` (`tf status .` for Emerge or `git status` for Sugir), and prints the exact target branch, component, and underlying script.

2. **Review pending/uncommitted changes with the user:**
   - If there are unexpected pending changes (or wrong branch), stop and ask the user before proceeding.

3. **Confirm before executing:**
   - For **`dev` / `staging`**: no backup needed — if the user explicitly requested the deploy and the branch/pre-check looks right, execute directly without `-DryRun` (`deploy.ps1` automatically pulls latest code before building; Emerge BE deploys `Release` `bin/` only).
   - For **`prod`**: **ALWAYS** show the dry-run plan and backup confirmation, and get explicit user confirmation before re-running with `-ForceProd` (`deploy.ps1` automatically pulls latest code before building).

4. **Execute the deployment:**
   ```powershell
   # dev / staging
   & "<skill-dir>\scripts\deploy.ps1" -Project <em|sg> -Env <dev|staging> -Component <component> -SkipPrecheck

   # prod (ONLY after explicit user confirmation)
   & "<skill-dir>\scripts\deploy.ps1" -Project <em|sg> -Env prod -Component <component> -SkipPrecheck -ForceProd
   ```

## Security & Credentials
- Local overrides & secrets live in `deployment/.env` (gitignored, resolved automatically by `load-env.ps1`).
- **Never** read and print `.env` values into chat or logs.
- Reference docs:
  - [emerge/README.md](../../../emerge/README.md)
  - [sugir/README.md](../../../sugir/README.md)
