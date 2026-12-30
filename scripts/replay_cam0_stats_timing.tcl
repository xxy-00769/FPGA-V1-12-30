# Copy next to an isolated CAM0 statistics probe project before running.
set root [file normalize [file dirname [info script]]]
set top camera_front_stats_probe
set routed [file join $root prj_tasks pnr_1 place_route ${top}_pnr.adf]
if {![file isfile [file join $root cam0_timing_replay_inputs.json]] ||
    ![file isfile $routed] ||
    ![file isfile [file join $root FPGA_v1.pds]]} {
    error "Expected an isolated copy of the routed CAM0 statistics probe"
}
cd $root
open_project [file join $root FPGA_v1.pds]
report_timing -force_to_run -max_path 1024
puts "FPGA_V1_CAM0_STATS_TIMING_REPLAY_COMPLETE"
exit
