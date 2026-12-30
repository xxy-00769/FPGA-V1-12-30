`timescale 1ns/1ps

// Warm JTAG isolation of the CAM0 preview's RGB565-to-HDMI output.
module hdmi_test1_top (
    input wire sys_clk,
    output wire rstn_out, iic_tx_scl,
    inout wire iic_tx_sda,
    output wire pix_clk,
    output reg vs_out, hs_out, de_out,
    output wire [7:0] r_out, g_out, b_out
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

    localparam [15:0] DARK = 16'h1082;
    localparam [15:0] GREEN_MSB = 16'h0400;
    reg last_vs;
    reg [6:0] motion;
    wire [11:0] motion_x = {1'b0,motion,4'b0};
    always @(posedge pix_clk) begin
        if (!pix_reset_n) begin
            last_vs <= 1;
            motion <= 0;
        end else begin
            last_vs <= vs;
            if (vs && !last_vs) motion <= (motion == 7'd75) ? 7'd0 : motion + 1'b1;
        end
    end

    wire [5:0] gray = x[9:4];
    reg [15:0] pattern;
    always @* begin
        pattern = 0;
        if (de) begin
            if (y < 240) begin
                if      (x < 160)  pattern = 16'hffff;
                else if (x < 320)  pattern = 16'hffe0;
                else if (x < 480)  pattern = 16'h07ff;
                else if (x < 640)  pattern = 16'h07e0;
                else if (x < 800)  pattern = 16'hf81f;
                else if (x < 960)  pattern = 16'hf800;
                else if (x < 1120) pattern = 16'h001f;
            end else if (y < 400) begin
                if (x < 1024) pattern = {gray[5:1],gray,gray[5:1]};
                else case (x[7:6])
                    0: pattern = 16'hf800;
                    1: pattern = 16'h07e0;
                    2: pattern = 16'h001f;
                    3: pattern = 16'hffff;
                endcase
            end else if (y < 560) begin
                // Same dark pixel with G[5] low, high, or alternating at two rates.
                if      (x < 320) pattern = DARK;
                else if (x < 640) pattern = DARK | GREEN_MSB;
                else if (x < 960) pattern = DARK | (x[3] ? GREEN_MSB : 16'd0);
                else              pattern = DARK | (x[0] ? GREEN_MSB : 16'd0);
            end else begin
                pattern = DARK;
                if (y >= 600 && y < 680 && x >= motion_x && x < motion_x + 12'd64)
                    pattern = DARK | GREEN_MSB;
            end
        end
    end

    // Match the preview's two rising-edge stages and falling-edge I/O launch.
    reg [18:0] raster_stage, launch_stage;
    reg [15:0] rgb565;
    always @(posedge pix_clk) begin
        raster_stage <= pix_reset_n ? {hs,vs,de,pattern} : 19'd0;
        launch_stage <= pix_reset_n ? raster_stage : 19'd0;
    end
    always @(negedge pix_clk)
        {hs_out,vs_out,de_out,rgb565} <= launch_stage;

    assign r_out = {rgb565[15:11],3'b000};
    assign g_out = {rgb565[10:5],2'b00};
    assign b_out = {rgb565[4:0],3'b000};
endmodule
