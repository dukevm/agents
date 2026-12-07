<#
.SYNOPSIS
    Unified deployment dispatcher for Emerge (em) and Sugir (sg) across dev/staging/prod.
.EXAMPLE
    .\deploy.ps1 -Project em -Env dev -DryRun
    .\deploy.ps1 -Project em -Env staging -Component be
    .\deploy.ps1 -Project sg -Env staging -Component api
    .\deploy.ps1 -Project sg -Env prod -Component all -ForceProd
#>
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('em', 'sg')]
    [string]$Project,

    [Parameter(Mandatory = $true)]
    [ValidateSet('dev', 'staging', 'prod')]
    [string]$Env,

    [ValidateSet('all', 'be', 'fe', 'api', 'web', 'mailfetcher', 'mf', 'public-api', 'xero')]
    [string]$Component = 'all',

    [string]$Branch = "",

    [switch]$BackupBE,
    [switch]$SkipPrecheck,
    [switch]$SkipPull,
    [switch]$DryRun,
    [switch]$ForceProd
)

$ErrorActionPreference = "Stop"

# 1. Load .env
$loadEnvScript = Join-Path $PSScriptRoot "load-env.ps1"
if (Test-Path $loadEnvScript) {
    . $loadEnvScript
}

$legacyRoot = if ($env:LEGACY_DEPLOY_ROOT) { $env:LEGACY_DEPLOY_ROOT } else { "C:\Users\minhduc\Desktop\emerge\deployment" }
$emergeReposRoot = if ($env:EMERGE_REPOS_ROOT) { $env:EMERGE_REPOS_ROOT } else { "C:\Users\minhduc\Desktop\emerge\repos" }
$sugirRepoRoot = if ($env:SUGIR_REPO_ROOT) { $env:SUGIR_REPO_ROOT } else { "C:\Users\minhduc\Desktop\emerge\sugir" }

function Resolve-TfExe {
    $cmd = Get-Command tf -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $fallback = "C:\Program Files\Microsoft Visual Studio\18\Insiders\Common7\IDE\CommonExtensions\Microsoft\TeamFoundation\Team Explorer\TF.exe"
    if (Test-Path $fallback) { return $fallback }
    throw "TF.exe not found on PATH or at default Visual Studio location."
}

function Get-LatestEmergeReleaseBranch([string]$ReposRoot) {
    $dirs = Get-ChildItem -Path $ReposRoot -Directory -Filter "Emerge-Release-*" -ErrorAction SilentlyContinue |
        Sort-Object {
            if ($_.Name -match '^Emerge-Release-(\d+)\.(\d+)') {
                [version]"$($Matches[1]).$($Matches[2])"
            } else {
                [version]"0.0"
            }
        } -Descending
    if ($dirs -and $dirs.Count -gt 0) { return $dirs[0].Name }
    return $null
}

# 2. Run precheck unless skipped
if (-not $SkipPrecheck) {
    $precheckScript = Join-Path $PSScriptRoot "precheck.ps1"
    $preArgs = @{ Project = $Project; Env = $Env }
    if ($Branch) { $preArgs['Branch'] = $Branch }
    & $precheckScript @preArgs
}

# 3. Resolve target script & interactive answers
$targetScript = ""
$stdinLines = @()
$resolvedBranch = $Branch

if ($Project -eq 'em') {
    if ([string]::IsNullOrWhiteSpace($resolvedBranch)) {
        if ($Env -eq 'dev') {
            $resolvedBranch = if ($env:EMERGE_DEV_BRANCH) { $env:EMERGE_DEV_BRANCH } else { "Emerge-DEV" }
        } else {
            $resolvedBranch = if ($env:EMERGE_RELEASE_BRANCH) { $env:EMERGE_RELEASE_BRANCH } else { Get-LatestEmergeReleaseBranch $emergeReposRoot }
        }
    }
    $resolvedBranchPath = Join-Path $emergeReposRoot $resolvedBranch

    if ($Component -eq 'public-api') {
        $targetScript = Join-Path $legacyRoot "staging\_PUBLIC-API-BUILD-AND-DEPLOY.ps1"
    } elseif ($Component -eq 'xero') {
        $targetScript = Join-Path $legacyRoot "staging\_XERO-BUILD-AND-DEPLOY.ps1"
    } else {
        $targetScript = Join-Path $legacyRoot "staging\_ALL-BUILD-AND-DEPLOY.ps1"

        $compChoice = switch ($Component) {
            'all' { '1' }
            'be'  { '2' }
            'api' { '2' }
            'fe'  { '3' }
            'web' { '3' }
            default { throw "Component '$Component' is not supported for Emerge (use all, be, fe, public-api, xero)." }
        }

        $envChoice = switch ($Env) {
            'dev'     { '1' }
            'staging' { '2' }
            'prod'    { '3' }
        }

        $stdinLines = @($compChoice, $envChoice, $resolvedBranchPath)
        if ($Env -eq 'staging' -and ($compChoice -eq '1' -or $compChoice -eq '2')) {
            $stdinLines += $(if ($BackupBE) { 'y' } else { 'n' })
        }
    }
}
elseif ($Project -eq 'sg') {
    $compChoice = switch ($Component) {
        'all'         { '1' }
        'api'         { '2' }
        'be'          { '2' }
        'web'         { '3' }
        'fe'          { '3' }
        'mailfetcher' { '4' }
        'mf'          { '4' }
        default { throw "Component '$Component' is not supported for Sugir (use all, api, web, mailfetcher)." }
    }

    if ($Env -eq 'prod') {
        $targetScript = Join-Path $legacyRoot "prod\sugir\_SUGIR-ALL-BUILD-AND-BACKUP-PROD.ps1"
        $stdinLines = @($compChoice)
    } else {
        $targetScript = Join-Path $legacyRoot "staging\_SUGIR-ALL-BUILD-AND-DEPLOY.ps1"
        $envChoice = if ($Env -eq 'dev') { '1' } else { '2' }
        $stdinLines = @($compChoice, $envChoice)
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
if ($stdinLines.Count -gt 0) {
    Write-Host "Menu Inputs: $($stdinLines -join ' -> ')"
}

if ($DryRun) {
    Write-Host "`n[DRY-RUN] No changes executed." -ForegroundColor Yellow
    exit 0
}

# 5. Production Guardrail
if ($Env -eq 'prod' -and -not $ForceProd) {
    Write-Host "`n[BLOCKED] Production deployment requires explicit confirmation (-ForceProd)." -ForegroundColor Red
    exit 2
}

# 6. Always pull latest code before build
if (-not $SkipPull) {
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

# 7. Execute target script
Write-Host "`n=== EXECUTING DEPLOYMENT ===" -ForegroundColor Green
if ($stdinLines.Count -gt 0) {
    # Append blank line for any trailing "Press ENTER to exit" prompt
    $allInputs = $stdinLines + @("")
    $allInputs | powershell -NoProfile -ExecutionPolicy Bypass -File $targetScript
} else {
    powershell -NoProfile -ExecutionPolicy Bypass -File $targetScript
}

if ($LASTEXITCODE -ne 0) {
    throw "Deployment script exited with code $LASTEXITCODE"
}
Write-Host "`n=== DEPLOYMENT FINISHED ===" -ForegroundColor Green
