`timescale 1ns/10fs

module hdmi_pixel_probe_tb;
    reg sys_clk = 1'b0;
    wire led;
    realtime t0;
    real period_ns, high_ns;
    integer x, led_edges = 0;
    reg [26:0] expected_trace;

    always #10 sys_clk = ~sys_clk;
    always @(led)
        if (led === 1'b0 || led === 1'b1)
            led_edges = led_edges + 1;
    hdmi_pixel_probe dut (.sys_clk(sys_clk), .probe_led(led));

    always @(posedge dut.pix_clk) begin
        if (dut.trace_reset_n === 1'b1) begin
            expected_trace = {dut.trace[25:0], dut.trace[26]} ^
                             {dut.rgb, dut.de, dut.hsync, dut.vsync};
            #0.5;
            if (dut.trace !== expected_trace || led !== expected_trace[26])
                $fatal(1, "Probe trace/LED did not consume the previous pixel");
        end
    end

    task check_blank;
        if ({dut.rgb, dut.de, dut.hsync, dut.vsync, dut.trace, led} !== 55'b0)
            $fatal(1, "Raster and trace must be blank while reset");
    endtask

    task check_first_pixel;
        @(posedge dut.pix_clk);
        #1;
        if ({dut.rgb, dut.de, dut.hsync, dut.vsync} !== {24'h808080, 3'b100})
            $fatal(1, "Raster did not start at the top left after release");
    endtask

    initial begin
        #1;
        check_blank();
        wait (dut.pll_lock === 1'b1);
        wait (dut.u_pattern.reset_n === 1'b1);
        check_first_pixel();
        for (x = 1; x < 2200; x = x + 1) begin
            @(posedge dut.pix_clk);
            #1;
            if ({dut.de, dut.hsync, dut.vsync} !==
                {x < 1920, (x >= 2008 && x < 2052), 1'b0})
                $fatal(1, "First-line sync mismatch at column %0d", x);
        end
        if (led_edges < 2)
            $fatal(1, "Probe observation pin never toggled");
        $display("PASS hdmi_pixel_raster_load");

        @(posedge dut.pix_clk);
        t0 = $realtime;
        @(negedge dut.pix_clk);
        high_ns = $realtime - t0;
        repeat (1000) @(posedge dut.pix_clk);
        period_ns = ($realtime - t0) / 1000.0;
        if (period_ns < 6.735 || period_ns > 6.739 ||
            high_ns / period_ns < 0.499 || high_ns / period_ns > 0.501)
            $fatal(1, "Unexpected pixel period or duty: %0.6f %0.6f", period_ns, high_ns);
        $display("HDMI_PIXEL period_ns=%0.6f high_ns=%0.6f", period_ns, high_ns);
        $display("PASS hdmi_pixel_pll_model");

        // Inject lock loss at the RTL boundary, not an analog PLL fault model.
        @(negedge dut.pix_clk);
        force dut.pll_lock = 1'b0;
        #1;
        check_blank();
        repeat (3) @(negedge dut.pix_clk);
        release dut.pll_lock;
        if (dut.pll_lock !== 1'b1) begin
            #0.01;
            if (dut.pll_lock !== 1'b1) $fatal(1, "Lock did not return after release");
        end
        repeat (3) begin
            @(posedge dut.pix_clk);
            #1;
            check_blank();
        end
        check_first_pixel();
        $display("PASS hdmi_pixel_lock_recovery");
        $display("PASS hdmi_pixel_probe_tb");
        $finish;
    end

    initial begin
        #1000000;
        $fatal(1, "HDMI pixel probe test timed out");
    end
endmodule
