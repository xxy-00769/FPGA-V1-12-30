set run [file normalize [file dirname [info script]]]
cd [file join $run fresh pnr]
open_project [file join [pwd] ddr3_test.pds]
puts "OFFICIAL_DDR_STAGE OpenProject"
compile -force_to_run -top_module test_ddr
puts "OFFICIAL_DDR_STAGE Compile"
synthesize -force_to_run -ads -selected_syn_tool_opt 2
puts "OFFICIAL_DDR_STAGE Synthesize"
dev_map -force_to_run
puts "OFFICIAL_DDR_STAGE Map"
pnr -force_to_run -optimize_multi_corner_timing -fix_hold_violation
puts "OFFICIAL_DDR_STAGE Pnr"
report_timing -force_to_run -report_io_datasheet
puts "OFFICIAL_DDR_STAGE TimingReport"
exit
