`timescale 1ns/10fs

// Standalone measurement of the supplied MES50HP demo PLL, not a production PLL.
module hdmi_reference_pll_tb;
    reg ref_clk = 1'b0;
    wire pixel_clk, config_clk, locked;
    realtime t0;
    real pixel_ns, config_ns;

    always #10 ref_clk = ~ref_clk;

    pll demo_pll (.clkin1(ref_clk), .clkout0(pixel_clk),
                  .clkout1(config_clk), .pll_lock(locked));

    initial begin
        #1000000;
        $fatal(1, "Timed out waiting for reference PLL clocks");
    end

    initial begin
        wait (locked === 1'b1);
        repeat (32) @(posedge pixel_clk);
        t0 = $realtime;
        repeat (1000) @(posedge pixel_clk);
        pixel_ns = ($realtime - t0) / 1000.0;

        @(posedge config_clk);
        t0 = $realtime;
        repeat (1000) @(posedge config_clk);
        config_ns = ($realtime - t0) / 1000.0;

        $display("REFERENCE_PLL pixel_ns=%0.6f pixel_mhz=%0.6f config_ns=%0.6f config_mhz=%0.6f",
                 pixel_ns, 1000.0 / pixel_ns, config_ns, 1000.0 / config_ns);
        if (locked !== 1'b1 ||
            pixel_ns < 6.735 || pixel_ns > 6.739 ||
            config_ns < 100.20 || config_ns > 100.22)
            $fatal(1, "Unexpected MES50HP demo PLL model frequency");
        $display("HDMI_REFERENCE_PLL_PASS");
        $finish;
    end
endmodule
