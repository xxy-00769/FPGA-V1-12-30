param(
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$FromRun,
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [switch]$PreviewTop,
    [switch]$PageCheckUnit,
    [switch]$TxTranscript,
    [string]$PdsHome='D:/PDS/pango/PDS_2025.2-ads',
    [string]$ModelsimBin='D:/Modelsim/win64'
)
$ErrorActionPreference = 'Stop'
$runs = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../build_runs')).Path
$from = Join-Path $runs $FromRun
$run = Join-Path $runs $RunName
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$manifest = Get-Content -LiteralPath (Join-Path $from 'input_manifest.json') -Raw | ConvertFrom-Json
$iq = $manifest.project.image_quality
$slice = $manifest.project.top -eq 'hdmi_ddr_ov5640_top' -and $iq.tx_reset
$preview = $manifest.project.top -eq 'preview_top'
$runtimeColorBar = $preview -and ($manifest.project.preview.runtime_color_bar -eq $true)
$pageCheck = $preview -and ($manifest.project.preview.page_check -eq $true)
$test1 = $manifest.project.top -eq 'hdmi_test1_top'
$test2 = $manifest.project.top -eq 'hdmi_test2_top'
$test6 = $manifest.project.top -eq 'hdmi_test6_top'
if (!$slice -and !$preview -and !$test1 -and !$test2 -and !$test6 -and $manifest.project.top -ne 'hdmi720_top') {
    throw 'Expected HDMI 720p, TEST1, TEST2, TEST6, preview or IQ TX reset build'
}
if ($PreviewTop -and !$preview) { throw '-PreviewTop needs a preview build' }
if ($PageCheckUnit -and (!$pageCheck -or $PreviewTop -or $TxTranscript)) {
    throw '-PageCheckUnit needs a TEST5 preview and is separate from the top test'
}
if ($TxTranscript -and ($PreviewTop -or $slice -or $test2)) { throw '-TxTranscript needs a standalone HDMI or preview build' }
$null = New-Item -ItemType Directory -Path $run
$models = Join-Path $PdsHome 'arch/vendor/pango/verilog/simulation'
$files = @($manifest.project.inputs | Where-Object { $_.path -like '*.v' })
$options = @()
$scope = 'PLL model, full 720p raster, TX first write, synthetic SDA response, lock loss'
if ($slice) {
    $needed = @('iq_top.v','reset_sync.v','hdmi720_reset.v','source/rtl/pll/pll.v')
    $options += '+define+IQ_TX_SLICE'
    $scope = 'IQ PLL and TX reset instances, lock loss and restart'
    if ($iq.tx_sync) {
        $needed += @('cdc_bit_sync.v','hdmi720_tx.v','source/rtl/ms7210_ctl.v','source/rtl/iic_dri.v')
        $scope += ', TX write, synthetic SDA response and first write after restart'
    } else { $options += '+define+IQ_RESET_ONLY' }
    $files = @($files | Where-Object { $_.path -in $needed })
    if ($files.Count -ne $needed.Count -or !$iq.ddr_local_reset) { throw 'Incomplete IQ TX snapshot' }
}
$test = 'hdmi720_tb'
$additional = @((Join-Path $models 'GTP_PLL_E3.v'),(Join-Path $PSScriptRoot 'hdmi720_tb.sv'))
if ($TxTranscript) {
    $test = 'tx_transcript_tb'
    $scope = 'MS7210 reference register transcript at nominal cfg clock with a synthetic I2C slave. No physical I/O, input-stable status, HDMI lock or hardware.'
    $needed = @('hdmi720_tx.v','reset_sync.v','cdc_bit_sync.v','source/rtl/ms7210_ctl.v','source/rtl/iic_dri.v')
    $files = @($files | Where-Object { $_.path -in $needed -and $_.path -in $manifest.project.sources })
    if ($files.Count -ne $needed.Count) { throw 'Incomplete TX snapshot' }
    $additional = @((Join-Path $PSScriptRoot 'tx_transcript_tb.sv'))
} elseif ($test1) {
    $test = 'hdmi_test1_tb'
    $scope = 'TEST1 PLL model, two full RGB565-pattern rasters, TX first write and lock loss. No TX slave, camera, RAM or hardware.'
    $additional[1] = Join-Path $PSScriptRoot 'hdmi_test1_tb.sv'
} elseif ($test2) {
    $test = 'hdmi_test2_tb'
    $scope = 'TEST2 PLL and DRM models, two full RAM pages, display/read concurrency and lock loss. No camera, DDR, TX slave or hardware.'
    $additional = @((Join-Path $models 'GTP_GRS.v'),(Join-Path $models 'GTP_DRM18K.v'),
                    (Join-Path $models 'GTP_PLL_E3.v'), (Join-Path $PSScriptRoot 'hdmi_test2_tb.sv'))
} elseif ($test6) {
    $test = 'hdmi_test6_tb'
    $scope = 'TEST6 A: full RGB888 and raster at FPGA ports, before and after PLL lock loss; TX reset and first transaction. No camera, RAM, DDR, TX slave or hardware.'
    $additional[1] = Join-Path $PSScriptRoot 'hdmi_test6_tb.sv'
} elseif ($PageCheckUnit) {
    $test = 'preview_page_check_tb'
    $scope = 'TEST5 dual-clock sidecar, all bit-plane CRCs, injected faults and full-scan qualification. Synthetic words only.'
    $needed = @('preview_page_check.v','ipml_sdpram_v1_13_event_fifo.v')
    $files = @($files | Where-Object { $_.path -in $needed -and $_.path -in $manifest.project.sources })
    if ($files.Count -ne $needed.Count) { throw 'Incomplete TEST5 checker snapshot' }
    $additional = @((Join-Path $models 'GTP_GRS.v'),(Join-Path $models 'GTP_DRM18K.v'),
                    (Join-Path $PSScriptRoot '../preview/preview_page_check_tb.sv'))
} elseif ($PreviewTop) {
    $test = 'preview_top_tb'
    $scope = 'CAM0 warm startup, synthetic SCCB responder and DVP, PLL and DRM models through 720p output pins. No TX slave, physical I/O, DDR or hardware.'
    $bench = 'preview_top_tb.sv'
    if ($runtimeColorBar) {
        if ('preview_mode_switch.v' -notin $manifest.project.sources -or
            $manifest.project.preview.sensor_color_bar) { throw 'Incomplete runtime color-bar preview snapshot' }
        $test = 'preview_mode_tb'
        $bench = 'preview_mode_tb.sv'
        $scope = 'TEST4 actual preview RTL with PLL/DRM models, synthetic SCCB/DVP, accelerated startup and mode timers. Checks paused PCLK, incomplete-frame abort, both 503D transitions, one full publication and sticky readback failure. No sensor ISP, TX slave, physical I/O or hardware.'
    }
    if ($pageCheck) {
        if (!$runtimeColorBar -or 'preview_page_check.v' -notin $manifest.project.sources -or
            'preview_check_panel.v' -notin $manifest.project.sources) { throw 'Incomplete TEST5 preview snapshot' }
        $options += '+define+PREVIEW_PAGE_CHECK'
        $scope += ' TEST5 adds the freeze interval, a full varying 720p frame with readback of 57600 anchors, mode metadata, and panel alignment.'
    }
    if ($manifest.project.preview.sensor_color_bar) {
        $options += '+define+PREVIEW_SENSOR_COLOR_BAR'
        $scope += ' Sensor test register SCCB transcript only; no sensor ISP/color-bar model.'
    }
    $settings = @($manifest.project.inputs | Where-Object path -eq 'preview_settings.vh')
    if ($settings.Count -ne 1 -or 'preview_top.v' -notin $manifest.project.sources) { throw 'Incomplete preview settings' }
    $files += $settings
    $additional = @((Join-Path $models 'GTP_GRS.v'),(Join-Path $models 'GTP_DRM18K.v'),
                    (Join-Path $models 'GTP_PLL_E3.v'), (Join-Path $PSScriptRoot '../../sim/ov5640_sccb_model.v'),
                    (Join-Path $PSScriptRoot "../preview/$bench"))
} elseif ($preview) {
    $test = 'preview_tb'
    $scope = 'Synthetic DVP through camera_dvp_rx, dual-clock DRM pages and 720p RGB565 launch. No SCCB, PLL, DDR or hardware.'
    $needed = @('camera_dvp_rx.v','cdc_bit_sync.v','ipml_sdpram_v1_13_event_fifo.v','preview_buffer.v')
    if ('preview_bit_sync.v' -in $manifest.project.sources) { $needed += 'preview_bit_sync.v' }
    $files = @($files | Where-Object { $_.path -in $needed -and $_.path -in $manifest.project.sources })
    if ($files.Count -ne $needed.Count) { throw 'Incomplete preview snapshot' }
    $additional = @((Join-Path $models 'GTP_GRS.v'),(Join-Path $models 'GTP_DRM18K.v'),
                    (Join-Path $PSScriptRoot '../preview/preview_tb.sv'))
}
foreach ($source in $additional) {
    $files += [pscustomobject]@{path=(Split-Path $source -Leaf);source=$source;sha256=(Get-FileHash $source).Hash}
}
foreach ($f in $files) {
    $name = Split-Path $f.path -Leaf
    if ($f.path -notmatch '^[A-Za-z0-9_./]+$' -or $f.path -match '\.\.|^/') { throw 'Bad source path' }
    $src = if ($f.source -in $additional) { $f.source } else { Join-Path $from $f.path }
    $dst = Join-Path $run $name
    [IO.File]::Copy($src, $dst)
    if ((Get-FileHash $dst).Hash -ne $f.sha256) { throw "Source mismatch: $name" }
}
$names = @($files | Where-Object { $_.path -notlike '*.vh' } | ForEach-Object { Split-Path $_.path -Leaf })
if ($PreviewTop) {
    # Only the camera responder needs SV syntax in a file with a .v suffix.
    $names = @($names -ne 'ov5640_sccb_model.v')
}
if ($slice) {
    $top = [IO.File]::ReadAllText((Join-Path $run 'iq_top.v'))
    $parts = @('pll u_pll','hdmi720_reset tx_reset')
    if ($iq.tx_sync) { $parts += 'hdmi720_tx tx' }
    $derived = Join-Path $run 'iq_tx_slice.v'
    @(
        '`timescale 1ns/1ps'
        'module iq_tx_slice(input wire sys_clk, output wire rstn_out, iic_tx_scl, inout wire iic_tx_sda);'
        'wire pix_clk, cfg_clk, clk_25M, locked, cfg_reset_n, init_over_tx, hdmi_int_led;'
        foreach ($part in $parts) {
            $instance = [regex]::Matches($top, "(?s)\b$part\s*\(.*?\);")
            if ($instance.Count -ne 1) { throw "Unexpected IQ $part binding" }
            $instance[0].Value
        }
        if ($iq.tx_sync) {
            $led = [regex]::Matches($top,'assign\s+hdmi_int_led\s*=\s*init_over_tx;')
            if ($led.Count -ne 1) { throw 'Missing TX LED binding' }
            $led[0].Value
        }
        'endmodule'
    ) | Set-Content -LiteralPath $derived -Encoding ascii
    $files += [pscustomobject]@{path='iq_tx_slice.v';derived_from='iq_top.v';sha256=(Get-FileHash $derived).Hash}
    $names = @($names -ne 'iq_top.v') + 'iq_tx_slice.v'
}
$vsim = Join-Path $ModelsimBin 'vsim.exe'
[ordered]@{
    from_run=$FromRun;inputs=$files;version=(& $vsim -version 2>&1 | Out-String).Trim()
    simulator_sha256=(Get-FileHash $vsim).Hash;wrapper_sha256=(Get-FileHash $PSCommandPath).Hash
    options=$options
} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'input_manifest.json') -Encoding utf8
$passed = $false
Push-Location $run
try {
    foreach ($var in 'LM_LICENSE_FILE','MGLS_LICENSE_FILE') {
        $value = [Environment]::GetEnvironmentVariable($var,'User')
        if ($value) { [Environment]::SetEnvironmentVariable($var,$value,'Process') }
    }
    & (Join-Path $ModelsimBin 'vlib.exe') work
    if ($LASTEXITCODE) { throw 'vlib failed' }
    & (Join-Path $ModelsimBin 'vlog.exe') -work work -timescale 1ns/1ps @options @names 2>&1 |
        Tee-Object -FilePath compile.log
    if ($LASTEXITCODE) { throw 'vlog failed' }
    if ($PreviewTop) {
        & (Join-Path $ModelsimBin 'vlog.exe') -sv -work work ov5640_sccb_model.v 2>&1 |
            Tee-Object -FilePath compile.log -Append
        if ($LASTEXITCODE) { throw 'SCCB responder compilation failed' }
    }
    & $vsim -c -onfinish exit -do 'run -all' "work.$test" 2>&1 | Tee-Object -FilePath simulate.log
    if ($LASTEXITCODE) { throw 'vsim failed' }
    $text = Get-Content -LiteralPath 'simulate.log' -Raw
    $markers = @('PASS TX reset ticks=100000')
    if (!$slice -or $iq.tx_sync) {
        $markers += @('PASS reset and first TX write b203005a','PASS synthetic SDA 5a led to 1281=04')
    }
    if ($TxTranscript) {
        $markers = @('PASS TX negative probe retried','PASS TX transcript writes=50',
                     'PASS TX HPD polling and reset','PASS tx_transcript_tb')
    } elseif ($test1) {
        $markers = @('PASS hdmi_test1 TX reset and first write',
                     'PASS hdmi_test1 raster frames=2 active=1843200','PASS hdmi_test1_tb')
    } elseif ($test2) {
        $markers = @('PASS hdmi_test2 writes page1=115200 page0=57600 full_pages=3 all_16_bits',
                     'PASS hdmi_test2 raster black=921600 page1=921600 page0=921600','PASS hdmi_test2_tb')
    } elseif ($test6) {
        $markers = @('PASS hdmi_test6 TX reset/start and restart',
                     'PASS hdmi_test6 RGB888 raster frames=2 active=1843200','PASS hdmi_test6_tb')
    } elseif ($PageCheckUnit) {
        $markers = @('PASS preview_page_check_tb')
    } elseif ($PreviewTop) {
        $markers = @('PASS preview_top SCCB','PASS preview_top raster active=921600','PASS preview_top_tb')
        if ($manifest.project.preview.sensor_color_bar) { $markers += 'PASS preview_top SCCB reads=44 writes=258' }
        if ($runtimeColorBar) {
            $markers = @('PASS preview_mode startup reads=43 writes=257',
                         'PASS preview_mode stopped PCLK blocked SCCB and aborted frame',
                         'PASS preview_mode 503D=80 readback',
                         'PASS preview_mode full frame published and displayed',
                         'PASS preview_mode 503D=00 readback',
                         'PASS preview_mode readback fault held last page',
                         'PASS preview_mode_tb')
        }
        if ($pageCheck) {
            $markers += @('PASS preview_mode freeze before 503D change',
                          'PASS preview_mode real page path 57600 anchors matched in source byte order',
                          'PASS preview_mode TEST5 panel aligned at the HDMI launch')
        }
    } elseif ($preview) {
        $markers = @('PASS preview_tb lines=720 pixels=921600')
    } elseif ($slice) {
        $markers += 'PASS IQ TX loss and restart'
        if ($iq.tx_sync) { $markers += 'PASS TX restarted at b203005a' }
    } else { $markers += @('PASS raster active=921600 ','PASS hdmi720_tb') }
    if ($text -match '\*\* (Error|Fatal|Warning)|GTP_PLL_E3 error:|ERROR: GTP_DRM18K|IPSpecCheck:' -or
        (Get-Content -LiteralPath 'compile.log' -Raw) -match '\*\* (Error|Fatal|Warning)') {
        throw 'HDMI simulation reported a diagnostic'
    }
    foreach ($marker in $markers) { if (!$text.Contains($marker)) { throw "Missing $marker" } }
    $passed = $true
} finally {
    Pop-Location
    [ordered]@{
        from_run=$FromRun;passed=$passed;scope=$scope
        board_validation='NOT_RUN';programmed_hardware=$false
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
}
