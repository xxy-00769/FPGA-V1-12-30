param(
    [Parameter(Mandatory=$true)]
    [ValidatePattern('^iq_cam0_cdc_probe_[A-Za-z0-9][A-Za-z0-9_-]*$')]
    [string]$RunName,
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads'
)
$ErrorActionPreference = 'Stop'
$runs = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../build_runs')).Path
$source = Join-Path $runs 'iq_cam0_tx_fall_r1'
$run = Join-Path $runs $RunName
$shell = Join-Path $PdsHome 'bin/pds_shell.exe'
$routed = 'prj_tasks/pnr_1/place_route/hdmi_ddr_ov5640_top_pnr.adf'
$reportBase = 'prj_tasks/pnr_1/report_timing/report_db'
$fromPin = 'scan_start/stopped_to_core/sync_pipe[0]/opit_0_inv/CLK'
$toPin = 'scan_start/stopped_to_core/sync_pipe[1]/opit_0_inv/D'
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }

$result = Get-Content -LiteralPath (Join-Path $source 'result.json') -Raw | ConvertFrom-Json
[xml]$project = Get-Content -LiteralPath (Join-Path $source 'iq_cam0.pds') -Raw
if (!$result.flow_completed -or $result.constraint_mode -ne 'Audit' -or
    !(Test-Path -LiteralPath (Join-Path $source $routed) -PathType Leaf)) {
    throw 'Expected a completed CAM0 Audit snapshot with a routed database'
}
foreach ($item in $project.SelectNodes('//*[@file]')) {
    $path = $item.GetAttribute('file')
    if ([IO.Path]::IsPathRooted($path) -or $path -match '(^|[/\\])\.\.([/\\]|$)') {
        throw "Project file points outside the snapshot: $path"
    }
}
$entries = @(Get-Item -LiteralPath $runs,$source) +
    @(Get-ChildItem -LiteralPath $source -Recurse -Force)
if (@($entries | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }).Count) {
    throw 'Snapshot contains a reparse point'
}

function Get-Sha256([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

$hashes = [ordered]@{}
foreach ($file in ($entries | Where-Object { !$_.PSIsContainer } | Sort-Object FullName)) {
    $path = [IO.Path]::GetRelativePath($source,$file.FullName).Replace('\','/')
    $hashes[$path] = Get-Sha256 $file.FullName
}
$null = New-Item -ItemType Directory -Path $run
foreach ($entry in (Get-ChildItem -LiteralPath $source -Force)) {
    Copy-Item -LiteralPath $entry.FullName -Destination $run -Recurse
}
foreach ($path in $hashes.Keys) {
    if ((Get-Sha256 (Join-Path $run $path)) -ne $hashes[$path]) { throw "Copy differs: $path" }
}
$script = Join-Path $run 'replay_cdc_probe.tcl'
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'replay_cdc_probe.tcl') -Destination $script
[ordered]@{
    source_snapshot=$source;launch_pin=$fromPin;capture_pin=$toPin
    source_sha256=$hashes;shell_sha256=(Get-Sha256 $shell)
    wrapper_sha256=(Get-Sha256 $PSCommandPath);script_sha256=(Get-Sha256 $script)
} | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $run 'cdc_probe_inputs.json') -Encoding utf8

$console = Join-Path $run 'cdc_probe.log'
$exitCode = $null
$failure = $null
$commandReturned = $false
$paths = @()
$sourceChanged = @()
$implementationChanged = @()
Push-Location $run
try {
    & $shell -file $script -work_dir $run -project_name iq_cam0 2>&1 |
        Tee-Object -FilePath $console | Where-Object { $_ -match '^CDC_PROBE|^[EF]:' }
    $exitCode = $LASTEXITCODE
    $log = Get-Content -LiteralPath $console -Raw
    $commandReturned = $log -match '(?m)^CDC_PROBE_REPORT_RETURNED\s*$'
    if ($exitCode -ne 0 -or !$commandReturned) {
        $reason = [regex]::Match($log,'(?m)^CDC_PROBE_ERROR (.*)$').Groups[1].Value.Trim()
        throw "Directed command did not finish (exit $exitCode): $reason"
    }
    foreach ($corner in 'slow','fast') {
        foreach ($check in 'setup','hold') {
            $path = "$reportBase/report_timing_${corner}_path_${check}.db"
            $file = Join-Path $run $path
            if (!(Test-Path -LiteralPath $file -PathType Leaf) -or
                (Get-Sha256 $file) -eq $hashes[$path]) { continue }
            [xml]$report = Get-Content -LiteralPath $file -Raw
            $matching = @($report.SelectNodes('/tables/table/row') | Where-Object {
                $data = $_.SelectNodes('data')
                $data[3].InnerText -ceq $fromPin -and $data[4].InnerText -ceq $toPin
            })
            if ($matching.Count -ne 1) { continue }
            $data = $matching[0].SelectNodes('data')
            if ($data[5].InnerText -or $data[6].InnerText -cne 'ddrphy_clkin' -or
                $data[7].InnerText -cne 'ddrphy_clkin' -or
                $data[0].InnerText -notmatch '^-?\d+(\.\d+)?$') {
                throw "Expected a same-domain path without an exception in $path"
            }
            $paths += [ordered]@{corner=$corner;check=$check;slack_ns=$data[0].InnerText;report=$path}
        }
    }
    if ($paths.Count -ne 4) {
        throw 'No complete evidence in fresh timing databases; inspect the directed command log'
    }
} catch {
    $failure = $_.Exception.Message
} finally {
    Pop-Location
    foreach ($path in $hashes.Keys) {
        $original = Join-Path $source $path
        if (!(Test-Path -LiteralPath $original -PathType Leaf) -or
            (Get-Sha256 $original) -ne $hashes[$path]) { $sourceChanged += $path }
        if ($path -eq 'audit.fdc' -or $path -match '^prj_tasks/(syn_1/(compile|synthesize)|pnr_1/(device_map|place_route))/') {
            $copy = Join-Path $run $path
            if (!(Test-Path -LiteralPath $copy -PathType Leaf) -or
                (Get-Sha256 $copy) -ne $hashes[$path]) { $implementationChanged += $path }
        }
    }
    if ($sourceChanged -or $implementationChanged) { $failure = 'Source or copied implementation changed' }
    [ordered]@{
        pds_exit_code=$exitCode;failure=$failure;command_returned=$commandReturned;directed_paths=$paths
        source_changed=$sourceChanged;implementation_changed=$implementationChanged
        timing_signoff='NOT_SIGNED_OFF';bitstream_generated=$false;programmed_hardware=$false
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'cdc_probe_result.json') -Encoding utf8
}
if ($failure) { throw "$failure; see $console" }
