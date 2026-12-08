<#
.SYNOPSIS
    Unified non-interactive deployment dispatcher for Emerge (em) and Sugir (sg).
.EXAMPLE
    .\deploy.ps1 -Project em -Env staging -Component be -DryRun
    .\deploy.ps1 -Project em -Env staging -Component be
    .\deploy.ps1 -Project sg -Env dev -Component api
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [ValidateSet('', 'em', 'sg')]
    [string]$Project = '',

    [ValidateSet('', 'dev', 'staging', 'prod')]
    [string]$Env = '',

    [ValidateSet('all', 'be', 'fe', 'api', 'web', 'mailfetcher', 'mf', 'public-api', 'xero', 'hotfix')]
    [string]$Component = 'all',

    [string]$Branch = "",
    [string[]]$Changesets = @(),
    [string[]]$Regions = @("asia", "china", "eu"),

    [switch]$BackupBE,
    [switch]$FullBE,
    [switch]$FullFE,
    [switch]$SkipPrecheck,
    [switch]$SkipPull,
    [switch]$SkipRemoteBackup,
    [switch]$DryRun,
    [switch]$ForceProd,

    [Alias('h')]
    [switch]$Help,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs = @()
)

$ErrorActionPreference = "Stop"

function Show-DeployHelp {
    Write-Host @"

====================================================================
  Emerge & Sugir Deployment CLI — Command & Flag Reference
====================================================================

USAGE (PowerShell):
  .\deploy.ps1 -Project <em|sg> -Env <dev|staging|prod> [-Component <comp>] [flags]
  .\deploy.ps1 -h | --help

USAGE (Antigravity /deploy):
  /deploy                                     Interactive clickable menu
  /deploy -h | --help                         Show this command list
  /deploy em dev [all|be|fe]                  Deploy Emerge-DEV (Fast BE/FE)
  /deploy em staging [all|be|fe]              Deploy latest Emerge-Release-*
  /deploy em prod hotfix <cs1,cs2>            Stage BE/FE + pull ASIA/CHINA/EU backups
  /deploy sg dev [all|api|web|mailfetcher]    Deploy Sugir to DEV
  /deploy sg staging [all|api|web|mailfetcher] Deploy Sugir to STAGING
  /deploy sg prod [all|api|web|mailfetcher]   Pack Sugir PROD (requires confirmation)

FLAGS:
  -Project <em|sg>         Target project: em (Emerge) or sg (Sugir)
  -Env <dev|staging|prod>  Target environment
  -Component <name>        em: all (default), be, fe, hotfix
                           sg: all (default), api, web, mailfetcher (mf)
  -Branch <name>           Override Emerge branch (e.g. Emerge-Release-14.3)
  -Changesets <ids>        Comma-separated TFS changeset IDs for hotfix (e.g. 19863,19864)
  -Regions <list>          Prod backup regions for hotfix (default: asia,china,eu)
  -DryRun                  Run pre-check + show plan only (no pull, build, or deploy)
  -FullBE                  Force NuGet restore + full bin/ (with .pdb) on Emerge dev/staging
  -FullFE                  Force npm install + static vendor/media on Emerge dev/staging
  -BackupBE                Enable remote BE backup on Emerge staging
  -SkipPrecheck            Skip TFS/Git status pre-check
  -SkipPull                Skip automatic tf get / git pull before build
  -SkipRemoteBackup        Skip pulling live backups from ASIA/CHINA/EU during hotfix
  -ForceProd               Required confirmation switch for prod deploys
  -h, --help, -Help        Show this help message

EXAMPLES:
  & `$deploy -Project em -Env dev -Component be
  & `$deploy -Project em -Env staging -Component fe
  & `$deploy -Project em -Env staging -Component be -FullBE
  & `$deploy -Project sg -Env staging -Component api
  & `$deploy -Project em -Env prod -Component hotfix -Changesets 19863,19864 -DryRun
  & `$deploy -Project em -Env prod -Component hotfix -Changesets 19863,19864
"@ -ForegroundColor Cyan
}

if ($Help -or ($ExtraArgs | Where-Object { $_ -in @('-h', '--help', 'help', '/?') })) {
    Show-DeployHelp
    exit 0
}

if ([string]::IsNullOrWhiteSpace($Project) -or [string]::IsNullOrWhiteSpace($Env)) {
    Write-Host "ERROR: -Project <em|sg> and -Env <dev|staging|prod> are required. Run with -h or --help for usage." -ForegroundColor Red
    exit 1
}

