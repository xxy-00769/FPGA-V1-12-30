set root [file dirname [file normalize [info script]]]
cd $root
set candidates {}
foreach top {preview_top hdmi_test1_top hdmi_test2_top hdmi_test6_top} {
    set path [file join $root ${top}_pnr.adf]
    if {[file isfile $path]} {lappend candidates $path}
}
if {[llength $candidates] != 1} {error "Expected one reviewed CAM0 routed database"}
set routed [lindex $candidates 0]
set_arch -family Logos -device PGL50H -speedgrade -6 -package FBG484
# The empty export project has no P&R status; the wrapper verifies the routed input.
gen_bit_stream -force_to_run -input_db_file $routed
puts "CAM0_PREVIEW_LAB_EXPORT_COMPLETE"
exit
