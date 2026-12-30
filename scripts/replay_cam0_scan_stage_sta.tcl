# No flow reruns or timing changes when opening the routed Design Workspace.
set root [file normalize [pwd]]
if {![file isfile [file join $root scan_sdf_result.json]] ||
    ![file isfile [file join $root prj_tasks pnr_1 place_route hdmi_ddr_ov5640_top_pnr.adf]]} {
    error "Expected the isolated CAM0 scan replay"
}
open_project [file join $root iq_cam0.pds]
open_dw -action route_optimize -shell_mode -serial_execution \
    -file [file join [file dirname [info script]] replay_cam0_scan_stage_dw.tcl]
exit