# 1. Load .env
$loadEnvScript = Join-Path $PSScriptRoot "load-env.ps1"
if (Test-Path $loadEnvScript) {
    . $loadEnvScript
}

$deployHubRoot   = (Resolve-Path (Join-Path $PSScriptRoot "..\..\..\..")).Path
$emergeReposRoot = if ($env:EMERGE_REPOS_ROOT) { $env:EMERGE_REPOS_ROOT } else { Join-Path $env:USERPROFILE "Desktop\emerge\repos" }
$sugirRepoRoot   = if ($env:SUGIR_REPO_ROOT) { $env:SUGIR_REPO_ROOT } else { Join-Path $env:USERPROFILE "Desktop\emerge\sugir" }

function Resolve-TfExe {
    $cmd = Get-Command tf -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $fallback = "C:\Program Files\Microsoft Visual Studio\18\Insiders\Common7\IDE\CommonExtensions\Microsoft\TeamFoundation\Team Explorer\TF.exe"
    if (Test-Path $fallback) { return $fallback }
    throw "TF.exe not found on PATH or at default Visual Studio location."
}

function Get-EmergeReleaseBranches([string]$ReposRoot) {
    return @(Get-ChildItem -Path $ReposRoot -Directory -Filter "Emerge-Release*" -ErrorAction SilentlyContinue |
        Sort-Object {
            if ($_.Name -match '^Emerge-Release-(\d+)\.(\d+)') {
                [version]"$($Matches[1]).$($Matches[2])"
            } else {
                [version]"0.0"
            }
        } -Descending)
}

function Set-EnvKey([string]$EnvFilePath, [string]$Key, [string]$Value) {
    if (-not (Test-Path $EnvFilePath)) { return }
    $lines = @(Get-Content -Path $EnvFilePath -Encoding UTF8)
    $updated = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^\s*$([regex]::Escape($Key))\s*=") {
            $lines[$i] = "$Key=$Value"
            $updated = $true
            break
        }
    }
    if (-not $updated) {
        $lines += "$Key=$Value"
    }
    Set-Content -Path $EnvFilePath -Value $lines -Encoding UTF8
}

# 2. Run precheck unless skipped
if (-not $SkipPrecheck) {
    $precheckScript = Join-Path $PSScriptRoot "precheck.ps1"
    $preArgs = @{ Project = $Project; Env = $Env }
    if ($Branch) { $preArgs['Branch'] = $Branch }
    & $precheckScript @preArgs
}

# 3. Resolve target standalone script & arguments
$targetScript = ""
$targetArgs = @{}
$resolvedBranch = $Branch
$resolvedBranchPath = ""

if ($Project -eq 'em') {
    $releaseDirs = Get-EmergeReleaseBranches $emergeReposRoot
    $latestRelease = if ($releaseDirs.Count -gt 0) { $releaseDirs[0].Name } else { $null }

    if ($Env -ne 'dev' -and $releaseDirs.Count -gt 0) {
        Write-Host "`nAvailable Emerge release branches:" -ForegroundColor DarkCyan
        foreach ($d in $releaseDirs) {
            $mark = if ($d.Name -eq $latestRelease) { " (latest)" } else { "" }
            Write-Host "  - $($d.Name)$mark"
        }
    }

    if ([string]::IsNullOrWhiteSpace($resolvedBranch)) {
        if ($Env -eq 'dev') {
            $resolvedBranch = if ($env:EMERGE_DEV_BRANCH) { $env:EMERGE_DEV_BRANCH } else { "Emerge-DEV" }
        } else {
            $resolvedBranch = if ($env:EMERGE_RELEASE_BRANCH) { $env:EMERGE_RELEASE_BRANCH } else { $latestRelease }
            if ($latestRelease -and $resolvedBranch -ne $latestRelease) {
                Write-Host "[NOTE] Newer release folder available: $latestRelease (pass -Branch $latestRelease to switch)." -ForegroundColor Yellow
            }
        }
    }
    $resolvedBranchPath = Join-Path $emergeReposRoot $resolvedBranch

    if ($Component -eq 'hotfix') {
        if ($Changesets.Count -eq 0) {
            throw "Hotfix requires -Changesets (e.g. -Changesets 19863,19864)."
        }
        $targetScript = Join-Path $deployHubRoot "emerge\deploy-emerge-hotfix.ps1"
        $targetArgs = @{
            Changesets = $Changesets
            Branch     = $resolvedBranch
            Regions    = $Regions
        }
        if ($SkipPull)         { $targetArgs['SkipPull']         = $true }
        if ($SkipRemoteBackup) { $targetArgs['SkipRemoteBackup'] = $true }
        if ($DryRun)           { $targetArgs['DryRun']           = $true }
    } elseif ($Component -in @('public-api', 'xero')) {
        throw "Component '$Component' does not have a standalone script yet. Supported Emerge components: all, be, fe."
    } else {
        $targetScript = Join-Path $deployHubRoot "emerge\deploy-emerge.ps1"
        $targetArgs = @{
            Env       = $Env
            Component = $Component
            RepoRoot  = $resolvedBranchPath
        }
        if ($BackupBE) { $targetArgs['BackupBE'] = $true }
        if ($FullBE)   { $targetArgs['FullBE']   = $true }
        if ($FullFE)   { $targetArgs['FullFE']   = $true }
    }
}
elseif ($Project -eq 'sg') {
    $targetScript = Join-Path $deployHubRoot "sugir\deploy-sugir.ps1"
    $targetArgs = @{
        Env       = $Env
        Component = $Component
    }
}

