param(
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9_]+$')][string]$RunName,
    [string]$ModelsimBin = 'D:/Modelsim/win64',
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [switch]$WaitForFirstEvent
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$run = Join-Path $root "build_runs/$RunName"
$vsim = Join-Path $ModelsimBin 'vsim.exe'
$top = 'cam0_slot_cadence_tb'
$mode = if ($WaitForFirstEvent) { 'WAIT_FOR_FIRST_EVENT' } else { 'DROP_AT_SOF_BASELINE' }
$simArgs = if ($WaitForFirstEvent) { ' +EXPECT_BLANK_WAIT' } else { '' }
$sources = @(
    'rtl/clock_reset/reset_sync.v', 'rtl/cdc/cdc_bit_sync.v',
    'rtl/capture/camera_dvp_rx.v', 'rtl/capture/camera_event_cdc.v', 'rtl/capture/cam0_ddr_capture.v',
    'vendor/event_fifo/ipml_sdpram_v1_13_event_fifo.v',
    'vendor/event_fifo/ipml_fifo_ctrl_v1_14_event_fifo.v',
    'vendor/event_fifo/ipml_fifo_v1_14_event_fifo.v'
)
$bench = "sim/$top.sv"
$primitives = @('GTP_GRS','GTP_BUF','GTP_INV')
$files = [System.Collections.Generic.List[object]]::new()
function Snapshot([string]$Rel, [string]$Source = (Join-Path $root $Rel)) {
    $dest = Join-Path $run $Rel
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent)
    Copy-Item -LiteralPath $Source -Destination $dest
    $hash = (Get-FileHash -LiteralPath $dest).Hash
    if ($hash -ne (Get-FileHash -LiteralPath $Source).Hash) { throw "Snapshot mismatch: $Rel" }
    $files.Add(@{path=$Rel; sha256=$hash})
}

$null = New-Item -ItemType Directory -Path $run
$passed = $false
$failure = $null
$exitCode = $null
try {
    Snapshot 'scripts/check_cam0_slot_cadence.ps1'
    Snapshot 'project/frame_store.json'
    $spec = Get-Content -LiteralPath (Join-Path $run 'project/frame_store.json') -Raw | ConvertFrom-Json
    $sources += @($spec.sources)
    foreach ($path in ($sources + $bench + 'vendor/event_fifo/GTP_DRM18K.v')) { Snapshot $path }
    foreach ($name in $primitives) {
        Snapshot "vendor/functional/$name.v" (Join-Path $PdsHome "arch/vendor/pango/verilog/simulation/$name.v")
    }
    Snapshot 'simulator/default.ini' (Join-Path $ModelsimBin '../modelsim.ini')
    Copy-Item -LiteralPath (Join-Path $run 'simulator/default.ini') -Destination (Join-Path $run 'modelsim.ini')
    (Get-Item -LiteralPath (Join-Path $run 'modelsim.ini')).IsReadOnly = $false
    $functional = ($primitives | ForEach-Object { "vendor/functional/$_.v" }) -join ' '
    $actions = @(
        'onerror {quit -code 1}', 'vlib work', 'vlib usim', 'vmap work work', 'vmap usim usim',
        "vlog -work usim $functional vendor/event_fifo/GTP_DRM18K.v",
        "vlog -sv -work work $($sources -join ' ') $bench",
        "vsim -voptargs=+acc -onfinish stop -L work -L usim work.$top$simArgs",
        'run -all', 'quit -code 0'
    )
    $macro = Join-Path $run 'slot_cadence.do'
    $actions | Set-Content -LiteralPath $macro -Encoding ascii
    $files.Add(@{path='slot_cadence.do'; sha256=(Get-FileHash -LiteralPath $macro).Hash})
    $arguments = @('-c','-l','modelsim.log','-do','slot_cadence.do')
    @{inputs=$files; simulator=$vsim; simulator_sha256=(Get-FileHash $vsim).Hash; arguments=$arguments} |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8
    foreach ($name in @('LM_LICENSE_FILE','MGLS_LICENSE_FILE')) {
        $value = [Environment]::GetEnvironmentVariable($name,'User')
        if (!$value) { $value = [Environment]::GetEnvironmentVariable($name,'Machine') }
        if ($value) { [Environment]::SetEnvironmentVariable($name,$value,'Process') }
    }
    Push-Location -LiteralPath $run
    try {
        & $vsim @arguments
        $exitCode = $LASTEXITCODE
    } finally { Pop-Location }
    $log = Get-Content -LiteralPath (Join-Path $run 'modelsim.log') -Raw
    if ($exitCode -ne 0 -or $log -match '(?im)^\s*(?:#\s*)?\*\* (Error|Warning|Fatal)' -or
        $log -notmatch '(?m)Errors: 0, Warnings: 0\s*$' -or $log -match 'Errors: [1-9]|Warnings: [1-9]') {
        throw 'ModelSim failed or reported warnings'
    }
    if ($log -notmatch "(?m)^# PASS $top\s*$" -or
        ($log | Select-String '(?m)^# CADENCE phase_cycles=' -AllMatches).Matches.Count -ne 2) {
        throw 'Missing cadence evidence'
    }
    foreach ($file in $files) {
        if ((Get-FileHash -LiteralPath (Join-Path $run $file.path)).Hash -ne $file.sha256) {
            throw "Changed: $($file.path)"
        }
    }
    $passed = $true
} catch { $failure = $_.Exception.Message }
finally {
    @{passed=$passed; failure=$failure; modelsim_exit_code=$exitCode; top=$top; expected_mode=$mode
      scope='Single CAM0 lane, 16x16 continuous synthetic DVP, dual phase snapshots, scripted native writes, fences and display boundary. No hardware, PHY or display timing proof.'
      board_validation='NOT_RUN'; bitstream_generated=$false} |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'modelsim_result.json') -Encoding utf8
}
if (!$passed) { throw $failure }
