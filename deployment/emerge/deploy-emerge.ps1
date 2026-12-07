<#
.SYNOPSIS
    Standalone non-interactive build & deploy pipeline for Emerge (BE & FE).
    Based on legacy _ALL-BUILD-AND-DEPLOY.ps1, with zero Read-Host prompts and .env support.
.EXAMPLE
    .\deploy-emerge.ps1 -Env staging -Component be
    .\deploy-emerge.ps1 -Env dev -Component all
#>
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('dev', 'staging', 'prod')]
    [string]$Env,

    [ValidateSet('all', 'be', 'fe', 'api', 'web')]
    [string]$Component = 'all',

    [string]$RepoRoot = "",
    [switch]$BackupBE,
    [switch]$FullBE,
    [switch]$FullFE
)

$ErrorActionPreference = "Stop"

# Load .env if not already loaded
$deployHubRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$loadEnv = Join-Path $deployHubRoot ".agents\skills\deploy\scripts\load-env.ps1"
if (Test-Path $loadEnv) { . $loadEnv }

$buildBE = ($Component -in @('all', 'be', 'api'))
$buildFE = ($Component -in @('all', 'fe', 'web'))

$reposRoot   = if ($env:EMERGE_REPOS_ROOT) { $env:EMERGE_REPOS_ROOT } else { Join-Path $env:USERPROFILE "Desktop\emerge\repos" }
$winrar      = if ($env:WINRAR_PATH) { $env:WINRAR_PATH } else { "C:\Program Files\WinRAR\rar.exe" }
$serverIP   = if ($env:EMERGE_STAGING_SERVER) { $env:EMERGE_STAGING_SERVER } else { "192.168.8.222" }
$username   = if ($env:EMERGE_DEPLOY_USER) { $env:EMERGE_DEPLOY_USER } else { "DeployAgent" }
$rarPassword = if ($env:EMERGE_RAR_PASSWORD) { $env:EMERGE_RAR_PASSWORD } else { "" }

# Resolve RepoRoot if not passed
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    if ($Env -eq 'dev') {
        $branchName = if ($env:EMERGE_DEV_BRANCH) { $env:EMERGE_DEV_BRANCH } else { "Emerge-DEV" }
        $RepoRoot = Join-Path $reposRoot $branchName
    } else {
        if ($env:EMERGE_RELEASE_BRANCH) {
            $RepoRoot = Join-Path $reposRoot $env:EMERGE_RELEASE_BRANCH
        } else {
            $latest = Get-ChildItem -Path $reposRoot -Directory -Filter "Emerge-Release-*" -ErrorAction SilentlyContinue |
                Sort-Object { if ($_.Name -match '^Emerge-Release-(\d+)\.(\d+)') { [version]"$($Matches[1]).$($Matches[2])" } else { [version]"0.0" } } -Descending |
                Select-Object -First 1
            if (-not $latest) { throw "No Emerge-Release-* folder found under $reposRoot" }
            $RepoRoot = $latest.FullName
        }
    }
}
if (-not (Test-Path $RepoRoot)) { throw "Emerge repo root not found: $RepoRoot" }

$envConfig = switch ($Env) {
    'dev' {
        @{
            Label        = "DEV"
            BEDest       = "C:\inetpub\wwwroot\DEV-EmergeApi"
            FEDest       = "C:\inetpub\wwwroot\DEV-EmergeWeb"
            BEBackupSrc  = ""
            BEBackupRoot = ""
            AutoExtract  = $true
        }
    }
    'staging' {
        @{
            Label        = "STAGING"
            BEDest       = "C:\inetpub\wwwroot\EmergeApi"
            FEDest       = "C:\inetpub\wwwroot\EmergeWeb"
            BEBackupSrc  = "C:\inetpub\wwwroot\EmergeApi"
            BEBackupRoot = "C:\Users\NhaTrang\Desktop\staging_backups"
            AutoExtract  = $true
        }
    }
    'prod' {
        @{
            Label        = "PRODUCTION"
            BEDest       = "Manual"
            FEDest       = "Manual"
            BEBackupSrc  = ""
            BEBackupRoot = ""
            AutoExtract  = $false
        }
    }
}

# Build PSCredential for dev/staging from .env
$cred = $null
if ($Env -ne 'prod') {
    if ([string]::IsNullOrWhiteSpace($env:EMERGE_STAGING_PASSWORD)) {
        throw "EMERGE_STAGING_PASSWORD is empty in deployment\.env. Run .\setup.ps1 to configure credentials."
    }
    $secPwd = ConvertTo-SecureString $env:EMERGE_STAGING_PASSWORD -AsPlainText -Force
    $cred = New-Object System.Management.Automation.PSCredential ($username, $secPwd)
}

