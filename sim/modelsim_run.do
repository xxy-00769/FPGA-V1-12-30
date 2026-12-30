onerror {quit -code 1}
vsim -voptargs=+acc -onfinish stop -L work -L usim work.$simulation_top
if {$simulation_suite eq "Capture"} {
    # Keep the full-resolution geometry test out of the wave database.
    log -r /camera_capture_tb/cam0/* /camera_capture_tb/cam1/*
} elseif {$simulation_suite eq "Sccb"} {
    log -r /camera_sccb_tb/bus0/* /camera_sccb_tb/bus1/*
} elseif {$simulation_suite eq "Init"} {
    # Avoid logging model register memories or the long delay counters.
    log /camera_init_tb/front/clk /camera_init_tb/front/scl /camera_init_tb/front/sda
    log /camera_init_tb/front/phase /camera_init_tb/front/configured /camera_init_tb/front/failed
    log /camera_init_tb/rear/scl /camera_init_tb/rear/sda /camera_init_tb/rear/configured
} elseif {$simulation_suite eq "Startup"} {
    log /camera_startup_tb/front/reset_n /camera_startup_tb/front/power_ready
    log /camera_startup_tb/front/xclk_ready /camera_startup_tb/front/sensor_reset_n
    log /camera_startup_tb/front/startup_ready /camera_startup_tb/front/phase
    log /camera_startup_tb/rear/startup_ready /camera_startup_tb/rear/phase
} elseif {$simulation_suite eq "Control"} {
    log -r /camera_control_tb/front/* /camera_control_tb/rear/*
} elseif {$simulation_suite eq "Watchdog"} {
    # Do not log the 70000-cycle limit test's free-running clocks.
    log -r /camera_watchdog_tb/front/* /camera_watchdog_tb/rear/*
} elseif {$simulation_suite eq "CameraLink"} {
    # Full-duration initialization: record status, not clocks/model memories.
    log /camera_link_tb/normal/configured /camera_link_tb/normal/failed
    log /camera_link_tb/normal/startup_ready /camera_link_tb/normal/sensor_reset_n
    log /camera_link_tb/normal/capture_request /camera_link_tb/normal/capture_enable
    log /camera_link_tb/normal/capture_stopped /camera_link_tb/normal/healthy
    log /camera_link_tb/normal/pclk_timeout /camera_link_tb/normal/frame_timeout
    log /camera_link_tb/normal/front_good /camera_link_tb/normal/rear_good
    log /camera_link_tb/normal/front_aborts /camera_link_tb/normal/rear_aborts
    log /camera_link_tb/rear_id_failure/configured /camera_link_tb/rear_id_failure/failed
    log /camera_link_tb/rear_id_failure/healthy /camera_link_tb/rear_id_failure/rear_error
} elseif {$simulation_suite eq "Frontend"} {
    log /camera_frontend_tb/normal/configured /camera_frontend_tb/normal/failed
    log /camera_frontend_tb/normal/startup_ready /camera_frontend_tb/normal/sensor_reset_n
    log /camera_frontend_tb/normal/capture_enable /camera_frontend_tb/normal/healthy
    log /camera_frontend_tb/normal/pclk_timeout /camera_frontend_tb/normal/frame_timeout
    log /camera_frontend_tb/normal/front_good /camera_frontend_tb/normal/rear_good
    log /camera_frontend_tb/normal/front_aborts /camera_frontend_tb/normal/rear_aborts
    log /camera_frontend_tb/normal/front/budget_error /camera_frontend_tb/normal/front/monitor_enable
    log /camera_frontend_tb/rear_id_failure/failed /camera_frontend_tb/rear_id_failure/healthy
} elseif {$simulation_suite eq "FrontendProbe"} {
    # Domain-local scanned TB arrays avoid logging long waits/clocks/memories.
    log /camera_frontend_probe_tb/front/c /camera_frontend_probe_tb/front/p
    log /camera_frontend_probe_tb/rear/c /camera_frontend_probe_tb/rear/p
    log /camera_frontend_probe_tb/front/capture_request /camera_frontend_probe_tb/front/xclk_ready
    log /camera_frontend_probe_tb/front/clock_running /camera_frontend_probe_tb/front/reset_n
    log /camera_frontend_probe_tb/finished
} elseif {$simulation_suite eq "EventCdc"} {
    log /camera_event_cdc_tb/front/source_fault /camera_event_cdc_tb/front/sink_fault
    log /camera_event_cdc_tb/front/source_overflow /camera_event_cdc_tb/front/sink_cancel
    log /camera_event_cdc_tb/front/good_seen /camera_event_cdc_tb/front/bad_seen
    log /camera_event_cdc_tb/rear/good_seen /camera_event_cdc_tb/rear/sink_fault
    log /camera_event_cdc_tb/finished
} elseif {$simulation_suite eq "DdrBurst"} {
    log /ddr_native_burst_tb/axi_awvalid /ddr_native_burst_tb/axi_awready /ddr_native_burst_tb/axi_wready
    log /ddr_native_burst_tb/axi_arvalid /ddr_native_burst_tb/axi_arready /ddr_native_burst_tb/axi_rvalid
    log /ddr_native_burst_tb/cancel /ddr_native_burst_tb/result_valid /ddr_native_burst_tb/fault_code
} elseif {$simulation_suite eq "DdrDiagnostic"} {
    set diagnostic_waves {}
    foreach signal {sys_clk ddr_clk reset_n lock_sys calibrated_sys clock_alive_sys passed_sys error_sys axi_awvalid axi_awready axi_arvalid} {
        lappend diagnostic_waves /ddr_diagnostic_tb/$signal
    }
    log {*}$diagnostic_waves
} elseif {$simulation_suite eq "PixelPack"} {
    # The full 720p raster is checked in the testbench; do not log every pixel.
    log /rgb565_beat_pack_tb/abort /rgb565_beat_pack_tb/geometry_error
    log /rgb565_beat_pack_tb/beat_last /rgb565_beat_pack_tb/packed_frame_done /rgb565_beat_pack_tb/full_check
} elseif {$simulation_suite eq "FrameWrite"} {
    log /frame_burst_writer_tb/short_test/awvalid /frame_burst_writer_tb/short_test/awready
    log /frame_burst_writer_tb/short_test/frame_status /frame_burst_writer_tb/short_test/needs_fence
    log /frame_burst_writer_tb/full_test/frame_result /frame_burst_writer_tb/full_done
} elseif {$simulation_suite eq "VideoCore"} {
    # Keep the full-size pixel and beat traffic out of the wave database.
    foreach name {short_case pressure_case} {
        log /dual_camera_video_core_tb/$name/shown /dual_camera_video_core_tb/$name/shown_id
        log /dual_camera_video_core_tb/$name/presented_count /dual_camera_video_core_tb/$name/distinct_count
        log /dual_camera_video_core_tb/$name/incomplete_count /dual_camera_video_core_tb/$name/finished
    }
} elseif {$simulation_suite eq "HdmiPattern"} {
    log /hdmi_test_pattern_tb/async_reset_n /hdmi_test_pattern_tb/full_frame_checked
} elseif {$simulation_suite eq "HdmiPixelProbe"} {
    log /hdmi_pixel_probe_tb/dut/pll_lock /hdmi_pixel_probe_tb/dut/trace_reset_n
    log /hdmi_pixel_probe_tb/dut/pix_clk /hdmi_pixel_probe_tb/led
} elseif {$simulation_suite eq "Cam0Diagnostic"} {
    set cam0_waves {}
    foreach signal {reset_n configured failed running pclk_timeout healthy valid_response snapshot_good snapshot_bad} {
        lappend cam0_waves /camera_capture_diagnostic_tb/$signal
    }
    log {*}$cam0_waves
} else {
    log -r /*
}
if {[batch_mode]} {
    onfinish exit
} else {
    onfinish stop
    if {$simulation_suite eq "Capture"} {
        add wave -r /camera_capture_tb/cam0/* /camera_capture_tb/cam1/*
        wave zoom range 0ns 4us
    } elseif {$simulation_suite eq "Sccb"} {
        add wave -r /camera_sccb_tb/bus0/* /camera_sccb_tb/bus1/*
        wave zoom range 0ns 100us
    } elseif {$simulation_suite eq "Init"} {
        add wave /camera_init_tb/front/clk /camera_init_tb/front/scl /camera_init_tb/front/sda
        add wave /camera_init_tb/front/phase /camera_init_tb/front/configured /camera_init_tb/front/failed
        add wave /camera_init_tb/rear/scl /camera_init_tb/rear/sda /camera_init_tb/rear/configured
        wave zoom range 0ns 100us
    } elseif {$simulation_suite eq "Startup"} {
        add wave /camera_startup_tb/front/reset_n /camera_startup_tb/front/power_ready
        add wave /camera_startup_tb/front/xclk_ready /camera_startup_tb/front/sensor_reset_n
        add wave /camera_startup_tb/front/startup_ready /camera_startup_tb/front/phase
        add wave /camera_startup_tb/rear/startup_ready /camera_startup_tb/rear/phase
        wave zoom range 0ms 30ms
    } elseif {$simulation_suite eq "Control"} {
        add wave -r /camera_control_tb/front/* /camera_control_tb/rear/*
        wave zoom range 0ns 10us
    } elseif {$simulation_suite eq "Watchdog"} {
        add wave -r /camera_watchdog_tb/front/* /camera_watchdog_tb/rear/*
        wave zoom range 0ns 30us
    } elseif {$simulation_suite eq "CameraLink"} {
        add wave /camera_link_tb/normal/configured /camera_link_tb/normal/failed
        add wave /camera_link_tb/normal/startup_ready /camera_link_tb/normal/capture_enable
        add wave /camera_link_tb/normal/healthy /camera_link_tb/normal/front_aborts
        add wave /camera_link_tb/rear_id_failure/failed /camera_link_tb/rear_id_failure/healthy
        wave zoom range 0ms 1000ms
    } elseif {$simulation_suite eq "Frontend"} {
        add wave /camera_frontend_tb/normal/configured /camera_frontend_tb/normal/failed
        add wave /camera_frontend_tb/normal/startup_ready /camera_frontend_tb/normal/capture_enable
        add wave /camera_frontend_tb/normal/healthy /camera_frontend_tb/normal/front_aborts
        add wave /camera_frontend_tb/rear_id_failure/failed /camera_frontend_tb/rear_id_failure/healthy
        wave zoom range 0ms 1000ms
    } elseif {$simulation_suite eq "FrontendProbe"} {
        add wave /camera_frontend_probe_tb/front/c /camera_frontend_probe_tb/front/p
        add wave /camera_frontend_probe_tb/rear/c /camera_frontend_probe_tb/rear/p
        add wave /camera_frontend_probe_tb/finished
        wave zoom range 0ms 500ms
    } elseif {$simulation_suite eq "EventCdc"} {
        add wave /camera_event_cdc_tb/front/source_fault /camera_event_cdc_tb/front/sink_fault
        add wave /camera_event_cdc_tb/front/good_seen /camera_event_cdc_tb/rear/good_seen
        add wave /camera_event_cdc_tb/finished
    } elseif {$simulation_suite eq "CameraStats"} {
        add wave /camera_stats_snapshot_tb/front/dut/* /camera_stats_snapshot_tb/rear/dut/*
        wave zoom range 0ns 2us
    } elseif {$simulation_suite eq "DdrBurst"} {
        add wave /ddr_native_burst_tb/axi_awvalid /ddr_native_burst_tb/axi_awready /ddr_native_burst_tb/axi_wready
        add wave /ddr_native_burst_tb/axi_arvalid /ddr_native_burst_tb/axi_arready /ddr_native_burst_tb/axi_rvalid
        add wave /ddr_native_burst_tb/cancel /ddr_native_burst_tb/result_valid /ddr_native_burst_tb/fault_code
        wave zoom range 0us 500us
    } elseif {$simulation_suite eq "DdrDiagnostic"} {
        add wave {*}$diagnostic_waves
        wave zoom range 0us 30us
    } elseif {$simulation_suite eq "PixelPack"} {
        add wave /rgb565_beat_pack_tb/abort /rgb565_beat_pack_tb/geometry_error
        add wave /rgb565_beat_pack_tb/beat_last /rgb565_beat_pack_tb/packed_frame_done /rgb565_beat_pack_tb/full_check
        wave zoom range 0ms 12ms
    } elseif {$simulation_suite eq "FrameWrite"} {
        add wave /frame_burst_writer_tb/short_test/awvalid /frame_burst_writer_tb/short_test/awready
        add wave /frame_burst_writer_tb/short_test/frame_status /frame_burst_writer_tb/short_test/needs_fence
        add wave /frame_burst_writer_tb/full_test/frame_result /frame_burst_writer_tb/full_done
        wave zoom range 0ns 5us
    } elseif {$simulation_suite eq "HdmiPattern"} {
        add wave /hdmi_test_pattern_tb/async_reset_n /hdmi_test_pattern_tb/full_frame_checked
        wave zoom range 0ms 17ms
    } elseif {$simulation_suite eq "HdmiPixelProbe"} {
        add wave /hdmi_pixel_probe_tb/dut/pll_lock /hdmi_pixel_probe_tb/dut/trace_reset_n
        add wave /hdmi_pixel_probe_tb/dut/pix_clk /hdmi_pixel_probe_tb/led
        wave zoom range 0us 25us
    } elseif {$simulation_suite eq "Cam0Diagnostic"} {
        add wave {*}$cam0_waves
        wave zoom range 0ms 300ms
    } else {
        add wave -r /pds_link_tb/*
        wave zoom range 0ns 260ns
    }
}
run -all
