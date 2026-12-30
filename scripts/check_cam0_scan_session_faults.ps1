param(
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9_]+$')][string]$RunName,
    [string]$ModelsimBin='D:/Modelsim/win64',
    [string]$PdsHome='D:/PDS/pango/PDS_2025.2-ads'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$run = Join-Path $root "build_runs/$RunName"
$vsim = Join-Path (Resolve-Path -LiteralPath $ModelsimBin).Path 'vsim.exe'
$bench = 'sim/cam0_ddr_scan_faults_tb.sv'
$specPath = 'project/cam0_ddr_video.json'
$models = Join-Path $PdsHome 'arch/vendor/pango/verilog/simulation'
$files = [System.Collections.Generic.List[object]]::new()
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
function Copy-Input([string]$Relative, [string]$Source=(Join-Path $root $Relative)) {
    $target = Join-Path $run $Relative
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent)
    $hash = (Get-FileHash -LiteralPath $Source).Hash
    Copy-Item -LiteralPath $Source -Destination $target
    if ((Get-FileHash -LiteralPath $target).Hash -ne $hash) { throw "Snapshot mismatch: $Relative" }
    $files.Add(@{path=$Relative; sha256=$hash})
}
$null = New-Item -ItemType Directory -Path $run
$result = [ordered]@{
    passed=$false; scope='512x4 CAM0 DVP to S3/S4 and SDR, two-burst row late-tail and stopped DDR with lock/init held'
    proof_source='Scripted native responder, reset/clear and per-frame visibility proofs'
    limits='Not an HMIC drain/visibility, clock timeout budget, physical reset, or pin/timing proof'
    ddr_phy_simulation='NOT_RUN'; timing_signoff='NOT_RUN'; board_validation='NOT_RUN'; bitstream_generated=$false
}
$saved = @{}
try {
    Copy-Input 'scripts/check_cam0_scan_session_faults.ps1'
    Copy-Input $specPath
    $spec = Get-Content -LiteralPath (Join-Path $run $specPath) -Raw | ConvertFrom-Json
    foreach ($source in $spec.sources) { Copy-Input $source }
    Copy-Input $bench
    Copy-Input 'vendor/event_fifo/GTP_DRM18K.v'
    $primitives = @(foreach ($name in 'GTP_GRS','GTP_BUF','GTP_INV') {
        $path = "vendor/functional/$name.v"
        Copy-Input $path (Join-Path $models "$name.v")
        $path
    }) + 'vendor/event_fifo/GTP_DRM18K.v'
    Copy-Input 'simulator/default.ini' (Join-Path $ModelsimBin '../modelsim.ini')
    Copy-Item -LiteralPath (Join-Path $run 'simulator/default.ini') -Destination (Join-Path $run 'modelsim.ini')
    (Get-Item -LiteralPath (Join-Path $run 'modelsim.ini')).IsReadOnly = $false
    $macro = Join-Path $run 'scan_session_faults.do'
    @(
        'onerror {quit -code 1}'
        'vlib work'
        'vlib usim'
        'vmap work work'
        'vmap usim usim'
        "vlog -work usim $($primitives -join ' ')"
        "vlog -sv -work work $($spec.sources -join ' ') $bench"
        'vsim -voptargs=+acc -onfinish stop -L work -L usim work.cam0_ddr_scan_faults_tb'
        'run -all'
        'quit -code 0'
    ) | Set-Content -LiteralPath $macro -Encoding ascii
    $files.Add(@{path='scan_session_faults.do'; sha256=(Get-FileHash -LiteralPath $macro).Hash})
    $argsList = @('-c','-l','modelsim.log','-do','scan_session_faults.do')
    @{inputs=$files; simulator=$vsim; simulator_sha256=(Get-FileHash -LiteralPath $vsim).Hash; arguments=$argsList} |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8
    foreach ($name in 'LM_LICENSE_FILE','MGLS_LICENSE_FILE') {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name,'Process')
        $value = [Environment]::GetEnvironmentVariable($name,'User')
        if (!$value) { $value = [Environment]::GetEnvironmentVariable($name,'Machine') }
        if ($value) { [Environment]::SetEnvironmentVariable($name,$value,'Process') }
    }
    Push-Location $run
    try {
        & $vsim @argsList
        $result['modelsim_exit_code'] = $LASTEXITCODE
    } finally { Pop-Location }
    $log = Get-Content -LiteralPath (Join-Path $run 'modelsim.log') -Raw
    if ($result.modelsim_exit_code -ne 0 -or $log -match '(?im)^\s*(?:#\s*)?\*\* (Error|Warning|Fatal)' -or
        [regex]::Matches($log,'(?m)Errors: 0, Warnings: 0\s*$').Count -lt 3 -or
        $log -match 'Errors: [1-9]|Warnings: [1-9]') { throw 'ModelSim failed or reported warnings' }
    foreach ($marker in 'cam0_scan_tail_identity','cam0_scan_stop_quarantine','cam0_scan_fresh_session','cam0_ddr_scan_faults_tb') {
        if ([regex]::Matches($log,"(?m)^# PASS $marker\s*$").Count -ne 1) { throw "Missing unique PASS: $marker" }
    }
    $result['observations'] = @([regex]::Matches($log,'(?m)^# (SCAN_CHECK|LATE_TAIL|CLOCK_STOP|RECOVERED) [^\r\n]+') |
        ForEach-Object { $_.Value.Substring(2) })
    foreach ($file in $files) {
        if ((Get-FileHash -LiteralPath (Join-Path $run $file.path)).Hash -ne $file.sha256) {
            throw "Changed: $($file.path)"
        }
    }
    $result['passed'] = $true
} catch { $result['failure'] = $_.Exception.Message }
finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name,$saved[$name],'Process') }
    $result | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
if (!$result.passed) { throw $result.failure }
