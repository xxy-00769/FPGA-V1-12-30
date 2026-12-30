# Export both process corners from a copy of one routed design, without rerouting.
set root [file normalize [pwd]]
set top hdmi_ddr_ov5640_top
set pnr [file join $root prj_tasks pnr_1]
if {![file isfile [file join $root scan_sdf_inputs.json]] ||
    ![file isfile [file join $pnr place_route ${top}_pnr.adf]] ||
    [file exists [file join $pnr generate_netlist]]} {
    error "Expected a fresh isolated CAM0 scan replay"
}
open_project [file join $root iq_cam0.pds]
foreach corner {slow fast} {
    gen_netlist -force_to_run -process_corner $corner
    set files [glob -nocomplain -directory [file join $pnr generate_netlist] *.sdf *.v]
    if {[llength $files] < 2} {error "Missing SDF or simulation netlist for $corner"}
    file mkdir [file join $root $corner]
    foreach path $files {file copy $path [file join $root $corner]}
    puts "CAM0_SCAN_SDF_COMPLETE $corner"
}
exit
