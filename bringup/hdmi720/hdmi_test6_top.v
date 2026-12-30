`timescale 1ns/1ps

// TEST6 A: full-width RGB codes at the existing MS7210 parallel interface.
module hdmi_test6_top (
    input wire sys_clk,
    output wire rstn_out, iic_tx_scl,
    inout wire iic_tx_sda,
    output wire pix_clk,
    output reg vs_out, hs_out, de_out,
    output reg [7:0] r_out, g_out, b_out
);
    wire cfg_clk, locked, cfg_reset_n, pix_reset_n;
    pll u_pll (
        .clkin1(sys_clk), .clkout0(pix_clk), .clkout1(cfg_clk),
        .clkout2(), .pll_lock(locked)
    );
    reset_sync pix_release (.clk(pix_clk), .async_reset_n(locked), .reset_n(pix_reset_n));
    hdmi720_reset tx_reset (
        .cfg_clk(cfg_clk), .locked(locked), .cfg_reset_n(cfg_reset_n), .rstn_out(rstn_out)
    );
    hdmi720_tx tx (
        .clk(cfg_clk), .rst_n(rstn_out), .scl(iic_tx_scl), .sda(iic_tx_sda), .init_over_tx()
    );

    wire hs, vs, de;
    wire [11:0] x, y;
    sync_vg raster (
        .clk(pix_clk), .rstn(pix_reset_n),
        .vs_out(vs), .hs_out(hs), .de_out(de), .de_re(), .x_act(x), .y_act(y)
    );

    reg [2:0] swatch;
    always @* begin
        if      (x < 12'd160)  swatch = 0;
        else if (x < 12'd320)  swatch = 1;
        else if (x < 12'd480)  swatch = 2;
        else if (x < 12'd640)  swatch = 3;
        else if (x < 12'd800)  swatch = 4;
        else if (x < 12'd960)  swatch = 5;
        else if (x < 12'd1120) swatch = 6;
        else                   swatch = 7;
    end

    reg [23:0] full_color;
    reg [7:0] shadow, highlight;
    always @* begin
        case (swatch)
            0: begin full_color = 24'h000000; shadow = 8'd0;  highlight = 8'd48;  end
            1: begin full_color = 24'hffffff; shadow = 8'd4;  highlight = 8'd80;  end
            2: begin full_color = 24'hff0000; shadow = 8'd8;  highlight = 8'd112; end
            3: begin full_color = 24'h00ff00; shadow = 8'd12; highlight = 8'd144; end
            4: begin full_color = 24'h0000ff; shadow = 8'd16; highlight = 8'd192; end
            5: begin full_color = 24'hffff00; shadow = 8'd20; highlight = 8'd235; end
            6: begin full_color = 24'h00ffff; shadow = 8'd24; highlight = 8'd248; end
            default: begin full_color = 24'hff00ff; shadow = 8'd32; highlight = 8'd255; end
        endcase
    end

    // Four pixels per code in the middle 1024 columns, flat at the edges.
    wire [11:0] ramp_offset = x - 12'd128;
    wire [7:0] ramp = x < 12'd128 ? 8'd0 :
                      x >= 12'd1152 ? 8'd255 : ramp_offset[9:2];
    reg [23:0] pattern;
    always @* begin
        if      (!de)          pattern = 24'h000000;
        else if (y < 12'd160) pattern = full_color;
        else if (y < 12'd256) pattern = {3{shadow}};
        else if (y < 12'd352) pattern = {3{highlight}};
        else if (y < 12'd416) pattern = {ramp,16'h0000};
        else if (y < 12'd480) pattern = {8'h00,ramp,8'h00};
        else if (y < 12'd544) pattern = {16'h0000,ramp};
        else                  pattern = 24'h181818;
    end

    // Keep the same raster pipeline and falling-edge launch as TEST1.
    reg [26:0] raster_stage, launch_stage;
    always @(posedge pix_clk) begin
        raster_stage <= pix_reset_n ? {hs,vs,de,pattern} : 27'd0;
        launch_stage <= pix_reset_n ? raster_stage : 27'd0;
    end
    always @(negedge pix_clk)
        {hs_out,vs_out,de_out,r_out,g_out,b_out} <= launch_stage;
endmodule
