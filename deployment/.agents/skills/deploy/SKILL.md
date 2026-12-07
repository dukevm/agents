---
name: deploy
description: >-
  Deploy Emerge (em) or Sugir (sg) to dev, staging, or prod with optional
  component targeting (all, be/api, fe/web, mailfetcher, public-api, xero).
  Use when the user asks to deploy Emerge or Sugir, invokes "/deploy em|sg
  dev|staging|prod [component]", or wants a pre-deploy check / dry-run plan.
---

# Deploy Skill (`/deploy em|sg dev|staging|prod [component]`)

Orchestrates deployments for **Emerge (`em`)** and **Sugir (`sg`)** from `C:\Users\minhduc\Desktop\emerge\agents\deployment\`.

## Invocation Syntax

```text
/deploy <project> <env> [component]
```

- **`<project>`**:
  - `em` — Emerge (`C:\Users\minhduc\Desktop\emerge\repos`, TFS)
  - `sg` — Sugir (`C:\Users\minhduc\Desktop\emerge\sugir`, Git)
- **`<env>`**: `dev` | `staging` | `prod`
- **`[component]`** *(optional, defaults to `all`)*:
  - Emerge (`em`): `all` (BE + FE), `be` (`api`), `fe` (`web`), `public-api`, `xero`
  - Sugir (`sg`): `all` (API + Web), `api` (`be`), `web` (`fe`), `mailfetcher` (`mf`)

## Procedure

0. **Read [rules.md](../../../rules.md)** and enforce all environment risk tiers, branch checks, and security red-flag blockers before proceeding.

1. **Always run a dry-run + pre-check first:**
   ```powershell
   & "C:\Users\minhduc\Desktop\emerge\agents\deployment\.agents\skills\deploy\scripts\deploy.ps1" -Project <em|sg> -Env <dev|staging|prod> -Component <component> -DryRun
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
   & "C:\Users\minhduc\Desktop\emerge\agents\deployment\.agents\skills\deploy\scripts\deploy.ps1" -Project <em|sg> -Env <dev|staging> -Component <component> -SkipPrecheck

   # prod (ONLY after explicit user confirmation)
   & "C:\Users\minhduc\Desktop\emerge\agents\deployment\.agents\skills\deploy\scripts\deploy.ps1" -Project <em|sg> -Env prod -Component <component> -SkipPrecheck -ForceProd
   ```

## Security & Credentials
- Local overrides & secrets live in `C:\Users\minhduc\Desktop\emerge\agents\deployment\.env` (gitignored).
- **Never** read and print `.env` values into chat or logs.
- Reference docs:
  - [emerge/README.md](../../../emerge/README.md)
  - [sugir/README.md](../../../sugir/README.md)
