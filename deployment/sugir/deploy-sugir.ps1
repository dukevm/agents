<#
.SYNOPSIS
    Standalone non-interactive build & deploy pipeline for Sugir (API, Web, MailFetcher).
    Based on legacy _SUGIR-ALL-BUILD-AND-DEPLOY.ps1, with zero Read-Host prompts and .env support.
.EXAMPLE
    .\deploy-sugir.ps1 -Env staging -Component api
    .\deploy-sugir.ps1 -Env dev -Component all
#>
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('dev', 'staging', 'prod')]
    [string]$Env,

    [ValidateSet('all', 'api', 'be', 'web', 'fe', 'mailfetcher', 'mf')]
    [string]$Component = 'all'
)

$ErrorActionPreference = "Stop"

# Load .env if not already loaded
$deployHubRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$loadEnv = Join-Path $deployHubRoot ".agents\skills\deploy\scripts\load-env.ps1"
if (Test-Path $loadEnv) { . $loadEnv }

$buildAPI = ($Component -in @('all', 'api', 'be'))
$buildWEB = ($Component -in @('all', 'web', 'fe'))
$buildMF  = ($Component -in @('mailfetcher', 'mf'))

$repoRoot   = if ($env:SUGIR_REPO_ROOT) { $env:SUGIR_REPO_ROOT } else { Join-Path $env:USERPROFILE "Desktop\emerge\sugir" }
$legacyRoot = if ($env:LEGACY_DEPLOY_ROOT) { $env:LEGACY_DEPLOY_ROOT } else { Join-Path $env:USERPROFILE "Desktop\emerge\deployment" }
$winrar     = if ($env:WINRAR_PATH) { $env:WINRAR_PATH } else { "C:\Program Files\WinRAR\rar.exe" }
$serverIP   = if ($env:SUGIR_STAGING_SERVER) { $env:SUGIR_STAGING_SERVER } else { "192.168.8.222" }
$username   = if ($env:SUGIR_STAGING_USER) { $env:SUGIR_STAGING_USER } else { "DeployAgent" }
$rarPassword = if ($env:SUGIR_RAR_PASSWORD) { $env:SUGIR_RAR_PASSWORD } else { "" }
$turnstileKey = if ($env:SUGIR_TURNSTILE_SITE_KEY) { $env:SUGIR_TURNSTILE_SITE_KEY } else { "" }

$projectFileAPI = Join-Path $repoRoot "src\Sugir.Api\Sugir.Api.csproj"
$repoRootWEB    = Join-Path $repoRoot "src\Sugir.Web"
$projectFileMF  = Join-Path $repoRoot "src\Sugir.MailFetcher\Sugir.MailFetcher.csproj"

$buildBase   = Join-Path $PSScriptRoot "_build"
$publishAPI  = Join-Path $buildBase "api_output"
$rarPathAPI  = Join-Path $buildBase "sugirapi-bin.rar"
$rarPathWEB  = Join-Path $buildBase "sugirweb-bin.rar"
$publishMF   = Join-Path $buildBase "mf_output"
$rarPathMF   = Join-Path $buildBase "sugirmailfetcher-bin.rar"
New-Item -ItemType Directory -Force -Path $buildBase | Out-Null

# Build PSCredential for dev/staging (.env first, fallback to DPAPI staging-deploypwd.txt)
$cred = $null
if ($Env -ne 'prod') {
    if (-not [string]::IsNullOrWhiteSpace($env:SUGIR_STAGING_PASSWORD)) {
        $secPwd = ConvertTo-SecureString $env:SUGIR_STAGING_PASSWORD -AsPlainText -Force
    } elseif (-not [string]::IsNullOrWhiteSpace($env:EMERGE_STAGING_PASSWORD)) {
        $secPwd = ConvertTo-SecureString $env:EMERGE_STAGING_PASSWORD -AsPlainText -Force
    } else {
        $dpapiFile = Join-Path $legacyRoot "staging-deploypwd.txt"
        if (-not (Test-Path $dpapiFile)) {
            throw "No SUGIR_STAGING_PASSWORD in .env and fallback file not found: $dpapiFile"
        }
        $secPwd = Get-Content $dpapiFile | ConvertTo-SecureString -ErrorAction Stop
    }
    $cred = New-Object System.Management.Automation.PSCredential ($username, $secPwd)
}

# =============================================================================
# 1. API BUILD & PACK
# =============================================================================
if ($buildAPI) {
    Write-Host "`n=== SUGIR API BUILD ($Env) ===" -ForegroundColor Magenta
    if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw "dotnet CLI not found." }
    if (Test-Path $publishAPI) { Remove-Item $publishAPI -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $publishAPI | Out-Null

    & dotnet publish $projectFileAPI -c Release -r win-x64 --self-contained true -o $publishAPI /nologo
    if ($LASTEXITCODE -ne 0) { throw "dotnet publish (API) failed." }

    if (-not (Test-Path $winrar)) { throw "WinRAR not found at $winrar" }
    if (Test-Path $rarPathAPI) { Remove-Item $rarPathAPI -Force }
    $rarArgs = @("a", "-r", "-ep1")
    if ($rarPassword) { $rarArgs += "-p$rarPassword" }
    $rarArgs += @("-xappsettings.json", "-xappsettings.Development.json", "-xappsettings.Example.json", $rarPathAPI, "$publishAPI\*")
    & $winrar @rarArgs
    if ($LASTEXITCODE -gt 1) { throw "API RAR creation failed." }
    Write-Host "API Archive ready: $rarPathAPI" -ForegroundColor Green
}

