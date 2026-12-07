<#
.SYNOPSIS
    Loads key=value pairs from .env into the current PowerShell process environment.
    Never prints secret values to stdout.
#>
param(
    [string]$EnvFile = ""
)

if ([string]::IsNullOrWhiteSpace($EnvFile)) {
    $deployRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..\..\..")).Path
    $EnvFile = Join-Path $deployRoot ".env"
}

if (-not (Test-Path $EnvFile)) {
    $agentsRoot = (Resolve-Path (Join-Path $deployRoot "..")).Path
    throw "Env file not found: $EnvFile`nRun setup first: & `"$(Join-Path $agentsRoot 'setup.ps1')`""
}

$loadedCount = 0
foreach ($rawLine in (Get-Content -Path $EnvFile -Encoding UTF8)) {
    $line = $rawLine.Trim()
    if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith('#')) {
        continue
    }
    $eqIdx = $line.IndexOf('=')
    if ($eqIdx -lt 1) { continue }

    $key = $line.Substring(0, $eqIdx).Trim()
    $val = $line.Substring($eqIdx + 1).Trim()

    # Strip matching surrounding quotes
    if (($val.StartsWith('"') -and $val.EndsWith('"')) -or ($val.StartsWith("'") -and $val.EndsWith("'"))) {
        if ($val.Length -ge 2) {
            $val = $val.Substring(1, $val.Length - 2)
        }
    }

    # Expand %USERPROFILE% and other Windows environment variables
    $val = [Environment]::ExpandEnvironmentVariables($val)

    [Environment]::SetEnvironmentVariable($key, $val, 'Process')
    $loadedCount++
}

Write-Host "[load-env] Loaded $loadedCount entries from $EnvFile (values hidden)." -ForegroundColor DarkGray
