param(
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [switch]$RearRegional,
    [switch]$RearIoBridge,
    [switch]$FrontOnly,
    [switch]$FrontStats,
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName =
        ('camera_clock_probe_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath (Split-Path $PSScriptRoot -Parent)).Path
if (([int]$FrontOnly.IsPresent + [int]$FrontStats.IsPresent + [int]$RearRegional.IsPresent + [int]$RearIoBridge.IsPresent) -gt 1) {
    throw 'Select only one camera clock probe'
}
$target = if ($RearRegional) { 'CameraClockRegionProbe' }
          elseif ($RearIoBridge) { 'CameraClockIoProbe' }
          elseif ($FrontOnly) { 'CameraFrontClockProbe' }
          elseif ($FrontStats) { 'CameraFrontStatsProbe' }
          else { 'CameraClockProbe' }
& (Join-Path $PSScriptRoot 'build.ps1') -PdsHome $PdsHome -Target $target -Stage Map -RunName $RunName
$run = Join-Path $root "build_runs/$RunName"
$tcl = Join-Path $run 'project/camera_clock_probe_route.tcl'
$logPath = Join-Path $run 'implementation.log'
$manifestPath = Join-Path $run 'input_manifest.json'
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$exitCode = $null
$completed = $false
$failure = $null
try {
    Push-Location $run
    try {
        & (Join-Path $PdsHome 'bin/pds_shell.exe') -file $tcl -work_dir $run -project_name clock_probe_driver 2>&1 |
            Tee-Object -FilePath $logPath
        $exitCode = $LASTEXITCODE
    } finally { Pop-Location }
    $log = Get-Content -LiteralPath $logPath -Raw
    if ($exitCode -ne 0 -or $log -match '(?m)^[EF]:' -or
        $log -notmatch '(?m)^FPGA_V1_PROBE_ROUTE_COMPLETE\s*$') {
        throw "PDS clock probe P&R did not complete: exit $exitCode"
    }
    foreach ($inputFile in $manifest.inputs) {
        if ((Get-FileHash -LiteralPath (Join-Path $run $inputFile.path)).Hash -ne $inputFile.sha256) {
            throw "Probe input changed: $($inputFile.path)"
        }
    }
    $completed = $true
} catch { $failure = $_.Exception.Message }
finally {
    [ordered]@{
        generated_utc = [DateTime]::UtcNow.ToString('o')
        pds_exit_code = $exitCode
        placement_routing_completed = $completed
        failure = $failure
        target = $target
        wrapper_sha256 = (Get-FileHash -LiteralPath $PSCommandPath).Hash
        map_manifest_sha256 = (Get-FileHash -LiteralPath $manifestPath).Hash
        scope = $(if ($FrontStats) {'Offline T12/P20 CDC probe, synthetic data only; review timing and CDC reports separately'}
                  elseif ($FrontOnly) {'Offline T12-only dedicated clock-buffer probe; inspect route before declaring topology'}
                  else {'Offline T12 and W6 dedicated clock-buffer probe; inspect route before declaring topology'})
        physical_io_signoff = 'NOT_RUN'
        timing_signoff = 'NOT_RUN'
        bitstream_generated = $false
        programmed_hardware = $false
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'implementation_result.json') -Encoding utf8
}
if (!$completed) { throw "$failure; see $logPath" }
Write-Output "Clock probe routed (inspect reports; not signoff): $run"
