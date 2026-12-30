`timescale 1ns/10fs

module hdmi_clock_forward_probe_tb #(parameter USE_27_MHZ = 1'b0);
    localparam real REF_HALF_NS = USE_27_MHZ ? 500.0/27.0 : 10.0;
    localparam real PIXEL_PERIOD_NS = USE_27_MHZ ? 1000.0/148.5 : 1000.0/148.4375;
    reg sys_clk = 1'b0;
    wire hdmi_pclk, rstn_out, led;
    reg check_edges = 1'b0;
    int forwarded_edges = 0, internal_edges = 0;
    realtime start;
    real period_ns, high_ns;
    reg [26:0] expected_trace;

    always #(REF_HALF_NS) sys_clk = ~sys_clk;
    hdmi_clock_forward_probe #(.USE_27_MHZ(USE_27_MHZ)) dut (
        .sys_clk(sys_clk), .hdmi_pclk(hdmi_pclk), .rstn_out(rstn_out), .probe_led(led)
    );

    always @(hdmi_pclk) if (check_edges) begin
        forwarded_edges++;
        #0.01;
        if (hdmi_pclk !== dut.pix_clk)
            $fatal(1, "Forwarded and internal edge polarity/time disagree in the model");
    end
    always @(dut.pix_clk) if (check_edges)
        internal_edges++;
    always @(rstn_out) if ($realtime > 0 && rstn_out !== 1'b0)
        $fatal(1, "Receiver left reset");

    task automatic check_blank;
        if ({rstn_out, led, dut.rgb, dut.de, dut.hsync, dut.vsync, dut.trace} !== 56'b0)
            $fatal(1, "Receiver, raster or trace did not stay blank during reset");
    endtask

    task automatic check_pixel(input [23:0] rgb, input de, hs, vs);
        @(posedge hdmi_pclk);
        #1;
        if ({dut.rgb, dut.de, dut.hsync, dut.vsync} !== {rgb, de, hs, vs})
            $fatal(1, "Internal raster alignment relative to the model forward edge disagrees");
        if (dut.trace !== expected_trace || led !== expected_trace[26])
            $fatal(1, "Observation bit did not include the previous internal pixel");
        expected_trace = {expected_trace[25:0], expected_trace[26]} ^ {rgb, de, hs, vs};
    endtask

    initial begin
        #1;
        check_blank();
        wait (dut.pll_lock === 1'b1);
        wait (dut.trace_reset_n === 1'b1);
        expected_trace = 27'b0;
        for (int col = 0; col < 2200; col++)
            check_pixel(col < 1920 ? 24'h808080 : 24'h0, col < 1920,
                        col >= 2008 && col < 2052, 1'b0);
        check_pixel(24'h808080, 1'b1, 1'b0, 1'b0);
        repeat (239) check_pixel(24'hffffff, 1'b1, 1'b0, 1'b0);
        check_pixel(24'hffff00, 1'b1, 1'b0, 1'b0);
        $display("PASS hdmi_clock_forward_raster");

        @(posedge hdmi_pclk);
        start = $realtime;
        #1 check_edges = 1'b1;
        @(negedge hdmi_pclk);
        high_ns = $realtime - start;
        repeat (1000) @(posedge hdmi_pclk);
        period_ns = ($realtime - start) / 1000.0;
        #1;
        if (forwarded_edges != 2000 || internal_edges != forwarded_edges ||
            period_ns < PIXEL_PERIOD_NS - 0.001 || period_ns > PIXEL_PERIOD_NS + 0.001 ||
            high_ns / period_ns < 0.499 || high_ns / period_ns > 0.501)
            $fatal(1, "Clock-forward model mismatch: edges=%0d/%0d period=%f high=%f",
                   forwarded_edges, internal_edges, period_ns, high_ns);
        $display("HDMI_FORWARD period_ns=%0.6f high_ns=%0.6f edges=%0d",
                 period_ns, high_ns, forwarded_edges);
        $display("PASS hdmi_clock_forward_edges");

        // Model a lock-status fault, not a loss of the analog clock.
        @(negedge hdmi_pclk);
        check_edges = 1'b0;
        force dut.pll_lock = 1'b0;
        #1;
        check_blank();
        repeat (3) @(negedge hdmi_pclk);
        #1 release dut.pll_lock;
        repeat (3) begin
            @(posedge dut.pix_clk);
            #1;
            check_blank();
        end
        expected_trace = 27'b0;
        check_pixel(24'h808080, 1'b1, 1'b0, 1'b0);
        check_pixel(24'h808080, 1'b1, 1'b0, 1'b0);
        $display("PASS hdmi_clock_forward_reset");
        $display("PASS hdmi_clock_forward_probe_tb");
        $finish;
    end

    initial begin
        #1000000;
        $fatal(1, "HDMI clock-forward probe timed out");
    end
endmodule

module hdmi_clock_forward_27_probe_tb;
    hdmi_clock_forward_probe_tb #(.USE_27_MHZ(1'b1)) test_27mhz ();
endmodule
