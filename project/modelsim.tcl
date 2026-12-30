# Run only in the snapshot prepared by scripts/setup_modelsim.ps1.
set root [file normalize [file join [file dirname [info script]] ..]]
cd $root
if {![file isfile input_manifest.json]} {error "Use scripts/setup_modelsim.ps1"}
source [file join $root project modelsim_inputs.tcl]
open_project [file join $root FPGA_v1.pds]
foreach path $simulation_sources {add_simulation [file join $root $path]}
if {$full_library} {
    compile_simlib -Simulator {ModelSim Simulator} -family {Logos} \
        -language {Verilog} -library {ALL} -directory $simlib_dir \
        -simulator_exec_path $modelsim_bin
} else {
    # Only the unmodified primitives exercised by pds_link_tb, not a full library.
    file mkdir $simlib_dir
    foreach library {usim vsim} {
        puts [exec [file join $modelsim_bin vlib.exe] [file join $simlib_dir $library] 2>@1]
    }
    set primitive_sources {}
    foreach name {GTP_GRS GTP_BUF GTP_INV} {
        lappend primitive_sources [file join $pds_home arch vendor pango verilog simulation ${name}.v]
    }
    puts [exec [file join $modelsim_bin vlog.exe] -work [file join $simlib_dir usim] \
        {*}$primitive_sources 2>@1]
}
if {$simulation_suite in {EventCdc FrameStore RowMailbox VideoCore CameraStats Cam0Diagnostic CameraFrontStatsProbe} && !$full_library} {
    # Exact local copy: included in the design snapshot/hash manifest.
    puts [exec [file join $modelsim_bin vlog.exe] -work [file join $simlib_dir usim] \
        [file join $root vendor event_fifo GTP_DRM18K.v] 2>@1]
}
if {$simulation_suite eq "CameraFrontStatsProbe" && !$full_library} {
    puts [exec [file join $modelsim_bin vlog.exe] -work [file join $simlib_dir usim] \
        [file join $root testbench GTP_CLKBUFG.v] 2>@1]
}
if {$simulation_suite in {HdmiPixelProbe HdmiClockForwardProbe HdmiClockForward27Probe} && !$full_library} {
    puts [exec [file join $modelsim_bin vlog.exe] -work [file join $simlib_dir usim] \
        [file join $root testbench GTP_PLL_E3.v] [file join $root testbench GTP_CLKBUFG.v] 2>@1]
}
puts "FPGA_V1_SIMLIB_COMMAND_RETURNED"
launch_simulation -target {ModelSim Simulator} -mode_behavior \
    -top_module $simulation_top -compiled_lib_location $simlib_dir \
    -sim_exe_dir $modelsim_bin -compile_vlog {-sv} \
    -elaborate_acc TRUE -simulate_runtime {1us} \
    -simulate_custom_do [file join $root testbench modelsim_compile.do] \
    -simulate_custom_udo [file join $root testbench modelsim_run.do] \
    -simulate_vsim {-onfinish stop} -console TRUE \
    -clean_simulation_files FALSE
puts "FPGA_V1_LAUNCH_SIMULATION_RETURNED"
exit
