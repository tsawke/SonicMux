[CmdletBinding()]
param(
    [ValidateSet("Build", "Emulator", "Device")]
    [string]$Require = "Build",
    [switch]$Json,
    [string]$Report
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$projectRoot = Join-Path $repoRoot "harmonyos\SonicMuxHarmony"
$studioRoot = "C:\Program Files\Huawei\DevEco Studio"
$studioExe = Join-Path $studioRoot "bin\devecostudio64.exe"
$nodeExe = Join-Path $studioRoot "tools\node\node.exe"
$hvigorJs = Join-Path $studioRoot "tools\hvigor\bin\hvigorw.js"
$emulatorExe = Join-Path $studioRoot "tools\emulator\Emulator.exe"
$bundledHdc = Join-Path $studioRoot "sdk\default\openharmony\toolchains\hdc.exe"
$userSdkRoot = Join-Path $env:LOCALAPPDATA "OpenHarmony\Sdk"
$userHdc = Get-ChildItem -LiteralPath $userSdkRoot -Recurse -Filter "hdc.exe" `
    -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
$hdcExe = if (Test-Path -LiteralPath $bundledHdc) { $bundledHdc } else { $userHdc }
$hapPath = Join-Path $projectRoot "entry\build\default\outputs\default\entry-default-unsigned.hap"
$profilePath = Join-Path $projectRoot "build-profile.json5"

$checks = [System.Collections.Generic.List[object]]::new()

function Add-Check {
    param(
        [string]$Name,
        [ValidateSet("PASS", "WARN", "FAIL")]
        [string]$Status,
        [string]$Detail,
        [string]$Gate
    )
    $checks.Add([PSCustomObject]@{
        Name = $Name
        Status = $Status
        Detail = $Detail
        Gate = $Gate
    })
}

Add-Check "Harmony project" `
    $(if (Test-Path -LiteralPath $projectRoot) { "PASS" } else { "FAIL" }) `
    $projectRoot "Build"
Add-Check "DevEco Studio" `
    $(if (Test-Path -LiteralPath $studioExe) { "PASS" } else { "FAIL" }) `
    $studioExe "Build"
Add-Check "DevEco Node" `
    $(if (Test-Path -LiteralPath $nodeExe) { "PASS" } else { "FAIL" }) `
    $nodeExe "Build"
Add-Check "Hvigor wrapper" `
    $(if (Test-Path -LiteralPath $hvigorJs) { "PASS" } else { "FAIL" }) `
    $hvigorJs "Build"

$sdkVersions = @()
if (Test-Path -LiteralPath $userSdkRoot) {
    $sdkVersions = Get-ChildItem -LiteralPath $userSdkRoot -Directory |
        Where-Object { $_.Name -match "^\d+$" } |
        Sort-Object { [int]$_.Name } |
        Select-Object -ExpandProperty Name
}
$bundledSdk = Join-Path $studioRoot "sdk\default"
$sdkReady = $sdkVersions.Count -gt 0 -or (Test-Path -LiteralPath $bundledSdk)
$sdkDetail = "User APIs: $($sdkVersions -join ', '); bundled: $bundledSdk"
Add-Check "HarmonyOS SDK" $(if ($sdkReady) { "PASS" } else { "FAIL" }) $sdkDetail "Build"

$hapReady = Test-Path -LiteralPath $hapPath
$hapDetail = if ($hapReady) {
    $item = Get-Item -LiteralPath $hapPath
    "{0} ({1:N0} bytes, {2})" -f $item.FullName, $item.Length, $item.LastWriteTime
} else {
    "No unsigned HAP has been built yet"
}
Add-Check "Unsigned HAP artifact" $(if ($hapReady) { "PASS" } else { "WARN" }) $hapDetail "Build"

$signedConfig = $false
if (Test-Path -LiteralPath $profilePath) {
    $profile = Get-Content -LiteralPath $profilePath -Raw
    $signedConfig = $profile -notmatch '"signingConfigs"\s*:\s*\[\s*\]'
}
$signingDetail = if ($signedConfig) {
    "A signing configuration is present; verify it in Project Structure"
} else {
    "No signing material in source; use DevEco automatic debug signing"
}
Add-Check "Install signing" $(if ($signedConfig) { "PASS" } else { "WARN" }) $signingDetail "Device"

$hypervisorText = (& systeminfo.exe 2>$null | Out-String)
$hypervisorReady = $hypervisorText -match "(?i)A hypervisor has been detected"
try {
    $hypervisorReady = $hypervisorReady -or
        [bool](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).HypervisorPresent
} catch {
    # systeminfo remains the fallback on hosts where CIM is unavailable.
}
Add-Check "Windows hypervisor" `
    $(if ($hypervisorReady) { "PASS" } else { "WARN" }) `
    $(if ($hypervisorReady) {
        "Windows reports hypervisor/Hyper-V support"
    } else {
        "Not detected; enable CPU virtualization and Windows hypervisor features"
    }) "Emulator"

$emulatorInstalled = Test-Path -LiteralPath $emulatorExe
Add-Check "Emulator program" `
    $(if ($emulatorInstalled) { "PASS" } else { "FAIL" }) `
    $emulatorExe "Emulator"

$hvdOutput = ""
$hvdReady = $false
if ($emulatorInstalled) {
    $hvdOutput = (& $emulatorExe -list 2>&1 | Out-String).Trim()
    $hvdReady = $LASTEXITCODE -eq 0 -and
        $hvdOutput -notmatch "(?i)empty|not found|no device" -and
        -not [string]::IsNullOrWhiteSpace($hvdOutput)
}
$hvdDetail = if ($hvdReady) {
    $hvdOutput
} else {
    "No local HVD/image. Device Manager requires an authorized HUAWEI ID to download one."
}
Add-Check "Local HVD image" $(if ($hvdReady) { "PASS" } else { "WARN" }) $hvdDetail "Emulator"

$hdcInstalled = $hdcExe -and (Test-Path -LiteralPath $hdcExe)
$targetsOutput = ""
$targetReady = $false
if ($hdcInstalled) {
    $targetsOutput = (& $hdcExe list targets 2>&1 | Out-String).Trim()
    $targetReady = $LASTEXITCODE -eq 0 -and
        $targetsOutput -notmatch "\[Empty\]" -and
        -not [string]::IsNullOrWhiteSpace($targetsOutput)
}
Add-Check "HDC target" `
    $(if ($targetReady) { "PASS" } else { "WARN" }) `
    $(if ($targetReady) { $targetsOutput } else { "No running Emulator or connected device" }) `
    "Device"

$portDetails = [System.Collections.Generic.List[string]]::new()
$portsFree = $true
foreach ($port in @(8765, 49152, 49153)) {
    $tcp = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
    $udp = Get-NetUDPEndpoint -LocalPort $port -ErrorAction SilentlyContinue
    if ($tcp -or $udp) {
        $portsFree = $false
        $portDetails.Add("$port=in-use")
    } else {
        $portDetails.Add("$port=free")
    }
}
Add-Check "Simulator ports" `
    $(if ($portsFree) { "PASS" } else { "WARN" }) `
    ($portDetails -join "; ") "Build"

$buildReady = -not ($checks | Where-Object {
    $_.Gate -eq "Build" -and $_.Status -eq "FAIL"
})
$emulatorReady = $buildReady -and $emulatorInstalled -and $hvdReady -and $targetReady
$deviceReady = $buildReady -and $targetReady -and $signedConfig
$requiredReady = switch ($Require) {
    "Build" { $buildReady }
    "Emulator" { $emulatorReady }
    "Device" { $deviceReady }
}

$summary = [PSCustomObject]@{
    GeneratedAt = (Get-Date).ToString("o")
    RequiredGate = $Require
    RequiredGateReady = [bool]$requiredReady
    BuildReady = [bool]$buildReady
    EmulatorReady = [bool]$emulatorReady
    SignedDeviceRunReady = [bool]$deviceReady
    Checks = $checks
    NextActions = @(
        if (-not $hvdReady) {
            "DevEco Studio > Tools > Device Manager > Local Emulator: sign in with an authorized HUAWEI ID, download a compatible Phone image, create an HVD, and start it."
        }
        if (-not $signedConfig) {
            "DevEco Studio > File > Project Structure > Signing Configs: enable automatic debug signing before installing to an Emulator/device."
        }
        if (-not $targetReady) {
            "Start the Emulator or connect a HarmonyOS device, then confirm with hdc list targets."
        }
    )
}

$jsonText = $summary | ConvertTo-Json -Depth 6
if ($Report) {
    $reportPath = [System.IO.Path]::GetFullPath($Report)
    $reportDirectory = Split-Path -Parent $reportPath
    if (-not (Test-Path -LiteralPath $reportDirectory)) {
        New-Item -ItemType Directory -Path $reportDirectory | Out-Null
    }
    [System.IO.File]::WriteAllText(
        $reportPath,
        $jsonText + [Environment]::NewLine,
        [System.Text.UTF8Encoding]::new($false)
    )
}

if ($Json) {
    $jsonText
} else {
    $checks | Format-Table Status, Name, Gate, Detail -Wrap -AutoSize
    Write-Host ""
    Write-Host "Build ready          : $buildReady"
    Write-Host "Emulator ready       : $emulatorReady"
    Write-Host "Signed device ready  : $deviceReady"
    Write-Host "Required gate ($Require): $requiredReady"
    if ($summary.NextActions.Count -gt 0) {
        Write-Host ""
        Write-Host "Next actions:"
        foreach ($action in $summary.NextActions) {
            Write-Host "  - $action"
        }
    }
}

if ($requiredReady) {
    exit 0
}
exit 1