$buildBase  = Join-Path $PSScriptRoot "_build"
$beBuildDir = Join-Path $buildBase "be_output"
$beRarPath  = Join-Path $buildBase "emerge-bin.rar"
$feRarPath  = Join-Path $buildBase "fe-app.rar"
New-Item -ItemType Directory -Force -Path $buildBase | Out-Null

# =============================================================================
# 1. BACKEND (API) BUILD & PACK (Release -> bin only for DEV/STAGING)
# =============================================================================
if ($buildBE) {
    $isFastBE = ($Env -in @('dev', 'staging') -and -not $FullBE)
    $beModeLabel = if ($isFastBE) { "FAST (bin only, stripped bloat)" } else { "FULL" }
    Write-Host "`n=== EMERGE BE BUILD ($($envConfig.Label) - $beModeLabel) ===" -ForegroundColor Magenta
    $projectFile  = Join-Path $RepoRoot "Emerge-Api\WebAPI\WebAPI.csproj"
    $solutionFile = Join-Path $RepoRoot "Emerge-Api\EmergeApi.sln"
    $packagesDir  = Join-Path $RepoRoot "Emerge-Api\packages"

    # Locate MSBuild
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $msbuild = $null
    if (Test-Path $vswhere) {
        $msbuild = & $vswhere -all -find "MSBuild\**\Bin\MSBuild.exe" | Select-Object -Last 1
    }
    if (-not $msbuild -or -not (Test-Path $msbuild)) {
        $fallbacks = @(
            "C:\Program Files\Microsoft Visual Studio\18\Insiders\MSBuild\Current\Bin\amd64\MSBuild.exe",
            "C:\Program Files\Microsoft Visual Studio\2022\Enterprise\MSBuild\Current\Bin\MSBuild.exe",
            "C:\Program Files\Microsoft Visual Studio\2022\Professional\MSBuild\Current\Bin\MSBuild.exe",
            "C:\Program Files\Microsoft Visual Studio\2022\Community\MSBuild\Current\Bin\MSBuild.exe"
        )
        $msbuild = $fallbacks | Where-Object { Test-Path $_ } | Select-Object -First 1
    }
    if (-not $msbuild) {
        $cmd = Get-Command msbuild -ErrorAction SilentlyContinue
        if ($cmd) { $msbuild = $cmd.Source }
    }
    if (-not $msbuild) { throw "MSBuild.exe not found." }
    Write-Host "MSBuild : $msbuild" -ForegroundColor DarkGray

    # NuGet restore (skipped in FAST mode when packages/ already exists)
    if ($isFastBE -and (Test-Path $packagesDir)) {
        Write-Host "Skipping NuGet restore (packages/ exists; use -FullBE to force)." -ForegroundColor DarkGray
    } else {
        $nuget = $null
        foreach ($c in @("$RepoRoot\Emerge-Api\.nuget\NuGet.exe", "$env:LOCALAPPDATA\NuGet\nuget.exe", "C:\ProgramData\chocolatey\bin\nuget.exe", "nuget.exe")) {
            if (Get-Command $c -ErrorAction SilentlyContinue) { $nuget = $c; break }
        }
        if ($nuget) {
            & $nuget restore $solutionFile
            if ($LASTEXITCODE -ne 0) { throw "NuGet restore failed (exit code $LASTEXITCODE)." }
        } else {
            & $msbuild $solutionFile /t:Restore /nologo /v:m
            if ($LASTEXITCODE -ne 0) { throw "MSBuild restore failed (exit code $LASTEXITCODE)." }
        }
    }

    # Build & publish (Release, multi-core /m)
    if (Test-Path $beBuildDir) { Remove-Item $beBuildDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $beBuildDir | Out-Null

    $solutionDir    = (Split-Path $solutionFile -Parent) + "\"
    $publishProfile = "$($solutionDir)WebAPI\Properties\PublishProfiles\deploy_emerge.pubxml"
    $msbuildArgs = @(
        $projectFile,
        "/m",
        "/p:Configuration=Release",
        "/p:DeployOnBuild=true",
        "/p:PublishProfile=$publishProfile",
        "/p:publishUrl=$beBuildDir",
        "/p:DeleteExistingFiles=True",
        "/p:SolutionDir=$solutionDir"
    )
    if ($isFastBE) {
        $msbuildArgs += @("/p:DebugSymbols=false", "/p:DebugType=None")
    }
    if ($Env -eq 'dev') { $msbuildArgs += "/p:ExcludeFoldersFromDeployment=Sql%3BSqlMigration" }
    $msbuildArgs += @("/nologo", "/v:m")

    Write-Host "Running MSBuild (Release, multi-core /m)..."
    & $msbuild @msbuildArgs
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $beBuildDir "bin"))) {
        Write-Host "Retrying MSBuild pass 2..." -ForegroundColor Yellow
        & $msbuild @msbuildArgs
    }
    if ($LASTEXITCODE -ne 0 -or -not (Get-ChildItem $beBuildDir -ErrorAction SilentlyContinue)) {
        throw "BE MSBuild publish failed or output empty."
    }

    # Pack archive (DEV/STAGING: bin/ only, stripped of .pdb/.xml/.dylib/arm64; PROD: full minus web.config)
    if (-not (Test-Path $winrar)) { throw "WinRAR not found at $winrar" }
    if (Test-Path $beRarPath) { Remove-Item $beRarPath -Force }

    $beCompLevel = if ($isFastBE) { "-m1" } else { "-m3" }
    $rarArgs = @("a", "-r", "-ep1", $beCompLevel)
    if ($rarPassword) { $rarArgs += "-p$rarPassword" }
    if ($Env -in @('dev', 'staging')) {
        $binDir = Join-Path $beBuildDir "bin"
        if (-not (Test-Path $binDir)) { throw "Publish bin folder not found: $binDir" }
        if ($isFastBE) {
            Write-Host "Packing bin/ (FAST: excluding *.pdb, *.xml, *.dylib, arm64)..." -ForegroundColor Cyan
            $rarArgs += @("-x*.pdb", "-x*.xml", "-x*.dylib", "-x*\arm64\", "-x*\arm64\*")
        } else {
            Write-Host "Packing full bin/ folder for $($envConfig.Label)..." -ForegroundColor Cyan
        }
        $rarArgs += @($beRarPath, $binDir)
    } else {
        $rarArgs += @("-xweb.config", $beRarPath, "$beBuildDir\*")
    }

    & $winrar @rarArgs
    if ($LASTEXITCODE -gt 1) { throw "BE RAR creation failed (exit code $LASTEXITCODE)." }
    $beSizeMB = [math]::Round((Get-Item $beRarPath).Length / 1MB, 2)
    Write-Host "BE Archive ready ($beModeLabel): $beRarPath ($beSizeMB MB)" -ForegroundColor Green
}

