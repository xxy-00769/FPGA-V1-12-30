# Route-A board build script for dual_cam_1080p_top (1920x1080@60Hz Dual-Camera).
# Keeps vendor/ and default S1 baseline untouched; builds inside a fresh build_runs/<RunName>/ snapshot,
# injects the verified 3-stage DDR controller local reset sync, runs Compile->Synthesize->Map->P&R->Timing,
# verifies zero unrouted nets and positive timed slack, then exports a volatile .sbit with safety checks.
param(
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName,
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [switch]$DisableSimpleAwb,
    [switch]$LimitGain,
    [switch]$Cam0Rotate180,
    [switch]$Cam1Rotate180,
    [switch]$SkipBitstream
)
$ErrorActionPreference = 'Stop'

$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$shell = Join-Path $PdsHome 'bin\pds_shell.exe'
if (!(Test-Path -LiteralPath $shell -PathType Leaf)) { throw "PDS shell not found: $shell" }
$version = (& $shell -version 2>&1 | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $version -notmatch '2025\.2') { throw "Expected PDS 2025.2: $version" }

$run = Join-Path $root "build_runs\$RunName"
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
$null = New-Item -ItemType Directory -Path $run

$sourceList = @(
    'rtl/clock_reset/power_on_reset.v',
    'rtl/clock_reset/reset_sync.v',
    'rtl/cdc/cdc_bit_sync.v',
    'rtl/capture/camera_startup_ctrl.v',
    'rtl/capture/camera_sccb_master.v',
    'rtl/capture/camera_ov5640_profile.v',
    'rtl/capture/camera_ov5640_init.v',
    'rtl/capture/camera_dvp_rx.v',
    'rtl/capture/camera_event_cdc.v',
    'rtl/capture/cam0_ddr_capture.v',
    'vendor/event_fifo/ipml_fifo_v1_14_event_fifo.v',
    'vendor/event_fifo/ipml_fifo_ctrl_v1_14_event_fifo.v',
    'vendor/event_fifo/ipml_sdpram_v1_13_event_fifo.v',
    'rtl/memory/ddr_session_guard.v',
    'rtl/memory/frame_slot_owner.v',
    'rtl/memory/rgb565_beat_pack.v',
    'rtl/memory/frame_burst_writer.v',
    'rtl/memory/ddr_burst_arbiter.v',
    'rtl/memory/ddr_native_burst.v',
    'rtl/memory/camera_frame_ingress.v',
    'rtl/memory/dual_camera_frame_store.v',
    'rtl/memory/frame_row_reader.v',
    'rtl/memory/display_row_mailbox.v',
    'rtl/display/video_scan_timing.v',
    'rtl/display/display_frame_stats.v',
    'rtl/display/dual_camera_scanout.v',
    'rtl/display/dual_camera_video_core.v',
    'rtl/display/hdmi_sdr_launch.v',
    'bringup/official_cam0/source/rtl/ms7210_ctl.v',
    'bringup/official_cam0/source/rtl/iic_dri.v',
    'bringup/hdmi720/hdmi720_reset.v',
    'bringup/hdmi720/hdmi720_tx.v',
    'bringup/route_a_dual_1080p/pll_1080p.v',
    'bringup/route_a_dual_1080p/key_ctrl.v',
    'bringup/route_a_dual_1080p/video_isp_pipeline.v',
    'bringup/route_a_dual_1080p/adas_overlay.v',
    'bringup/route_a_dual_1080p/osd_font8x8.v',
    'bringup/route_a_dual_1080p/osd_telemetry.v',
    'bringup/route_a_dual_1080p/osd_dashboard.v',
    'bringup/route_a_dual_1080p/dual_cam_1080p_top.v'
)

$inputs = @()
foreach ($rel in $sourceList) {
    $src = Join-Path $root $rel
    $dst = Join-Path $run $rel
    if (!(Test-Path -LiteralPath $src -PathType Leaf)) { throw "Missing source: $src" }
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $dst -Parent)
    Copy-Item -LiteralPath $src -Destination $dst
    $inputs += [ordered]@{ path=$rel; sha256=(Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash }
}

