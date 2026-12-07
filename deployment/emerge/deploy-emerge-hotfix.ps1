<#
.SYNOPSIS
    Emerge Production Hotfix Packager & Remote Backup Puller (Read-Only on Prod).
    Inspects one or more TFS changesets, builds affected BE Release DLL/PDBs,
    stages changed FE files, pulls live backups from ASIA/CHINA/EU prod servers,
    and opens the staging folder for manual review & upload.
.EXAMPLE
    .\deploy-emerge-hotfix.ps1 -Changesets 19864 -DryRun
    .\deploy-emerge-hotfix.ps1 -Changesets 19863,19864
    .\deploy-emerge-hotfix.ps1 -Changesets 19864 -Regions asia,eu
#>
param(
    [Parameter(Mandatory = $true)]
    [string[]]$Changesets,

    [string]$Branch = "",
    [string]$DateFolder = "",
    [string[]]$Regions = @("asia", "china", "eu"),

    [switch]$SkipPull,
    [switch]$SkipBuild,
    [switch]$SkipRemoteBackup,
    [switch]$NoExplorer,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

# Load .env
$deployHubRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$loadEnv = Join-Path $deployHubRoot ".agents\skills\deploy\scripts\load-env.ps1"
if (Test-Path $loadEnv) { . $loadEnv }

$reposRoot = if ($env:EMERGE_REPOS_ROOT) { $env:EMERGE_REPOS_ROOT } else { Join-Path $env:USERPROFILE "Desktop\emerge\repos" }
$username  = if ($env:EMERGE_DEPLOY_USER) { $env:EMERGE_DEPLOY_USER } else { "DeployAgent" }

$regionServers = @{
    "asia"  = if ($env:EMERGE_PROD_ASIA_IP)  { $env:EMERGE_PROD_ASIA_IP }  else { "18.140.107.229" }
    "eu"    = if ($env:EMERGE_PROD_EU_IP)    { $env:EMERGE_PROD_EU_IP }    else { "52.56.146.47" }
    "china" = if ($env:EMERGE_PROD_CHINA_IP) { $env:EMERGE_PROD_CHINA_IP } else { "54.222.155.99" }
}

$remoteApiBin = "C:\inetpub\wwwroot\EmergeAPI\bin"
$remoteUiRoot = "C:\inetpub\wwwroot\EmergeUI"

function Resolve-TfExe {
    $cmd = Get-Command tf -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $fallback = "C:\Program Files\Microsoft Visual Studio\18\Insiders\Common7\IDE\CommonExtensions\Microsoft\TeamFoundation\Team Explorer\TF.exe"
    if (Test-Path $fallback) { return $fallback }
    throw "TF.exe not found on PATH or default Visual Studio location."
}

function Get-AssemblyNameFromCsproj([string]$CsprojPath) {
    try {
        [xml]$xml = Get-Content -Path $CsprojPath -Encoding UTF8
        $nsMgr = New-Object System.Xml.XmlNamespaceManager($xml.NameTable)
        $nsUri = $xml.DocumentElement.NamespaceURI
        if ($nsUri) {
            $nsMgr.AddNamespace("ms", $nsUri)
            $node = $xml.SelectSingleNode("//ms:AssemblyName", $nsMgr)
        } else {
            $node = $xml.SelectSingleNode("//AssemblyName")
        }
        if ($node -and -not [string]::IsNullOrWhiteSpace($node.InnerText)) {
            return $node.InnerText.Trim()
        }
    } catch { }
    return [System.IO.Path]::GetFileNameWithoutExtension($CsprojPath)
}

function Find-NearestCsproj([string]$FilePath, [string]$StopAtDir) {
    $dir = Split-Path -Path $FilePath -Parent
    while ($dir -and $dir.Length -ge $StopAtDir.Length) {
        if (Test-Path $dir) {
            $csproj = Get-ChildItem -Path $dir -Filter "*.csproj" -File -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($csproj) { return $csproj.FullName }
        }
        $parent = Split-Path -Path $dir -Parent
        if ($parent -eq $dir) { break }
        $dir = $parent
    }
    return $null
}

# Normalize changeset list (accepts "19863,19864" or @("19863","19864"))
$csIds = @($Changesets | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d+$' } | Select-Object -Unique)
if ($csIds.Count -eq 0) { throw "Provide at least one numeric TFS changeset ID (e.g. -Changesets 19863,19864)." }

# Normalize regions
$selectedRegions = @($Regions | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $regionServers.ContainsKey($_) } | Select-Object -Unique)
if ($selectedRegions.Count -eq 0) { $selectedRegions = @("asia", "china", "eu") }

# Resolve Emerge release branch
if ([string]::IsNullOrWhiteSpace($Branch)) {
    if ($env:EMERGE_RELEASE_BRANCH) {
        $Branch = $env:EMERGE_RELEASE_BRANCH
    } else {
        $latest = Get-ChildItem -Path $reposRoot -Directory -Filter "Emerge-Release*" -ErrorAction SilentlyContinue |
            Sort-Object { if ($_.Name -match '^Emerge-Release-(\d+)\.(\d+)') { [version]"$($Matches[1]).$($Matches[2])" } else { [version]"0.0" } } -Descending |
            Select-Object -First 1
        if (-not $latest) { throw "No Emerge-Release* folder found under $reposRoot" }
        $Branch = $latest.Name
    }
}
$repoRoot = Join-Path $reposRoot $Branch
if (-not (Test-Path $repoRoot)) { throw "Branch folder not found: $repoRoot" }

$apiRoot = Join-Path $repoRoot "Emerge-Api"
$appRoot = Join-Path $repoRoot "Emerge-UI\APP"

if ([string]::IsNullOrWhiteSpace($DateFolder)) {
    $DateFolder = Get-Date -Format "yyyyMMdd"
}
$hotfixBaseDir = Join-Path $PSScriptRoot "_hotfix"
$targetDateDir = Join-Path $hotfixBaseDir $DateFolder
$beStageDir    = Join-Path $targetDateDir "be"
$feStageDir    = Join-Path $targetDateDir "fe"
$backupBaseDir = Join-Path $targetDateDir "backup"

# ── 1. Inspect TFS Changesets ────────────────────────────────────────────────
$tf = Resolve-TfExe
Write-Host "`n=== EMERGE PROD HOTFIX: Inspecting Changesets ($($csIds -join ', ')) ===" -ForegroundColor Cyan
Write-Host "Branch : $Branch"
Write-Host "Output : $targetDateDir"

$beModules       = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$beContentFiles  = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$feRelFiles      = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$deletedItems    = [System.Collections.Generic.List[string]]::new()
$needFeBundle    = $false
$changesetNotes  = [System.Collections.Generic.List[string]]::new()

$feSkipPatterns = @('^\.claude', '^package\.json$', '^package-lock\.json$', '^webpack\.config\.js$', '\.md$', '\.rar$', '^build-.*\.js$', '^build-archive\.')

Push-Location $repoRoot
try {
    foreach ($cs in $csIds) {
        $raw = & $tf changeset $cs /noprompt
        if ($LASTEXITCODE -ne 0) { throw "Failed to query TFS changeset $cs (exit code $LASTEXITCODE)." }

        $inItems = $false
        $commentLine = ""
        foreach ($line in $raw) {
            if ($line -match '^Comment:') { continue }
            if (-not $inItems -and $line -match '^Items:') { $inItems = $true; continue }
            if (-not $inItems -and $line -match '^\s{2}\S' -and -not $commentLine) { $commentLine = $line.Trim() }
            if (-not $inItems) { continue }
            if ([string]::IsNullOrWhiteSpace($line)) { break }

            # Format: "  edit $/Emerge (Base)/Emerge-Release-14.4/..."
            if ($line -match '^\s+([a-z,\s]+?)\s+(\$/.*)$') {
                $action = $Matches[1].Trim()
                $serverPath = $Matches[2].Trim()

                # Extract relative path under branch folder
                $branchPrefix = "/$Branch/"
                $idx = $serverPath.IndexOf($branchPrefix, [System.StringComparison]::OrdinalIgnoreCase)
                if ($idx -lt 0) {
                    Write-Host "  [SKIP] Outside branch ${Branch}: $serverPath" -ForegroundColor DarkGray
                    continue
                }
                $relPath = $serverPath.Substring($idx + $branchPrefix.Length) -replace '/', '\'

                if ($action -match 'delete') {
                    $deletedItems.Add("$relPath (CS $cs)")
                    continue
                }

                if ($relPath -like 'Emerge-Api\*') {
                    $localFull = Join-Path $repoRoot $relPath
                    $ext = [System.IO.Path]::GetExtension($relPath).ToLower()
                    if ($ext -in @('.cs', '.csproj', '.vb', '.resx', '.tt', '.edmx', '.svc')) {
                        $csproj = Find-NearestCsproj -FilePath $localFull -StopAtDir $apiRoot
                        if ($csproj) {
                            $asm = Get-AssemblyNameFromCsproj $csproj
                            $null = $beModules.Add($asm)
                        } else {
                            Write-Host "  [WARN] Could not map BE file to .csproj: $relPath" -ForegroundColor Yellow
                        }
                    } elseif ($relPath -like 'Emerge-Api\WebAPI\*' -and $ext -notin @('.user', '.vspscc', '.scc')) {
                        $webApiRel = $relPath.Substring("Emerge-Api\WebAPI\".Length)
                        $null = $beContentFiles.Add($webApiRel)
                    }
                }
                elseif ($relPath -like 'Emerge-UI\APP\*') {
                    $feRel = $relPath.Substring("Emerge-UI\APP\".Length)
                    $feRelSlash = $feRel -replace '\\', '/'
                    $skip = $false
                    foreach ($pat in $feSkipPatterns) {
                        if ($feRelSlash -match $pat) { $skip = $true; break }
                    }
                    if (-not $skip) {
                        $null = $feRelFiles.Add($feRel)
                        if ($feRelSlash -like 'assets/js/*') {
                            $needFeBundle = $true
                        }
                    }
                }
            }
        }
        $changesetNotes.Add("CS ${cs}: $commentLine")
    }
} finally {
    Pop-Location
}

$sortedBeModules = @($beModules | Sort-Object)
$sortedBeContent = @($beContentFiles | Sort-Object)
$sortedFeFiles   = @($feRelFiles | Sort-Object)

# ── 2. Print Hotfix Plan ─────────────────────────────────────────────────────
Write-Host "`n=== HOTFIX PLAN ===" -ForegroundColor Magenta
Write-Host "Changesets : $($csIds -join ', ')"
foreach ($n in $changesetNotes) { Write-Host "  - $n" -ForegroundColor DarkGray }

Write-Host "`nBE Modules (.dll + .pdb) [$($sortedBeModules.Count)]:" -ForegroundColor Yellow
if ($sortedBeModules.Count -gt 0) {
    $sortedBeModules | ForEach-Object { Write-Host "  - $_.dll / $_.pdb" }
} else {
    Write-Host "  (none)" -ForegroundColor DarkGray
}

if ($sortedBeContent.Count -gt 0) {
    Write-Host "`nBE WebAPI Content Files [$($sortedBeContent.Count)]:" -ForegroundColor Yellow
    $sortedBeContent | ForEach-Object { Write-Host "  - $_" }
}

Write-Host "`nFE Changed Files [$($sortedFeFiles.Count)]:" -ForegroundColor Yellow
if ($sortedFeFiles.Count -gt 0) {
    $sortedFeFiles | ForEach-Object { Write-Host "  - $_" }
    if ($needFeBundle) { Write-Host "  - dist\bundle.js (webpack rebuild triggered by assets\js change)" -ForegroundColor Cyan }
} else {
    Write-Host "  (none)" -ForegroundColor DarkGray
}

if ($deletedItems.Count -gt 0) {
    Write-Host "`nDeleted Files (manual check on prod) [$($deletedItems.Count)]:" -ForegroundColor Red
    $deletedItems | ForEach-Object { Write-Host "  - $_" }
}

Write-Host "`nRemote Backup Pull Regions: $(if ($SkipRemoteBackup) { 'SKIPPED' } else { ($selectedRegions -join ', ').ToUpper() })" -ForegroundColor Cyan
Write-Host "Staging Folder            : $targetDateDir" -ForegroundColor Cyan

if ($DryRun) {
    Write-Host "`n[DRY-RUN] No build, file copy, or remote backup executed." -ForegroundColor Yellow
    exit 0
}

# ── 3. Pull Latest Code ──────────────────────────────────────────────────────
if (-not $SkipPull) {
    Write-Host "`n=== STEP 1: Pulling Latest Code (tf get) ===" -ForegroundColor Cyan
    Push-Location $repoRoot
    try {
        & $tf get . /recursive /noprompt
        if ($LASTEXITCODE -ne 0) { throw "tf get failed (exit code $LASTEXITCODE)." }
    } finally {
        Pop-Location
    }
}

# ── 4. Create Hotfix Folders ─────────────────────────────────────────────────
New-Item -ItemType Directory -Force -Path $targetDateDir | Out-Null
if ($sortedBeModules.Count -gt 0 -or $sortedBeContent.Count -gt 0) {
    New-Item -ItemType Directory -Force -Path $beStageDir | Out-Null
}
if ($sortedFeFiles.Count -gt 0) {
    New-Item -ItemType Directory -Force -Path $feStageDir | Out-Null
}
foreach ($r in $selectedRegions) {
    New-Item -ItemType Directory -Force -Path (Join-Path $backupBaseDir $r) | Out-Null
}

# ── 5. Build BE (Release with PDB) & Stage Changed DLL/PDBs ──────────────────
if ($sortedBeModules.Count -gt 0) {
    if (-not $SkipBuild) {
        Write-Host "`n=== STEP 2: Building Emerge BE (Release + PDB) ===" -ForegroundColor Cyan
        $projectFile  = Join-Path $apiRoot "WebAPI\WebAPI.csproj"
        $solutionFile = Join-Path $apiRoot "EmergeApi.sln"
        $solutionDir  = $apiRoot + "\"

        $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
        $msbuild = if (Test-Path $vswhere) { & $vswhere -all -find "MSBuild\**\Bin\MSBuild.exe" | Select-Object -Last 1 } else { $null }
        if (-not $msbuild -or -not (Test-Path $msbuild)) {
            $msbuild = @(
                "C:\Program Files\Microsoft Visual Studio\18\Insiders\MSBuild\Current\Bin\amd64\MSBuild.exe",
                "C:\Program Files\Microsoft Visual Studio\2022\Enterprise\MSBuild\Current\Bin\MSBuild.exe",
                "C:\Program Files\Microsoft Visual Studio\2022\Professional\MSBuild\Current\Bin\MSBuild.exe",
                "C:\Program Files\Microsoft Visual Studio\2022\Community\MSBuild\Current\Bin\MSBuild.exe"
            ) | Where-Object { Test-Path $_ } | Select-Object -First 1
        }
        if (-not $msbuild) { throw "MSBuild.exe not found." }

        & $msbuild $projectFile /m /p:Configuration=Release /p:DebugSymbols=true /p:DebugType=pdbonly "/p:SolutionDir=$solutionDir" /nologo /v:m
        if ($LASTEXITCODE -ne 0) { throw "MSBuild Release build failed (exit code $LASTEXITCODE)." }
    }

    Write-Host "`n=== STEP 3: Staging BE .dll & .pdb ===" -ForegroundColor Cyan
    $webApiBin = Join-Path $apiRoot "WebAPI\bin"
    foreach ($mod in $sortedBeModules) {
        $dllSrc = Join-Path $webApiBin "$mod.dll"
        $pdbSrc = Join-Path $webApiBin "$mod.pdb"

        if (-not (Test-Path $dllSrc)) {
            $found = Get-ChildItem -Path $apiRoot -Filter "$mod.dll" -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($found) { $dllSrc = $found.FullName }
        }
        if (-not (Test-Path $pdbSrc)) {
            $found = Get-ChildItem -Path $apiRoot -Filter "$mod.pdb" -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($found) { $pdbSrc = $found.FullName }
        }

        if (Test-Path $dllSrc) {
            Copy-Item -Path $dllSrc -Destination (Join-Path $beStageDir "$mod.dll") -Force
            Write-Host "  [+] be\$mod.dll" -ForegroundColor Green
        } else {
            Write-Host "  [!] MISSING DLL: $mod.dll" -ForegroundColor Red
        }
        if (Test-Path $pdbSrc) {
            Copy-Item -Path $pdbSrc -Destination (Join-Path $beStageDir "$mod.pdb") -Force
            Write-Host "  [+] be\$mod.pdb" -ForegroundColor Green
        } else {
            Write-Host "  [!] WARN: $mod.pdb not found" -ForegroundColor Yellow
        }
    }
}

if ($sortedBeContent.Count -gt 0) {
    Write-Host "Staging BE WebAPI content files..." -ForegroundColor Cyan
    foreach ($rel in $sortedBeContent) {
        $src = Join-Path $apiRoot "WebAPI\$rel"
        if (Test-Path $src) {
            $dst = Join-Path $beStageDir "content\$rel"
            New-Item -ItemType Directory -Force -Path (Split-Path $dst -Parent) | Out-Null
            Copy-Item -Path $src -Destination $dst -Force
            Write-Host "  [+] be\content\$rel" -ForegroundColor Green
        }
    }
}

# ── 6. Stage FE Changed Files ────────────────────────────────────────────────
if ($sortedFeFiles.Count -gt 0) {
    if ($needFeBundle -and -not $SkipBuild) {
        Write-Host "`n=== STEP 4: Rebuilding FE bundle.js (assets/js changed) ===" -ForegroundColor Cyan
        Push-Location $appRoot
        try {
            npm run build
            if ($LASTEXITCODE -ne 0) { throw "npm run build failed." }
        } finally {
            Pop-Location
        }
        $null = $feRelFiles.Add("dist\bundle.js")
        $sortedFeFiles = @($feRelFiles | Sort-Object)
    }

    Write-Host "`n=== STEP 4b: Staging FE Changed Files ===" -ForegroundColor Cyan
    foreach ($rel in $sortedFeFiles) {
        $src = Join-Path $appRoot $rel
        if (Test-Path $src) {
            $dst = Join-Path $feStageDir $rel
            New-Item -ItemType Directory -Force -Path (Split-Path $dst -Parent) | Out-Null
            Copy-Item -Path $src -Destination $dst -Force
            Write-Host "  [+] fe\$rel" -ForegroundColor Green
        } else {
            Write-Host "  [!] MISSING FE FILE: $rel" -ForegroundColor Red
        }
    }
}

# ── 7. Pull Live Backups from Prod Servers (READ-ONLY on Prod) ───────────────
$backupReport = [System.Collections.Generic.List[string]]::new()
if (-not $SkipRemoteBackup) {
    Write-Host "`n=== STEP 5: Pulling Live Backups from Prod Servers ===" -ForegroundColor Cyan
    if ([string]::IsNullOrWhiteSpace($env:EMERGE_PROD_PASSWORD)) {
        Write-Host "[WARN] EMERGE_PROD_PASSWORD is empty in deployment\.env — skipping remote backup pull." -ForegroundColor Yellow
        Write-Host "       Run .\setup.ps1 to set EMERGE_PROD_PASSWORD, then re-run with -SkipBuild -SkipPull." -ForegroundColor Yellow
        $backupReport.Add("SKIPPED: EMERGE_PROD_PASSWORD not set in .env")
    } else {
        $secPwd = ConvertTo-SecureString $env:EMERGE_PROD_PASSWORD -AsPlainText -Force
        $cred   = New-Object System.Management.Automation.PSCredential ($username, $secPwd)

        foreach ($region in $selectedRegions) {
            $ip = $regionServers[$region]
            $regDir = Join-Path $backupBaseDir $region
            Write-Host "`n--- Pulling backup from $($region.ToUpper()) ($ip) ---" -ForegroundColor DarkCyan

            $session = $null
            try {
                $session = New-PSSession -ComputerName $ip -Credential $cred -ErrorAction Stop
                $pulled = 0

                if ($sortedBeModules.Count -gt 0) {
                    $regBeDir = Join-Path $regDir "be"
                    New-Item -ItemType Directory -Force -Path $regBeDir | Out-Null
                    foreach ($mod in $sortedBeModules) {
                        foreach ($ext in @("dll", "pdb")) {
                            $remoteFile = "$remoteApiBin\$mod.$ext"
                            $exists = Invoke-Command -Session $session -ScriptBlock { param($p) Test-Path $p } -ArgumentList $remoteFile
                            if ($exists) {
                                Copy-Item -Path $remoteFile -Destination (Join-Path $regBeDir "$mod.$ext") -FromSession $session -Force
                                $pulled++
                            } else {
                                Write-Host "  [NEW] $remoteFile not on $($region.ToUpper())" -ForegroundColor DarkGray
                            }
                        }
                    }
                }

                if ($sortedFeFiles.Count -gt 0) {
                    $regFeDir = Join-Path $regDir "fe"
                    foreach ($rel in $sortedFeFiles) {
                        $remoteFile = "$remoteUiRoot\$rel"
                        $exists = Invoke-Command -Session $session -ScriptBlock { param($p) Test-Path $p } -ArgumentList $remoteFile
                        if ($exists) {
                            $localDst = Join-Path $regFeDir $rel
                            New-Item -ItemType Directory -Force -Path (Split-Path $localDst -Parent) | Out-Null
                            Copy-Item -Path $remoteFile -Destination $localDst -FromSession $session -Force
                            $pulled++
                        } else {
                            Write-Host "  [NEW] $remoteFile not on $($region.ToUpper())" -ForegroundColor DarkGray
                        }
                    }
                }

                Write-Host "  [OK] $($region.ToUpper()): pulled $pulled live file(s) to backup\$region\" -ForegroundColor Green
                $backupReport.Add("$($region.ToUpper()) ($ip): OK ($pulled files)")
            } catch {
                Write-Host "  [ERROR] $($region.ToUpper()) ($ip): $_" -ForegroundColor Red
                $backupReport.Add("$($region.ToUpper()) ($ip): FAILED - $_")
            } finally {
                if ($session) { Remove-PSSession $session }
            }
        }
    }
}

# ── 8. Write Summary & Open Explorer (STOP for manual review/upload) ─────────
$summaryLines = @(
    "EMERGE PRODUCTION HOTFIX SUMMARY",
    "Generated : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
    "Branch    : $Branch",
    "Changesets: $($csIds -join ', ')",
    "",
    "--- Changeset Notes ---"
) + $changesetNotes + @(
    "",
    "--- Staged BE Modules (copy to C:\inetpub\wwwroot\EmergeAPI\bin\) ---"
) + $(if ($sortedBeModules.Count -gt 0) { $sortedBeModules | ForEach-Object { "  $_.dll + $_.pdb" } } else { @("  (none)") }) + @(
    "",
    "--- Staged FE Files (copy to C:\inetpub\wwwroot\EmergeUI\) ---"
) + $(if ($sortedFeFiles.Count -gt 0) { $sortedFeFiles | ForEach-Object { "  $_" } } else { @("  (none)") }) + @(
    "",
    "--- Remote Backup Status ---"
) + $(if ($backupReport.Count -gt 0) { $backupReport } else { @("  (skipped)") })

$summaryPath = Join-Path $targetDateDir "HOTFIX-SUMMARY.txt"
Set-Content -Path $summaryPath -Value $summaryLines -Encoding UTF8

Write-Host "`n================================================================" -ForegroundColor Green
Write-Host "  HOTFIX STAGED & BACKED UP (READY FOR MANUAL REVIEW & UPLOAD)" -ForegroundColor Green
Write-Host "  Folder : $targetDateDir" -ForegroundColor White
Write-Host "  Summary: $summaryPath" -ForegroundColor White
Write-Host "  (Nothing was pushed to production servers.)" -ForegroundColor Yellow
Write-Host "================================================================" -ForegroundColor Green

if (-not $NoExplorer -and (Test-Path $targetDateDir)) {
    Start-Process explorer.exe -ArgumentList $targetDateDir
}
