# Only the unchanged S1 snapshot. Intentionally stops before any bit generation.
set root [file normalize [file join [file dirname [info script]] ..]]
cd $root
if {![file isfile input_manifest.json] || ![file isfile result.json]} {
    error "Use scripts/check_baseline_timing.ps1"
}
source [file join $root project inputs.tcl]
if {$project_top ne "dual_camera_top" || $build_stage ne "Map"} {
    error "Expected mapped S1 baseline"
}
open_project [file join $root FPGA_v1.pds]
pnr
puts "FPGA_V1_TIMING_STAGE_PASS Pnr"
report_timing
puts "FPGA_V1_TIMING_STAGE_PASS ReportTiming"
exit