if (-not (Test-Path $targetScript)) {
    throw "Target deployment script not found: $targetScript"
}

# 4. Print Deployment Plan
Write-Host ""
Write-Host "=== DEPLOYMENT PLAN ===" -ForegroundColor Magenta
Write-Host "Project    : $Project"
Write-Host "Environment: $Env"
Write-Host "Component  : $Component"
if ($resolvedBranch) {
    Write-Host "Branch     : $resolvedBranch"
}
Write-Host "Script     : $targetScript"
Write-Host "Pull Latest: $(if ($SkipPull) { 'SKIPPED' } else { 'YES (before build)' })"

if ($DryRun) {
    if ($Project -eq 'em' -and $Component -eq 'hotfix') {
        & $targetScript @targetArgs
        exit $LASTEXITCODE
    }
    Write-Host "`n[DRY-RUN] No changes executed." -ForegroundColor Yellow
    exit 0
}

# 5. Production Guardrail (hotfix is read-only on prod servers — stages locally + pulls backups only)
if ($Env -eq 'prod' -and $Component -ne 'hotfix' -and -not $ForceProd) {
    Write-Host "`n[BLOCKED] Production deployment requires explicit confirmation (-ForceProd)." -ForegroundColor Red
    exit 2
}

# 6. Always pull latest code before build (hotfix handles its own tf get)
if (-not $SkipPull -and $Component -ne 'hotfix') {
    Write-Host "`n=== PULLING LATEST CODE ===" -ForegroundColor Cyan
    if ($Project -eq 'em') {
        $tf = Resolve-TfExe
        Push-Location $resolvedBranchPath
        try {
            & $tf get . /recursive /noprompt
            if ($LASTEXITCODE -ne 0) { throw "tf get failed with exit code $LASTEXITCODE" }
        } finally {
            Pop-Location
        }
    } elseif ($Project -eq 'sg') {
        Push-Location $sugirRepoRoot
        try {
            git pull
            if ($LASTEXITCODE -ne 0) { throw "git pull failed with exit code $LASTEXITCODE" }
        } finally {
            Pop-Location
        }
    }
}

# 7. Execute standalone script directly (non-interactive)
Write-Host "`n=== EXECUTING DEPLOYMENT ===" -ForegroundColor Green
& $targetScript @targetArgs
if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) {
    throw "Deployment script exited with code $LASTEXITCODE"
}

# 8. Persist deployed Emerge release branch to deployment\.env only if unset or changed (e.g. new Emerge-Release-14.5)
if ($Project -eq 'em' -and $Env -in @('staging', 'prod') -and $resolvedBranch -like 'Emerge-Release*' -and $env:EMERGE_RELEASE_BRANCH -ne $resolvedBranch) {
    $envFilePath = Join-Path $deployHubRoot ".env"
    Set-EnvKey -EnvFilePath $envFilePath -Key "EMERGE_RELEASE_BRANCH" -Value $resolvedBranch
    Write-Host "[env] Saved EMERGE_RELEASE_BRANCH=$resolvedBranch to $envFilePath" -ForegroundColor DarkGray
}

Write-Host "`n=== DEPLOYMENT FINISHED ===" -ForegroundColor Green
