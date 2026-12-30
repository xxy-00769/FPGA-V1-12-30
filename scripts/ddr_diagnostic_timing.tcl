# Only the mapped DDR diagnostic snapshot. Stop before bit generation.
set root [file normalize [file join [file dirname [info script]] ..]]
cd $root
if {![file isfile input_manifest.json] || ![file isfile result.json]} {
    error "Use scripts/check_ddr_diagnostic_timing.ps1"
}
source [file join $root project inputs.tcl]
if {$project_top ne "ddr_diagnostic_top" || $build_stage ne "Map"} {
    error "Expected mapped DDR diagnostic"
}
open_project [file join $root FPGA_v1.pds]
pnr
puts "FPGA_V1_DDR_DIAGNOSTIC_STAGE_COMPLETE Pnr"
report_timing
puts "FPGA_V1_DDR_DIAGNOSTIC_STAGE_COMPLETE ReportTiming"
exit
