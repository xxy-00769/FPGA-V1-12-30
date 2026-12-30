# This entry runs only in an isolated snapshot prepared by scripts/build.ps1.
set root [file normalize [file join [file dirname [info script]] ..]]
cd $root
if {![file isfile input_manifest.json]} {error "Use scripts/build.ps1"}
source [file join $root project inputs.tcl]
set_arch -family $part_family -device $part_device \
    -speedgrade $part_speedgrade -package $part_package
foreach path $design_sources {add_design [file join $root $path]}
foreach path $design_constraints {add_constraint [file join $root $path]}
set compile_args [list -top_module $project_top -include_path [list $root]]
if {[info exists defined_parameters] && [llength $defined_parameters]} {
    lappend compile_args -defined_parameters $defined_parameters
}
compile {*}$compile_args
puts "FPGA_V1_STAGE_PASS Compile"
if {$build_stage eq "Compile"} {exit}
synthesize -ads
puts "FPGA_V1_STAGE_PASS Synthesize"
if {$build_stage eq "Synthesize"} {exit}
dev_map
puts "FPGA_V1_STAGE_PASS Map"
exit
