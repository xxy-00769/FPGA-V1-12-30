`timescale 1ns/1ps
module reset_cdc_tb;
    reg clk = 0;
    reg clock_running = 1;
    always #5 if (clock_running) clk = ~clk;
    wire por_n, single_por_n, reset_n, level;
    reg async_reset_n = 0;
    reg async_level = 0;
    integer i;
    power_on_reset #(.HOLD_CYCLES(4)) por (.clk(clk), .reset_n(por_n));
    power_on_reset #(.HOLD_CYCLES(1)) single_por (.clk(clk), .reset_n(single_por_n));
    reset_sync release_reset (.clk(clk), .async_reset_n(async_reset_n), .reset_n(reset_n));
    cdc_bit_sync status (.clk(clk), .reset_n(reset_n), .async_level(async_level), .level(level));

    initial begin
        #1;
        if (por_n !== 0 || single_por_n !== 0) $fatal(1, "POR not initially asserted");
        for (i=1; i<=4; i=i+1) begin
            @(posedge clk); #1;
            if (single_por_n !== 1) $fatal(1, "One-cycle POR failed");
            if (por_n !== (i==4)) $fatal(1, "POR hold length failed");
        end
        @(negedge clk); #1; async_reset_n=1;
        for (i=1; i<=3; i=i+1) begin
            @(posedge clk); #1;
            if (reset_n !== (i==3)) $fatal(1, "Reset release is not three edges");
        end
        @(negedge clk); #1; async_level=1;
        @(posedge clk); #1;
        if (level !== 0) $fatal(1, "CDC level arrived too early");
        @(posedge clk); #1;
        if (level !== 1) $fatal(1, "CDC level not delivered");
        @(negedge clk); #1; async_level=0;
        @(posedge clk); #1;
        if (level !== 1) $fatal(1, "CDC falling level arrived too early");
        @(posedge clk); #1;
        if (level !== 0) $fatal(1, "CDC falling level not delivered");
        @(negedge clk); #1; async_level=1;
        repeat (2) @(posedge clk);
        #1;
        #2; async_reset_n=0; #1;
        if (reset_n !== 0 || level !== 0) $fatal(1, "Asynchronous reset failed");
        #1; async_reset_n=1;
        for (i=1; i<=3; i=i+1) begin
            @(posedge clk); #1;
            if (reset_n !== (i==3)) $fatal(1, "Reset recovery failed");
        end
        repeat (8) @(posedge clk);
        #1;
        if (por_n !== 1 || level !== 1) $fatal(1, "Steady-state check failed");

        @(negedge clk); #1; clock_running=0;
        #12; async_reset_n=0;
        #1;
        if (reset_n !== 0 || level !== 0) $fatal(1, "Reset did not assert without a clock");
        #10; async_reset_n=1;
        #40;
        if (clk !== 0 || reset_n !== 0) $fatal(1, "Reset released without clock edges");
        #1; clock_running=1;
        for (i=1; i<=3; i=i+1) begin
            @(posedge clk); #1;
            if (reset_n !== (i==3)) $fatal(1, "Reset release after clock restart failed");
        end
        $display("PASS reset_cdc_clock_restart");
        $display("PASS reset_cdc_tb");
        $finish;
    end
    initial begin #5000; $fatal(1, "Simulation timeout"); end
endmodule
