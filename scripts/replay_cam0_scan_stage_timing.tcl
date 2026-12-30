# Expand path detail for one isolated copy of the existing routed scan audit.
set root [file normalize [file dirname [info script]]]
set project [file join $root iq_cam0.pds]
set routed [file join $root prj_tasks pnr_1 place_route hdmi_ddr_ov5640_top_pnr.adf]
if {![file isfile [file join $root scan_stage_timing_inputs.json]] ||
    ![file isfile $project] || ![file isfile $routed]} {
    error "Expected the isolated routed CAM0 scan replay"
}
if {![info exists env(CAM0_SCAN_STAGE_MAX_PATH)] ||
    ![string is integer -strict $env(CAM0_SCAN_STAGE_MAX_PATH)] ||
    $env(CAM0_SCAN_STAGE_MAX_PATH) <= 0} {
    error "Expected the routed setup/hold endpoint count from the replay driver"
}
cd $root
open_project $project
report_timing -force_to_run -max_path $env(CAM0_SCAN_STAGE_MAX_PATH)
puts "CAM0_SCAN_STAGE_TIMING_REPLAY_COMPLETE"
exit
