param(
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [switch]$ForwardClock,
    [switch]$Ref27,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if ($Ref27 -and !$ForwardClock) { throw 'Ref27 is only available with ForwardClock' }
$target = if ($Ref27) { 'HdmiClockForward27Probe' } elseif ($ForwardClock) { 'HdmiClockForwardProbe' } else { 'HdmiPixelProbe' }
& (Join-Path $PSScriptRoot 'build.ps1') -PdsHome $PdsHome -Target $target -Stage Map -RunName $RunName
$run = Join-Path $root "build_runs/$RunName"
$manifestPath = Join-Path $run 'input_manifest.json'
$manifest = Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json
$tcl = Join-Path $run 'project/hdmi_pixel_probe_route.tcl'
$logPath = Join-Path $run 'implementation.log'
$exitCode = $null
$routed = $false
$reported = $false
$failure = $null
try {
    $shell = Join-Path $PdsHome 'bin/pds_shell.exe'
    if ((Get-FileHash -LiteralPath $shell).Hash -ne $manifest.tool_sha256) {
        throw 'PDS executable differs from Map'
    }
    Push-Location $run
    try {
        & $shell -file $tcl -work_dir $run -project_name hdmi_pixel_route_driver 2>&1 |
            Tee-Object -FilePath $logPath
        $exitCode = $LASTEXITCODE
    } finally { Pop-Location }
    $log = Get-Content -Raw -LiteralPath $logPath
    $routed = $log -match '(?m)^FPGA_V1_HDMI_PIXEL_STAGE_COMPLETE Pnr\s*$'
    if ($exitCode -ne 0 -or $log -match '(?m)^[EF]:' -or !$routed -or
        $log -notmatch '(?m)^FPGA_V1_HDMI_PIXEL_STAGE_COMPLETE ReportTiming\s*$') {
        throw "PDS probe implementation or timing analysis did not complete: exit $exitCode"
    }
    foreach ($inputFile in $manifest.inputs) {
        if ((Get-FileHash -LiteralPath (Join-Path $run $inputFile.path)).Hash -ne $inputFile.sha256) {
            throw "Probe input changed: $($inputFile.path)"
        }
    }
    $reported = $true
} catch { $failure = $_.Exception.Message }
finally {
    [ordered]@{
        generated_utc = [DateTime]::UtcNow.ToString('o')
        pds_exit_code = $exitCode
        placement_routing_completed = $routed
        report_completed = $reported
        failure = $failure
        wrapper_sha256 = (Get-FileHash -LiteralPath $PSCommandPath).Hash
        map_manifest_sha256 = (Get-FileHash -LiteralPath $manifestPath).Hash
        scope = $manifest.project.scope
        timing_signoff = 'NOT_EVALUATED'
        hdmi_output_signoff = 'NOT_RUN'
        bitstream_generated = $false
        programmed_hardware = $false
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'implementation_result.json') -Encoding utf8
}
if (!$reported) { throw "$failure; see $logPath" }
Write-Output "HDMI pixel probe routed (not HDMI signoff): $run"
