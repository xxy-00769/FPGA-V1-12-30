# Run only in an isolated copy of the current routed DDR-only candidate.
set root [file normalize [pwd]]
set pnr [file join $root prj_tasks pnr_1]
if {![regexp {^ddr_diag_extended_local_reset_sdf_(slow|fast)_r[0-9]+$} [file tail $root] -> corner] ||
    ![file isfile [file join $pnr place_route ddr_diagnostic_top_pnr.adf]] ||
    [file exists [file join $pnr generate_netlist]] ||
    ![file isfile [file join $root local_reset_comparison_audit.json]]} {
    error "Expected a fresh copy of the routed DDR-only local-reset candidate"
}

open_project [file join $root FPGA_v1.pds]
gen_netlist -force_to_run -process_corner $corner
puts "FPGA_V1_DDR_PHY_SDF_EXPORT_COMPLETE $corner"
exit
