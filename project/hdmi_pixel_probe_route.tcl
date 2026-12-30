# Run only on the mapped probe; stop before bit generation.
set root [file normalize [file join [file dirname [info script]] ..]]
cd $root
if {![file isfile input_manifest.json] || ![file isfile result.json]} {
    error "Use scripts/check_hdmi_pixel_route.ps1"
}
source [file join $root project inputs.tcl]
if {$project_top ni {hdmi_pixel_probe hdmi_clock_forward_probe hdmi_clock_forward_27_probe} || $build_stage ne "Map"} {
    error "Expected mapped HDMI pixel probe"
}
open_project [file join $root FPGA_v1.pds]
pnr
puts "FPGA_V1_HDMI_PIXEL_STAGE_COMPLETE Pnr"
report_timing
puts "FPGA_V1_HDMI_PIXEL_STAGE_COMPLETE ReportTiming"
exit
