# Only the probe snapshot. Never generate a bitstream.
set root [file normalize [file join [file dirname [info script]] ..]]
cd $root
if {![file isfile input_manifest.json] || ![file isfile result.json]} {
    error "Use scripts/check_camera_clock_route.ps1"
}
source [file join $root project inputs.tcl]
if {$project_top ni {camera_clock_probe camera_clock_region_probe camera_clock_io_probe camera_front_clock_probe camera_front_stats_probe} || $build_stage ne "Map"} {
    error "Expected mapped camera clock probe"
}
open_project [file join $root FPGA_v1.pds]
if {$project_top in {camera_front_clock_probe camera_front_stats_probe}} {
    pnr
    report_timing
    puts "FPGA_V1_PROBE_ROUTE_COMPLETE"
    exit
}
pnr
puts "FPGA_V1_PROBE_ROUTE_COMPLETE"
exit
