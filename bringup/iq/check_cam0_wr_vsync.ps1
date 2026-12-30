param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$FromRun,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [string]$PdsHome='D:/PDS/pango/PDS_2025.2-ads',
    [string]$ModelsimBin='D:/Modelsim/win64'
)
$ErrorActionPreference = 'Stop'
$runs = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../build_runs')).Path
$control = 'cam0_official_dvp_only_r1'
$from = Join-Path $runs $FromRun
$run = Join-Path $runs $RunName
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$base = Get-Content -LiteralPath "$runs/$control/input_manifest.json" -Raw | ConvertFrom-Json
$trial = Get-Content -LiteralPath "$from/input_manifest.json" -Raw | ConvertFrom-Json
if ($trial.project.camera_id -ne 0 -or $trial.constraint_mode -ne 'Audit' -or
    !$trial.project.image_quality.dvp_only -or !$trial.project.image_quality.wr_vsync_align -or
    $trial.fdc_sha256 -ne $base.fdc_sha256 -or $trial.tool_sha256 -ne $base.tool_sha256) {
    throw 'Expected a camera 0 DVP-only plus VSYNC retime snapshot on the control FDC and PDS version'
}
$expected = @($base.project.sources | ForEach-Object {
    switch -CaseSensitive ($_) {
        'source/rtl/fram_buf.v' { 'iq_fram_buf.v' }
        'source/rtl/wr_buf.v' { 'iq_wr_buf.v' }
        default { $_ }
    }
}) + 'iq_wr_vsync.v'
if (Compare-Object -ReferenceObject $expected -DifferenceObject $trial.project.sources -CaseSensitive) {
    throw 'Unexpected source delta'
}
foreach ($item in $base.project.inputs | Where-Object path -ne 'iq_top.v') {
    if ((Get-FileHash -LiteralPath "$from/$($item.path)").Hash -ne $item.sha256) {
        throw "Changed control input: $($item.path)"
    }
}

$top = [IO.File]::ReadAllText("$from/iq_top.v")
$frame = [IO.File]::ReadAllText("$from/iq_fram_buf.v")
if ($top -cnotmatch '\biq_wr_vsync\s+wr_vsync_align\s*\(\s*\.pclk\(cmos1_pclk\),\s*\.vs_pclk\(cmos1_vsync_d0\),\s*\.vs_wr\(wr_vsync_pixel\)' -or
    $top -cnotmatch 'assign\s+vs_in_test\s*=\s*cmos1_vsync_d0\s*;' -or
    $top -cnotmatch '\.wr_fsync_pixel\(wr_vsync_pixel\),\s*\.wr_fsync\(vs_in_test\)' -or
    $frame -cnotmatch '\.wr_fsync_pixel\(wr_fsync_pixel\),\s*\.wr_fsync\(wr_fsync\)') {
    throw 'Snapshot wiring does not match the raw DDR and retimed writer VSYNC used in the testbench'
}

$null = New-Item -ItemType Directory -Path $run
$files = @()
function Copy-Checked([string]$Source, [string]$Hash, [string]$Origin) {
    $name = Split-Path $Source -Leaf
    [IO.File]::Copy($Source,"$run/$name")
    if ((Get-FileHash -LiteralPath "$run/$name").Hash -ne $Hash) { throw "Changed: $Source" }
    [pscustomobject]@{path=$name;sha256=$Hash;origin=$Origin}
}
$ramName = 'ipml_sdpram_v1_6_wr_fram_buf.v'
foreach ($path in 'iq_top.v','iq_fram_buf.v','iq_wr_buf.v','iq_wr_vsync.v',
    'iq_dvp_aligned.v','reset_sync.v','cdc_bit_sync.v','source/rtl/wr_fram_buf/wr_fram_buf.v',
    "source/rtl/wr_fram_buf/rtl/$ramName") {
    $entry = @($trial.project.inputs | Where-Object path -ceq $path)
    if ($entry.Count -ne 1) { throw "Missing snapshot input: $path" }
    $files += Copy-Checked "$from/$path" $entry[0].sha256 "$FromRun/$path"
}

