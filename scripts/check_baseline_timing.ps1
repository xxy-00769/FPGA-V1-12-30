param(
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName =
        ('s1_timing_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$run = Join-Path $root "build_runs/$RunName"
& (Join-Path $PSScriptRoot 'build.ps1') -PdsHome $PdsHome -Target Baseline -Stage Map -RunName $RunName
$run = (Resolve-Path -LiteralPath $run).Path
$shell = Join-Path $PdsHome 'bin/pds_shell.exe'
$sourceTcl = Join-Path $PSScriptRoot 'baseline_timing.tcl'
$tcl = Join-Path $run 'project/baseline_timing.tcl'
Copy-Item -LiteralPath $sourceTcl -Destination $tcl
$tclHash = (Get-FileHash -LiteralPath $sourceTcl).Hash
$manifest = Get-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Raw | ConvertFrom-Json
$logPath = Join-Path $run 'implementation.log'
$passed = $false
$failure = $null
$exitCode = $null
$placeRoute = $false
try {
    if ((Get-FileHash -LiteralPath $tcl).Hash -ne $tclHash) { throw 'Timing Tcl copy mismatch' }
    Push-Location $run
    try {
        & $shell -file $tcl -work_dir $run -project_name timing_driver 2>&1 |
            Tee-Object -FilePath $logPath
        $exitCode = $LASTEXITCODE
    } finally { Pop-Location }
    $log = Get-Content -LiteralPath $logPath -Raw
    $placeRoute = $log -match '(?m)^FPGA_V1_TIMING_STAGE_PASS Pnr\s*$'
    if ($exitCode -ne 0 -or $log -match '(?m)^[EF]:' -or !$placeRoute -or
        $log -notmatch '(?m)^FPGA_V1_TIMING_STAGE_PASS ReportTiming\s*$') {
        throw "PDS implementation or timing analysis did not complete: exit $exitCode"
    }
    foreach ($inputFile in $manifest.inputs) {
        if ((Get-FileHash -LiteralPath (Join-Path $run $inputFile.path)).Hash -ne $inputFile.sha256) {
            throw "Map input changed before timing review: $($inputFile.path)"
        }
    }
    if ((Get-FileHash -LiteralPath $tcl).Hash -ne $tclHash) { throw 'Timing Tcl input changed' }
    $passed = $true
} catch {
    $failure = $_.Exception.Message
} finally {
    [ordered]@{
        generated_utc = [DateTime]::UtcNow.ToString('o')
        pds_exit_code = $exitCode
        placement_routing_completed = $placeRoute
        report_completed = $passed
        failure = $failure
        timing_signoff = 'NOT_EVALUATED'
        wrapper_sha256 = (Get-FileHash -LiteralPath $PSCommandPath).Hash
        timing_tcl_sha256 = $tclHash
        map_manifest_sha256 = (Get-FileHash -LiteralPath (Join-Path $run 'input_manifest.json')).Hash
        scope = 'Unchanged S1 board top only; no camera/display operation or DDR user traffic'
        bitstream_generated = $false
        programmed_hardware = $false
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'implementation_result.json') -Encoding utf8
}
if (!$passed) { throw "$failure; see $logPath" }
Write-Output "S1 PDS timing report generated (not signoff): $run"