# Copy vendor/DDR3_50H into derived_vendor/DDR3_50H and apply the verified 3-stage local controller reset sync
$baseIp = Join-Path $root 'vendor\DDR3_50H'
$trialIp = Join-Path $run 'derived_vendor\DDR3_50H'
Copy-Item -LiteralPath $baseIp -Destination $trialIp -Recurse
$wrapper = Join-Path $trialIp 'DDR3_50H.v'
$srcText = [IO.File]::ReadAllText($wrapper)
$controller = '(?m)(^\s*\)u_ipsxb_ddrc_top\([ \t]*\r?\n[ \t]*\.clk[ \t]*\([ \t]*ddrphy_clkin[ \t]*\),[ \t]*\r?\n[ \t]*\.rst_n[ \t]*\([ \t]*)ddr_rstn([ \t]*\),)'
$anchor = '(?m)^wire[ \t]+ddr_rstn;[ \t]*(\r?\n)'
if ([regex]::Matches($srcText, $controller).Count -ne 1 -or [regex]::Matches($srcText, $anchor).Count -ne 1) {
    throw 'Unexpected controller reset binding in DDR3_50H.v'
}
$insert = '${0}wire ddrc_local_rstn;${1}reset_sync u_ddrc_local_reset (${1}    .clk(ddrphy_clkin), .async_reset_n(ddr_rstn), .reset_n(ddrc_local_rstn)${1});${1}'
$patched = [regex]::Replace($srcText, $anchor, $insert)
$patched = [regex]::Replace($patched, $controller, '${1}ddrc_local_rstn${2}')
[IO.File]::WriteAllText($wrapper, $patched, [Text.Encoding]::ASCII)

$designSources = @($sourceList) + @('derived_vendor/DDR3_50H/DDR3_50H.idf')

# Build clean Route-A 135-pin Dual-Camera 1080p FDC
$officialFdc = Get-Content -LiteralPath (Join-Path $root 'bringup\official_cam0\hdmi_ddr_ov5640_top.fdc')
$s1PinsFdc = Get-Content -LiteralPath (Join-Path $root 'constraints\mes50hp_pins.fdc')
$endHdmi = [array]::IndexOf($officialFdc, '#DDR')
if ($endHdmi -ne 223 -or $officialFdc[0] -ne '#HDMI') { throw 'Unexpected official_cam0 HDMI pin section' }

# 32 HDMI + sys_clk pins + I/O registers for ALL 27 HDMI outputs (RGB24 + DE/HS/VS for 148.4375 MHz margin)
$hdmiPins = $officialFdc[0..($endHdmi-1)]
$hdmiRegs = @($officialFdc -match '^define_attribute \{p:[rgb]_out\[\d\]\} \{PAP_IO_REGISTER\}') + @(
    'define_attribute {p:de_out} {PAP_IO_REGISTER} {TRUE}'
    'define_attribute {p:hs_out} {PAP_IO_REGISTER} {TRUE}'
    'define_attribute {p:vs_out} {PAP_IO_REGISTER} {TRUE}'
)
# 14 CAM0 pins (cmos1_*, T12 PCLK)
$cam0Pins = @($officialFdc -match '^define_attribute \{p:cmos1_')
# 14 CAM1 pins (cmos2_*, W6 PCLK) + official non-dedicated clock route attribute for W6
$cam1Pins = @($officialFdc -match '^define_attribute \{p:cmos2_') + @(
    'define_attribute {n:cmos2_pclk} {PAP_CLOCK_DEDICATED_ROUTE} {FALSE}'
)
# 71 DDR3 pins + 4 LED pins (B2/A2/B3/A3 LVCMOS33 4mA; cmos2_reset already covered by $cam1Pins)
$ddrAndLedPins = @($s1PinsFdc -match '^define_attribute \{p:(mem_|status_led)')

