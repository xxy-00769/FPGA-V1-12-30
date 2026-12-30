param(
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [Parameter(Mandatory)]
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$run = (Resolve-Path -LiteralPath (Join-Path $root "build_runs/$RunName")).Path
$manifestPath = Join-Path $run 'input_manifest.json'
$resultPath = Join-Path $run 'result.json'
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
if ($manifest.target -ne 'DdrDiagnostic' -or $manifest.stage -ne 'Map' -or
    $manifest.project.top -ne 'ddr_diagnostic_top' -or $result.passed -ne $true -or
    $result.target -ne 'DdrDiagnostic' -or $result.stage -ne 'Map') {
    throw 'Expected a successfully mapped DdrDiagnostic snapshot'
}
$shell = Join-Path $PdsHome 'bin/pds_shell.exe'
if ((Get-FileHash -LiteralPath $shell).Hash -ne $manifest.tool_sha256) {
    throw 'PDS executable differs from the Map snapshot'
}
$sourceTcl = Join-Path $PSScriptRoot 'ddr_diagnostic_timing.tcl'
$tcl = Join-Path $run 'project/ddr_diagnostic_timing.tcl'
$logPath = Join-Path $run 'implementation.log'
$reportResult = Join-Path $run 'implementation_result.json'
$pnr = Join-Path $run 'prj_tasks/pnr_1'
foreach ($path in @($tcl, $logPath, $reportResult, (Join-Path $pnr 'place_route'),
                    (Join-Path $pnr 'report_timing'))) {
    if (Test-Path -LiteralPath $path) { throw "Refusing existing implementation: $path" }
}
function Assert-MappedInputs {
    foreach ($inputFile in (@($manifest.inputs) + @($manifest.derived_inputs))) {
        if ($null -eq $inputFile) { continue }
        if ((Get-FileHash -LiteralPath (Join-Path $run $inputFile.path)).Hash -ne $inputFile.sha256) {
            throw "Mapped input changed: $($inputFile.path)"
        }
    }
}
Assert-MappedInputs
$tclHash = (Get-FileHash -LiteralPath $sourceTcl).Hash
Copy-Item -LiteralPath $sourceTcl -Destination $tcl
$placeRoute = $false
$reportCompleted = $false
$exitCode = $null
$failure = $null
try {
    if ((Get-FileHash -LiteralPath $tcl).Hash -ne $tclHash) { throw 'Timing Tcl copy mismatch' }
    Push-Location $run
    try {
        & $shell -file $tcl -work_dir $run -project_name ddr_diagnostic_timing_driver 2>&1 |
            Tee-Object -FilePath $logPath
        $exitCode = $LASTEXITCODE
    } finally { Pop-Location }
    $log = Get-Content -LiteralPath $logPath -Raw
    $placeRoute = $log -match '(?m)^FPGA_V1_DDR_DIAGNOSTIC_STAGE_COMPLETE Pnr\s*$'
    if ($exitCode -ne 0 -or $log -match '(?m)^[EF]:' -or !$placeRoute -or
        $log -notmatch '(?m)^FPGA_V1_DDR_DIAGNOSTIC_STAGE_COMPLETE ReportTiming\s*$') {
        throw "PDS implementation or timing analysis did not complete: exit $exitCode"
    }
    Assert-MappedInputs
    if ((Get-FileHash -LiteralPath $tcl).Hash -ne $tclHash) { throw 'Timing Tcl input changed' }
    $reportCompleted = $true
} catch {
    $failure = $_.Exception.Message
} finally {
    [ordered]@{
        generated_utc = [DateTime]::UtcNow.ToString('o')
        pds_exit_code = $exitCode
        placement_routing_completed = $placeRoute
        report_completed = $reportCompleted
        failure = $failure
        timing_signoff = 'NOT_EVALUATED'
        ddr_sstl_trial = $manifest.ddr_sstl_trial -eq $true
        wrapper_sha256 = (Get-FileHash -LiteralPath $PSCommandPath).Hash
        timing_tcl_sha256 = $tclHash
        map_manifest_sha256 = (Get-FileHash -LiteralPath $manifestPath).Hash
        scope = 'DDR-only readback with the existing HMIC_S PHY, without camera or HDMI traffic'
        bitstream_generated = $false
        programmed_hardware = $false
    } | ConvertTo-Json | Set-Content -LiteralPath $reportResult -Encoding utf8
}
if (!$reportCompleted) { throw "$failure; see $logPath" }
Write-Output "DDR diagnostic timing report generated (not signoff): $run"
