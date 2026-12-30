param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [string]$ModelsimBin = 'D:/Modelsim/win64',
    [switch]$Baseline,
    [switch]$WriteRow
)
$ErrorActionPreference = 'Stop'
if ($Baseline -and $WriteRow) { throw '-Baseline is only for the DVP EOF comparison' }
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
$runs = (Resolve-Path -LiteralPath "$root/build_runs").Path
$run = Join-Path $runs $RunName
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$before = Join-Path $runs 'cam0_official_wr_rows_r1'
$slots = Join-Path $runs 'cam0_official_slots_model_r6'
$primitives = Join-Path $PdsHome 'arch/vendor/pango/verilog/simulation'
$files = [Collections.Generic.List[object]]::new()
$null = New-Item -ItemType Directory -Path $run

function Save-Input([string]$Source, [string]$Name, [string]$Expected) {
    $hash = (Get-FileHash -LiteralPath $Source).Hash
    if ($Expected -and $hash -ne $Expected) { throw "Hash mismatch: $Source" }
    [IO.File]::Copy($Source, "$run/$Name")
    if ((Get-FileHash -LiteralPath "$run/$Name").Hash -ne $hash) { throw "Changed: $Name" }
    $files.Add([ordered]@{path=$Name;sha256=$hash;source=$Source})
}
function Save-Recorded([string]$Dir, [object[]]$Inputs, [string]$Source, [string]$Name) {
    $entry = @($Inputs | Where-Object path -CEQ $Source)
    if ($entry.Count -ne 1 -or !$entry[0].sha256) { throw "Missing recorded input: $Source" }
    Save-Input (Join-Path $Dir $Source) $Name $entry[0].sha256
}
$slotInputs = (Get-Content -LiteralPath "$slots/input_manifest.json" -Raw | ConvertFrom-Json).inputs
$sourcesToCopy = @('rtl/clock_reset/reset_sync.v')
if ($WriteRow) {
    $top = 'iq_native_write_row_tb'
    $scope = 'Demo line RAM and S3 native write adapter; synthetic controller, no HMIC, fence or PHY.'
    $sourcesToCopy += @('bringup/iq/iq_native_write_row.v','bringup/iq/iq_native_write_row_tb.sv',
        'rtl/memory/ddr_native_burst.v')
    foreach ($name in 'wr_fram_buf.v','sim_wr_ram.v','GTP_GRS.v','GTP_DRM18K.v') {
        Save-Recorded $slots $slotInputs $name $name
    }
} else {
    $top = 'iq_cam0_dvp_eof_tb'
    $scope = 'Registered synthetic DVP to row and frame-slot ownership; mocked row completion and fence, no HMIC or HDMI.'
    $sourcesToCopy += @('bringup/iq/iq_wr_vsync.v','bringup/iq/iq_write_session.v',
        'bringup/iq/iq_frame_slots.v','bringup/iq/iq_cam0_dvp_eof_tb.sv','rtl/memory/frame_slot_owner.v',
        'rtl/cdc/cdc_bit_sync.v','rtl/clock_reset/power_on_reset.v')
    foreach ($name in 'GTP_GRS.v','GTP_IOCLKBUF.v','GTP_IOCLKDIV.v') {
        Save-Input (Join-Path $primitives $name) $name
    }
}
if ($Baseline) {
    $beforeInputs = (Get-Content -LiteralPath "$before/input_manifest.json" -Raw | ConvertFrom-Json).project.inputs
    Save-Recorded $before $beforeInputs 'iq_dvp_aligned.v' 'iq_dvp_aligned.v'
    Save-Recorded $slots $slotInputs 'current_iq_write_lines.v' 'iq_write_lines.v'
} elseif (!$WriteRow) {
    foreach ($name in 'iq_dvp_aligned.v','iq_write_lines.v') {
        Save-Input (Join-Path $PSScriptRoot $name) $name
    }
}
foreach ($path in $sourcesToCopy) {
    Save-Input (Join-Path $root $path) (Split-Path $path -Leaf)
}
Save-Input $PSCommandPath 'check_cam0_ingress.ps1'
$tools = @{}
foreach ($name in 'vlib','vlog','vsim') {
    $tools[$name] = (Get-FileHash -LiteralPath (Join-Path $ModelsimBin "$name.exe")).Hash
}
[ordered]@{top=$top;baseline=$Baseline.IsPresent;inputs=$files;simulator_sha256=$tools} |
    ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$run/input_manifest.json" -Encoding utf8

function Assert-CleanLog([string]$Path) {
    $text = Get-Content -LiteralPath $Path -Raw
    if ($LASTEXITCODE -ne 0 -or $text -match '(?im)^\s*(?:#\s*)?\*\* (Error|Warning|Fatal)' -or
        $text -notmatch '(?m)Errors: 0, Warnings: 0\s*$' -or $text -match 'Errors: [1-9]|Warnings: [1-9]') {
        throw "ModelSim check failed: $Path"
    }
    $text
}
$saved = @{}
$passed = $false
Push-Location $run
try {
    foreach ($key in 'LM_LICENSE_FILE','MGLS_LICENSE_FILE') {
        $saved[$key] = [Environment]::GetEnvironmentVariable($key,'Process')
        $value = [Environment]::GetEnvironmentVariable($key,'User')
        if ($value) { [Environment]::SetEnvironmentVariable($key,$value,'Process') }
    }
    & (Join-Path $ModelsimBin 'vlib.exe') work
    if ($LASTEXITCODE -ne 0) { throw 'vlib failed' }
    $defines = @(if ($Baseline) { '+define+OLD_FRAME_EOF' })
    $sources = @($files | ForEach-Object { $_.path } | Where-Object { $_ -match '\.s?v$' })
    & (Join-Path $ModelsimBin 'vlog.exe') -sv -work work -timescale 1ns/1ps @defines @sources 2>&1 |
        Tee-Object -FilePath compile.log
    $null = Assert-CleanLog 'compile.log'
    & (Join-Path $ModelsimBin 'vsim.exe') -c -onfinish exit -do 'run -all' "work.$top" 2>&1 |
        Tee-Object -FilePath modelsim.log
    $result = Assert-CleanLog 'modelsim.log'
    $marker = if ($Baseline) { 'REPRO odd-byte 720p passed old EOF and became display-owned' } elseif ($WriteRow) {
        'PASS native write row data, canceled tails and PHY-loss quarantine'
    } else {
        'PASS odd-byte 720p rejected; good pages and same-edge EOF verified'
    }
    if (!$result.Contains($marker)) { throw "Missing: $marker" }
    if (!$Baseline -and !$WriteRow -and !$result.Contains('PASS queued EOF retained the bad verdict')) {
        throw 'Missing deferred EOF check'
    }
    foreach ($file in $files) {
        if ((Get-FileHash -LiteralPath $file.path).Hash -ne $file.sha256) { throw "Changed: $($file.path)" }
    }
    $passed = $true
} finally {
    Pop-Location
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key,$saved[$key],'Process') }
    [ordered]@{
        passed=$passed;top=$top;baseline=$Baseline.IsPresent;scope=$scope
        physical_timing='NOT_RUN';board_validation='NOT_RUN';bitstream_generated=$false
    } | ConvertTo-Json | Set-Content -LiteralPath "$run/result.json" -Encoding utf8
}
