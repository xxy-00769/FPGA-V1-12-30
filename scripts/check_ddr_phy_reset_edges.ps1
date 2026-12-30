param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [switch]$FullResetWaits,
    [ValidateRange(10,1800)][int]$TimeoutSeconds = 900
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$sourceRun = if ($FullResetWaits) { 'ddr_phy_reset_observation_full_r1' } else { 'ddr_phy_reset_observation_r1' }
$base = Join-Path $root "build_runs/$sourceRun"
$run = Join-Path $root "build_runs/$RunName"
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$baseManifestPath = Join-Path $base 'input_manifest.json'
$baseResultPath = Join-Path $base 'result.json'
$monitor = Join-Path $root 'sim/ddr_phy_reset_edges.v'
$records = @(Get-FileHash -LiteralPath @($PSCommandPath, $baseManifestPath, $baseResultPath, $monitor))
$manifest = Get-Content -Raw -LiteralPath $baseManifestPath | ConvertFrom-Json
$baseResult = Get-Content -Raw -LiteralPath $baseResultPath | ConvertFrom-Json
if (!$manifest.diagnostic -or !$manifest.no_vopt -or
    $manifest.full_reset_waits -ne $FullResetWaits.IsPresent -or $baseResult.diagnostic_simulation -ne 'PASS' -or
    @($manifest.inputs).Count -ne (114 + [int]$FullResetWaits.IsPresent)) {
    throw 'Expected the preserved DDR-only testbench observation'
}
$tools = @{}
foreach ($tool in @('vlib', 'vlog', 'vsim')) {
    $entry = @($manifest.originals | Where-Object { (Split-Path $_.path -Leaf) -eq "$tool.exe" })
    if ($entry.Count -ne 1 -or (Get-FileHash -LiteralPath $entry[0].path).Hash -ne $entry[0].sha256) {
        throw "ModelSim input mismatch: $tool"
    }
    $tools[$tool] = $entry[0].path
    $records += Get-FileHash -LiteralPath $tools[$tool]
}
$null = New-Item -ItemType Directory -Path $run
$inputs = @()
$passed = $false
$failure = $null
$compilePassed = $false
$edges = @()
try {
    foreach ($entry in $manifest.inputs) {
        $relative = $entry.path.Replace('\','/')
        if ($relative -notmatch '^(?:[a-zA-Z0-9_+.-]+/)*[a-zA-Z0-9_+.-]+$' -or
            ($relative -split '/') -contains '..') { throw "Unexpected input path: $relative" }
        $source = Join-Path $base $relative
        $destination = Join-Path $run $relative
        $null = New-Item -Force -ItemType Directory -Path (Split-Path $destination -Parent)
        Copy-Item -LiteralPath $source -Destination $destination
        if ((Get-FileHash -LiteralPath $destination).Hash -ne $entry.sha256) {
            throw "Historical input changed: $relative"
        }
        $inputs += @{path=$relative; sha256=$entry.sha256}
    }
    $monitorPath = 'design/sim/ddr_phy_reset_edges.v'
    Copy-Item -LiteralPath $monitor -Destination (Join-Path $run $monitorPath)
    $inputs += @{path=$monitorPath; sha256=($records | Where-Object Path -eq $monitor).Hash}
    [ordered]@{
        simulator = $manifest.simulator
        source_run = $sourceRun
        full_reset_waits = $FullResetWaits.IsPresent
        inputs = $inputs
        provenance = @($records | ForEach-Object { @{path=$_.Path; sha256=$_.Hash} })
        simulation_timeout_seconds = $TimeoutSeconds
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8

    $simDir = Join-Path $run '07_ddr3_test/ipcore/ddr3_test/sim/modelsim'
    $compileLog = Join-Path $run 'compile.log'
    $simLog = (Join-Path $run 'simulation.log').Replace('\','/')
    Push-Location $simDir
    try {
        & $tools.vlib work
        if ($LASTEXITCODE -ne 0) { throw 'ModelSim vlib failed' }
        & $tools.vlog -sv -work work -mfcu -incr -f compile_inputs.f -y '../../../../../primitives' `
            '+libext+.v' '+incdir+../../example_design/bench/mem' "../../../../../$monitorPath" |
            Tee-Object -FilePath $compileLog | Out-Null
        if ($LASTEXITCODE -ne 0 -or !(Select-String -LiteralPath $compileLog -Pattern '^Errors: 0, Warnings: 0$')) {
            throw 'ModelSim compile failed'
        }
        $compilePassed = $true
        $start = [Diagnostics.ProcessStartInfo]::new($tools.vsim)
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.WorkingDirectory = $simDir
        foreach ($arg in @('-c', '-novopt', 'work.ddr_diagnostic_phy_tb', 'work.ddr_phy_reset_edges',
            '-do', 'onfinish stop; run -all; quit -code 0 -f', '-l', $simLog)) { $start.ArgumentList.Add($arg) }
        $proc = [Diagnostics.Process]::Start($start)
        try {
            $stdout = $proc.StandardOutput.BaseStream.CopyToAsync([IO.Stream]::Null)
            $stderr = $proc.StandardError.ReadToEndAsync()
            if (!$proc.WaitForExit($TimeoutSeconds * 1000)) {
                $proc.Kill($true)
                $proc.WaitForExit()
                throw 'ModelSim wall-clock timeout'
            }
            [void]$stdout.GetAwaiter().GetResult()
            $stderrText = $stderr.GetAwaiter().GetResult()
            $exit = $proc.ExitCode
            if ($stderrText) { throw "ModelSim wrote to stderr: $stderrText" }
        } finally { $proc.Dispose() }
    } finally { Pop-Location }
    $log = Get-Content -Raw -LiteralPath $simLog
    if ($exit -ne 0 -or
        [regex]::Matches($log, '(?m)^# PASS ddr_diagnostic_phy aw=8 wd=128 mask=64 ar=4 rd=64 pin=128/64\s*$').Count -ne 1 -or
        $log -match '(?im)^#.*(?:\*\* (?:Error|Fatal)\b|\bERROR:)' -or
        $log -notmatch '(?m)^# Errors: 0, Warnings: \d+\s*$') { throw 'Behavioral reference did not pass' }
    foreach ($m in [regex]::Matches($log, '(?m)^# DDR_PHY_EDGE (dqs|train) level=([01]) ps=(\d+) gate=([01]) rise=(\d+/\d+/\d+/\d+/\d+) fall=(\d+/\d+/\d+/\d+)\s*$')) {
        $edges += [ordered]@{
            reset = $m.Groups[1].Value; level = [int]$m.Groups[2].Value; at_ps = [long]$m.Groups[3].Value
            gate_request = [int]$m.Groups[4].Value
            last_sys_phy_io_rise_ps = @($m.Groups[5].Value -split '/' | ForEach-Object { [long]$_ })
            last_phy_io_fall_ps = @($m.Groups[6].Value -split '/' | ForEach-Object { [long]$_ })
        }
    }
    if (($edges | Where-Object { $_.reset -eq 'dqs' -and $_.level -eq 0 }).Count -ne 3 -or
        ($edges | Where-Object { $_.reset -eq 'train' -and $_.level -eq 1 }).Count -ne 38 -or
        !($edges | Where-Object { $_.reset -eq 'dqs' -and $_.level -eq 1 }) -or
        !($edges | Where-Object { $_.reset -eq 'train' -and $_.level -eq 0 }) -or
        $edges.Count -ne [regex]::Matches($log, '(?m)^# DDR_PHY_EDGE ').Count) {
        throw 'Monitor did not reproduce legacy release counts and observe both edge directions'
    }
    foreach ($entry in $inputs) {
        if ((Get-FileHash -LiteralPath (Join-Path $run $entry.path)).Hash -ne $entry.sha256) {
            throw "Snapshot input changed: $($entry.path)"
        }
    }
    foreach ($record in $records) {
        if ((Get-FileHash -LiteralPath $record.Path).Hash -ne $record.Hash) {
            throw "Provenance changed: $($record.Path)"
        }
    }
    $passed = $true
} catch {
    $failure = $_.Exception.Message
} finally {
    [ordered]@{
        passed = $passed; compile_passed = $compilePassed; failure = $failure
        edges = $edges
        full_reset_waits = $FullResetWaits.IsPresent
        scope = 'Behavioral model reset and clock edge coincidence, not placed hard-IP ports or STA'
        timing_signoff = 'NOT_GRANTED'; bitstream_generated = $false; programmed_hardware = $false
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
if (!$passed) { throw "$failure. See $run" }
Write-Output "DDR PHY reset-edge observations saved: $run"