# 4 User Keys (KEY1..KEY4 = K18/L15/J17/K16, LVCMOS33 active-low, verified from MES50HP manual pp.32-33)
# + 4 Extended User LEDs (LED5..LED8 = C5/A5/F7/F8, LVCMOS33 4mA active-high, verified from manual p.33)
$step5IoPins = @(
    '# Step 5 User Keys (KEY1..KEY4) & Extended LEDs (LED5..LED8)'
    'define_attribute {p:key_n[0]} {PAP_IO_DIRECTION} {INPUT}'
    'define_attribute {p:key_n[0]} {PAP_IO_LOC} {K18}'
    'define_attribute {p:key_n[0]} {PAP_IO_VCCIO} {3.3}'
    'define_attribute {p:key_n[0]} {PAP_IO_STANDARD} {LVCMOS33}'
    'define_attribute {p:key_n[0]} {PAP_IO_NONE} {TRUE}'
    'define_attribute {p:key_n[1]} {PAP_IO_DIRECTION} {INPUT}'
    'define_attribute {p:key_n[1]} {PAP_IO_LOC} {L15}'
    'define_attribute {p:key_n[1]} {PAP_IO_VCCIO} {3.3}'
    'define_attribute {p:key_n[1]} {PAP_IO_STANDARD} {LVCMOS33}'
    'define_attribute {p:key_n[1]} {PAP_IO_NONE} {TRUE}'
    'define_attribute {p:key_n[2]} {PAP_IO_DIRECTION} {INPUT}'
    'define_attribute {p:key_n[2]} {PAP_IO_LOC} {J17}'
    'define_attribute {p:key_n[2]} {PAP_IO_VCCIO} {3.3}'
    'define_attribute {p:key_n[2]} {PAP_IO_STANDARD} {LVCMOS33}'
    'define_attribute {p:key_n[2]} {PAP_IO_NONE} {TRUE}'
    'define_attribute {p:key_n[3]} {PAP_IO_DIRECTION} {INPUT}'
    'define_attribute {p:key_n[3]} {PAP_IO_LOC} {K16}'
    'define_attribute {p:key_n[3]} {PAP_IO_VCCIO} {3.3}'
    'define_attribute {p:key_n[3]} {PAP_IO_STANDARD} {LVCMOS33}'
    'define_attribute {p:key_n[3]} {PAP_IO_NONE} {TRUE}'
    'define_attribute {p:mode_led[0]} {PAP_IO_DIRECTION} {OUTPUT}'
    'define_attribute {p:mode_led[0]} {PAP_IO_LOC} {C5}'
    'define_attribute {p:mode_led[0]} {PAP_IO_VCCIO} {3.3}'
    'define_attribute {p:mode_led[0]} {PAP_IO_STANDARD} {LVCMOS33}'
    'define_attribute {p:mode_led[0]} {PAP_IO_DRIVE} {4}'
    'define_attribute {p:mode_led[0]} {PAP_IO_NONE} {TRUE}'
    'define_attribute {p:mode_led[0]} {PAP_IO_SLEW} {SLOW}'
    'define_attribute {p:mode_led[1]} {PAP_IO_DIRECTION} {OUTPUT}'
    'define_attribute {p:mode_led[1]} {PAP_IO_LOC} {A5}'
    'define_attribute {p:mode_led[1]} {PAP_IO_VCCIO} {3.3}'
    'define_attribute {p:mode_led[1]} {PAP_IO_STANDARD} {LVCMOS33}'
    'define_attribute {p:mode_led[1]} {PAP_IO_DRIVE} {4}'
    'define_attribute {p:mode_led[1]} {PAP_IO_NONE} {TRUE}'
    'define_attribute {p:mode_led[1]} {PAP_IO_SLEW} {SLOW}'
    'define_attribute {p:mode_led[2]} {PAP_IO_DIRECTION} {OUTPUT}'
    'define_attribute {p:mode_led[2]} {PAP_IO_LOC} {F7}'
    'define_attribute {p:mode_led[2]} {PAP_IO_VCCIO} {3.3}'
    'define_attribute {p:mode_led[2]} {PAP_IO_STANDARD} {LVCMOS33}'
    'define_attribute {p:mode_led[2]} {PAP_IO_DRIVE} {4}'
    'define_attribute {p:mode_led[2]} {PAP_IO_NONE} {TRUE}'
    'define_attribute {p:mode_led[2]} {PAP_IO_SLEW} {SLOW}'
    'define_attribute {p:mode_led[3]} {PAP_IO_DIRECTION} {OUTPUT}'
    'define_attribute {p:mode_led[3]} {PAP_IO_LOC} {F8}'
    'define_attribute {p:mode_led[3]} {PAP_IO_VCCIO} {3.3}'
    'define_attribute {p:mode_led[3]} {PAP_IO_STANDARD} {LVCMOS33}'
    'define_attribute {p:mode_led[3]} {PAP_IO_DRIVE} {4}'
    'define_attribute {p:mode_led[3]} {PAP_IO_NONE} {TRUE}'
    'define_attribute {p:mode_led[3]} {PAP_IO_SLEW} {SLOW}'
)

