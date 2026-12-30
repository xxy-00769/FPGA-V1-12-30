param(
    [Parameter(Mandatory)][string]$DemoArchive,
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [string]$ModelsimBin = 'D:/Modelsim/win64',
    [switch]$Diagnostic,
    [switch]$Reference,
    [switch]$ReferenceBenchAdapter,
    [switch]$FullResetWaits,
    [switch]$NoVopt,
    [ValidateRange(10,1800)][int]$SimulationTimeoutSeconds = 300,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName
)
$ErrorActionPreference = 'Stop'
if ($Reference -and $Diagnostic) { throw 'Choose either reference or diagnostic simulation' }
if ($ReferenceBenchAdapter -and !$Reference) { throw 'ReferenceBenchAdapter requires reference simulation' }
if ($FullResetWaits -and !$Diagnostic) { throw 'FullResetWaits requires diagnostic simulation' }
$simulate = $Diagnostic -or $Reference
if ($NoVopt -and !$simulate) { throw 'NoVopt requires a simulation' }
$root = Split-Path $PSScriptRoot -Parent
$run = Join-Path $root "build_runs/$RunName"
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$archive = (Resolve-Path -LiteralPath $DemoArchive).Path
$archiveHash = (Get-FileHash -LiteralPath $archive).Hash
if ($archiveHash -ne 'D2466863A4EE792AA45AC51F2421D40BAD2303A9C270218742AB8699FA57F667') {
    throw 'Expected the audited MES50HP 07_ddr3_test.rar archive'
}
$tar = (Get-Command tar.exe -CommandType Application).Source
$vlib = Join-Path $ModelsimBin 'vlib.exe'
$vlog = Join-Path $ModelsimBin 'vlog.exe'
$primitives = (Resolve-Path -LiteralPath (
    Join-Path $PdsHome 'arch/vendor/pango/verilog/simulation')).Path
$toolInputs = @($archive, $PSCommandPath, $tar, $vlib, $vlog)
if ($simulate) {
    $vsim = Join-Path $ModelsimBin 'vsim.exe'
    $toolInputs += $vsim
}
if ($Diagnostic) {
    $project = Join-Path $root 'project/ddr_diagnostic.json'
    $design = Get-Content -LiteralPath $project -Raw | ConvertFrom-Json
    if ($design.top -ne 'ddr_diagnostic_top' -or $design.sources[-1] -ne 'vendor/DDR3_50H/DDR3_50H.idf') {
        throw 'Expected the DDR-only board diagnostic project'
    }
    $designPaths = @($design.sources | Where-Object { $_ -clike 'rtl/*.v' })
    $wrapperPaths = @('DDR3_50H.v', 'DDR3_50H_ddrphy_top.v', 'DDR3_50H.idf')
    $testPath = 'sim/ddr_diagnostic_phy_tb.v'
    $designFiles = @($testPath) + $designPaths + @($wrapperPaths | ForEach-Object { "vendor/DDR3_50H/$_" })
    $toolInputs += @($project) + @($designFiles | ForEach-Object { Join-Path $root $_ })
}
$originals = @(Get-FileHash -LiteralPath $toolInputs)
$version = (& $vlog -version | Out-String).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Cannot query ModelSim compiler version' }

$ip = '07_ddr3_test/ipcore/ddr3_test'
$vendorSim = "$ip/sim/modelsim"
$fileListEntry = "$vendorSim/sim_file_list.f"
$relocatedList = "$vendorSim/compile_inputs.f"
$vendorBench = 'example_design/bench/ddr3_tb/ddr_test_top_tb.v'
$primitiveRel = '../../../../../primitives'
$lines = @(& $tar -xOf $archive $fileListEntry)
if ($LASTEXITCODE -ne 0 -or !$lines.Count) { throw 'Could not read the original ModelSim file list' }
$primitivesByName = [ordered]@{}
$entries = @("$ip/ddr3_test.idf", "$ip/sim/modelsim/sim.tcl", $fileListEntry)
$relocated = foreach ($line in $lines) {
    $line = $line.Trim()
    if (!$line) { continue }
    if ($line -cmatch '^\./\.\./\.\./((?:[A-Za-z0-9_]+/)*[A-Za-z0-9_]+\.(?:v|vp|vh))$') {
        $entry = "$ip/$($Matches[1])"
        $entries += $entry
        $line
    } elseif ($line -cmatch '^D:/pango/PDS_2022\.1/ip/system_ip/ipsxb_hmic_s/ipsxb_hmic_eval/ipsxb_hmic_s/(?:\.\./){5}arch/vendor/pango/verilog/simulation/(GTP_[A-Z0-9_]+\.v)$') {
        $name = $Matches[1]
        $primitivesByName[$name] = Join-Path $primitives $name
        "$primitiveRel/$name"
    } elseif ($line -cmatch '^\+define\+(?:SIMULATION|den4096Mb|sg25E|x16)$') {
        $line
    } else {
        throw "Unexpected entry in ModelSim file list: $line"
    }
}
if ($entries.Count -le 3 -or !$primitivesByName.Count) { throw 'Incomplete ModelSim file list' }
$primitiveOriginals = @(Get-FileHash -LiteralPath @($primitivesByName.Values))

