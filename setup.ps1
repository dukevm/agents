<#
.SYNOPSIS
    Interactive onboarding wizard for the Emerge & Sugir Agent Hub.
    Generates deployment\.env, checks required CLI tools, and optionally
    registers the global /deploy skill for Antigravity and Claude Code.
.EXAMPLE
    .\setup.ps1
#>
$ErrorActionPreference = "Stop"

$agentsRoot = $PSScriptRoot
$deployRoot = Join-Path $agentsRoot "deployment"
$envFile    = Join-Path $deployRoot ".env"

Write-Host ""
Write-Host "==============================================" -ForegroundColor Cyan
Write-Host "  Emerge & Sugir Agent Hub - Local Setup" -ForegroundColor Cyan
Write-Host "==============================================" -ForegroundColor Cyan
Write-Host "Agents root: $agentsRoot" -ForegroundColor DarkGray
Write-Host ""

# Load existing .env values as defaults if re-running setup
$existing = @{}
if (Test-Path $envFile) {
    Write-Host "Found existing deployment\.env - press ENTER on any prompt to keep current value." -ForegroundColor Yellow
    foreach ($rawLine in (Get-Content -Path $envFile -Encoding UTF8)) {
        $line = $rawLine.Trim()
        if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith('#')) { continue }
        $eq = $line.IndexOf('=')
        if ($eq -lt 1) { continue }
        $k = $line.Substring(0, $eq).Trim()
        $v = $line.Substring($eq + 1).Trim()
        $existing[$k] = $v
    }
}

function Prompt-Value {
    param(
        [string]$Label,
        [string]$Key,
        [string]$FallbackDefault
    )
    $default = if ($existing.ContainsKey($Key) -and -not [string]::IsNullOrWhiteSpace($existing[$Key])) {
        $existing[$Key]
    } else {
        $FallbackDefault
    }
    $hint = if ($default) { " [$default]" } else { " (optional)" }
    $val = (Read-Host "$Label$hint").Trim()
    if ([string]::IsNullOrWhiteSpace($val)) { return $default }
    return $val
}