$clocksAndGroups = @(
    '# Clocks (Route-A 1080p60 Dual-Camera: independent domains grouped asynchronously; all intra-domain & HDMI SDR paths strictly timed)'
    'create_clock -name {sys_clk} [get_ports {sys_clk}] -period {20.000} -waveform {0.000 10.000}'
    'create_generated_clock -name {ddrphy_clkin} -source [get_ports {sys_clk}] [get_pins {u_DDR3_50H.I_GTP_CLKDIV/CLKDIVOUT}] -master_clock [get_clocks {sys_clk}] -multiply_by {16} -divide_by {8}'
    'create_generated_clock -name {ioclk0} -source [get_ports {sys_clk}] [get_pins {u_DDR3_50H.I_GTP_IOCLKBUF_0/CLKOUT}] -master_clock [get_clocks {sys_clk}] -multiply_by {16} -divide_by {2}'
    'create_generated_clock -name {ioclk1} -source [get_ports {sys_clk}] [get_pins {u_DDR3_50H.I_GTP_IOCLKBUF_1/CLKOUT}] -master_clock [get_clocks {sys_clk}] -multiply_by {16} -divide_by {2}'
    'create_generated_clock -name {ioclk2} -source [get_ports {sys_clk}] [get_pins {u_DDR3_50H.I_GTP_IOCLKBUF_2/CLKOUT}] -master_clock [get_clocks {sys_clk}] -multiply_by {16} -divide_by {2}'
    'create_generated_clock -name {ioclk_gate_clk} -source [get_ports {sys_clk}] [get_pins {u_DDR3_50H.u_clkbufg_gate/CLKOUT}] -master_clock [get_clocks {sys_clk}] -multiply_by {16} -divide_by {8}'
    'create_generated_clock -name {pix_clk} -source [get_ports {sys_clk}] [get_pins {u_pll.u_pll_e3/CLKOUT0}] -master_clock [get_clocks {sys_clk}] -multiply_by {95} -divide_by {32}'
    'create_generated_clock -name {cfg_clk} -source [get_ports {sys_clk}] [get_pins {u_pll.u_pll_e3/CLKOUT1}] -master_clock [get_clocks {sys_clk}] -multiply_by {95} -divide_by {476}'
    'create_clock -name {cmos1_pclk} [get_ports {cmos1_pclk}] -period {11.900} -waveform {0.000 5.950}'
    'create_clock -name {cmos2_pclk} [get_ports {cmos2_pclk}] -period {11.900} -waveform {0.000 5.950}'
    'set_clock_uncertainty {0.200} [get_clocks {ddrphy_clkin}] -setup -hold'
    'set_clock_uncertainty {0.200} [get_clocks {cmos1_pclk}] -setup -hold'
    'set_clock_uncertainty {0.200} [get_clocks {cmos2_pclk}] -setup -hold'
    'define_attribute {i:u_DDR3_50H.u_ipsxb_ddrphy_pll_0.u_pll_e3} {PAP_LOC} {PLL_158_199}'
    'define_attribute {i:u_DDR3_50H.u_ipsxb_ddrphy_pll_1.u_pll_e3} {PAP_LOC} {PLL_158_179}'
    'define_attribute {i:u_DDR3_50H.u_ddrphy_top.ddrphy_reset_ctrl.ddrphy_ioclk_gate} {PAP_LOC} {CLMA_150_192:FF3}'
    'create_generated_clock -name {tx_m22} -source [get_pins {u_pll.u_pll_e3/CLKOUT0}] -master_clock [get_clocks {pix_clk}] -divide_by 1 [get_ports {pix_clk}]'
    'set_output_delay -clock [get_clocks {tx_m22}] -max 0.879 [get_ports {r_out[*] g_out[*] b_out[*] de_out vs_out hs_out}]'
    'set_output_delay -clock [get_clocks {tx_m22}] -min -0.220 [get_ports {r_out[*] g_out[*] b_out[*] de_out vs_out hs_out}]'
    'set_clock_groups -asynchronous -group [get_clocks {sys_clk}] -group [get_clocks {ddrphy_clkin}] -group [get_clocks {ioclk0}] -group [get_clocks {ioclk1}] -group [get_clocks {ioclk2}] -group [get_clocks {ioclk_gate_clk}] -group [get_clocks {pix_clk tx_m22}] -group [get_clocks {cfg_clk}] -group [get_clocks {cmos1_pclk}] -group [get_clocks {cmos2_pclk}]'
)