$null = New-Item -ItemType Directory -Path $run
$passed = $false
$failure = $null
$compileExit = $null
$compilePassed = $false
$simExit = $null
$behaviorPassed = $false
$referenceElaborated = $false
Push-Location $run
try {
    & $tar -xf $archive @entries
    if ($LASTEXITCODE -ne 0) { throw 'Could not extract the original simulation inputs' }
    $null = New-Item -ItemType Directory -Path primitives
    Copy-Item -LiteralPath @($primitivesByName.Values) -Destination primitives
    if ($Diagnostic) {
        $refWrappers = @('ddr3_test.v', 'ddr3_test_ddrphy_top.v', 'ddr3_test.idf')
        $release = Join-Path $root 'vendor/DDR3_50H'
        for ($i = 0; $i -lt $wrapperPaths.Count; $i++) {
            $current = (Get-Content -Raw -LiteralPath (Join-Path $release $wrapperPaths[$i])).Replace('DDR3_50H','ddr3_test')
            $referenceText = Get-Content -Raw -LiteralPath "$ip/$($refWrappers[$i])"
            if ($wrapperPaths[$i] -clike '*.idf') {
                $currentIp = ([xml]$current).DocumentElement
                $referenceIp = ([xml]$referenceText).DocumentElement
                $currentParams = @($currentIp.SelectNodes('param_list/param') |
                    ForEach-Object OuterXml | Sort-Object -CaseSensitive)
                $referenceParams = @($referenceIp.SelectNodes('param_list/param') |
                    ForEach-Object OuterXml | Sort-Object -CaseSensitive)
                $match = $currentIp.SelectSingleNode('header').OuterXml -ceq $referenceIp.SelectSingleNode('header').OuterXml -and
                    $currentParams.Count -gt 0 -and ($currentParams -join "`n") -ceq ($referenceParams -join "`n")
            } else {
                $match = $current.Trim() -ceq $referenceText.Trim()
            }
            if (!$match) {
                throw "Reference IP does not match the project: $($wrapperPaths[$i])"
            }
        }
        $plainRtl = @($entries | Where-Object { $_ -clike "$ip/rtl/*.v" })
        foreach ($entry in $plainRtl) {
            $current = Join-Path $release $entry.Substring($ip.Length+1)
            $original = Get-FileHash -LiteralPath $current
            if ((Get-FileHash -LiteralPath $entry).Hash -ne $original.Hash) {
                throw "Reference helper does not match the project: $entry"
            }
            $originals += $original
        }
        # Only the reference memory and simulator library replace the demo bench;
        # use the actual project wrappers and board candidate in the simulation.
        $relocated = @($relocated | Where-Object {
            $_ -cnotlike './../../example_design/rtl/*' -and
            $_ -ne "./../../$vendorBench" -and
            $_ -notin @('./../../ddr3_test.v','./../../ddr3_test_ddrphy_top.v')
        })
        $relocated += @($designFiles | Where-Object { $_ -clike '*.v' } |
            ForEach-Object { "../../../../../design/$_" })
        foreach ($source in $designFiles) {
            $destination = "design/$source"
            $null = New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force
            Copy-Item -LiteralPath (Join-Path $root $source) -Destination $destination
        }
        if ($FullResetWaits) {
            $ipWrapper = "../../../../../design/vendor/DDR3_50H/$($wrapperPaths[0])"
            $wrapperIndex = [Array]::IndexOf($relocated, $ipWrapper)
            if ($wrapperIndex -lt 0) { throw 'Missing diagnostic wrapper in simulation inputs' }
            # Keep SIMULATION enabled for the rest of the file list.
            $relocated[$wrapperIndex] = 'ddr_full_reset_wrapper.v'
            $relocated = @('+define+DDR_DIAG_FULL_RESET_WAITS') + $relocated
            $adapter = "$vendorSim/ddr_full_reset_wrapper.v"
            @'
`undef SIMULATION
`include "../../../../../design/vendor/DDR3_50H/DDR3_50H.v"
`define SIMULATION
'@ | Set-Content -LiteralPath $adapter -Encoding ascii
            $entries += $adapter
        }
    } elseif ($ReferenceBenchAdapter) {
        $benchSource = "./../../$vendorBench"
        $benchIndex = [Array]::IndexOf($relocated, $benchSource)
        $bench = Get-Content -Raw -LiteralPath "$ip/$vendorBench"
        $example = Get-Content -Raw -LiteralPath "$ip/example_design/rtl/test_ddr.v"
        if ($benchIndex -lt 0 -or
            $example -cnotmatch '(?m)^\s*assign free_clk = ref_clk\s*;\s*$') {
            throw 'Unexpected reference bench or free-clock binding'
        }
        # The demo uses ref_clk internally and the FSDB calls only dump waveforms.
        foreach ($line in @(
            '(?m)^[ \t]*\.free_clk[ \t]*\([ \t]*free_clk[ \t]*\)[ \t]*,[ \t]*\r?\n',
            '(?m)^[ \t]*\$fsdbDumpfile\("ddr_test_top_tb\.fsdb"\);[ \t]*\r?\n',
            '(?m)^[ \t]*\$fsdbDumpvars\(0,"ddr_test_top_tb"\);[ \t]*\r?\n'
        )) {
            if ([regex]::Matches($bench, $line).Count -ne 1) {
                throw 'Unexpected reference testbench adaptation source'
            }
            $bench = [regex]::Replace($bench, $line, '')
        }
        $relocated[$benchIndex] = 'reference_control_tb.v'
        $adapter = "$vendorSim/reference_control_tb.v"
        Set-Content -LiteralPath $adapter -Value $bench -Encoding ascii -NoNewline
        $entries += $adapter
    }
    $relocated | Set-Content -LiteralPath $relocatedList -Encoding ascii
    $snapshotPaths = $entries + @($primitivesByName.Keys | ForEach-Object { "primitives/$_" }) + $relocatedList
    if ($Diagnostic) { $snapshotPaths += @($designFiles | ForEach-Object { "design/$_" }) }
    $copied = @(Get-FileHash -LiteralPath $snapshotPaths)
    foreach ($item in $primitiveOriginals) {
        $name = Split-Path $item.Path -Leaf
        if ((Get-FileHash -LiteralPath "primitives/$name").Hash -ne $item.Hash) {
            throw "Copied primitive differs: $name"
        }
    }
    $manifest = [ordered]@{
        simulator = $version
        diagnostic = [bool]$Diagnostic
        reference = [bool]$Reference
        reference_bench_adapter = [bool]$ReferenceBenchAdapter
        full_reset_waits = [bool]$FullResetWaits
        no_vopt = [bool]$NoVopt
        simulation_timeout_seconds = $SimulationTimeoutSeconds
        originals = @($originals + $primitiveOriginals | ForEach-Object { @{ path=$_.Path; sha256=$_.Hash } })
        inputs = @($copied | ForEach-Object { @{ path=$_.Path.Substring($run.Length+1); sha256=$_.Hash } })
    }
    $manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath input_manifest.json -Encoding utf8

    $compileLog = Join-Path $run 'compile.log'
    # The reference HDL resolves its literal includes relative to sim/modelsim.
    Push-Location $vendorSim
    try {
        & $vlib work
        if ($LASTEXITCODE -ne 0) { throw 'ModelSim vlib failed' }
        & $vlog -sv -work work -mfcu -incr -f compile_inputs.f -y $primitiveRel '+libext+.v' `
            '+incdir+../../example_design/bench/mem' | Tee-Object -FilePath $compileLog
        $compileExit = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    $log = Get-Content -LiteralPath compile.log -Raw
    $summary = [regex]::Matches($log, '(?m)^Errors: (\d+), Warnings: (\d+)\s*$')
    if ($compileExit -ne 0 -or $summary.Count -ne 1 -or $summary[0].Groups[1].Value -ne '0' -or
        $log -match '(?m)^\*\* (?:Error|Fatal):') {
        throw 'ModelSim compile failed or did not produce a zero-error summary'
    }
    $compilePassed = $true
    if ($simulate) {
        $simLog = (Join-Path $run 'simulation.log').Replace('\','/')
        $simArgs = @('-c')
        if ($NoVopt) { $simArgs += '-novopt' }
        $simTop = if ($Diagnostic) { 'ddr_diagnostic_phy_tb' } else { 'ddr_test_top_tb' }
        $runCommand = if ($Diagnostic) { 'run -all' } else { 'run 1200 us' }
        $simArgs += @("work.$simTop", '-do',
            "onfinish stop; $runCommand; quit -code 0 -f", '-l', $simLog)
        Push-Location $vendorSim
        try {
            $start = [Diagnostics.ProcessStartInfo]::new($vsim)
            $start.UseShellExecute = $false
            $start.CreateNoWindow = $true
            $start.WorkingDirectory = (Get-Location).Path
            foreach ($arg in $simArgs) { $start.ArgumentList.Add($arg) }
            $proc = [Diagnostics.Process]::Start($start)
            try {
                $timeout = [Diagnostics.Stopwatch]::StartNew()
                while (!$proc.WaitForExit(250)) {
                    if ($timeout.Elapsed.TotalSeconds -ge $SimulationTimeoutSeconds) {
                        $proc.Kill($true)
                        $proc.WaitForExit()
                        throw "ModelSim wall-clock timeout ($SimulationTimeoutSeconds s); simulation is not verified"
                    }
                    if (Test-Path -LiteralPath $simLog) {
                        $tail = Get-Content -LiteralPath $simLog -Tail 20
                        if (($tail -join "`n") -match '(?im)^#.*\*\* Fatal\b') {
                            $proc.Kill($true)
                            $proc.WaitForExit()
                            throw 'ModelSim reported a fatal simulation error; see simulation.log'
                        }
                    }
                }
                $simExit = $proc.ExitCode
            } finally {
                $proc.Dispose()
            }
        } finally {
            Pop-Location
        }
        $log = Get-Content -LiteralPath $simLog -Raw
        $referenceElaborated = $Reference -and ($log -match '(?m)^#\s+run 1200 us\s*$')
        $completion = if ($Diagnostic) {
            '(?m)^# PASS ddr_diagnostic_phy '
        } else {
            '(?m)^# .*dfi_init_complete is high now!\s*$'
        }
        if ($simExit -ne 0 -or
            ($Reference -and !$referenceElaborated) -or
            [regex]::Matches($log, $completion).Count -ne 1 -or
            $log -match '(?im)^#.*(?:\*\* (?:Error|Fatal)\b|\bERROR:)' -or
            $log -notmatch '(?m)^(?:# )?Errors: 0, Warnings: \d+\s*$') {
            throw "DDR simulation did not reach the required result for $simTop"
        }
        $behaviorPassed = $true
    }
    foreach ($source in $copied) {
        if ((Get-FileHash -LiteralPath $source.Path).Hash -ne $source.Hash) {
            throw "Snapshot input changed: $($source.Path)"
        }
    }
    $passed = $true
} catch {
    $failure = $_.Exception.Message
} finally {
    foreach ($item in ($originals + $primitiveOriginals)) {
        if ((Get-FileHash -LiteralPath $item.Path).Hash -ne $item.Hash) {
            $failure = "Input changed during the run: $($item.Path)"
            $passed = $false
        }
    }
    Pop-Location
    [ordered]@{
        generated_utc = [DateTime]::UtcNow.ToString('o')
        passed = $passed
        compile_passed = $compilePassed
        compile_exit = $compileExit
        failure = $failure
        reference_elaboration = if (!$Reference) { 'NOT_RUN' } elseif ($referenceElaborated) { 'PASS' } else { 'NOT_VERIFIED' }
        reference_calibration = if (!$Reference) { 'NOT_RUN' } elseif ($behaviorPassed) { 'OBSERVED' } else { 'NOT_VERIFIED' }
        reference_simulation = if (!$Reference) { 'NOT_RUN' } elseif ($behaviorPassed) { 'CALIBRATION_OBSERVED' } else { 'FAIL' }
        diagnostic_simulation = if (!$Diagnostic) { 'NOT_RUN' } elseif ($behaviorPassed) { 'PASS' } else { 'FAIL' }
        simulation_exit = $simExit
        timing_signoff = 'NOT_EVALUATED'
        bitstream_generated = $false
        programmed_hardware = $false
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
if (!$passed) { throw "$failure. See $run" }
$label = if ($Diagnostic) { 'diagnostic behavior passed' } elseif ($Reference) {
    'reference calibration observed'
} else { 'reference compile passed' }
Write-Output "DDR ${label}: $run"
