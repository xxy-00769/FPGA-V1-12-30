`timescale 1ns/1ps
module iq_read_row_cdc_tb;
    reg pixel_clk = 0, core_clk = 0;
    always #10 pixel_clk = !pixel_clk;
    always #3 core_clk = !core_clk;

    reg scan_active = 0, vs_pix = 0, de_re_pix = 0, read_session = 0, line_done = 0;
    wire row_visible, deadline_missed, deadline_fault_core, read_admit, frame_start, line_request;
    iq_read_row_cdc #(.HEIGHT(12'd3)) dut (
        .pixel_clk(pixel_clk), .scan_active(scan_active), .vs_pix(vs_pix), .de_re_pix(de_re_pix),
        .row_visible(row_visible), .deadline_missed(deadline_missed), .core_clk(core_clk),
        .read_session(read_session), .line_done(line_done), .read_admit(read_admit),
        .frame_start(frame_start), .line_request(line_request), .deadline_fault_core(deadline_fault_core)
    );

    task automatic fetch_first;
        @(negedge core_clk); read_session = 1;
        repeat (3) @(negedge core_clk);
        @(negedge pixel_clk); scan_active = 1;
        @(negedge pixel_clk); vs_pix = 1;
        @(posedge frame_start);
        @(posedge line_request);
        repeat (3) @(negedge core_clk);
        line_done = 1;
        @(negedge core_clk); line_done = 0;
        repeat (3) @(negedge pixel_clk);
        vs_pix = 0; de_re_pix = 1;
        @(posedge pixel_clk); #1;
        if (!row_visible || deadline_missed)
            $fatal(1, "The first completed row was not admitted");
        @(negedge pixel_clk); de_re_pix = 0;
    endtask

    initial begin
        fetch_first();
        // The first row toggled the next request back to zero. Retain pixel
        // activity through three receiving edges to model delayed STOP visibility.
        @(posedge line_request);
        @(negedge pixel_clk); read_session = 0;
        repeat (2) @(posedge pixel_clk);
        @(negedge pixel_clk); de_re_pix = 1;
        @(posedge pixel_clk); #1;
        if ({row_visible,deadline_missed,read_admit,deadline_fault_core} !== 4'b0100)
            $fatal(1, "DDR STOP reset value acknowledged an unfilled row: visible=%b missed=%b",
                   row_visible, deadline_missed);
        @(negedge pixel_clk); scan_active = 0; de_re_pix = 0;
        repeat (5) @(negedge pixel_clk);
        fetch_first();
        $display("PASS row deadline STOP cannot acknowledge old row; new session rearmed");
        $finish;
    end
    initial #5000 $fatal(1, "Row CDC STOP test timeout");
endmodule
