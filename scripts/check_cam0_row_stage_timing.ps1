param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$FromRun,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [string]$Python = 'python'
)
$ErrorActionPreference = 'Stop'
$runs = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../build_runs')).Path
$source = Join-Path $runs $FromRun
$run = Join-Path $runs $RunName
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
if (((Get-Item -LiteralPath $runs).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
    ((Get-Item -LiteralPath $source).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
    (Get-ChildItem -LiteralPath $source -Recurse -Force -Attributes ReparsePoint | Select-Object -First 1)) {
    throw 'Expected local build roots without reparse points'
}

$manifest = Get-Content -LiteralPath (Join-Path $source 'input_manifest.json') -Raw | ConvertFrom-Json
$result = Get-Content -LiteralPath (Join-Path $source 'result.json') -Raw | ConvertFrom-Json
$shell = Join-Path $PdsHome 'bin/pds_shell.exe'
$pythonPath = (Get-Command -Name $Python -CommandType Application).Source
$pnr = 'prj_tasks/pnr_1'
$reportDir = "$pnr/report_timing"
$top = 'hdmi_ddr_ov5640_top'
$fdc = 'audit.fdc'
$routed = "$pnr/place_route/${top}_pnr.adf"
$profile = if ($manifest.project.image_quality.cam0_write_rows -eq $true) { 'wr_rows' } else { 'row_deadline' }
if ($manifest.constraint_mode -ne 'Audit' -or $manifest.fdc -ne $fdc -or
    !$manifest.project.image_quality.dvp_only -or !$manifest.project.image_quality.row_deadline -or
    !$manifest.project.image_quality.sync_scan_start -or $manifest.project.camera_id -ne 0 -or
    $result.top -ne $top -or !$result.flow_completed -or $result.pds_exit_code -ne 0 -or
    $result.bitstream_generated -ne $false -or $result.programmed_hardware -ne $false -or
    (Get-FileHash -LiteralPath $shell).Hash -ne $manifest.tool_sha256 -or
    (Get-FileHash -LiteralPath (Join-Path $source $fdc)).Hash -ne $manifest.fdc_sha256 -or
    (Get-FileHash -LiteralPath (Join-Path $source "$reportDir/$top.rtr")).Hash -ne $result.timing_report_sha256) {
    throw 'Expected a matching completed CAM0 row-deadline routing audit without bitstream'
}

$sourcePrefix = $source + [IO.Path]::DirectorySeparatorChar
function Assert-SnapshotRelativePath([string]$path) {
    $resolved = [IO.Path]::GetFullPath($path, $source)
    if ([IO.Path]::IsPathRooted($path) -or
        !$resolved.StartsWith($sourcePrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Snapshot reference leaves the isolated project: $path"
    }
}
[xml]$originalProject = Get-Content -LiteralPath (Join-Path $source 'iq_cam0.pds') -Raw
foreach ($file in $originalProject.SelectNodes('//*[@file]')) {
    Assert-SnapshotRelativePath ($file.GetAttribute('file'))
}
foreach ($entry in $manifest.project.inputs) { Assert-SnapshotRelativePath $entry.path }

$anchors = [ordered]@{}
$fixed = @($fdc, 'iq_cam0.pds', 'input_manifest.json', 'result.json', $routed,
    "$pnr/device_map/${top}_map.adf", "$pnr/place_route/report_db/route_pinout_report.db",
    "$pnr/place_route/${top}_prr_route_optimize.prt", "$reportDir/${top}_exception.rtr",
    'prj_tasks/syn_1/synthesize/report_db/synthesize_report_cdc_summary.db')
$summary = @('check_timing_summary', 'report_clock_interaction', 'report_clock_network_slow',
    'report_clock_network_fast', 'report_timing_clock_summary', 'Input_Ports_Setup_Hold',
    'Output_Ports_Clock_to_out')
$maxPath = 0
foreach ($corner in 'slow','fast') {
    foreach ($kind in 'setup','hold','recovery','removal','mpw') {
        $name = "report_timing_${corner}_${kind}"
        $summary += $name
        if ($kind -in 'setup','hold') {
            [xml]$report = Get-Content -LiteralPath (Join-Path $source "$reportDir/report_db/$name.db") -Raw
            $table = $report.SelectSingleNode("/tables/table[@id='$name']")
            $headers = @($table.SelectNodes('column_headers/data') | ForEach-Object InnerText)
            $column = [Array]::IndexOf($headers, 'Total Endpoints')
            if ($column -lt 0) { throw "Missing endpoint count: $name" }
            $count = ($table.SelectNodes('row') | ForEach-Object {
                [int]$_.SelectNodes('data')[$column].InnerText
            } | Measure-Object -Sum).Sum
            if ($count -le 0) { throw "Missing timed endpoints: $name" }
            $maxPath = [Math]::Max($maxPath, [int]$count)
        }
    }
}
foreach ($path in ($fixed + @($summary | ForEach-Object { "$reportDir/report_db/$_.db" }))) {
    $anchors[$path] = (Get-FileHash -LiteralPath (Join-Path $source $path)).Hash
}
if ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($runs)).AvailableFreeSpace -lt 4GB) {
    throw 'The full R1-style path-detail replay needs at least 4 GiB free'
}
Copy-Item -LiteralPath $source -Destination $run -Recurse
foreach ($path in $anchors.Keys) {
    if ((Get-FileHash -LiteralPath (Join-Path $run $path)).Hash -ne $anchors[$path]) {
        throw "Physical/timing baseline changed before replay: $path"
    }
}
foreach ($entry in $manifest.project.inputs) {
    if ((Get-FileHash -LiteralPath (Join-Path $run $entry.path)).Hash -ne $entry.sha256) {
        throw "Snapshot input changed: $($entry.path)"
    }
}

$tcl = Join-Path $run 'replay_cam0_scan_stage_timing.tcl'
$audit = Join-Path $run 'audit_cam0_scan_stage_timing.py'
$verifiers = [ordered]@{}
foreach ($file in 'replay_cam0_scan_stage_timing.tcl','audit_cam0_scan_stage_timing.py',
    'audit_cam0_stats_timing.py','check_cam0_row_stage_timing.ps1') {
    $snapshotFile = Join-Path $run $file
    if (Test-Path -LiteralPath $snapshotFile) { throw "Refusing existing verifier: $snapshotFile" }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $snapshotFile
    $verifiers[$file] = (Get-FileHash -LiteralPath $snapshotFile).Hash
}
[ordered]@{
    source_run=$FromRun;chain_profile=$profile;source_sha256=$anchors
    tool_sha256=$manifest.tool_sha256;verifier_sha256=$verifiers;max_path=$maxPath
} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'scan_stage_timing_inputs.json') -Encoding utf8