function Prompt-Secret {
    param(
        [string]$Label,
        [string]$Key
    )
    $hasExisting = ($existing.ContainsKey($Key) -and -not [string]::IsNullOrWhiteSpace($existing[$Key]))
    $hint = if ($hasExisting) { " [saved - press ENTER to keep]" } else { " (leave blank to skip)" }
    $sec = Read-Host "$Label$hint" -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try {
        $plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
    if ([string]::IsNullOrWhiteSpace($plain) -and $hasExisting) {
        return $existing[$Key]
    }
    return $plain
}

function Warn-IfMissingPath([string]$Path, [string]$Name) {
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if ($expanded -and -not (Test-Path $expanded)) {
        Write-Host "  [WARN] $Name not found at: $expanded (you can update it later in deployment\.env)" -ForegroundColor Yellow
    }
}

# ── 1. Local Paths ───────────────────────────────────────────────────────────
Write-Host "`n--- 1. Local Workspace Paths ---" -ForegroundColor Magenta
$emergeReposRoot = Prompt-Value "Emerge TFS repos root" "EMERGE_REPOS_ROOT" "%USERPROFILE%\Desktop\emerge\repos"
Warn-IfMissingPath $emergeReposRoot "Emerge repos folder"

$sugirRepoRoot = Prompt-Value "Sugir Git repo root" "SUGIR_REPO_ROOT" "%USERPROFILE%\Desktop\emerge\sugir"
Warn-IfMissingPath $sugirRepoRoot "Sugir repo folder"

$winrarPath = Prompt-Value "WinRAR rar.exe path" "WINRAR_PATH" "C:\Program Files\WinRAR\rar.exe"
Warn-IfMissingPath $winrarPath "WinRAR"

# ── 2. Emerge Config ─────────────────────────────────────────────────────────
Write-Host "`n--- 2. Emerge (em) Config ---" -ForegroundColor Magenta
$emergeDevBranch = Prompt-Value "Emerge dev branch folder" "EMERGE_DEV_BRANCH" "Emerge-DEV"

# Discover Emerge-Release* folders under EMERGE_REPOS_ROOT
$expandedReposRoot = [Environment]::ExpandEnvironmentVariables($emergeReposRoot)
$releaseDirs = @()
if (Test-Path $expandedReposRoot) {
    $releaseDirs = @(Get-ChildItem -Path $expandedReposRoot -Directory -Filter "Emerge-Release*" -ErrorAction SilentlyContinue |
        Sort-Object {
            if ($_.Name -match '^Emerge-Release-(\d+)\.(\d+)') { [version]"$($Matches[1]).$($Matches[2])" } else { [version]"0.0" }
        } -Descending)
}

if ($releaseDirs.Count -gt 0) {
    Write-Host "Found Emerge release branches in ${expandedReposRoot}:" -ForegroundColor Cyan
    for ($i = 0; $i -lt $releaseDirs.Count; $i++) {
        $tag = if ($i -eq 0) { " (latest)" } else { "" }
        Write-Host "  [$($i + 1)] $($releaseDirs[$i].Name)$tag"
    }
    $suggestedRelease = $releaseDirs[0].Name
    $rawRelease = (Read-Host "Select Emerge release branch [1-$($releaseDirs.Count)] or type name [$suggestedRelease]").Trim()
    if ([string]::IsNullOrWhiteSpace($rawRelease)) {
        $emergeReleaseBranch = $suggestedRelease
    } elseif ($rawRelease -match '^\d+$' -and [int]$rawRelease -ge 1 -and [int]$rawRelease -le $releaseDirs.Count) {
        $emergeReleaseBranch = $releaseDirs[[int]$rawRelease - 1].Name
    } else {
        $emergeReleaseBranch = $rawRelease
    }
} else {
    $emergeReleaseBranch = Prompt-Value "Emerge release branch (e.g. Emerge-Release-14.4)" "EMERGE_RELEASE_BRANCH" ""
}

$emergeStagingServer = Prompt-Value "Emerge DEV/Staging server IP" "EMERGE_STAGING_SERVER" "192.168.8.222"
$emergeProdAsiaIp    = Prompt-Value "Emerge Prod ASIA IP" "EMERGE_PROD_ASIA_IP" "18.140.107.229"
$emergeProdEuIp      = Prompt-Value "Emerge Prod EU IP" "EMERGE_PROD_EU_IP" "52.56.146.47"
$emergeProdChinaIp   = Prompt-Value "Emerge Prod CHINA IP" "EMERGE_PROD_CHINA_IP" "54.222.155.99"
$emergeDeployUser    = Prompt-Value "Emerge WinRM deploy user" "EMERGE_DEPLOY_USER" "DeployAgent"
$emergeStagingPwd    = Prompt-Secret "Emerge DEV/Staging deploy password" "EMERGE_STAGING_PASSWORD"

# Prod credential stored DPAPI-encrypted in deployment\.prod-cred.xml (never plaintext in .env)
$prodCredFile = Join-Path $deployRoot ".prod-cred.xml"
$hasProdCred  = Test-Path $prodCredFile
$prodHint     = if ($hasProdCred) { " [encrypted file saved - press ENTER to keep]" } else { " (leave blank to skip)" }
$prodSecPwd   = Read-Host "Emerge Prod ($emergeDeployUser) password$prodHint" -AsSecureString
$prodBstr     = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($prodSecPwd)
try { $prodPlainLen = ([Runtime.InteropServices.Marshal]::PtrToStringAuto($prodBstr)).Length } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($prodBstr) }
if ($prodPlainLen -gt 0) {
    $prodCredObj = New-Object System.Management.Automation.PSCredential ($emergeDeployUser, $prodSecPwd)
    $prodCredObj | Export-Clixml -Path $prodCredFile
    Write-Host "  [OK] Saved DPAPI-encrypted prod credential to $prodCredFile" -ForegroundColor Green
}

$emergeRarPwd        = Prompt-Secret "Emerge RAR archive password" "EMERGE_RAR_PASSWORD"

