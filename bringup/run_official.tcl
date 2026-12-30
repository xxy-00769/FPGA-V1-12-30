set root [file normalize [file dirname [info script]]]
cd $root
if {![file isfile input_manifest.json]} {error "Use build_official.ps1"}
source inputs.tcl
set_arch -family Logos -device PGL50H -speedgrade -6 -package FBG484
foreach path $sources {add_design [file join $root $path]}
add_constraint [file join $root $fdc]
compile -top_module $top
puts "OFFICIAL_STAGE Compile"
synthesize -ads
puts "OFFICIAL_STAGE Synthesize"
dev_map
puts "OFFICIAL_STAGE Map"
if {$tree_hold_ps > 0} {
    # Route optimization goal in ps, not a change to timing checks.
    pnr -fix_hold_violation_in_route TRUE -fix_hold_violation_threshold_for_clk_tree $tree_hold_ps
} else {
    pnr
}
puts "OFFICIAL_STAGE Pnr"
if {$mode eq "Audit"} {
    report_timing -report_io_datasheet -max_path $timing_max_paths
} else {
    report_timing
}
puts "OFFICIAL_STAGE TimingReport"
exit
