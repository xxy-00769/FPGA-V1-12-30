`timescale 1ns/1ps

// Isolate the demo's exact display mode from both cameras and the DDR PHY.
module hdmi720_top (
    input wire sys_clk,
    output wire rstn_out,
    output wire iic_tx_scl,
    inout wire iic_tx_sda,
    output wire pix_clk,
    output reg vs_out, hs_out, de_out,
    output reg [7:0] r_out, g_out, b_out
);
    wire cfg_clk, locked, cfg_reset_n, pix_reset_n;
    wire hs, vs, de;
    wire [11:0] x, y;
    reg [23:0] color;

    pll u_pll (
        .clkin1(sys_clk), .clkout0(pix_clk), .clkout1(cfg_clk),
        .clkout2(), .pll_lock(locked)
    );
    hdmi720_reset tx_reset (
        .cfg_clk(cfg_clk), .locked(locked), .cfg_reset_n(cfg_reset_n), .rstn_out(rstn_out)
    );
    reset_sync pix_release (.clk(pix_clk), .async_reset_n(locked), .reset_n(pix_reset_n));

    hdmi720_tx tx (
        .clk(cfg_clk), .rst_n(rstn_out), .scl(iic_tx_scl), .sda(iic_tx_sda), .init_over_tx()
    );
    sync_vg raster (
        .clk(pix_clk), .rstn(pix_reset_n),
        .vs_out(vs), .hs_out(hs), .de_out(de), .de_re(), .x_act(x), .y_act(y)
    );

    // A grey perimeter distinguishes the last black bar from lost active video.
    always @* begin
        if (!de) color = 24'h000000;
        else if (x == 0 || x == 1279 || y == 0 || y == 719) color = 24'h808080;
        else if (x < 160) color = 24'hffffff;
        else if (x < 320) color = 24'hffff00;
        else if (x < 480) color = 24'h00ffff;
        else if (x < 640) color = 24'h00ff00;
        else if (x < 800) color = 24'hff00ff;
        else if (x < 960) color = 24'hff0000;
        else if (x < 1120) color = 24'h0000ff;
        else color = 24'h000000;
    end

    // Launch half a cycle before the receiver model's rising sampling edge.
    always @(negedge pix_clk) begin
        {r_out, g_out, b_out} <= color;
        {vs_out, hs_out, de_out} <= {vs, hs, de};
    end
endmodule
