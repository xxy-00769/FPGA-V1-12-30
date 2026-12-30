param(
    [string]$PdsHome = 'D:/PDS/pango/PDS_2025.2-ads',
    [string]$ModelsimBin = 'D:/Modelsim/win64',
    [ValidateSet('Baseline','Capture','Sccb','Init','Startup','Control','Watchdog','CameraLink','Frontend','FrontendProbe','CameraStats','Cam0Diagnostic','CameraFrontStatsProbe','EventCdc','DdrBurst','DdrDiagnostic','FrameOwner','PixelPack','FrameWrite','DdrArbiter','FrameStore','RowRead','RowMailbox','VideoCore','HdmiReadProbe','HdmiPattern','HdmiPixelProbe','HdmiClockForwardProbe','HdmiClockForward27Probe')][string]$Suite = 'Baseline',
    [switch]$FullLibrary,
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$RunName = ('pds_modelsim_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
)
function Assert-CleanModelsimSummary {
    param([string]$Text)
    $summaries = [regex]::Matches($Text, '(?m)^(?:#\s*)?Errors: (\d+), Warnings: (\d+)\s*$')
    if (!$summaries.Count) { throw 'ModelSim completion summary missing' }
    foreach ($summary in $summaries) {
        if ($summary.Groups[1].Value -ne '0' -or $summary.Groups[2].Value -ne '0') {
            throw "ModelSim non-clean completion summary: $($summary.Value.Trim())"
        }
    }
}
$ErrorActionPreference = 'Stop'
$usesForwardProbe = $Suite -in @('HdmiClockForwardProbe','HdmiClockForward27Probe')
$usesPixelModels = $Suite -eq 'HdmiPixelProbe' -or $usesForwardProbe
$usesStatsProbe = $Suite -eq 'CameraFrontStatsProbe'
if (($usesPixelModels -or $usesStatsProbe) -and $FullLibrary) {
    throw "$Suite requires isolated vendor models"
}
$root = (Resolve-Path -LiteralPath (Split-Path $PSScriptRoot -Parent)).Path
$run = Join-Path $root "build_runs/$RunName"
if (Test-Path -LiteralPath $run) { throw "Refusing existing run: $run" }
if (!(Test-Path -LiteralPath (Join-Path $PdsHome 'bin/pds_shell.exe') -PathType Leaf)) {
    throw "PDS shell not found: $PdsHome"
}
foreach ($exe in @('vsim.exe','vlog.exe','vlib.exe','vmap.exe')) {
    if (!(Test-Path -LiteralPath (Join-Path $ModelsimBin $exe) -PathType Leaf)) {
        throw "Missing ModelSim executable: $exe"
    }
}
$licenseNames = @('LM_LICENSE_FILE','MGLS_LICENSE_FILE')
$savedLicense = @{}
foreach ($name in $licenseNames) {
    $savedLicense[$name] = [Environment]::GetEnvironmentVariable($name,'Process')
    $value = [Environment]::GetEnvironmentVariable($name,'User')
    if ([string]::IsNullOrWhiteSpace($value)) {
        $value = [Environment]::GetEnvironmentVariable($name,'Machine')
    }
    if (![string]::IsNullOrWhiteSpace($value)) {
        [Environment]::SetEnvironmentVariable($name,$value,'Process')
    }
}
$passed = $false
$failure = $null
$exitCode = $null
$simulationInputs = @()
try {
    Write-Output "Creating isolated PDS Compile snapshot ($Suite): $run"
    & (Join-Path $PSScriptRoot 'build.ps1') -PdsHome $PdsHome -Target $Suite -Stage Compile -RunName $RunName | Out-Null
    $bench = Join-Path $run 'testbench'
    $null = New-Item -ItemType Directory -Path $bench
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $root 'sim') -File) {
        $destination = Join-Path $bench $file.Name
        Copy-Item -LiteralPath $file.FullName -Destination $destination
        $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
        if ((Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash -ne $hash) {
            throw "Simulation copy mismatch: $($file.Name)"
        }
        $simulationInputs += [ordered]@{path="testbench/$($file.Name)";sha256=$hash}
    }
    if ($usesPixelModels -or $usesStatsProbe) {
        $vendorModels = Join-Path $PdsHome 'arch/vendor/pango/verilog/simulation'
        $models = if ($usesPixelModels) { @('GTP_PLL_E3.v','GTP_CLKBUFG.v') } else { @('GTP_CLKBUFG.v') }
        foreach ($name in $models) {
            $source = Join-Path $vendorModels $name
            $destination = Join-Path $bench $name
            $hash = (Get-FileHash -LiteralPath $source).Hash
            Copy-Item -LiteralPath $source -Destination $destination
            if ((Get-FileHash -LiteralPath $destination).Hash -ne $hash) {
                throw "Simulation model copy mismatch: $name"
            }
            $simulationInputs += [ordered]@{path="testbench/$name";sha256=$hash}
        }
    }
    $simlib = (Join-Path $run 'pango_sim_libraries').Replace('\','/')
    $bin = (Resolve-Path -LiteralPath $ModelsimBin).Path.Replace('\','/')
    $pds = (Resolve-Path -LiteralPath $PdsHome).Path.Replace('\','/')
    if (($simlib + $bin + $pds) -match '[{}\r\n]') { throw 'Unsupported Tcl path characters' }
    $simTop = switch ($Suite) {
        'Capture' { 'camera_capture_tb' }
        'Sccb' { 'camera_sccb_tb' }
        'Init' { 'camera_init_tb' }
        'Startup' { 'camera_startup_tb' }
        'Control' { 'camera_control_tb' }
        'Watchdog' { 'camera_watchdog_tb' }
        'CameraLink' { 'camera_link_tb' }
        'Frontend' { 'camera_frontend_tb' }
        'FrontendProbe' { 'camera_frontend_probe_tb' }
        'CameraStats' { 'camera_stats_snapshot_tb' }
        'Cam0Diagnostic' { 'camera_capture_diagnostic_tb' }
        'CameraFrontStatsProbe' { 'camera_front_stats_probe_tb' }
        'EventCdc' { 'camera_event_cdc_tb' }
        'DdrBurst' { 'ddr_native_burst_tb' }
        'DdrDiagnostic' { 'ddr_diagnostic_tb' }
        'FrameOwner' { 'frame_slot_owner_tb' }
        'PixelPack' { 'rgb565_beat_pack_tb' }
        'FrameWrite' { 'frame_burst_writer_tb' }
        'DdrArbiter' { 'ddr_burst_arbiter_tb' }
        'FrameStore' { 'dual_camera_frame_store_tb' }
        'RowRead' { 'frame_row_reader_tb' }
        'RowMailbox' { 'display_row_mailbox_tb' }
        'VideoCore' { 'dual_camera_video_core_tb' }
        'HdmiReadProbe' { 'ms7210_read_probe_tb' }
        'HdmiPattern' { 'hdmi_test_pattern_tb' }
        'HdmiPixelProbe' { 'hdmi_pixel_probe_tb' }
        'HdmiClockForwardProbe' { 'hdmi_clock_forward_probe_tb' }
        'HdmiClockForward27Probe' { 'hdmi_clock_forward_27_probe_tb' }
        default { 'pds_link_tb' }
    }
    $sources = switch ($Suite) {
        'Capture' { 'testbench/camera_capture_tb.v' }
        'Sccb' { 'testbench/camera_sccb_tb.v' }
        'Init' { 'testbench/ov5640_sccb_model.v testbench/camera_init_tb.v' }
        'Startup' { 'testbench/camera_startup_tb.v' }
        'Control' { 'testbench/camera_control_tb.v' }
        'Watchdog' { 'testbench/camera_watchdog_tb.v' }
        'CameraLink' { 'testbench/ov5640_sccb_model.v testbench/camera_link_tb.v' }
        'Frontend' { 'testbench/ov5640_sccb_model.v testbench/camera_link_tb.v testbench/camera_frontend_tb.v' }
        'FrontendProbe' { 'testbench/ov5640_sccb_model.v testbench/camera_frontend_probe_tb.v' }
        'CameraStats' { 'testbench/camera_stats_snapshot_tb.v' }
        'Cam0Diagnostic' { 'testbench/ov5640_sccb_model.v testbench/camera_capture_diagnostic_tb.v' }
        'CameraFrontStatsProbe' { 'testbench/camera_front_stats_probe_tb.v' }
        'EventCdc' { 'testbench/camera_event_cdc_tb.v' }
        'DdrBurst' { 'testbench/ddr_readback_probe_tb.v testbench/ddr_native_burst_tb.v' }
        'DdrDiagnostic' { 'testbench/ddr_diagnostic_tb.v' }
        'FrameOwner' { 'testbench/frame_slot_owner_tb.v' }
        'PixelPack' { 'testbench/rgb565_beat_pack_tb.v' }
        'FrameWrite' { 'testbench/frame_burst_writer_tb.v' }
        'DdrArbiter' { 'testbench/ddr_burst_arbiter_tb.v' }
        'FrameStore' { 'testbench/dual_camera_frame_store_tb.v' }
        'RowRead' { 'testbench/frame_row_reader_tb.v' }
        'RowMailbox' { 'testbench/display_row_mailbox_tb.v' }
        'VideoCore' { 'testbench/dual_camera_video_core_tb.v' }
        'HdmiReadProbe' { 'testbench/ms7210_read_probe_tb.v' }
        'HdmiPattern' { 'testbench/hdmi_test_pattern_tb.v' }
        'HdmiPixelProbe' { 'testbench/hdmi_pixel_probe_tb.sv' }
        'HdmiClockForwardProbe' { 'testbench/hdmi_clock_forward_probe_tb.sv' }
        'HdmiClockForward27Probe' { 'testbench/hdmi_clock_forward_probe_tb.sv' }
        default { 'testbench/reset_cdc_tb.v testbench/pds_link_tb.v' }
    }
    @(
        "set modelsim_bin {$bin}"
        "set simlib_dir {$simlib}"
        "set pds_home {$pds}"
        "set full_library $([int]$FullLibrary.IsPresent)"
        "set simulation_suite {$Suite}"
        "set simulation_top {$simTop}"
        "set simulation_sources {$sources}"
    ) | Set-Content -LiteralPath (Join-Path $run 'project/modelsim_inputs.tcl') -Encoding ascii
    [ordered]@{
        wrapper_sha256 = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
        simulator_version = (& (Join-Path $ModelsimBin 'vsim.exe') -version 2>&1 | Out-String).Trim()
        simulator_sha256 = (Get-FileHash -LiteralPath (Join-Path $ModelsimBin 'vsim.exe') -Algorithm SHA256).Hash
        inputs = $simulationInputs
    } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $run 'modelsim_manifest.json') -Encoding utf8
    Push-Location $run
    try {
        & (Join-Path $PdsHome 'bin/pds_shell.exe') `
            -file (Join-Path $run 'project/modelsim.tcl') -work_dir $run `
            -project_name simulation_driver 2>&1 | Tee-Object -FilePath (Join-Path $run 'pds_modelsim.log')
        $exitCode = $LASTEXITCODE
    } finally { Pop-Location }
    if ($exitCode -ne 0) { throw "PDS simulation setup failed: exit $exitCode" }
    $pdsLog = Get-Content -LiteralPath (Join-Path $run 'pds_modelsim.log') -Raw
    if ($pdsLog -match '(?m)^[EF]:' -or
        $pdsLog -notmatch '(?m)^FPGA_V1_LAUNCH_SIMULATION_RETURNED\s*$') {
        throw 'PDS simulation log contains errors or lacks completion marker'
    }
    $logPath = Join-Path $run 'sim/behav/run_behav_simulate.log'
    $text = Get-Content -LiteralPath $logPath -Raw
    $markers = if ($Suite -eq 'Capture') {
        @('PASS camera_source_0','PASS camera_source_1','PASS camera_source_2','PASS camera_source_3','PASS camera_source_4','PASS camera_capture_tb')
    } elseif ($Suite -eq 'Sccb') {
        @('PASS camera_sccb_source_0','PASS camera_sccb_source_1',
          'PASS camera_sccb_wide_0','PASS camera_sccb_wide_1','PASS camera_sccb_tb')
    } elseif ($Suite -eq 'Init') {
        @(0..25 | ForEach-Object { "PASS camera_init_case_$_" }) + @(
            'PASS camera_iq wb=1 limit=0 fault=0 writes=267 reads=50',
            'PASS camera_iq wb=0 limit=1 fault=0 writes=257 reads=45',
            'PASS camera_iq wb=1 limit=1 fault=0 writes=267 reads=52',
            'PASS camera_iq wb=1 limit=1 fault=20 writes=267 reads=43',
            'PASS camera_iq wb=1 limit=1 fault=21 writes=267 reads=51',
            'PASS camera_iq wb=1 limit=1 fault=22 writes=267 reads=48',
            'PASS camera_iq wb=1 limit=1 fault=23 writes=266 reads=4',
            'PASS camera_color_bar fault=0 writes=258 reads=44',
            'PASS camera_color_bar fault=24 writes=258 reads=43',
            'PASS camera_init_tb')
    } elseif ($Suite -eq 'Startup') {
        @(0..3 | ForEach-Object { "PASS camera_startup_case_$_" }) + @('PASS camera_startup_tb')
    } elseif ($Suite -eq 'Control') {
        @(0..2 | ForEach-Object { "PASS camera_control_case_$_" }) + @('PASS camera_control_tb')
    } elseif ($Suite -eq 'Watchdog') {
        @('PASS camera_watchdog_case_0','PASS camera_watchdog_case_1',
          'PASS camera_watchdog_limits','PASS camera_watchdog_isolation','PASS camera_watchdog_tb')
    } elseif ($Suite -eq 'CameraLink') {
        @('PASS camera_link_staggered','PASS camera_link_revoke',
          'PASS camera_link_clock_restart','PASS camera_link_startup_loss',
          'PASS camera_link_reset_recovery','PASS camera_link_failure_isolation',
          'PASS camera_link_case_0','PASS camera_link_case_1','PASS camera_link_tb')
    } elseif ($Suite -eq 'Frontend') {
        @('PASS camera_link_staggered','PASS camera_link_revoke',
          'PASS camera_link_clock_restart','PASS camera_link_startup_loss',
          'PASS camera_link_reset_recovery','PASS camera_link_failure_isolation',
          'PASS camera_link_case_0','PASS camera_link_case_1',
          'PASS camera_frontend_budgets','PASS camera_frontend_power_loss',
          'PASS camera_frontend_tb')
    } elseif ($Suite -eq 'FrontendProbe') {
        @('PASS camera_probe_configured_0','PASS camera_probe_configured_1',
          'PASS camera_probe_iq_0 wb=1 limit=0 writes=267 reads=50',
          'PASS camera_probe_iq_1 wb=0 limit=1 writes=257 reads=45',
          'PASS camera_probe_iq_recovery writes=267 reads=50',
          'PASS camera_probe_clock_restart','PASS camera_probe_budget',
          'PASS camera_probe_startup_loss','PASS camera_probe_reset',
          'PASS camera_probe_case_0','PASS camera_probe_case_1',
          'PASS camera_frontend_probe_tb')
    } elseif ($Suite -eq 'CameraStats') {
        @('PASS camera_stats_frames_0','PASS camera_stats_frames_1',
          'PASS camera_stats_clock_0','PASS camera_stats_clock_1',
          'PASS camera_stats_reset_0','PASS camera_stats_reset_1','PASS camera_stats_snapshot_tb')
    } elseif ($Suite -eq 'Cam0Diagnostic') {
        @('PASS cam0_diag_init','PASS cam0_diag_counts','PASS cam0_diag_clock_stop',
          'PASS cam0_diag_reset','PASS camera_capture_diagnostic_tb')
    } elseif ($usesStatsProbe) {
        @('PASS camera_front_stats_probe_tb')
    } elseif ($Suite -eq 'EventCdc') {
        @('PASS event_early_source','PASS event_raw_payload',
          'PASS event_dvp_wrap_backpressure','PASS event_dvp_abort',
          'PASS event_dvp_overflow','PASS event_dvp_stopped_cancel',
          'PASS event_dvp_reset_recovery','PASS event_dvp_isolation',
          'PASS camera_event_cdc_tb')
    } elseif ($Suite -eq 'DdrBurst') {
        @('PASS ddr_burst_write_and_bounds','PASS ddr_burst_read_and_backpressure',
          'PASS ddr_burst_write_cancel_drain','PASS ddr_burst_read_cancel_drain',
          'PASS ddr_burst_protocol_fault','PASS ddr_burst_link_loss_and_reset',
          'PASS ddr_probe_patterns_and_revocation','PASS ddr_probe_corruption','PASS ddr_probe_timeout',
          'PASS ddr_native_burst_tb')
    } elseif ($Suite -eq 'DdrDiagnostic') {
        @('PASS ddr_diag_calibration_gate','PASS ddr_diag_clock_stop_and_sticky',
          'PASS ddr_diag_multi_region_five_patterns','PASS ddr_diag_first_fault_bank_and_mask',
          'PASS ddr_diag_pass_revocation_on_late_error',
          'PASS ddr_diag_no_initial_clock','PASS ddr_diag_readiness_loss',
          'PASS ddr_diag_readback_faults','PASS ddr_diag_transport_and_reset',
          'PASS ddr_diagnostic_tb')
    } elseif ($Suite -eq 'FrameOwner') {
        @('PASS owner_order_and_drain','PASS owner_publish_gates','PASS owner_epoch_and_stale',
          'PASS owner_dual_isolation','PASS owner_coordinated_reset','PASS frame_slot_owner_tb')
    } elseif ($Suite -eq 'PixelPack') {
        @('PASS pack_coordinate_reject','PASS pack_abort_and_hold','PASS pack_full_720p',
          'PASS rgb565_beat_pack_tb')
    } elseif ($Suite -eq 'FrameWrite') {
        @('PASS writer_full_720p_transfer','PASS writer_address_and_extent',
          'PASS writer_local_cancel','PASS writer_native_cancel_drain',
          'PASS writer_bad_beat','PASS writer_fault_quarantine','PASS frame_burst_writer_tb')
    } elseif ($Suite -eq 'DdrArbiter') {
        @('PASS arbiter_dual_write_and_read','PASS arbiter_unaccepted_cancel',
          'PASS arbiter_cancel_drain_isolation','PASS arbiter_fault_quarantine',
          'PASS ddr_burst_arbiter_tb')
    } elseif ($Suite -eq 'FrameStore') {
        @('PASS store_config','PASS store_dual_raster','PASS store_fence_and_display',
          'PASS store_no_slot','PASS store_cancel_and_epoch','PASS store_ddr_loss',
          'PASS dual_camera_frame_store_tb')
    } elseif ($Suite -eq 'RowRead') {
        @('PASS row_full','PASS row_reject','PASS row_desc_cancel',
          'PASS row_ddr_fault','PASS frame_row_reader_tb')
    } elseif ($Suite -eq 'RowMailbox') {
        @('PASS mailbox_full_rows','PASS mailbox_poison','PASS mailbox_stop_reset',
          'PASS display_row_mailbox_tb')
    } elseif ($Suite -eq 'VideoCore') {
        @('PASS video_1080p_raster','PASS video_dual_pixels','PASS video_boundary_replacement',
          'PASS video_late_line','PASS video_cancel_drain','PASS video_lane_isolation',
          'PASS video_presentation_statistics','PASS video_full_load',
          'PASS video_cam0_720p_fence','PASS video_cam0_720p_pixels','PASS video_cam0_720p_short_frame',
          'PASS video_cam0_720p_ddr_recovery',
          'PASS dual_camera_video_core_tb')
    } elseif ($Suite -eq 'HdmiReadProbe') {
        @('PASS hdmi_probe_reset','PASS hdmi_probe_read_only','PASS hdmi_probe_errors',
          'PASS hdmi_probe_power_loss','PASS ms7210_read_probe_tb')
    } elseif ($Suite -eq 'HdmiPattern') {
        @('PASS hdmi_pattern_full_raster','PASS hdmi_pattern_frame_wrap',
          'PASS hdmi_pattern_reset_recovery','PASS hdmi_test_pattern_tb')
    } elseif ($Suite -eq 'HdmiPixelProbe') {
        @('PASS hdmi_pixel_raster_load','PASS hdmi_pixel_pll_model',
          'PASS hdmi_pixel_lock_recovery','PASS hdmi_pixel_probe_tb')
    } elseif ($usesForwardProbe) {
        @('PASS hdmi_clock_forward_raster','PASS hdmi_clock_forward_edges','PASS hdmi_clock_forward_reset','PASS hdmi_clock_forward_probe_tb')
    } else { @('PASS pds_primitive_smoke','PASS reset_cdc_tb') }
    foreach ($marker in $markers) {
        if ($text -notmatch "(?m)^(?:#\s*)?$([regex]::Escape($marker))\s*$") {
            throw "Simulation PASS marker missing: $marker"
        }
    }
    if ($Suite -eq 'Baseline') {
        foreach ($primitive in @('GTP_GRS','GTP_BUF','GTP_INV')) {
            if ($text -notmatch "Loading usim\.$primitive\b") {
                throw "PDS library was not loaded: $primitive"
            }
        }
    }
    if ($usesPixelModels) {
        foreach ($primitive in @('GTP_PLL_E3','GTP_CLKBUFG')) {
            if ($text -notmatch "Loading usim\.$primitive\b") {
                throw "PDS library was not loaded: $primitive"
            }
        }
        if ($text -match '(?i)GTP_PLL_E3 (?:error|warning):') { throw 'PLL model reported an error or warning' }
    }
    if ($text -match '(?m)^(?:#\s*)?(?:\*\*\s*(?:Error|Fatal):|E:)') {
        throw 'ModelSim log contains errors'
    }
    Assert-CleanModelsimSummary -Text $text
    foreach ($inputFile in $simulationInputs) {
        if ((Get-FileHash -LiteralPath (Join-Path $run $inputFile.path) -Algorithm SHA256).Hash -ne $inputFile.sha256) {
            throw "Simulation input changed: $($inputFile.path)"
        }
    }
    $passed = $true
} catch {
    $failure = $_.Exception.Message
} finally {
    foreach ($name in $licenseNames) {
        [Environment]::SetEnvironmentVariable($name,$savedLicense[$name],'Process')
    }
    if (Test-Path -LiteralPath $run) {
        [ordered]@{
            generated_utc = [DateTime]::UtcNow.ToString('o')
            passed = $passed
            pds_exit_code = $exitCode
            failure = $failure
            suite = $Suite
            library_scope = $(if ($FullLibrary) {'Full Logos library requested'} elseif ($Suite -in @('EventCdc','FrameStore','RowMailbox','VideoCore','CameraStats','Cam0Diagnostic')) {'GTP_GRS/GTP_BUF/GTP_INV plus snapshotted unmodified GTP_DRM18K functional model; not a post-PNR library or DDR verification'} elseif ($usesStatsProbe) {'GTP_GRS/GTP_BUF/GTP_INV plus snapshotted unmodified GTP_DRM18K/GTP_CLKBUFG models; not a post-PNR library'} elseif ($usesPixelModels) {'GTP_GRS/GTP_BUF/GTP_INV plus snapshotted unmodified GTP_PLL_E3/GTP_CLKBUFG models; not a post-PNR library'} else {'GTP_GRS/GTP_BUF/GTP_INV only; empty vsim mapping, not a post-PNR library'})
            scope = $(if ($Suite -eq 'Capture') {
                'Isolated PCLK-domain DVP receiver: asynchronous synthetic sources, geometry/error checks; no SCCB, physical cameras, DDR or CDC transfer.'
            } elseif ($Suite -eq 'Sccb') {
                'Isolated SCCB transport: two independent open-drain pin-level test buses, read/write, NACK, timeout, stretch and reset; no sensor configuration, physical cameras or DDR.'
            } elseif ($Suite -eq 'Init') {
                'Isolated initializer: 26 reference cases, 7 white balance / gain ceiling cases, and 2 sensor color bar cases. Checks SCCB bytes, waits and readback, not the physical sensor, ISP image quality or DVP timing.'
            } elseif ($Suite -eq 'Startup') {
                'Isolated reset-only startup sequencer: external power/XCLK declarations, full-duration 5/1/20ms waits, prerequisite loss and reset recovery. No physical sensing, PWDN/power/XCLK control, initializer/PCLK linkage, DDR or board validation.'
            } elseif ($Suite -eq 'Control') {
                'Control CDC connected to real DVP RTL with asynchronous synthetic PCLK sources: reset release, deferred stop ACK, abort preservation, short revoke during stopped clock and restart. Synthetic configured input, no initializer/startup linkage, disconnect watchdog, pixel/result CDC, DDR, physical cameras or timing signoff.'
            } elseif ($Suite -eq 'Watchdog') {
                'Independent system-clock activity watchdog: round-trip PCLK and complete-good-frame challenges, external cycle budgets, per-episode statistics, stale reply rejection, two asynchronous synthetic sources connected to real DVP/control RTL, fast PCLK and 0/1/70000-cycle budget tests. Not an FPS meter; no fixed physical thresholds, initializer/startup linkage, automatic recovery policy, pixel/result CDC, DDR, board or timing validation.'
            } elseif ($Suite -eq 'CameraLink') {
                'Testbench-only dual-channel linkage of unchanged real startup/init/SCCB/control/DVP/watchdog RTL with pin-level SCCB models and synthetic images/power/XCLK declarations. Full-duration waits, staggered configuration, bad rear ID isolation, ordinary and stopped-PCLK revocation, startup loss and per-channel common-reset recovery. Compile packaging top is the initializer, NOT aggregate synthesis/Map. No production frontend/board adapter, pixel/result CDC, DDR, real cameras, timing or board validation.'
            } elseif ($Suite -eq 'Frontend') {
                'Two independent production camera_frontend instances, real startup/init/SCCB/control/DVP/watchdog RTL, reused pin-level model/stimulus/scoreboard, opposite synthetic rear VSYNC polarity/rotation, external budget and monitor isolation, full-duration waits and linkage fault/recovery cases. Compile/Synthesize top is one frontend; direct Map is guarded after physical IO DRC failures, not aggregate resources. Ready inputs and images are synthetic; pixels/verdict/statistics remain PCLK-local. No board integration, physical sensing, automatic retry, DDR, display, timing or board signoff.'
            } elseif ($Suite -eq 'FrontendProbe') {
                'Two pairs of frontend observation shells: reference and office-WB front / gain-limited rear. Full-duration initialization, front reconfiguration after reset in the trial pair, pin-level SCCB models and asynchronous synthetic PCLK/images. All live banks scanned in domain-local intervals. Pixel/coordinate/frame/verdict/statistics checks, stopped-clock revoke/restart, watchdog timeouts, invalid budget, startup loss and healthy-channel isolation. Single-shell normal-IO Map target includes both observation muxes; views are not coherent snapshots, CDC or lossless pixel transport. No board integration, DDR/display, physical timing, ISP quality or hardware signoff.'
            } elseif ($Suite -eq 'CameraStats') {
                'Isolated diagnostic snapshot through one address of the Logos dual-clock RAM with the unmodified GTP_DRM18K functional model. Two real DVP receivers driven by asynchronous synthetic clocks: complete and aborted frame counts, stalled responses, all-bit payloads, stopped PCLK and coordinated reset. No frontend integration, FPS measurement, physical CDC/timing signoff or board operation.'
            } elseif ($Suite -eq 'Cam0Diagnostic') {
                'One internal camera frontend with real SCCB, DVP, watchdog and counter snapshot RTL. Synthetic sensor and asynchronous PCLK, full-duration initialization waits, good/bad frames, response backpressure, independent stop-clock timeout and coherent reset. No physical camera, board IO/CDC/timing signoff or programming.'
            } elseif ($usesStatsProbe) {
                'Offline camera stats probe, digital snapshot and observation sink under asynchronous clocks and PCLK stop/restart. No physical camera, board IO/CDC/timing signoff or programming.'
            } elseif ($Suite -eq 'EventCdc') {
                'Isolated tentative DVP event transfer through Logos DRM FIFO 1.14 with the unmodified GTP_DRM18K functional model, shared reset and per-domain synchronized release, ready exchange, sticky overflow/cancel. Two asynchronous real DVP receivers plus raw all-bit payload tests: pointer wrap, backpressure, combined end/start, half-frame abort, early source, overflow, stopped-PCLK cancellation and reset recovery, healthy-channel isolation. No DDR writes/full-frame publication, frontend or board integration, physical CDC/reset/timing signoff or hardware operation.'
            } elseif ($Suite -eq 'DdrBurst') {
                'Native DDR user-port RTL and diagnostic client with scripted port stimulus, not a DDR model. All burst lengths, address hold, staging, backpressure, cancel/drain, ID/LAST, link loss/reset, masked pattern checking, corruption and diagnostic timeout. No controller/PHY, actual write visibility, frame publication, board or timing verification.'
            } elseif ($Suite -eq 'DdrDiagnostic') {
                'DDR-only diagnostic RTL with asynchronous system/user clocks and a scripted native-port responder. Calibration gate, masked write/read, clock stop/restart, readiness loss, timeout, bus error and reset recovery. No controller/PHY, physical DDR, board or timing verification.'
            } elseif ($Suite -eq 'FrameOwner') {
                'Two independent single-clock frame owners with synthetic frame verdicts, write retirement/visibility and reader release. Ordered double-buffer selection, stale-event rejection, cancellation, drain and reset. No physical DDR visibility, pixels, display CDC, board or timing verification.'
            } elseif ($Suite -eq 'PixelPack') {
                'One complete synthetic 720p RGB565 raster with every 256-bit beat and lane checked, variable backpressure, raster coordinate rejection, abort and reset. Staging only; no physical DDR, byte/address mapping signoff, whole-frame publication, board or timing verification.'
            } elseif ($Suite -eq 'FrameWrite') {
                'Per-camera burst staging and real native user-port RTL with scripted AW/W requests, including 3600 bursts and all payloads of a 720p frame, alignment/extent, cancel/drain and transport quarantine. No shared arbitration, DDR controller/PHY model, physical write fence, board or timing verification.'
            } elseif ($Suite -eq 'DdrArbiter') {
                'Shared DDR user-port arbitration of two real per-camera burst writers and one synthetic reader through the real native transport. Round robin, payload and result routing, stalled offers, cancel/drain and global fault quarantine. Scripted native port stimulus, not DDR controller or PHY simulation; no frame publication, board or timing verification.'
            } elseif ($Suite -eq 'FrameStore') {
                'Two asynchronous DVP sources and real event FIFOs feed both frame-store lanes. Scripted native bus and synthetic fence check offsets/payload, final verdict and publication, frame-boundary switching, slot pressure, epoch cancellation and link loss. Not a DDR controller/PHY model or a hardware fence. No board, CDC physical signoff or timing verification.'
            } elseif ($Suite -eq 'RowRead') {
                'Display row read client and real native RTL. Synthetic display leases and native pin data with exact address/payload checks, backpressure, rejection, stale-lease drain and quarantine. No physical DDR, display CDC/cache, board or timing verification.'
            } elseif ($Suite -eq 'RowMailbox') {
                'Independent asynchronous clocks with unchanged Logos DRM functional model. Complete lines and metadata, poisoning, pixel lookup, release, stopped clock and coordinated reset. No physical CDC/timing signoff, scanout, DDR controller or hardware validation.'
            } elseif ($Suite -eq 'VideoCore') {
                'Internal dual-camera video core in default dual-window and CAM0-only 720p modes. The single-window case drives synthetic DVP bytes through real receiver/event FIFO RTL. Checks native writes and stalls, scripted visibility fences, full-raster pixels and sync, vblank replacement, invalid frames, CAM1 isolation, and recovery after coordinated reset of a failed DDR session. No physical DDR, HDMI, board operation or CDC/timing signoff.'
            } elseif ($Suite -eq 'HdmiReadProbe') {
                'Read-only MS7210 register/profile probe. Pin-level synthetic I2C checks repeated START, 16-bit indices, both selectable addresses, full reset hold, early request rejection, NACK, timeout, mismatch and power loss. Does not configure or verify an HDMI link, real chip, pads or board timing.'
            } elseif ($Suite -eq 'HdmiPattern') {
                'Internal 1080p test pattern. Checks every RGB and DE/HS/VS value across a complete raster, frame wrap and asynchronous reset recovery with a testbench pixel clock. No PLL, source-synchronous board timing, MS7210 configuration, HDMI link or hardware verification.'
            } elseif ($Suite -eq 'HdmiPixelProbe') {
                'Internal PLL, pixel raster and trace. Checks model period/duty, first raster line, trace and injected lock loss/reset recovery. No measurement of analog lock loss, pad timing, MS7210 or hardware.'
            } elseif ($usesForwardProbe) {
                'Direct PLL clock forwarding and internal 1080p raster under the vendor behavioral models. Checks first-line and color transitions, trace, both edge streams, model period/duty, lock-loss recovery and constant-low receiver reset. No pad delay, receiver timing or hardware verification.'
            } else { 'PDS-launched POR/reset/one-bit CDC and three GTP primitives only; custom compile excludes DDR.' })
            ddr_simulation = 'NOT_RUN'
            timing_signoff = 'NOT_RUN'
            board_validation = 'NOT_RUN'
            programmed_hardware = $false
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'modelsim_result.json') -Encoding utf8
    }
}
if (!$passed) { throw "$failure; see $run" }
Write-Output "PDS/ModelSim setup completed: $run"
