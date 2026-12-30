param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$FromRun,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads'
)
$ErrorActionPreference = 'Stop'
$runs = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../build_runs')).Path
$source = Join-Path $runs $FromRun
$run = Join-Path $runs $RunName
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$manifest = Get-Content -LiteralPath (Join-Path $source 'input_manifest.json') -Raw | ConvertFrom-Json
$result = Get-Content -LiteralPath (Join-Path $source 'result.json') -Raw | ConvertFrom-Json
$shell = Join-Path $PdsHome 'bin/pds_shell.exe'
if ($manifest.constraint_mode -ne 'Audit' -or !$manifest.project.image_quality.dvp_only -or
    !$manifest.project.image_quality.sync_scan_start -or $manifest.project.camera_id -ne 0 -or
    $result.top -ne 'hdmi_ddr_ov5640_top' -or !$result.flow_completed -or
    $result.bitstream_generated -ne $false -or $result.programmed_hardware -ne $false -or
    (Get-FileHash -LiteralPath $shell).Hash -ne $manifest.tool_sha256) {
    throw 'Expected a matching routed CAM0 original-profile scan audit without bitstream'
}
if (((Get-Item -LiteralPath $source).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
    (Get-ChildItem -LiteralPath $source -Recurse -Force -Attributes ReparsePoint | Select-Object -First 1)) {
    throw 'Source snapshot contains a reparse point'
}
$pnr = 'prj_tasks/pnr_1'
$routed = "$pnr/place_route/hdmi_ddr_ov5640_top_pnr.adf"
$project = 'iq_cam0.pds'
$fdc = 'audit.fdc'
$placed = @($routed, $project, $fdc, 'input_manifest.json', 'result.json',
    "$pnr/device_map/hdmi_ddr_ov5640_top_map.adf",
    "$pnr/place_route/report_db/route_pinout_report.db")
if ($manifest.fdc -ne $fdc -or (Get-FileHash -LiteralPath (Join-Path $source $fdc)).Hash -ne $manifest.fdc_sha256 -or
    (Test-Path -LiteralPath (Join-Path $source "$pnr/generate_netlist"))) {
    throw 'Expected the original audit FDC and an unexported implementation'
}
$anchors = [ordered]@{}
foreach ($path in $placed) { $anchors[$path] = (Get-FileHash -LiteralPath (Join-Path $source $path)).Hash }
Copy-Item -LiteralPath $source -Destination $run -Recurse
foreach ($entry in $manifest.project.inputs) {
    if ((Get-FileHash -LiteralPath (Join-Path $run $entry.path)).Hash -ne $entry.sha256) {
        throw "Snapshot input changed: $($entry.path)"
    }
}
function Confirm-PhysicalSnapshot {
    foreach ($path in $placed) {
        if ((Get-FileHash -LiteralPath (Join-Path $source $path)).Hash -ne $anchors[$path] -or
            ($path -ne $project -and (Get-FileHash -LiteralPath (Join-Path $run $path)).Hash -ne $anchors[$path])) {
            throw "Physical replay changed an input: $path"
        }
    }
}
Confirm-PhysicalSnapshot
$tcl = Join-Path $run 'replay_cam0_scan_sdf.tcl'
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'replay_cam0_scan_sdf.tcl') -Destination $tcl
[ordered]@{
    source_run=$FromRun;input_sha256=$anchors
    tool_sha256=$manifest.tool_sha256;tcl_sha256=(Get-FileHash -LiteralPath $tcl).Hash
} | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $run 'scan_sdf_inputs.json') -Encoding utf8
$logPath = Join-Path $run 'scan_sdf.log'
Push-Location $run
try {
    & $shell -file $tcl -work_dir $run -project_name cam0_scan_sdf_replay 2>&1 |
        Tee-Object -FilePath $logPath | Where-Object { $_ -match '^(CAM0_SCAN_SDF_COMPLETE|[EF]:)' }
    $exitCode = $LASTEXITCODE
} finally { Pop-Location }
$log = Get-Content -LiteralPath $logPath -Raw
if ($exitCode -ne 0 -or $log -match '(?m)^[EF]:' -or
    $log -notmatch '(?m)^CAM0_SCAN_SDF_COMPLETE slow\r?$' -or
    $log -notmatch '(?m)^CAM0_SCAN_SDF_COMPLETE fast\r?$') {
    throw "SDF replay did not complete: $logPath"
}
Confirm-PhysicalSnapshot
$exports = [ordered]@{}
$sdfHashes = @()
foreach ($corner in 'slow','fast') {
    $paths = Get-ChildItem -LiteralPath (Join-Path $run $corner) -File
    if (@($paths | Where-Object Extension -eq '.sdf').Count -ne 1 -or
        @($paths | Where-Object Extension -eq '.v').Count -ne 1) {
        throw "Expected one SDF and one simulation netlist for $corner"
    }
    foreach ($path in $paths) { $exports["$corner/$($path.Name)"] = (Get-FileHash -LiteralPath $path.FullName).Hash }
    $sdfHashes += $exports["$corner/$(($paths | Where-Object Extension -eq '.sdf').Name)"]
}
if ($sdfHashes[0] -eq $sdfHashes[1]) { throw 'Slow and fast SDF exports unexpectedly match' }
[ordered]@{
    source_run=$FromRun;export_sha256=$exports;routed_db_sha256=$anchors[$routed]
    timing_signoff='NOT_RUN';board_validation='NOT_RUN';bitstream_generated=$false;programmed_hardware=$false
} | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $run 'scan_sdf_result.json') -Encoding utf8
Write-Output "Both corners exported without rerouting: $run"