# The existing IQ simulation uses the shipped primitive with two grounded
# address padding bits and an unconnected WWCONF output in this wrapper only.
$ram = "$run/$ramName"
if ((Get-FileHash -LiteralPath $ram).Hash -ne '0E22059FE11C9FD49EE34BA22A464B30775A9E6EF8DEC467F223731A6E9A3F6F') {
    throw 'Unexpected demo RAM wrapper revision'
}
$ramSource = [IO.File]::ReadAllText($ram)
foreach ($port in 'A','B') {
    $bus = if ($port -eq 'A') { 'wr_addr_bus' } else { 'rd_addr_bus' }
    $width = "ADDR_WIDTH_$port"
    $pattern = "wire\s+\[$width-1:0\]\s+$bus\s*;"
    if ([regex]::Matches($ramSource,$pattern).Count -ne 1) { throw "Unexpected declaration: $bus" }
    $ramSource = $ramSource -creplace $pattern,"wire [$width+1:0] $bus;`nassign ${bus}[$width+1:$width] = 2'b00;"
}
if ([regex]::Matches($ramSource,'\.RSTB\(rd_rst\)').Count -ne 1) { throw 'Unexpected DDR RAM primitive binding' }
$ramSource.Replace('.RSTB(rd_rst)', '.RSTB(rd_rst), .WWCONF()') |
    Set-Content -LiteralPath "$run/sim_wr_ram.v" -Encoding ascii
$files += [pscustomobject]@{
    path='sim_wr_ram.v';sha256=(Get-FileHash -LiteralPath "$run/sim_wr_ram.v").Hash;derived_from=$ramName
}
$models = Join-Path $PdsHome 'arch/vendor/pango/verilog/simulation'
foreach ($name in 'GTP_GRS.v','GTP_IOCLKBUF.v','GTP_IOCLKDIV.v','GTP_DRM18K.v','cam0_wr_vsync_tb.sv') {
    $src = if ($name -like 'GTP_*') { Join-Path $models $name } else { Join-Path $PSScriptRoot $name }
    $files += Copy-Checked $src (Get-FileHash -LiteralPath $src).Hash $name
}
$vsim = Join-Path $ModelsimBin 'vsim.exe'
$vlog = Join-Path $ModelsimBin 'vlog.exe'
[ordered]@{
    from_run=$FromRun;control=$control;fdc_sha256=$trial.fdc_sha256;inputs=$files
    build_manifest_sha256=(Get-FileHash -LiteralPath "$from/input_manifest.json").Hash
    script_sha256=(Get-FileHash -LiteralPath $PSCommandPath).Hash
    simulator_sha256=(Get-FileHash -LiteralPath $vsim).Hash
    compiler_sha256=(Get-FileHash -LiteralPath $vlog).Hash
} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath "$run/input_manifest.json" -Encoding utf8

$pass = $false
$saved = @{}
Push-Location $run
try {
    foreach ($key in 'LM_LICENSE_FILE','MGLS_LICENSE_FILE') {
        $saved[$key] = [Environment]::GetEnvironmentVariable($key,'Process')
        $value = [Environment]::GetEnvironmentVariable($key,'User')
        if ($value) { [Environment]::SetEnvironmentVariable($key,$value,'Process') }
    }
    & (Join-Path $ModelsimBin 'vlib.exe') work
    if ($LASTEXITCODE) { throw 'vlib failed' }
    $names = @($files.path | Where-Object { $_ -cnotin @('iq_top.v','iq_fram_buf.v',$ramName) })
    & $vlog -sv -work work -timescale 1ns/1ps @names 2>&1 | Tee-Object -FilePath compile.log
    if ($LASTEXITCODE) { throw 'vlog failed' }
    & $vsim -c -onfinish exit -do 'run -all' work.cam0_wr_vsync_tb 2>&1 | Tee-Object -FilePath simulate.log
    if ($LASTEXITCODE) { throw 'vsim failed' }
    foreach ($name in 'compile.log','simulate.log') {
        $text = Get-Content -LiteralPath $name -Raw
        if ($text -match '\*\* (Warning|Error|Fatal)' -or $text -notmatch 'Errors: 0, Warnings: 0') {
            throw "Review $name"
        }
    }
    foreach ($marker in 'PASS frame=0 active_vsync=0 lines=1 pixels=64 packed=0 resets=0',
        'PASS frame=1 active_vsync=0 lines=720 pixels=921600 packed=460800 resets=1',
        'PASS frame=2 active_vsync=1 lines=720 pixels=921600 packed=460800 resets=1',
        'PASS frame=3 active_vsync=0 lines=720 pixels=921600 packed=460800 resets=1',
        'PASS PCLK pause inside byte pair without missing source edges',
        'PASS startup partial frame and lock-loss rearm after a fresh VSYNC',
        'PASS consecutive full frames, 23/24 PCLK line gaps, first/last word and address wrap') {
        if (!$text.Contains($marker)) { throw "Missing: $marker" }
    }
    $pass = $true
} finally {
    Pop-Location
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key,$saved[$key],'Process') }
    [ordered]@{
        from_run=$FromRun; passed=$pass
        scope='Synthetic registered CAM0 DVP to the physical design writer RAM write interface; functional primitive models'
        external_dvp_timing='NOT_RUN';ddr_transfers='NOT_RUN';board_validation='NOT_RUN'
    } | ConvertTo-Json | Set-Content -LiteralPath "$run/result.json" -Encoding utf8
}
