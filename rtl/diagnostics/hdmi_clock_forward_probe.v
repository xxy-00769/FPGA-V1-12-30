`timescale 1ns/1ps

// Offline direct-PLL fanout with an internal raster. No video data leaves the FPGA.
module hdmi_clock_forward_probe #(
    parameter USE_27_MHZ = 1'b0
) (
    input  wire sys_clk,
    output wire hdmi_pclk,
    output wire rstn_out,
    output wire probe_led
);
    wire pix_clk, pll_lock, trace_reset_n;
    wire [23:0] rgb;
    wire de, hsync, vsync;
    reg [26:0] trace;

    // Keep the audited 50 MHz path as the default. The 27 MHz trial is 27 * 88 / (2 * 8).
    GTP_PLL_E3 #(
        .CLKIN_FREQ(USE_27_MHZ ? 27.0 : 50.0), .BANDWIDTH("LOW"),
        .INTERNAL_FB("ENABLE"), .EXTERNAL_FB("DISABLE"),
        .STATIC_RATIOI(USE_27_MHZ ? 2 : 4), .STATIC_RATIOM(1),
        .STATIC_RATIOF(USE_27_MHZ ? 88 : 95),
        .STATIC_RATIO0(8), .STATIC_DUTY0(8),
        .STATIC_RATIO1(119), .STATIC_DUTY1(119),
        .STATIC_RATIO2(16), .STATIC_DUTY2(16),
        .STATIC_RATIO3(16), .STATIC_DUTY3(16),
        .STATIC_RATIO4(16), .STATIC_DUTY4(16)
    ) u_pll (
        .CLKIN1(sys_clk), .CLKIN2(1'b0), .CLKFB(1'b0),
        .CLKIN_SEL(1'b0), .CLKIN_SEL_EN(1'b0), .PFDEN(1'b0),
        .ICP_BASE(1'b0), .ICP_SEL(4'b0), .LPFRES_SEL(3'b0), .CRIPPLE_SEL(1'b0),
        .PHASE_SEL(3'b0), .PHASE_DIR(1'b0), .PHASE_STEP_N(1'b0), .LOAD_PHASE(1'b0),
        .RATIOI(10'b0), .RATIOM(7'b0), .RATIOF(10'b0),
        .RATIO0(10'b0), .RATIO1(10'b0), .RATIO2(10'b0), .RATIO3(10'b0), .RATIO4(10'b0),
        .DUTY0(10'b0), .DUTY1(10'b0), .DUTY2(10'b0), .DUTY3(10'b0), .DUTY4(10'b0),
        .CLKOUT0_SYN(1'b0), .CLKOUT0_EXT_SYN(1'b0), .CLKOUT1_SYN(1'b0),
        .CLKOUT2_SYN(1'b0), .CLKOUT3_SYN(1'b0), .CLKOUT4_SYN(1'b0), .CLKOUT5_SYN(1'b0),
        .PLL_PWD(1'b0), .RST(1'b0), .RSTODIV(1'b0),
        .CLKOUT0(hdmi_pclk), .LOCK(pll_lock),
        .CLKOUT0_EXT(), .CLKOUT1(), .CLKOUT2(), .CLKOUT3(), .CLKOUT4(), .CLKOUT5(),
        .CLKSWITCH_FLAG()
    );
    assign rstn_out = 1'b0;
    GTP_CLKBUFG u_pix_buf (.CLKIN(hdmi_pclk), .CLKOUT(pix_clk));

    hdmi_test_pattern u_pattern (
        .pix_clk(pix_clk), .async_reset_n(pll_lock),
        .rgb(rgb), .de(de), .hsync(hsync), .vsync(vsync)
    );
    reset_sync u_trace_reset (
        .clk(pix_clk), .async_reset_n(pll_lock), .reset_n(trace_reset_n)
    );
    always @(posedge pix_clk or negedge trace_reset_n) begin
        if (!trace_reset_n)
            trace <= 27'b0;
        else
            trace <= {trace[25:0], trace[26]} ^ {rgb, de, hsync, vsync};
    end
    assign probe_led = trace[26];
endmodule

module hdmi_clock_forward_27_probe (
    input  wire sys_clk,
    output wire hdmi_pclk,
    output wire rstn_out,
    output wire probe_led
);
    hdmi_clock_forward_probe #(.USE_27_MHZ(1'b1)) u_ref27 (
        .sys_clk(sys_clk), .hdmi_pclk(hdmi_pclk),
        .rstn_out(rstn_out), .probe_led(probe_led)
    );
endmodule
