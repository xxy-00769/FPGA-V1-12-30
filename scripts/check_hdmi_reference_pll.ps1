param(
    [Parameter(Mandatory)][string]$DemoArchive,
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [string]$ModelsimBin = 'D:/Modelsim/win64',
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$archive = (Resolve-Path -LiteralPath $DemoArchive).Path
if ((Get-FileHash -LiteralPath $archive).Hash -cne '883DF06E92380319D924FBF97C151FB8678675A88670E90B7D44FBA2309B223C') {
    throw 'Expected the audited MES50HP 05_hdmi_test.rar archive'
}
$model = Join-Path $PdsHome 'arch/vendor/pango/verilog/simulation/GTP_PLL_E3.v'
$tb = Join-Path $root 'sim/hdmi_reference_pll_tb.sv'
$vlib = Join-Path $ModelsimBin 'vlib.exe'
$vlog = Join-Path $ModelsimBin 'vlog.exe'
$vsim = Join-Path $ModelsimBin 'vsim.exe'
$pds = Join-Path $PdsHome 'bin/pds_shell.exe'
$tar = (Get-Command tar.exe -CommandType Application).Source
$toolInputs = @($pds, $tar, $vlib, $vlog, $vsim)
$originals = @(Get-FileHash -LiteralPath (@($archive, $model, $tb, $PSCommandPath) + $toolInputs))
$pdsVersion = (& $pds -version | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $pdsVersion -ne '2025.2') { throw 'Expected PDS 2025.2' }
$simVersion = (& $vsim -version | Out-String).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Cannot query ModelSim version' }

$run = Join-Path $root "build_runs/$RunName"
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$null = New-Item -ItemType Directory -Path $run
$paths = @('05_hdmi_test/ipcore/pll/pll.v', 'GTP_PLL_E3.v', 'hdmi_reference_pll_tb.sv')
$passed = $false
$failure = $null
$measurement = $null
Push-Location $run
try {
    & $tar -xf $archive $paths[0]
    if ($LASTEXITCODE -ne 0) { throw 'Could not extract the single unmodified PLL wrapper' }
    Copy-Item -LiteralPath $model,$tb -Destination $run
    if ((Get-FileHash -LiteralPath $paths[1]).Hash -ne $originals[1].Hash -or
        (Get-FileHash -LiteralPath $paths[2]).Hash -ne $originals[2].Hash) {
        throw 'Copied simulation input differs from its source'
    }
    $copied = @(Get-FileHash -LiteralPath $paths)
    [ordered]@{
        generated_utc = [DateTime]::UtcNow.ToString('o')
        pds_version = $pdsVersion
        modelsim_version = $simVersion
        originals = @($originals | ForEach-Object { @{ path=$_.Path; sha256=$_.Hash } })
        inputs = @($copied | ForEach-Object { @{ path=$_.Path.Substring($run.Length+1); sha256=$_.Hash } })
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath input_manifest.json -Encoding utf8

    & $vlib work
    if ($LASTEXITCODE -ne 0) { throw 'ModelSim vlib failed' }
    & $vlog -sv @paths | Tee-Object -FilePath compile.log
    if ($LASTEXITCODE -ne 0) { throw 'ModelSim vlog failed' }
    & $vsim -c work.hdmi_reference_pll_tb -do 'onfinish stop; run -all; quit -code 0 -f' -l sim.log
    if ($LASTEXITCODE -ne 0) { throw 'ModelSim vsim failed' }
    $log = Get-Content -Raw -LiteralPath sim.log
    $summary = [regex]::Matches($log, '(?m)^# REFERENCE_PLL pixel_ns=(\d+\.\d+) pixel_mhz=(\d+\.\d+) config_ns=(\d+\.\d+) config_mhz=(\d+\.\d+)\s*$')
    if ($summary.Count -ne 1 -or $log -notmatch '(?m)^# HDMI_REFERENCE_PLL_PASS\s*$' -or
        $log -match '(?im)^#.*\*\* (Fatal|Error):') { throw 'Missing self-check or simulation error' }
    $measurement = [ordered]@{
        pixel_period_ns = [double]$summary[0].Groups[1].Value
        pixel_mhz = [double]$summary[0].Groups[2].Value
        config_period_ns = [double]$summary[0].Groups[3].Value
        config_mhz = [double]$summary[0].Groups[4].Value
    }
    foreach ($source in ($originals + $copied)) {
        if ((Get-FileHash -LiteralPath $source.Path).Hash -ne $source.Hash) { throw "Input changed: $($source.Path)" }
    }
    $passed = $true
} catch { $failure = $_.Exception.Message }
finally {
    Pop-Location
    [ordered]@{
        generated_utc = [DateTime]::UtcNow.ToString('o')
        passed = $passed
        failure = $failure
        measurement = $measurement
        scope = 'Unmodified MES50HP demo PLL under the PDS behavioral model only'
        timing_signoff = 'NOT_EVALUATED'
        board_validation = 'NOT_RUN'
        bitstream_generated = $false
        programmed_hardware = $false
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
if (!$passed) { throw "$failure; see $run" }
Write-Output "HDMI reference PLL model measurement passed: $run"
