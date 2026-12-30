# PDS Tcl Command Guide UG990004 4.106, not a build flow.
set root [file normalize [file dirname [info script]]]
set project [file join $root iq_cam0.pds]
set routed [file join $root prj_tasks pnr_1 place_route hdmi_ddr_ov5640_top_pnr.adf]
if {![string match "iq_cam0_cdc_probe_*" [file tail $root]] ||
    ![file isfile [file join $root cdc_probe_inputs.json]] ||
    ![file isfile $project] || ![file isfile $routed]} {
    error "Expected a CDC probe copy of the routed CAM0 project"
}
cd $root
open_project $project
puts "CDC_PROBE_PROJECT_OPENED"

puts "CDC_PROBE_HELP_REQUESTED"
if {[catch {report_path_timing -help} detail]} {
    puts "CDC_PROBE_ERROR report_path_timing help: $detail"
    exit 1
}
puts "CDC_PROBE_HELP_RETURNED"

set from_pattern {^scan_start/stopped_to_core/sync_pipe\[0\]/opit_0_inv\.CLK$}
set to_pattern {^scan_start/stopped_to_core/sync_pipe\[1\]/opit_0_inv\.D$}
if {[catch {
    set from [get_pins -hierarchical -hsc / -regexp $from_pattern]
    set to [get_pins -hierarchical -hsc / -regexp $to_pattern]
    puts "CDC_PROBE_QUERIES from={$from_pattern} to={$to_pattern}"
} detail]} {
    puts "CDC_PROBE_ERROR endpoint query: $detail"
    exit 1
}

puts "CDC_PROBE_REPORT_REQUESTED"
if {[catch {
    report_path_timing -phase post_pnr -from $from -to $to
} detail]} {
    puts "CDC_PROBE_ERROR directed report: $detail"
    exit 1
}
puts "CDC_PROBE_REPORT_RETURNED"
exit