# =============================================================================
# 2. MAIL FETCHER BUILD & PACK
# =============================================================================
if ($buildMF) {
    Write-Host "`n=== SUGIR MAIL FETCHER BUILD ($Env) ===" -ForegroundColor Magenta
    if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw "dotnet CLI not found." }
    if (Test-Path $publishMF) { Remove-Item $publishMF -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $publishMF | Out-Null

    & dotnet publish $projectFileMF -c Release -r win-x64 --self-contained true -o $publishMF /nologo
    if ($LASTEXITCODE -ne 0) { throw "dotnet publish (MailFetcher) failed." }

    if (-not (Test-Path $winrar)) { throw "WinRAR not found at $winrar" }
    if (Test-Path $rarPathMF) { Remove-Item $rarPathMF -Force }
    $rarArgs = @("a", "-r", "-ep1")
    if ($rarPassword) { $rarArgs += "-p$rarPassword" }
    $rarArgs += @("-xappsettings.json", "-xappsettings.Development.json", "-xappsettings.Example.json", $rarPathMF, "$publishMF\*")
    & $winrar @rarArgs
    if ($LASTEXITCODE -gt 1) { throw "MailFetcher RAR creation failed." }
    Write-Host "MailFetcher Archive ready: $rarPathMF" -ForegroundColor Green
}

# =============================================================================
# 3. WEB BUILD & PACK
# =============================================================================
if ($buildWEB) {
    Write-Host "`n=== SUGIR WEB BUILD ($Env) ===" -ForegroundColor Magenta
    if (-not (Get-Command npm -ErrorAction SilentlyContinue)) { throw "npm not found." }

    $buildMode = switch ($Env) {
        'dev'     { 'development' }
        'staging' { 'staging' }
        'prod'    { 'production' }
    }
    $envLocalPath = Join-Path $repoRootWEB ".env.$buildMode.local"
    $createdEnvLocal = $false

    Push-Location $repoRootWEB
    try {
        if (-not [string]::IsNullOrWhiteSpace($turnstileKey)) {
            $env:VITE_TURNSTILE_SITE_KEY = $turnstileKey.Trim()
            Set-Content -Path $envLocalPath -Value "VITE_TURNSTILE_SITE_KEY=$($turnstileKey.Trim())" -Force
            $createdEnvLocal = $true
        }
        & npm run build -- --mode $buildMode
        if ($LASTEXITCODE -ne 0) { throw "npm run build failed." }
    } finally {
        Remove-Item Env:\VITE_TURNSTILE_SITE_KEY -ErrorAction SilentlyContinue
        if ($createdEnvLocal -and (Test-Path $envLocalPath)) {
            Remove-Item $envLocalPath -Force -ErrorAction SilentlyContinue
        }
        Pop-Location
    }

    $distDirWEB = Join-Path $repoRootWEB "dist"
    if (-not (Test-Path $distDirWEB)) { throw "dist folder not created." }
    if (-not (Test-Path $winrar)) { throw "WinRAR not found at $winrar" }
    if (Test-Path $rarPathWEB) { Remove-Item $rarPathWEB -Force }
    $rarArgs = @("a", "-r", "-ep1")
    if ($rarPassword) { $rarArgs += "-p$rarPassword" }
    $rarArgs += @($rarPathWEB, "$distDirWEB\*")
    & $winrar @rarArgs
    if ($LASTEXITCODE -gt 1) { throw "WEB RAR creation failed." }
    Write-Host "WEB Archive ready: $rarPathWEB" -ForegroundColor Green
}

# =============================================================================
# 4. DEPLOY PHASE
# =============================================================================
if ($Env -eq 'prod') {
    Write-Host "`n=== SUGIR PROD PACK COMPLETE ===" -ForegroundColor Yellow
    if ($buildAPI) { Write-Host "API RAR: $rarPathAPI" -ForegroundColor Green }
    if ($buildWEB) { Write-Host "WEB RAR: $rarPathWEB" -ForegroundColor Green }
    if ($buildMF)  { Write-Host "MF  RAR: $rarPathMF"  -ForegroundColor Green }
    exit 0
}