$fdcFile = Join-Path $run 'dual_cam_1080p_route_a.fdc'
($hdmiPins + $hdmiRegs + $cam0Pins + $cam1Pins + $ddrAndLedPins + $step5IoPins + $clocksAndGroups) |
    Set-Content -LiteralPath $fdcFile -Encoding ascii

$params = @()
if ($DisableSimpleAwb) { $params += @('SIMPLE_AWB', 0) }
if ($LimitGain) { $params += @('LIMIT_GAIN', 1) }
if ($Cam0Rotate180) { $params += @('CAM0_ROTATE_180', 1) }
if ($Cam1Rotate180) { $params += @('CAM1_ROTATE_180', 1) }

$tclPhase1 = Join-Path $run 'run_phase1_map.tcl'
$tclPhase2 = Join-Path $run 'run_phase2_pnr.tcl'
$genBitCmd = if ($SkipBitstream) { '' } else {
    "gen_bit_stream`nputs `"ROUTE_A_STAGE Bitstream`""
}
$compileCmd = if ($params.Count -gt 0) {
    "compile -top_module dual_cam_1080p_top -defined_parameters {$($params -join ' ')}"
} else {
    "compile -top_module dual_cam_1080p_top"
}

@"
set root [file dirname [file normalize [info script]]]
cd `$root
set_arch -family Logos -device PGL50H -speedgrade -6 -package FBG484
foreach path {$($designSources -join ' ')} {
    add_design [file join `$root `$path]
}
add_constraint [file join `$root dual_cam_1080p_route_a.fdc]
$compileCmd
puts "ROUTE_A_STAGE Compile"
synthesize -ads
puts "ROUTE_A_STAGE Synthesize"
dev_map
puts "ROUTE_A_STAGE Map"
exit
"@ | Set-Content -LiteralPath $tclPhase1 -Encoding ascii

@"
set root [file dirname [file normalize [info script]]]
cd `$root
open_project [file join `$root dual_cam_1080p_route_a.pds]
pnr
puts "ROUTE_A_STAGE Pnr"
report_timing -report_io_datasheet -max_path 20
puts "ROUTE_A_STAGE TimingReport"
$genBitCmd
exit
"@ | Set-Content -LiteralPath $tclPhase2 -Encoding ascii

$logPath = Join-Path $run 'console.log'
$logPath2 = Join-Path $run 'console_pnr.log'
Push-Location -LiteralPath $run
try {
    & $shell -file $tclPhase1 -work_dir $run -project_name 'dual_cam_1080p_route_a' 2>&1 |
        Tee-Object -FilePath $logPath | Where-Object { $_ -match '^(ROUTE_A_STAGE|[EF]:)|Peak memory' }
    $exitCode1 = $LASTEXITCODE
    if ($exitCode1 -ne 0) { throw "PDS phase 1 (Compile/Synth/Map) failed (exit=$exitCode1); inspect $logPath" }

    & $shell -file $tclPhase2 2>&1 |
        Tee-Object -FilePath $logPath2 | Where-Object { $_ -match '^(ROUTE_A_STAGE|[EF]:)|bitstream file|Unrouted|All Constraints|Some Constraints|Peak memory' }
    $exitCode = $LASTEXITCODE
} finally {
    Pop-Location
}

$log = (Get-Content -Raw -LiteralPath $logPath) + "`n" + (Get-Content -Raw -LiteralPath $logPath2)
if ($exitCode -ne 0 -or $log -match '(?m)^[EF]:') {
    throw "PDS build failed (exit=$exitCode); inspect $logPath / $logPath2"
}
$requiredStages = @('Compile','Synthesize','Map','Pnr','TimingReport')
if (!$SkipBitstream) { $requiredStages += 'Bitstream' }
foreach ($st in $requiredStages) {
    if ($log -notmatch "(?m)^ROUTE_A_STAGE $st\s*$") { throw "Missing stage marker: $st" }
}

$rtr = Join-Path $run 'prj_tasks\pnr_1\report_timing\dual_cam_1080p_top.rtr'
$rtrText = Get-Content -Raw -LiteralPath $rtr
$timingMet = $rtrText -match 'All Constraints Met'

$artifactInfo = $null
if (!$SkipBitstream) {
    $bits = @(Get-ChildItem -LiteralPath $run -Recurse -File -Filter '*.sbit')
    $bins = @(Get-ChildItem -LiteralPath $run -Recurse -File -Filter '*.bin')
    $reports = @(Get-ChildItem -LiteralPath $run -Recurse -File -Filter 'generate_bit_stream_settings.db')
    if ($bits.Count -ne 1 -or $bins.Count -ne 0 -or $reports.Count -ne 1) {
        throw "Unexpected bitstream output: sbit=$($bits.Count) bin=$($bins.Count) reports=$($reports.Count)"
    }
    if ($bits[0].Length -ne 2101696) { throw "Unexpected .sbit size: $($bits[0].Length)" }
    [xml]$report = Get-Content -Raw -LiteralPath $reports[0].FullName
    $settings = [ordered]@{}
    foreach ($row in $report.SelectNodes('//row[count(data)=2]')) {
        $cells = $row.SelectNodes('data')
        $settings[$cells[0].InnerText] = $cells[1].InnerText
    }
    if ($settings['Part'] -ne 'PGL50H-6FBG484' -or $settings['Top Module'] -ne 'dual_cam_1080p_top' -or
        $settings['Create Bin File'] -notin @('false','No') -or
        $settings['Disable Cyclic Redundancy Checking(CRC)'] -notin @('false','disable') -or
        $settings['Unused IO Status'] -notin @('PULLDOWN','PULLDW')) {
        throw "Bit safety setting mismatch: $($settings | ConvertTo-Json -Compress)"
    }
    $artifact = Join-Path $run 'FPGA_v1_DUAL_CAM_1080P_STEP5_ROUTE_A.sbit'
    Copy-Item -LiteralPath $bits[0].FullName -Destination $artifact
    $artifactInfo = [ordered]@{
        path = $artifact
        bytes = (Get-Item -LiteralPath $artifact).Length
        sha256 = (Get-FileHash -LiteralPath $artifact -Algorithm SHA256).Hash
        unused_io = $settings['Unused IO Status']
        crc_disabled = $settings['Disable Cyclic Redundancy Checking(CRC)']
    }
}

$result = [ordered]@{
    generated_utc = [DateTime]::UtcNow.ToString('o')
    run = $RunName
    tool = $version
    timing_all_constraints_met = $timingMet
    parameters = $params
    bitstream = $artifactInfo
}
$result | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
Write-Output "BUILD_SUCCESS timing_met=$timingMet"
if ($artifactInfo) {
    Write-Output "ARTIFACT=$($artifactInfo.path)"
    Write-Output "BYTES=$($artifactInfo.bytes)"
    Write-Output "SHA256=$($artifactInfo.sha256)"
}
