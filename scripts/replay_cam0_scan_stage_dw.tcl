# Read-only probe of the exact five data legs between the synchronizer stages.
foreach chain {
    scan_start/session_to_pixel
    scan_start/start_to_pixel
    scan_start/stopped_to_core
    fram_buf/rd_buf/prefetch/frame_sync
    fram_buf/rd_buf/prefetch/line_sync
} {
    set from [get_pins [format {%s/sync_pipe[0]/opit_0_inv.CLK} $chain]]
    set to [get_pins [format {%s/sync_pipe[1]/opit_0_inv.D} $chain]]
    if {$from eq {} || $to eq {}} {error "Cannot resolve interstage pins for $chain"}
    puts "EXACT_SCAN_STAGE $chain"
    report_path_timing -phase post_pnr -from $from -to $to
}
