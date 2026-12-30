# Module-scoped verification: deliberately does not compile the DDR design.
onerror {quit -code 1}
# ModelSim 10.4 "do" does not provide its filename through Tcl info script.
# PDS runs custom compilation from testbench/ in the isolated snapshot.
set root [file normalize [file join [pwd] ..]]
if {![file isfile [file join $root input_manifest.json]]} {
    error "Run this script through the snapshot PDS simulation entry"
}
source [file join $root project modelsim_inputs.tcl]
vlib work
vmap work [file normalize work]
# PDS lists design libraries even when the selected testbench does not use them.
vlib DDR3_50H
vmap DDR3_50H [file normalize DDR3_50H]
vmap usim [file join $root pango_sim_libraries usim]
if {$simulation_suite eq "Capture"} {
    vlog -sv -work work \
        [file join $root rtl capture camera_dvp_rx.v] \
        [file join $root testbench camera_capture_tb.v]
} elseif {$simulation_suite eq "Sccb"} {
    vlog -sv -work work \
        [file join $root rtl capture camera_sccb_master.v] \
        [file join $root testbench camera_sccb_tb.v]
} elseif {$simulation_suite eq "Init"} {
    vlog -sv -work work \
        [file join $root rtl capture camera_sccb_master.v] \
        [file join $root rtl capture camera_ov5640_profile.v] \
        [file join $root rtl capture camera_ov5640_init.v] \
        [file join $root testbench ov5640_sccb_model.v] \
        [file join $root testbench camera_init_tb.v]
} elseif {$simulation_suite eq "Startup"} {
    vlog -sv -work work \
        [file join $root rtl capture camera_startup_ctrl.v] \
        [file join $root testbench camera_startup_tb.v]
} elseif {$simulation_suite eq "Control"} {
    vlog -sv -work work \
        [file join $root rtl clock_reset reset_sync.v] \
        [file join $root rtl cdc cdc_bit_sync.v] \
        [file join $root rtl capture camera_capture_ctrl.v] \
        [file join $root rtl capture camera_dvp_rx.v] \
        [file join $root testbench camera_control_tb.v]
} elseif {$simulation_suite eq "Watchdog"} {
    vlog -sv -work work \
        [file join $root rtl clock_reset reset_sync.v] \
        [file join $root rtl cdc cdc_bit_sync.v] \
        [file join $root rtl capture camera_capture_ctrl.v] \
        [file join $root rtl capture camera_dvp_rx.v] \
        [file join $root rtl capture camera_stream_watchdog.v] \
        [file join $root testbench camera_watchdog_tb.v]
} elseif {$simulation_suite eq "CameraLink" || $simulation_suite eq "Frontend" || $simulation_suite eq "FrontendProbe"} {
    vlog -sv -work work \
        [file join $root rtl clock_reset reset_sync.v] \
        [file join $root rtl cdc cdc_bit_sync.v] \
        [file join $root rtl capture camera_startup_ctrl.v] \
        [file join $root rtl capture camera_sccb_master.v] \
        [file join $root rtl capture camera_ov5640_profile.v] \
        [file join $root rtl capture camera_ov5640_init.v] \
        [file join $root rtl capture camera_capture_ctrl.v] \
        [file join $root rtl capture camera_dvp_rx.v] \
        [file join $root rtl capture camera_stream_watchdog.v] \
        [file join $root rtl capture camera_frontend.v] \
        [file join $root testbench ov5640_sccb_model.v]
    if {$simulation_suite eq "FrontendProbe"} {
        vlog -sv -work work \
            [file join $root rtl capture camera_frontend_probe.v] \
            [file join $root testbench camera_frontend_probe_tb.v]
    } else {
        vlog -sv -work work [file join $root testbench camera_link_tb.v]
    }
    if {$simulation_suite eq "Frontend"} {
        vlog -sv -work work [file join $root testbench camera_frontend_tb.v]
    }
} elseif {$simulation_suite eq "CameraStats"} {
    source [file join $root project inputs.tcl]
    set stats_sources {}
    foreach path $design_sources {lappend stats_sources [file join $root $path]}
    vlog -sv -work work {*}$stats_sources \
        [file join $root rtl capture camera_dvp_rx.v] \
        [file join $root testbench camera_stats_snapshot_tb.v]
} elseif {$simulation_suite eq "CameraFrontStatsProbe"} {
    source [file join $root project inputs.tcl]
    set stats_sources {}
    foreach path $design_sources {lappend stats_sources [file join $root $path]}
    vlog -sv -work work {*}$stats_sources [file join $root testbench camera_front_stats_probe_tb.v]
} elseif {$simulation_suite eq "Cam0Diagnostic"} {
    source [file join $root project inputs.tcl]
    set camera_sources {}
    foreach path $design_sources {lappend camera_sources [file join $root $path]}
    vlog -sv -work work {*}$camera_sources \
        [file join $root testbench ov5640_sccb_model.v] \
        [file join $root testbench camera_capture_diagnostic_tb.v]
} elseif {$simulation_suite in {EventCdc FrameStore}} {
    vlog -sv -work work \
        [file join $root vendor event_fifo ipml_sdpram_v1_13_event_fifo.v] \
        [file join $root vendor event_fifo ipml_fifo_ctrl_v1_14_event_fifo.v] \
        [file join $root vendor event_fifo ipml_fifo_v1_14_event_fifo.v] \
        [file join $root rtl clock_reset reset_sync.v] \
        [file join $root rtl cdc cdc_bit_sync.v] \
        [file join $root rtl capture camera_dvp_rx.v] \
        [file join $root rtl capture camera_event_cdc.v]
    if {$simulation_suite eq "EventCdc"} {
        vlog -sv -work work [file join $root testbench camera_event_cdc_tb.v]
    } else {
        vlog -sv -work work \
            [file join $root rtl memory frame_slot_owner.v] \
            [file join $root rtl memory rgb565_beat_pack.v] \
            [file join $root rtl memory frame_burst_writer.v] \
            [file join $root rtl memory ddr_burst_arbiter.v] \
            [file join $root rtl memory ddr_native_burst.v] \
            [file join $root rtl memory camera_frame_ingress.v] \
            [file join $root rtl memory dual_camera_frame_store.v] \
            [file join $root testbench dual_camera_frame_store_tb.v]
    }
} elseif {$simulation_suite eq "DdrBurst"} {
    vlog -sv -work work \
        [file join $root rtl memory ddr_native_burst.v] \
        [file join $root rtl memory ddr_readback_probe.v] \
        [file join $root testbench ddr_readback_probe_tb.v] \
        [file join $root testbench ddr_native_burst_tb.v]
} elseif {$simulation_suite eq "DdrDiagnostic"} {
    vlog -sv -work work \
        [file join $root rtl clock_reset reset_sync.v] \
        [file join $root rtl cdc cdc_bit_sync.v] \
        [file join $root rtl memory ddr_native_burst.v] \
        [file join $root rtl memory ddr_readback_probe.v] \
        [file join $root rtl memory ddr_diagnostic.v] \
        [file join $root testbench ddr_diagnostic_tb.v]
} elseif {$simulation_suite eq "FrameOwner"} {
    vlog -sv -work work \
        [file join $root rtl memory frame_slot_owner.v] \
        [file join $root testbench frame_slot_owner_tb.v]
} elseif {$simulation_suite eq "PixelPack"} {
    vlog -sv -work work \
        [file join $root rtl memory rgb565_beat_pack.v] \
        [file join $root testbench rgb565_beat_pack_tb.v]
} elseif {$simulation_suite eq "FrameWrite"} {
    vlog -sv -work work \
        [file join $root rtl memory frame_burst_writer.v] \
        [file join $root rtl memory ddr_native_burst.v] \
        [file join $root testbench frame_burst_writer_tb.v]
} elseif {$simulation_suite eq "DdrArbiter"} {
    vlog -sv -work work \
        [file join $root rtl memory frame_burst_writer.v] \
        [file join $root rtl memory ddr_burst_arbiter.v] \
        [file join $root rtl memory ddr_native_burst.v] \
        [file join $root testbench ddr_burst_arbiter_tb.v]
} elseif {$simulation_suite eq "RowRead"} {
    vlog -sv -work work \
        [file join $root rtl memory ddr_native_burst.v] \
        [file join $root rtl memory frame_row_reader.v] \
        [file join $root testbench frame_row_reader_tb.v]
} elseif {$simulation_suite eq "RowMailbox"} {
    vlog -sv -work work \
        [file join $root vendor event_fifo ipml_sdpram_v1_13_event_fifo.v] \
        [file join $root rtl clock_reset reset_sync.v] \
        [file join $root rtl cdc cdc_bit_sync.v] \
        [file join $root rtl memory display_row_mailbox.v] \
        [file join $root testbench display_row_mailbox_tb.v]
} elseif {$simulation_suite eq "VideoCore"} {
    source [file join $root project inputs.tcl]
    set core_sources {}
    foreach path $design_sources {lappend core_sources [file join $root $path]}
    vlog -sv -work work {*}$core_sources [file join $root testbench dual_camera_video_core_tb.v]
} elseif {$simulation_suite eq "HdmiReadProbe"} {
    vlog -sv -work work \
        [file join $root rtl clock_reset reset_sync.v] \
        [file join $root rtl capture camera_sccb_master.v] \
        [file join $root rtl display ms7210_read_probe.v] \
        [file join $root testbench ms7210_read_probe_tb.v]
} elseif {$simulation_suite eq "HdmiPattern"} {
    source [file join $root project inputs.tcl]
    set pattern_sources {}
    foreach path $design_sources {lappend pattern_sources [file join $root $path]}
    vlog -sv -work work {*}$pattern_sources [file join $root testbench hdmi_test_pattern_tb.v]
} elseif {$simulation_suite in {HdmiPixelProbe HdmiClockForwardProbe HdmiClockForward27Probe}} {
    source [file join $root project inputs.tcl]
    set probe_sources {}
    foreach path $design_sources {lappend probe_sources [file join $root $path]}
    if {$simulation_suite eq "HdmiClockForward27Probe"} {
        set bench_file hdmi_clock_forward_probe_tb.sv
    } else {
        set bench_file ${simulation_top}.sv
    }
    vlog -sv -work work {*}$probe_sources [file join $root testbench $bench_file]
} else {
    vlog -sv -work work \
        [file join $root rtl clock_reset power_on_reset.v] \
        [file join $root rtl clock_reset reset_sync.v] \
        [file join $root rtl cdc cdc_bit_sync.v] \
        [file join $root testbench reset_cdc_tb.v] \
        [file join $root testbench pds_link_tb.v]
}