$log = Join-Path $run 'scan_stage_timing_replay.log'
$oldMaxPath = $env:CAM0_SCAN_STAGE_MAX_PATH
Push-Location $run
try {
    $env:CAM0_SCAN_STAGE_MAX_PATH = [string]$maxPath
    & $shell -file $tcl -work_dir $run -project_name cam0_scan_stage_timing_driver 2>&1 |
        Tee-Object -FilePath $log |
        Where-Object { $_ -match '^(Process ".*" (started|done)\.|CAM0_SCAN_STAGE_TIMING_REPLAY_COMPLETE|[EF]:)' }
    $pdsExit = $LASTEXITCODE
    $auditExit = $null
    try {
        if ($pdsExit -ne 0) { throw "Timing replay failed: $log" }
        & $pythonPath -B $audit $run
        $auditExit = $LASTEXITCODE
        if ($auditExit -ne 0) { throw "Interstage audit returned $auditExit : $run" }
    } finally {
        [ordered]@{pds_exit_code=$pdsExit;audit_exit_code=$auditExit} |
            ConvertTo-Json | Set-Content -LiteralPath 'scan_stage_timing_exit_codes.json' -Encoding utf8
    }
} finally {
    $env:CAM0_SCAN_STAGE_MAX_PATH = $oldMaxPath
    Pop-Location
}
