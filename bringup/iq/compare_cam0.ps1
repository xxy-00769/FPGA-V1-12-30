param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$FromRun,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [string]$PdsHome='D:/PDS/pango/PDS_2025.2-ads',
    [string]$ModelsimBin='D:/Modelsim/win64'
)
$ErrorActionPreference = 'Stop'
$runs = (Resolve-Path (Join-Path $PSScriptRoot '../../build_runs')).Path
$run = Join-Path $runs $RunName
$control = 'official_cam0_audit_r3'
$preview = 'iq_cam0_preview_test5_pnr_r2'
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$meta = @{}
foreach ($id in $control,$FromRun,$preview) {
    $meta[$id] = Get-Content -LiteralPath "$runs/$id/input_manifest.json" -Raw | ConvertFrom-Json
}
$base = $meta[$control]
$trial = $meta[$FromRun]
if (!$trial.project.image_quality.dvp_only -or $trial.project.camera_id -ne 0 -or
    $trial.fdc_sha256 -ne $base.fdc_sha256 -or $trial.tool_sha256 -ne $base.tool_sha256) {
    throw 'Expected the DVP-only trial with the CAM0 control FDC and PDS version'
}
$expected = @($base.project.sources | ForEach-Object {
    if ($_ -eq 'source/rtl/hdmi_ddr_ov5640_top.v') { 'iq_top.v' } else { $_ }
}) + @('cdc_bit_sync.v','iq_dvp_aligned.v','reset_sync.v')
if (($expected -join '|') -cne ($trial.project.sources -join '|')) { throw 'Unexpected source delta' }
foreach ($item in $base.project.inputs) {
    if ((Get-FileHash -LiteralPath "$runs/$FromRun/$($item.path)").Hash -ne $item.sha256) {
        throw "Changed base input: $($item.path)"
    }
}
$null = New-Item -ItemType Directory -Path $run
$files = @()
function Copy-Checked([string]$src, [string]$hash, [string]$origin) {
    $name = Split-Path $src -Leaf
    [IO.File]::Copy($src,"$run/$name")
    if ((Get-FileHash -LiteralPath "$run/$name").Hash -ne $hash) { throw "Changed: $src" }
    [pscustomobject]@{path=$name;sha256=$hash;origin=$origin}
}
$sources = @{}
$sources[$FromRun] = @('source/rtl/cmos_8_16bit.v','iq_dvp_aligned.v','reset_sync.v','cdc_bit_sync.v')
$sources[$preview] = @('camera_dvp_rx.v','preview_bit_sync.v','preview_buffer.v','preview_page_check.v',
    'preview_check_panel.v','ipml_sdpram_v1_13_event_fifo.v')
foreach ($id in $FromRun,$preview) {
    foreach ($file in $sources[$id]) {
        $entry = @($meta[$id].project.inputs | Where-Object path -eq $file)
        if ($entry.Count -ne 1 -or $file -notin $meta[$id].project.sources) { throw "Missing input: $file" }
        $files += Copy-Checked "$runs/$id/$file" $entry[0].sha256 "$id/$file"
    }
}
foreach ($file in 'GTP_GRS.v','GTP_IOCLKBUF.v','GTP_IOCLKDIV.v','GTP_DRM18K.v','cam0_dvp_compare_tb.sv') {
    $src = if ($file -like 'GTP_*') { "$PdsHome/arch/vendor/pango/verilog/simulation/$file" } else { "$PSScriptRoot/$file" }
    $files += Copy-Checked $src (Get-FileHash $src).Hash $file
}
$vsim = "$ModelsimBin/vsim.exe"
[ordered]@{
    control=$control; trial=$FromRun; preview=$preview; base_inputs=$base.project.inputs.Count
    fdc_sha256=$base.fdc_sha256; inputs=$files; wrapper_sha256=(Get-FileHash $PSCommandPath).Hash
    simulator_sha256=(Get-FileHash $vsim).Hash
} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$run/input_manifest.json" -Encoding utf8
$saved = @{}
$pass = $false
Push-Location $run
try {
    foreach ($v in 'LM_LICENSE_FILE','MGLS_LICENSE_FILE') {
        $saved[$v] = [Environment]::GetEnvironmentVariable($v,'Process')
        $value = [Environment]::GetEnvironmentVariable($v,'User')
        if ($value) { [Environment]::SetEnvironmentVariable($v,$value,'Process') }
    }
    & "$ModelsimBin/vlib.exe" work
    if ($LASTEXITCODE) { throw 'vlib failed' }
    $names = $files.path
    & "$ModelsimBin/vlog.exe" -sv -work work -timescale 1ns/1ps @names 2>&1 | Tee-Object -FilePath compile.log
    if ($LASTEXITCODE) { throw 'vlog failed' }
    & $vsim -c -onfinish exit -do 'run -all' work.cam0_dvp_compare_tb 2>&1 | Tee-Object -FilePath simulate.log
    if ($LASTEXITCODE) { throw 'vsim failed' }
    foreach ($log in 'compile.log','simulate.log') {
        $text = Get-Content -Raw -LiteralPath $log
        if ($text -match '\*\* (Warning|Error|Fatal)' -or $text -notmatch 'Errors: 0, Warnings: 0') {
            throw "Review $log"
        }
    }
    foreach ($marker in 'PASS aligned original=921600 trial=921600 test5_rx=921600 samples=57600',
        'PASS pre_overlay=921600 dot_pixels=16 stripe_changes=115200 flat_gray=51200','PASS odd_gap') {
        if (!$text.Contains($marker)) { throw "Missing $marker" }
    }
    $pass = $true
} finally {
    Pop-Location
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key,$saved[$key],'Process') }
    [ordered]@{
        passed=$pass;scope='Synthetic DVP to demo pixel ports and TEST5 pre-overlay page only'
        board_validation='NOT_RUN';ddr_validation='NOT_RUN'
    } | ConvertTo-Json | Set-Content -LiteralPath "$run/result.json" -Encoding utf8
}
