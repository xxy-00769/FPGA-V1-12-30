param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [ValidateRange(10,3600)][int]$TimeoutSeconds = 2400,
    [switch]$ResetAbortProbe,
    [switch]$CrossBankOrder
)
$ErrorActionPreference = 'Stop'
if ($ResetAbortProbe -and $CrossBankOrder) { throw 'Select only one visibility experiment' }
$root = Split-Path $PSScriptRoot -Parent
$fullResetWaits = !$ResetAbortProbe.IsPresent -and !$CrossBankOrder.IsPresent
if (!$fullResetWaits) {
    $sourceRun = 'ddr_controller_reset_phy_sim_r1'
    $base = Join-Path $root "build_runs/$sourceRun"
} else {
    $sourceRun = 'ddr_diag_extended_local_reset_phy_replay_r3'
    $base = Join-Path $root "build_runs/$sourceRun/snapshot"
}
$run = Join-Path $root "build_runs/$RunName"
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$baseManifestPath = Join-Path $base 'input_manifest.json'
$baseResultPath = Join-Path $base 'result.json'
$benchPath = 'design/sim/ddr_native_visibility_phy_tb.v'
$bench = Join-Path $root 'sim/ddr_native_visibility_phy_tb.v'
$records = @(Get-FileHash -LiteralPath @($PSCommandPath, $baseManifestPath, $baseResultPath, $bench))
$manifest = Get-Content -LiteralPath $baseManifestPath -Raw | ConvertFrom-Json
$baseResult = Get-Content -LiteralPath $baseResultPath -Raw | ConvertFrom-Json
if ($manifest.full_reset_waits -ne $fullResetWaits -or !$manifest.no_vopt -or
    !$baseResult.passed -or !$baseResult.compile_passed -or
    ($fullResetWaits -and (!$manifest.diagnostic -or $baseResult.simulation_exit -ne 0)) -or
    (!$fullResetWaits -and $baseResult.full_reset_waits -ne $false) -or
    $manifest.replaced_wrapper -ne 'design/vendor/DDR3_50H/DDR3_50H.v' -or
    @($manifest.inputs).Count -lt 100) {
    throw 'Expected the matching completed, mapped-controller-reset model reference snapshot'
}
$tools = @{}
foreach ($tool in @('vlib', 'vlog', 'vsim')) {
    $entry = @($manifest.records | Where-Object { (Split-Path $_.path -Leaf) -eq "$tool.exe" })
    if ($entry.Count -ne 1 -or (Get-FileHash -LiteralPath $entry[0].path).Hash -ne $entry[0].sha256) {
        throw "ModelSim tool hash mismatch: $tool"
    }
    $tools[$tool] = $entry[0].path
    $records += Get-FileHash -LiteralPath $tools[$tool]
}