# =============================================================================
# 2. FRONTEND (UI) BUILD & PACK
# =============================================================================
if ($buildFE) {
    $isFastFE = ($Env -in @('dev', 'staging') -and -not $FullFE)
    $feModeLabel = if ($isFastFE) { "FAST (app code only)" } else { "FULL" }
    Write-Host "`n=== EMERGE FE BUILD ($($envConfig.Label) - $feModeLabel) ===" -ForegroundColor Magenta
    $appDir = Join-Path $RepoRoot "Emerge-UI\APP"
    if (-not (Get-Command npm -ErrorAction SilentlyContinue)) { throw "npm not found on PATH." }

    Push-Location $appDir
    try {
        if ($isFastFE -and (Test-Path (Join-Path $appDir "node_modules"))) {
            Write-Host "Skipping npm install (node_modules exists; use -FullFE to force)." -ForegroundColor DarkGray
        } else {
            Write-Host "Running npm install..."
            npm install
            if ($LASTEXITCODE -ne 0) { throw "npm install failed." }
        }

        if (Test-Path (Join-Path $appDir "build-translations.js")) {
            Write-Host "Running build-translations.js..."
            node build-translations.js
            if ($LASTEXITCODE -ne 0) { throw "build-translations.js failed." }
        } else {
            Write-Host "Skipping build-translations.js (not present in this branch)." -ForegroundColor DarkGray
        }

        Write-Host "Running npm run build..."
        npm run build
        if ($LASTEXITCODE -ne 0) { throw "npm run build failed." }
    } finally {
        Pop-Location
    }

    if (-not (Test-Path (Join-Path $appDir "dist\bundle.js"))) {
        throw "dist\bundle.js not found after FE build."
    }

    if (-not (Test-Path $winrar)) { throw "WinRAR not found at $winrar" }
    if (Test-Path $feRarPath) { Remove-Item $feRarPath -Force }

    $excludeFolders = @(".claude", ".claude-documentations", "assets\video", "Configs", "node_modules", "XeroLandingPage")
    if ($isFastFE) {
        $excludeFolders += @("assets\plugins", "assets\lib\angular", "assets\lib\Microsoft.AspNet.SignalR.JS", "assets\img", "assets\fonts", "assets\documents", "Oauth2LandingPage")
    }
    $excludeFiles   = @("blpack.js", "build-translations.js", "build-archive.ps1", "build-archive.bat", "build-tracking-config.js", "*.md", "*.rar", "webpack.config.js", "package.json", "package-lock.json")

    $compLevel = if ($isFastFE) { "-m1" } else { "-m5" }
    $rarArgs = @("a", "-r", "-ep1", $compLevel)
    foreach ($f in $excludeFolders) { $rarArgs += @("-x$f\", "-x$f\*") }
    foreach ($f in $excludeFiles)   { $rarArgs += "-x$f" }
    if ($rarPassword) { $rarArgs += "-p$rarPassword" }
    $rarArgs += @($feRarPath, "$appDir\*")

    & $winrar @rarArgs
    if ($LASTEXITCODE -gt 1) { throw "FE RAR creation failed (exit code $LASTEXITCODE)." }
    $feSizeMB = [math]::Round((Get-Item $feRarPath).Length / 1MB, 2)
    Write-Host "FE Archive ready ($feModeLabel): $feRarPath ($feSizeMB MB)" -ForegroundColor Green
}

# =============================================================================
# 3. DEPLOY PHASE
# =============================================================================
if ($Env -eq 'prod') {
    Write-Host "`n=== EMERGE PROD PACK COMPLETE ===" -ForegroundColor Yellow
    if ($buildBE) { Write-Host "BE RAR: $beRarPath" -ForegroundColor Green }
    if ($buildFE) { Write-Host "FE RAR: $feRarPath" -ForegroundColor Green }
    exit 0
}

Write-Host "`n=== DEPLOYING EMERGE TO $serverIP ($($envConfig.Label)) ===" -ForegroundColor Cyan
$session = $null
try {
    $session = New-PSSession -ComputerName $serverIP -Credential $cred

    if ($buildBE) {
        Write-Host "--- Deploying BE (bin only) -> $($envConfig.BEDest) ---" -ForegroundColor DarkCyan
        if ($BackupBE -and $envConfig.BEBackupRoot) {
            Invoke-Command -Session $session -ScriptBlock {
                param($src, $backupRoot)
                $dest = Join-Path $backupRoot (Get-Date -Format "yyyyMMdd_HHmmss")
                New-Item -ItemType Directory -Force -Path $dest | Out-Null
                robocopy $src $dest /E /XF "*.rar" "web.config" "*.png" /NP /NFL /NDL | Out-Null
                Write-Host "BE backup created: $dest"
            } -ArgumentList $envConfig.BEBackupSrc, $envConfig.BEBackupRoot
        }

        Copy-Item $beRarPath -Destination "$($envConfig.BEDest)\emerge-bin.rar" -ToSession $session -Force
        Invoke-Command -Session $session -ScriptBlock {
            param($rarPath, $destPath, $pwd)
            $ErrorActionPreference = "Stop"
            New-Item -ItemType Directory -Force -Path $destPath | Out-Null
            if ($pwd) { & "C:\Program Files\WinRAR\rar.exe" x -y "-p$pwd" $rarPath $destPath }
            else      { & "C:\Program Files\WinRAR\rar.exe" x -y $rarPath $destPath }
            if ($LASTEXITCODE -gt 1) { throw "Remote WinRAR extract failed (exit code $LASTEXITCODE)." }
            Remove-Item $rarPath -Force
            Write-Host "BE extraction completed."
        } -ArgumentList "$($envConfig.BEDest)\emerge-bin.rar", $envConfig.BEDest, $rarPassword
        Write-Host "EMERGE BE DEPLOYED!" -ForegroundColor Green
    }

    if ($buildFE) {
        Write-Host "--- Deploying FE -> $($envConfig.FEDest) ---" -ForegroundColor DarkCyan
        Copy-Item $feRarPath -Destination "$($envConfig.FEDest)\fe-app.rar" -ToSession $session -Force
        Invoke-Command -Session $session -ScriptBlock {
            param($rarPath, $destPath, $pwd)
            $ErrorActionPreference = "Stop"
            New-Item -ItemType Directory -Force -Path $destPath | Out-Null
            if ($pwd) { & "C:\Program Files\WinRAR\rar.exe" x -y "-p$pwd" $rarPath $destPath }
            else      { & "C:\Program Files\WinRAR\rar.exe" x -y $rarPath $destPath }
            if ($LASTEXITCODE -gt 1) { throw "Remote WinRAR extract failed (exit code $LASTEXITCODE)." }
            Remove-Item $rarPath -Force
            Write-Host "FE extraction completed."
        } -ArgumentList "$($envConfig.FEDest)\fe-app.rar", $envConfig.FEDest, $rarPassword
        Write-Host "EMERGE FE DEPLOYED!" -ForegroundColor Green
    }
} finally {
    if ($session) { Remove-PSSession $session }
}
