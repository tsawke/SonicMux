[CmdletBinding()]
param(
    [string]$StudioRoot = "C:\Program Files\Huawei\DevEco Studio",
    [int]$Port = 30125,
    [string]$ReportDate = "2026-07-26"
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$projectRoot = Join-Path $repoRoot "harmonyos\SonicMuxHarmony"
$nodeExe = Join-Path $StudioRoot "tools\node\node.exe"
$serverJs = Join-Path $StudioRoot "plugins\openharmony\openharmony-preview-server\index.js"
$auditJs = Join-Path $PSScriptRoot "previewer_pixel_audit.js"
$previewAbc = Join-Path $projectRoot "entry\.preview\default\intermediates\assets\default\ets\modules.abc"
$marker = "sonicmux_previewer_audit_$PID"
$logDir = Join-Path $env:LOCALAPPDATA "Temp\SonicMuxPreviewAudit-$PID"

foreach ($required in @($nodeExe, $serverJs, $auditJs, $previewAbc)) {
    if (-not (Test-Path -LiteralPath $required)) {
        throw "Required Previewer input is missing: $required"
    }
}
if (Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue) {
    throw "Preview Server port $Port is already in use."
}

New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$processInfo = [Diagnostics.ProcessStartInfo]::new()
$processInfo.FileName = $nodeExe
$processInfo.Arguments = (
    '"{0}" -p {1} -tpn {2} -projectType hos -c "{3}" ' +
    '-hosp "{4}" -pjd 195338295 -i "{5}"'
) -f $serverJs, $Port, $marker, $logDir,
    (Join-Path $StudioRoot "plugins\harmony\harmony-preview-server"),
    (Join-Path $projectRoot ".idea")
$processInfo.UseShellExecute = $false
$processInfo.CreateNoWindow = $true
$serverProcess = [Diagnostics.Process]::Start($processInfo)

try {
    for ($attempt = 0; $attempt -lt 50; $attempt += 1) {
        Start-Sleep -Milliseconds 250
        if (Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue) {
            break
        }
    }
    if (-not (Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)) {
        throw "Preview Server did not listen on port $Port."
    }

    $env:SMX_REPO_ROOT = $repoRoot
    $env:SMX_PROJECT_ROOT = $projectRoot
    $env:SMX_STUDIO_ROOT = $StudioRoot
    $env:SMX_PREVIEW_LOG = $logDir
    $env:SMX_PREVIEW_PORT = "$Port"
    $env:SMX_REPORT_DATE = $ReportDate
    & $nodeExe $auditJs
    if ($LASTEXITCODE -ne 0) {
        throw "Previewer pixel audit exited with code $LASTEXITCODE."
    }
}
finally {
    if ($serverProcess -and -not $serverProcess.HasExited) {
        $serverProcess.Kill()
    }
    Get-CimInstance Win32_Process |
        Where-Object {
            $_.ProcessId -ne $PID -and
            $_.Name -in @("Previewer.exe", "cmd.exe", "node.exe") -and
            $_.CommandLine -like "*$marker*"
        } |
        ForEach-Object {
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        }
}
