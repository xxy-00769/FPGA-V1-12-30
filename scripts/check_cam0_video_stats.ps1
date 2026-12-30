param(
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9_]+$')][string]$RunName,
    [string]$ModelsimBin = 'D:/Modelsim/win64',
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$run = Join-Path $root "build_runs/$RunName"
$vsim = Join-Path $ModelsimBin 'vsim.exe'
$top = 'cam0_video_stats_tb'
$sources = @('rtl/clock_reset/reset_sync.v', 'rtl/cdc/cdc_bit_sync.v',
    'vendor/event_fifo/ipml_sdpram_v1_13_event_fifo.v',
    'rtl/diagnostics/camera_stats_snapshot.v', 'rtl/diagnostics/cam0_video_stats.v',
    'sim/cam0_video_stats_tb.sv')
$markerNames = @('cam0_video_stats_coherent_stall', 'cam0_video_stats_stopped_domain',
    'cam0_video_stats_session_reset', $top)
$files = [System.Collections.Generic.List[object]]::new()
function Snapshot([string]$Rel, [string]$Source = (Join-Path $root $Rel)) {
    $dest = Join-Path $run $Rel
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent)
    Copy-Item -LiteralPath $Source -Destination $dest
    $hash = (Get-FileHash -LiteralPath $dest).Hash
    if ($hash -ne (Get-FileHash -LiteralPath $Source).Hash) { throw "Snapshot mismatch: $Rel" }
    $files.Add(@{path=$Rel; sha256=$hash})
}

if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$null = New-Item -ItemType Directory -Path $run
$passed = $false
$failure = $null
$exitCode = $null
try {
    foreach ($path in (@('scripts/check_cam0_video_stats.ps1', 'vendor/event_fifo/GTP_DRM18K.v') + $sources)) {
        Snapshot $path
    }
    foreach ($name in @('GTP_GRS', 'GTP_BUF', 'GTP_INV')) {
        Snapshot "vendor/functional/$name.v" (Join-Path $PdsHome "arch/vendor/pango/verilog/simulation/$name.v")
    }
    Snapshot 'simulator/default.ini' (Join-Path $ModelsimBin '../modelsim.ini')
    Copy-Item -LiteralPath (Join-Path $run 'simulator/default.ini') -Destination (Join-Path $run 'modelsim.ini')
    (Get-Item -LiteralPath (Join-Path $run 'modelsim.ini')).IsReadOnly = $false
    $macro = Join-Path $run 'cam0_video_stats.do'
    @('onerror {quit -code 1}', 'vlib work', 'vlib usim', 'vmap work work', 'vmap usim usim',
        'vlog -work usim vendor/functional/GTP_GRS.v vendor/functional/GTP_BUF.v vendor/functional/GTP_INV.v vendor/event_fifo/GTP_DRM18K.v',
        "vlog -sv -work work $($sources -join ' ')",
        "vsim -voptargs=+acc -onfinish stop -L work -L usim work.$top", 'run -all', 'quit -code 0') |
        Set-Content -LiteralPath $macro -Encoding ascii
    $files.Add(@{path='cam0_video_stats.do'; sha256=(Get-FileHash -LiteralPath $macro).Hash})
    $arguments = @('-c', '-l', 'modelsim.log', '-do', 'cam0_video_stats.do')
    @{inputs=$files; simulator=$vsim; simulator_sha256=(Get-FileHash -LiteralPath $vsim).Hash; arguments=$arguments} |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8
    foreach ($name in @('LM_LICENSE_FILE', 'MGLS_LICENSE_FILE')) {
        $value = [Environment]::GetEnvironmentVariable($name, 'User')
        if (!$value) { $value = [Environment]::GetEnvironmentVariable($name, 'Machine') }
        if ($value) { [Environment]::SetEnvironmentVariable($name, $value, 'Process') }
    }
    Push-Location $run
    try {
        & $vsim @arguments
        $exitCode = $LASTEXITCODE
    } finally { Pop-Location }
    $log = Get-Content -LiteralPath (Join-Path $run 'modelsim.log') -Raw
    if ($exitCode -ne 0 -or $log -match '(?im)^\s*(?:#\s*)?\*\* (Error|Warning|Fatal)' -or
        $log -notmatch '(?m)Errors: 0, Warnings: 0\s*$' -or $log -match 'Errors: [1-9]|Warnings: [1-9]') {
        throw 'ModelSim failed or reported warnings'
    }
    foreach ($marker in $markerNames) {
        if ($log -notmatch "(?m)^# PASS $marker\s*$") { throw "Missing PASS: $marker" }
    }
    if ($log -notmatch '(?m)^# STATS_TICKS ddr_running=\d+ ddr_clock_paused=\d+\s*$') {
        throw 'Missing sample-window evidence'
    }
    foreach ($file in $files) {
        if ((Get-FileHash -LiteralPath (Join-Path $run $file.path)).Hash -ne $file.sha256) {
            throw "Changed: $($file.path)"
        }
    }
    $passed = $true
} catch { $failure = $_.Exception.Message }
finally {
    @{passed=$passed; failure=$failure; modelsim_exit_code=$exitCode; top=$top
      scope='Independent synthetic capture, DDR and display counter readout. Ticks bound simulated sample edges, not FPS.'
      cdc_signoff='NOT_RUN'; place_route='NOT_RUN'; board_validation='NOT_RUN'; bitstream_generated=$false} |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'modelsim_result.json') -Encoding utf8
}
if (!$passed) { throw $failure }