# ── 3. Sugir Config ──────────────────────────────────────────────────────────
Write-Host "`n--- 3. Sugir (sg) Config ---" -ForegroundColor Magenta
$sugirStagingServer  = Prompt-Value "Sugir DEV/Staging server IP" "SUGIR_STAGING_SERVER" $emergeStagingServer
$sugirStagingUser    = Prompt-Value "Sugir DEV/Staging deploy user" "SUGIR_STAGING_USER" $emergeDeployUser
$sugirStagingPwd     = Prompt-Secret "Sugir DEV/Staging password (blank = reuse Emerge password)" "SUGIR_STAGING_PASSWORD"
if ([string]::IsNullOrWhiteSpace($sugirStagingPwd)) { $sugirStagingPwd = $emergeStagingPwd }
$sugirProdServer     = Prompt-Value "Sugir Prod server IP" "SUGIR_PROD_SERVER" "52.56.146.47"
$sugirProdUser       = Prompt-Value "Sugir Prod SSH user" "SUGIR_PROD_USER" "Administrator"
$sugirProdSshPwd     = Prompt-Secret "Sugir Prod SSH password" "SUGIR_PROD_SSH_PASSWORD"
$sugirTurnstileKey   = Prompt-Value "Sugir Cloudflare Turnstile Site Key" "SUGIR_TURNSTILE_SITE_KEY" ""
$sugirRarPwd         = Prompt-Secret "Sugir RAR archive password" "SUGIR_RAR_PASSWORD"

# ── 4. Write deployment\.env ─────────────────────────────────────────────────
$envContent = @"
# Local-only secrets & paths - generated by setup.ps1 (DO NOT COMMIT OR PRINT)
EMERGE_REPOS_ROOT=$emergeReposRoot
SUGIR_REPO_ROOT=$sugirRepoRoot
WINRAR_PATH=$winrarPath

EMERGE_DEV_BRANCH=$emergeDevBranch
EMERGE_RELEASE_BRANCH=$emergeReleaseBranch
EMERGE_STAGING_SERVER=$emergeStagingServer
EMERGE_PROD_ASIA_IP=$emergeProdAsiaIp
EMERGE_PROD_EU_IP=$emergeProdEuIp
EMERGE_PROD_CHINA_IP=$emergeProdChinaIp
EMERGE_DEPLOY_USER=$emergeDeployUser
EMERGE_STAGING_PASSWORD=$emergeStagingPwd
EMERGE_RAR_PASSWORD=$emergeRarPwd

SUGIR_STAGING_SERVER=$sugirStagingServer
SUGIR_STAGING_USER=$sugirStagingUser
SUGIR_STAGING_PASSWORD=$sugirStagingPwd
SUGIR_PROD_SERVER=$sugirProdServer
SUGIR_PROD_USER=$sugirProdUser
SUGIR_PROD_SSH_PASSWORD=$sugirProdSshPwd
SUGIR_TURNSTILE_SITE_KEY=$sugirTurnstileKey
SUGIR_RAR_PASSWORD=$sugirRarPwd
"@

Set-Content -Path $envFile -Value $envContent -Encoding UTF8
Write-Host "`n[OK] Saved $envFile (gitignored)." -ForegroundColor Green

# ── 5. Prerequisite Checks ───────────────────────────────────────────────────
Write-Host "`n--- 4. Checking Required Tools ---" -ForegroundColor Magenta
$tools = @(
    @{ Name = "git";    Cmd = "git" },
    @{ Name = "dotnet"; Cmd = "dotnet" },
    @{ Name = "npm";    Cmd = "npm" },
    @{ Name = "tf";     Cmd = "tf" }
)
foreach ($t in $tools) {
    $found = Get-Command $t.Cmd -ErrorAction SilentlyContinue
    if ($found) {
        Write-Host "  [OK] $($t.Name) -> $($found.Source)" -ForegroundColor Green
    } else {
        Write-Host "  [MISSING] $($t.Name) not found on PATH" -ForegroundColor Yellow
    }
}
$expandedRar = [Environment]::ExpandEnvironmentVariables($winrarPath)
if (Test-Path $expandedRar) {
    Write-Host "  [OK] WinRAR -> $expandedRar" -ForegroundColor Green
} else {
    Write-Host "  [MISSING] WinRAR not found at $expandedRar" -ForegroundColor Yellow
}

# ── 6. Register Global /deploy Skill (Antigravity & optional Claude Code) ────
Write-Host "`n--- 5. Register Global /deploy Skill ---" -ForegroundColor Magenta
$deployScriptPath = Join-Path $deployRoot ".agents\skills\deploy\scripts\deploy.ps1"
$deployUrlRoot    = ($deployRoot -replace '\\', '/')

