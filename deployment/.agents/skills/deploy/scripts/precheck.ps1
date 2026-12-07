<#
.SYNOPSIS
    Runs source-control pre-check for Emerge (TFS) or Sugir (Git) before deployment.
#>
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('em', 'sg')]
    [string]$Project,

    [Parameter(Mandatory = $true)]
    [ValidateSet('dev', 'staging', 'prod')]
    [string]$Env,

    [string]$Branch = ""
)

$ErrorActionPreference = "Stop"

# Load .env if present
$loadEnvScript = Join-Path $PSScriptRoot "load-env.ps1"
if (Test-Path $loadEnvScript) {
    . $loadEnvScript
}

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
    if ($dirs -and $dirs.Count -gt 0) {
        return $dirs[0].Name
    }
    return $null
}

if ($Project -eq 'em') {
    $reposRoot = if ($env:EMERGE_REPOS_ROOT) { $env:EMERGE_REPOS_ROOT } else { Join-Path $env:USERPROFILE "Desktop\emerge\repos" }

    if ([string]::IsNullOrWhiteSpace($Branch)) {
        if ($Env -eq 'dev') {
            $Branch = if ($env:EMERGE_DEV_BRANCH) { $env:EMERGE_DEV_BRANCH } else { "Emerge-DEV" }
        } else {
            $Branch = if ($env:EMERGE_RELEASE_BRANCH) { $env:EMERGE_RELEASE_BRANCH } else { Get-LatestEmergeReleaseBranch $reposRoot }
        }
    }

    $targetPath = Join-Path $reposRoot $Branch
    if (-not (Test-Path $targetPath)) {
        throw "Emerge branch folder not found: $targetPath"
    }

    $tf = Resolve-TfExe
    Write-Host "=== PRECHECK: Emerge ($Env) ===" -ForegroundColor Cyan
    Write-Host "Branch : $Branch"
    Write-Host "Path   : $targetPath"

    Push-Location $targetPath
    try {
        Write-Host "`n--- TFS Pending Changes (scoped to .) ---" -ForegroundColor Yellow
        & $tf status . /recursive /format:brief /noprompt
        Write-Host "`n--- Latest 3 TFS Changesets ---" -ForegroundColor Yellow
        & $tf history . /recursive /stopafter:3 /format:brief /noprompt
    } finally {
        Pop-Location
    }
}
elseif ($Project -eq 'sg') {
    $sugirRoot = if ($env:SUGIR_REPO_ROOT) { $env:SUGIR_REPO_ROOT } else { Join-Path $env:USERPROFILE "Desktop\emerge\sugir" }
    if (-not (Test-Path $sugirRoot)) {
        throw "Sugir repo not found: $sugirRoot"
    }

    Write-Host "=== PRECHECK: Sugir ($Env) ===" -ForegroundColor Cyan
    Write-Host "Path   : $sugirRoot"

    Push-Location $sugirRoot
    try {
        $currentBranch = (git branch --show-current).Trim()
        Write-Host "Branch : $currentBranch"

        Write-Host "`n--- Git Status ---" -ForegroundColor Yellow
        $st = git status --short
        if ($st) {
            $st | ForEach-Object { Write-Host $_ }
        } else {
            Write-Host "Working tree clean." -ForegroundColor Green
        }

        Write-Host "`n--- Latest 3 Git Commits ---" -ForegroundColor Yellow
        git log -n 3 --oneline
    } finally {
        Pop-Location
    }
}