$null = New-Item -ItemType Directory -Path $run
$inputs = @()
$compilePassed = $false
$passed = $false
$simulationExit = $null
$timedOut = $false
$failure = $null
$cases = @()
$resetEvents = [ordered]@{}
$invalidEvents = @()
$bankOrder = [ordered]@{}
$modelErrors = @()
$simulatorErrors = @()
$testbenchPass = $false
try {
    foreach ($entry in $manifest.inputs) {
        $relative = $entry.path.Replace('\','/')
        if ($relative -notmatch '^(?:[a-zA-Z0-9_+.-]+/)*[a-zA-Z0-9_+.-]+$' -or
            ($relative -split '/') -contains '..' -or $relative -eq $benchPath) {
            throw "Unexpected reference path: $relative"
        }
        $source = Join-Path $base $relative
        $destination = Join-Path $run $relative
        $null = New-Item -Force -ItemType Directory -Path (Split-Path $destination -Parent)
        Copy-Item -LiteralPath $source -Destination $destination
        if ((Get-FileHash -LiteralPath $destination).Hash -ne $entry.sha256) {
            throw "Reference snapshot input changed: $relative"
        }
        $inputs += @{path = $relative; sha256 = $entry.sha256}
    }
    Copy-Item -LiteralPath $bench -Destination (Join-Path $run $benchPath)
    $inputs += @{path = $benchPath; sha256 = $records[3].Hash}
    [ordered]@{
        source_run = $sourceRun; simulator = $manifest.simulator
        full_reset_waits = $fullResetWaits; no_vopt = $true; simulation_timeout_seconds = $TimeoutSeconds
        reset_abort_probe = $ResetAbortProbe.IsPresent; cross_bank_order_probe = $CrossBankOrder.IsPresent
        inputs = $inputs
        provenance = @($records | ForEach-Object { @{ path = $_.Path; sha256 = $_.Hash } })
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8

    $simDir = Join-Path $run '07_ddr3_test/ipcore/ddr3_test/sim/modelsim'
    $compileLog = Join-Path $run 'compile.log'
    $simLog = (Join-Path $run 'simulation.log').Replace('\','/')
    Push-Location $simDir
    try {
        & $tools.vlib work
        if ($LASTEXITCODE -ne 0) { throw 'ModelSim vlib failed' }
        & $tools.vlog -sv -work work -mfcu -incr -f compile_inputs.f -y '../../../../../primitives' `
            '+libext+.v' '+incdir+../../example_design/bench/mem' "../../../../../$benchPath" |
            Tee-Object -FilePath $compileLog | Out-Null
        if ($LASTEXITCODE -ne 0 -or
            @(Select-String -LiteralPath $compileLog -Pattern '^Errors: 0, Warnings: 0$').Count -ne 1) {
            throw 'ModelSim compile failed or produced warnings'
        }
        $compilePassed = $true
        $start = [Diagnostics.ProcessStartInfo]::new($tools.vsim)
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.WorkingDirectory = $simDir
        $start.ArgumentList.Add('-c')
        $start.ArgumentList.Add('-novopt')
        if ($ResetAbortProbe) { $start.ArgumentList.Add('-gRESET_ABORT_PROBE=1') }
        if ($CrossBankOrder) { $start.ArgumentList.Add('-gCROSS_BANK_ORDER=1') }
        foreach ($arg in @('work.ddr_native_visibility_phy_tb', '-do',
            'onfinish stop; run -all; quit -code 0 -f', '-l', $simLog)) { $start.ArgumentList.Add($arg) }
        $proc = [Diagnostics.Process]::Start($start)
        try {
            Write-Output "ModelSim visibility comparison: PID $($proc.Id), log $simLog"
            $stdout = $proc.StandardOutput.BaseStream.CopyToAsync([IO.Stream]::Null)
            $stderr = $proc.StandardError.ReadToEndAsync()
            if (!$proc.WaitForExit($TimeoutSeconds * 1000)) {
                $timedOut = $true
                $proc.Kill($true)
                $proc.WaitForExit()
            }
            [void]$stdout.GetAwaiter().GetResult()
            $stderrText = $stderr.GetAwaiter().GetResult()
            if (!$timedOut) {
                $simulationExit = $proc.ExitCode
                if ($stderrText) { throw "ModelSim wrote to stderr: $stderrText" }
            }
        } finally { $proc.Dispose() }
    } finally { Pop-Location }

    [string]$log = if (Test-Path -LiteralPath $simLog) { Get-Content -LiteralPath $simLog -Raw } else { '' }
    $traceFailure = $null
    $casePattern = '(?m)^# DDR_VIS_CASE (\w+) addr=([0-9a-f]+) tail=([0-9a-f]+) wlast=(\d+) result=(\d+) request=(\d+) offer=(\d+) ar=(\d+) pin_first_read=(\d+) rlast=(\d+) pin_last_write=(\d+) pin_writes_at_ar=(\d+)\s*$'
    foreach ($m in [regex]::Matches($log, $casePattern)) {
        $cases += [ordered]@{
            name = $m.Groups[1].Value; read_address = $m.Groups[2].Value
            last_write_address = $m.Groups[3].Value
            user_write_last_ps = [long]$m.Groups[4].Value; transport_write_result_ps = [long]$m.Groups[5].Value
            transport_read_request_ps = [long]$m.Groups[6].Value; user_ar_offer_ps = [long]$m.Groups[7].Value
            user_ar_accept_ps = [long]$m.Groups[8].Value; first_read_command_ps = [long]$m.Groups[9].Value
            user_read_last_ps = [long]$m.Groups[10].Value; last_write_command_ps = [long]$m.Groups[11].Value
            last_burst_write_commands_at_ar = [int]$m.Groups[12].Value
        }
    }
    $modelErrors = @([regex]::Matches($log, '(?im)^# [^\r\n]*\bERROR:[^\r\n]*') | ForEach-Object Value)
    $simulatorErrors = @([regex]::Matches($log, '(?im)^# [^\r\n]*\*\* (?:Error|Fatal)\b[^\r\n]*') | ForEach-Object Value)
    if ($ResetAbortProbe) {
        $events = [ordered]@{
            CONTROL = 'tail_before=11 tail_after=22'
            CUT = 'id=d aw=\d+ wlast=\d+ ar=\d+ reset=\d+ pin_writes_at_cut=\d+ tail_before=22 tail_pending=33 old_r=0'
            HELD = 'checked=\d+ release=\d+ tail=22 dqs_high=[01x]{2} dqs_low=[01x]{2}'
            RECAL = 'ps=\d+ uncal_r=0 uncal_w=0'
            RECOVERED = 'id=d ar=\d+ pin_read=\d+ first_r=\d+ last_r=\d+ beats=16 idle_r=0 idle_w=0'
        }
        foreach ($event in $events.Keys) {
            $matchesForEvent = [regex]::Matches($log, "(?m)^# DDR_HMIC_RESET_$event ($($events[$event]))\s*$")
            if ($matchesForEvent.Count -ne 1) { $invalidEvents += $event; continue }
            $pairs = [ordered]@{}
            foreach ($pair in [regex]::Matches($matchesForEvent[0].Groups[1].Value, '([a-z_]+)=([0-9a-fx]+)')) {
                $key = $pair.Groups[1].Value
                $value = $pair.Groups[2].Value
                $pairs[$key] = if ($key -eq 'id' -or $key -eq 'tail' -or
                    $key.StartsWith('tail_') -or $key.StartsWith('dqs_')) { $value } else { [long]$value }
            }
            $resetEvents[$event.ToLowerInvariant()] = $pairs
        }
        # The IP may cycle DDR RESET again during training.
        $releasePattern = '(?m)^# DDR_HMIC_RESET_DEVICE_RELEASE ps=(\d+) dqs_high=([01x]{2}) dqs_low=([01x]{2})\s*$'
        $resetEvents.device_releases = @(foreach ($m in [regex]::Matches($log, $releasePattern)) {
            [ordered]@{ ps = [long]$m.Groups[1].Value; dqs_high = $m.Groups[2].Value; dqs_low = $m.Groups[3].Value }
        })
        if ($resetEvents.device_releases.Count -eq 0) { $invalidEvents += 'DEVICE_RELEASE' }
        $testbenchPass = [regex]::Matches($log, '(?m)^# PASS ddr_hmic_reset_abort_probe\s*$').Count -eq 1
        if ($invalidEvents.Count -ne 0) {
            $traceFailure = "Missing or repeated reset traces: $($invalidEvents -join ', ')"
        } elseif (($cases.name -join ',') -cne 'no_reset' -or
            !$testbenchPass -or $resetEvents.cut.reset - $resetEvents.cut.ar -ne 1000 -or
            $resetEvents.device_releases[0].ps -le $resetEvents.held.release -or
            $resetEvents.device_releases[-1].ps -ge $resetEvents.recal.ps -or
            $log -notmatch '(?m)^# DDR_VIS_RESET_WAIT ticks200=200 ticks500=500 dfi_period_ps=10000\s*$') {
            $traceFailure = 'Accelerated no-reset control or in-flight-reset probe did not pass'
        }
    } elseif ($CrossBankOrder) {
        $testbenchPass = [regex]::Matches($log, '(?m)^# PASS ddr_hmic_cross_bank_order_trace\s*$').Count -eq 1
        $readPattern = '(?m)^# DDR_BANK_ORDER_READ (\w+) ar=(\d+) rlast=(\d+) fresh=(\d+) old=(\d+) other=(\d+)\s*$'
        $writePattern = '(?im)^# DDR_BANK_ORDER_WRITE (\w+) bank=(\d+) row=([a-f0-9]+) col=([a-f0-9]+) low=([a-f0-9]+) high=([a-f0-9]+) last_ck=(\d+)\s*$'
        $pinPattern = '(?im)^# [^\r\n]+\.memories\[([01])\]\.memory\.data_task: at time (\d+)(?:\.0+)? ps INFO: WRITE @ DQS=\s*bank = (\d+) row = ([a-f0-9]+) col = ([a-f0-9]+) data = ([a-f0-9]+)\s*$'
        $counts = [regex]::Matches($log, '(?m)^# DDR_BANK_ORDER_COUNTS aw=8 wd=128 ar=6 rd=96 bank0_row_changes=(\d+)\s*$')
        $pinWrites = @{}
        foreach ($m in [regex]::Matches($log, $pinPattern)) {
            $a = $m.Groups
            $key = '{0}/{1}/{2}/{3}/{4}' -f $a[1].Value, $a[3].Value,
                [Convert]::ToInt32($a[4].Value,16), [Convert]::ToInt32($a[5].Value,16),
                [Convert]::ToInt32($a[6].Value,16)
            if (!$pinWrites.ContainsKey($key)) { $pinWrites[$key] = [System.Collections.Generic.List[long]]::new() }
            $pinWrites[$key].Add([long]$a[2].Value)
        }
        $readbacks = [ordered]@{}
        $writes = [ordered]@{}
        foreach ($m in [regex]::Matches($log, $readPattern)) {
            $a = $m.Groups
            if ($readbacks.Contains($a[1].Value)) { throw 'Duplicate cross-bank readback trace' }
            $readbacks[$a[1].Value] = [ordered]@{
                ar_ps = [long]$a[2].Value; rlast_ps = [long]$a[3].Value
                fresh = [int]$a[4].Value; old = [int]$a[5].Value; other = [int]$a[6].Value
            }
        }
        foreach ($m in [regex]::Matches($log, $writePattern)) {
            $a = $m.Groups
            if ($writes.Contains($a[1].Value)) { throw 'Duplicate cross-bank write trace' }
            $ck = [long]$a[7].Value
            $dqs = @(foreach ($chip in 0,1) {
                $key = '{0}/{1}/{2}/{3}/{4}' -f $chip, $a[2].Value,
                    [Convert]::ToInt32($a[3].Value,16), [Convert]::ToInt32($a[4].Value,16),
                    [Convert]::ToInt32($a[5+$chip].Value,16)
                $selected = @($pinWrites[$key] | Where-Object { $_ -gt $ck })
                if ($selected.Count -eq 1) { $selected[0] } else { 0L }
            })
            $writes[$a[1].Value] = [ordered]@{ last_ck_ps = $ck; last_dqs_by_chip_ps = $dqs }
        }
        $bankOrder = [ordered]@{ readbacks = $readbacks; writes = $writes; outcome = 'TRACE_INCOMPLETE' }
        if (!$testbenchPass -or $counts.Count -ne 1 -or ($readbacks.Keys -join ',') -cne 'tail,row_lo,row_hi' -or
            ($writes.Keys -join ',') -cne 'row_lo,row_hi,tail' -or
            $log -notmatch '(?m)^# DDR_VIS_RESET_WAIT ticks200=200 ticks500=500 dfi_period_ps=10000\s*$') {
            $traceFailure = 'Missing cross-bank ordering trace or accelerated-wait evidence'
        } else {
            $bankOrder.bank0_row_changes = [int]$counts[0].Groups[1].Value
            $tail = $readbacks.tail
            $prior = @($writes.row_lo, $writes.row_hi)
            $priorEnd = [long](($prior | ForEach-Object { $_.last_dqs_by_chip_ps } | Measure-Object -Maximum).Maximum)
            $lastEnd = [Math]::Max($priorEnd, [long](($writes.tail.last_dqs_by_chip_ps | Measure-Object -Maximum).Maximum))
            $bankOrder.tail_ar_minus_prior_dqs_ps = $tail.ar_ps - $priorEnd
            $bankOrder.tail_rlast_minus_all_dqs_ps = $tail.rlast_ps - $lastEnd
            $bankOrder.prior_pending_at_ar = $priorEnd -gt $tail.ar_ps
            if (@($writes.Values | ForEach-Object { $_.last_dqs_by_chip_ps } | Where-Object { $_ -le 0 }).Count) {
                $traceFailure = 'Missing unique terminal DQS data for one modeled DRAM chip'
            } elseif ($tail.fresh -ne 16) {
                $bankOrder.outcome = 'TAIL_DATA_NOT_CURRENT'
            } elseif ($readbacks.row_lo.old -gt 0 -or $readbacks.row_hi.old -gt 0) {
                $bankOrder.outcome = 'TAIL_MATCH_PRIOR_OLD'
            } elseif ($readbacks.row_lo.other -gt 0 -or $readbacks.row_hi.other -gt 0) {
                $bankOrder.outcome = 'TAIL_MATCH_PRIOR_DATA_ERROR'
            } elseif ($lastEnd -gt $tail.rlast_ps) {
                $bankOrder.outcome = 'TAIL_MATCH_WITH_WRITE_DATA_PENDING'
            } elseif ($bankOrder.bank0_row_changes -lt 3 -or !$bankOrder.prior_pending_at_ar) {
                $bankOrder.outcome = 'PRIOR_WRITE_OVERLAP_NOT_COVERED'
            } elseif ($lastEnd -eq $tail.rlast_ps) {
                $bankOrder.outcome = 'TAIL_RLAST_AT_LAST_DQS'
            } else {
                $bankOrder.outcome = 'TAIL_RLAST_AFTER_LAST_DQS_IN_CASE'
            }
        }
    } else {
        $testbenchPass = [regex]::Matches($log, '(?m)^# PASS ddr_native_visibility_phy aw=9 wd=144 ar=9 rd=144 pin=144/144\s*$').Count -eq 1
        if (($cases.name -join ',') -cne 'same,cross_row,cross_bank' -or !$testbenchPass -or
            $log -notmatch '(?m)^# DDR_VIS_RESET_WAIT ticks200=20000 ticks500=50000 dfi_period_ps=10000\s*$') {
            $traceFailure = 'Full-wait write/readback probe did not pass'
        }
    }
    foreach ($item in $inputs) {
        if ((Get-FileHash -LiteralPath (Join-Path $run $item.path)).Hash -ne $item.sha256 -or
            ($item.path -ne $benchPath -and
             (Get-FileHash -LiteralPath (Join-Path $base $item.path)).Hash -ne $item.sha256)) {
            throw "Snapshot input changed: $($item.path)"
        }
    }
    foreach ($record in $records) {
        if ((Get-FileHash -LiteralPath $record.Path).Hash -ne $record.Hash) {
            throw "Provenance changed: $($record.Path)"
        }
    }
    if ($timedOut) { throw "ModelSim wall-clock timeout ($TimeoutSeconds s)" }
    if ($simulationExit -ne 0 -or $modelErrors.Count -ne 0 -or $simulatorErrors.Count -ne 0 -or
        $log -notmatch '(?m)^# Errors: 0, Warnings: \d+\s*$') {
        throw 'DDR device model or simulator reported errors'
    }
    if ($traceFailure) { throw $traceFailure }
    $passed = $true
} catch {
    $failure = $_.Exception.Message
} finally {
    [ordered]@{
        passed = $passed; compile_passed = $compilePassed; simulation_exit = $simulationExit
        failure = $failure; timed_out = $timedOut; cases = $cases; full_reset_waits = $fullResetWaits
        reset_abort_probe = $ResetAbortProbe.IsPresent; reset_events = $resetEvents
        cross_bank_order_probe = $CrossBankOrder.IsPresent; cross_bank_order = $bankOrder
        invalid_reset_traces = $invalidEvents; testbench_pass_marker = $testbenchPass
        model_error_count = $modelErrors.Count; model_error_samples = @($modelErrors | Select-Object -First 32)
        simulator_error_count = $simulatorErrors.Count; simulator_error_samples = @($simulatorErrors | Select-Object -First 32)
        scope = if ($ResetAbortProbe) {
            'HMIC_S behavioral resetn at one measured in-flight read/write point, accelerated 2/5 us waits; not hardware, full startup, or a flush contract.'
        } elseif ($CrossBankOrder) {
            'One Bank 0 row alternation and Bank 2 tail-first readback in the HMIC_S behavioral model, accelerated 2/5 us waits. The trace compares modeled CK and both DQS data streams; not a hardware fence, startup or timing signoff.'
        } else {
            'Selected 16-beat write/readback sequences in the HMIC_S behavioral model; pin times are sampled command edges, not DQ commit.'
        }
        hardware_clear = 'NOT_ESTABLISHED'; hardware_fence = 'NOT_ESTABLISHED'; physical_timing_signoff = 'NOT_GRANTED'
        bitstream_generated = $false; programmed_hardware = $false
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
if (!$passed) { throw "$failure. See $run" }
Write-Output "DDR model evidence saved: $run"