$regAgy = (Read-Host "Register global /deploy skill for Antigravity (~/.gemini/config/skills/deploy)? [Y/n]").Trim()
if ($regAgy -eq "" -or $regAgy -match '^[yY]') {
    $agySkillDir = Join-Path $env:USERPROFILE ".gemini\config\skills\deploy"
    New-Item -ItemType Directory -Force -Path $agySkillDir | Out-Null
    $agySkillContent = @"
---
name: deploy
description: >-
  Usage: /deploy [em|sg] [dev|staging|prod] [all|be|fe|api|web|mailfetcher|hotfix]
  - or type bare /deploy for an interactive menu. Deploys Emerge (em) or Sugir (sg)
  with pre-check, auto-pull, and prod safety gates.
---

# Deploy Skill (Global Entry Point)

This skill delegates to your local deployment hub at ``$deployRoot``.

Read and follow the full safety rules and skill instructions here:
- [rules.md](file:///$deployUrlRoot/rules.md) **(mandatory - enforce before every deploy)**
- [AGENTS.md](file:///$deployUrlRoot/AGENTS.md)
- [deploy/SKILL.md](file:///$deployUrlRoot/.agents/skills/deploy/SKILL.md)

## Help & Interactive Menu
- If the user runs ``/deploy -h``, ``/deploy --help``, or ``/deploy help``, immediately list all ``/deploy`` commands, components, and flags (or run ``deploy.ps1 -h``) and stop.
- If the user invokes bare ``/deploy`` (or omits project/env/component), immediately call ``ask_question`` with clickable options for Project (``em``/``sg``), Environment (``dev``/``staging``/``prod``), and Component before running anything.

## Quick Command (Always Dry-Run First)
``````powershell
& "$deployScriptPath" -Project <em|sg> -Env <dev|staging|prod> -Component <all|be|fe|api|web|mailfetcher> -DryRun
``````
- Never run ``prod`` (``-ForceProd``) without explicit user confirmation after showing the dry-run plan.
- Never print ``.env`` or password values into chat or logs.
"@
    Set-Content -Path (Join-Path $agySkillDir "SKILL.md") -Value $agySkillContent -Encoding UTF8
    Write-Host "  [OK] Registered Antigravity skill at $agySkillDir\SKILL.md" -ForegroundColor Green
}

$regClaude = (Read-Host "Also register global /deploy command for Claude Code (~/.claude/commands/deploy.md)? [y/N]").Trim()
if ($regClaude -match '^[yY]') {
    $claudeCmdDir = Join-Path $env:USERPROFILE ".claude\commands"
    New-Item -ItemType Directory -Force -Path $claudeCmdDir | Out-Null
    $claudeCmdContent = @"
# /deploy

Read and follow ``$deployRoot\rules.md`` and ``$deployRoot\.agents\skills\deploy\SKILL.md``.

Parse arguments: ``$ARGUMENTS`` as ``<em|sg> <dev|staging|prod> [component]``.

1. Always run dry-run + precheck first:
   ``````powershell
   & "$deployScriptPath" -Project <em|sg> -Env <dev|staging|prod> -Component <component> -DryRun
   ``````
2. For ``dev`` / ``staging``, if the branch and precheck look good, run without ``-DryRun``.
3. For ``prod``, stop and ask for explicit confirmation before passing ``-ForceProd``.
4. Never print ``.env`` or password values.
"@
    Set-Content -Path (Join-Path $claudeCmdDir "deploy.md") -Value $claudeCmdContent -Encoding UTF8
    Write-Host "  [OK] Registered Claude Code command at $claudeCmdDir\deploy.md" -ForegroundColor Green
}

Write-Host "`n==============================================" -ForegroundColor Green
Write-Host "  Setup complete!" -ForegroundColor Green
Write-Host "==============================================" -ForegroundColor Green
Write-Host "Reminder: if using Emerge (TFS), save your TFS credential once:" -ForegroundColor Cyan
Write-Host "  cmdkey /add:$emergeStagingServer /user:`"<YOUR_TFS_USERNAME>`" /pass" -ForegroundColor White
Write-Host "`nTest with a dry-run:" -ForegroundColor Cyan
Write-Host "  & `"$deployScriptPath`" -Project em -Env staging -Component be -DryRun" -ForegroundColor White
Write-Host ""