if ($Env -eq 'dev') {
    $destAPI = "C:\inetpub\wwwroot\SugirApi-DEV"
    $destWEB = "C:\inetpub\wwwroot\SugirUI-DEV"
    $destMF  = "C:\Services\SugirMailFetcher-DEV"
    $svcMF   = "SugirMailFetcher-DEV"
} else {
    $destAPI = "C:\inetpub\wwwroot\SugirApi"
    $destWEB = "C:\inetpub\wwwroot\SugirUI"
    $destMF  = "C:\Services\SugirMailFetcher"
    $svcMF   = "SugirMailFetcher"
}

Write-Host "`n=== DEPLOYING SUGIR TO $serverIP ($Env) ===" -ForegroundColor Cyan
$session = $null
try {
    $session = New-PSSession -ComputerName $serverIP -Credential $cred

    if ($buildAPI) {
        Write-Host "--- Deploying API -> $destAPI ---" -ForegroundColor DarkCyan
        Copy-Item $rarPathAPI -Destination "$destAPI\sugirapi-bin.rar" -ToSession $session -Force
        Invoke-Command -Session $session -ScriptBlock {
            param($rarPath, $destPath, $pwd)
            $appOffline = Join-Path $destPath "app_offline.htm"
            try {
                $ErrorActionPreference = "Stop"
                Set-Content -Path $appOffline -Value "<html><body>Deploying update...</body></html>" -Force
                Start-Sleep -Seconds 3
                New-Item -ItemType Directory -Force -Path $destPath | Out-Null
                if ($pwd) { & "C:\Program Files\WinRAR\rar.exe" x -y "-p$pwd" $rarPath $destPath }
                else      { & "C:\Program Files\WinRAR\rar.exe" x -y $rarPath $destPath }
                if ($LASTEXITCODE -gt 1) { throw "Remote WinRAR extract failed." }
                Remove-Item $rarPath -Force
                Write-Host "API extraction completed."
            } finally {
                if (Test-Path $appOffline) { Remove-Item $appOffline -Force }
            }
        } -ArgumentList "$destAPI\sugirapi-bin.rar", $destAPI, $rarPassword
        Write-Host "SUGIR API DEPLOYED!" -ForegroundColor Green
    }

    if ($buildWEB) {
        Write-Host "--- Deploying WEB -> $destWEB ---" -ForegroundColor DarkCyan
        Copy-Item $rarPathWEB -Destination "$destWEB\sugirweb-bin.rar" -ToSession $session -Force
        Invoke-Command -Session $session -ScriptBlock {
            param($rarPath, $destPath, $pwd)
            $appOffline = Join-Path $destPath "app_offline.htm"
            try {
                $ErrorActionPreference = "Stop"
                Set-Content -Path $appOffline -Value "<html><body>Deploying update...</body></html>" -Force
                Start-Sleep -Seconds 3
                New-Item -ItemType Directory -Force -Path $destPath | Out-Null
                if ($pwd) { & "C:\Program Files\WinRAR\rar.exe" x -y "-p$pwd" $rarPath $destPath }
                else      { & "C:\Program Files\WinRAR\rar.exe" x -y $rarPath $destPath }
                if ($LASTEXITCODE -gt 1) { throw "Remote WinRAR extract failed." }
                Remove-Item $rarPath -Force
                Write-Host "WEB extraction completed."
            } finally {
                if (Test-Path $appOffline) { Remove-Item $appOffline -Force }
            }
        } -ArgumentList "$destWEB\sugirweb-bin.rar", $destWEB, $rarPassword
        Write-Host "SUGIR WEB DEPLOYED!" -ForegroundColor Green
    }

    if ($buildMF) {
        Write-Host "--- Deploying MAIL FETCHER -> $destMF ($svcMF) ---" -ForegroundColor DarkCyan
        Invoke-Command -Session $session -ScriptBlock {
            param($destPath)
            New-Item -ItemType Directory -Force -Path $destPath | Out-Null
        } -ArgumentList $destMF
        Copy-Item $rarPathMF -Destination "$destMF\sugirmailfetcher-bin.rar" -ToSession $session -Force
        Invoke-Command -Session $session -ScriptBlock {
            param($rarPath, $destPath, $pwd, $serviceName)
            $svc = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
            try {
                $ErrorActionPreference = "Stop"
                if ($svc -and $svc.Status -ne 'Stopped') {
                    Stop-Service -Name $serviceName -Force
                    $svc.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(60))
                }
                if ($pwd) { & "C:\Program Files\WinRAR\rar.exe" x -y "-p$pwd" $rarPath $destPath }
                else      { & "C:\Program Files\WinRAR\rar.exe" x -y $rarPath $destPath }
                if ($LASTEXITCODE -gt 1) { throw "Remote WinRAR extract failed." }
                Remove-Item $rarPath -Force
                Write-Host "MailFetcher extraction completed."
            } finally {
                if ($svc) { Start-Service -Name $serviceName -ErrorAction SilentlyContinue }
            }
        } -ArgumentList "$destMF\sugirmailfetcher-bin.rar", $destMF, $rarPassword, $svcMF
        Write-Host "SUGIR MAIL FETCHER DEPLOYED!" -ForegroundColor Green
    }
} finally {
    if ($session) { Remove-PSSession $session }
}
