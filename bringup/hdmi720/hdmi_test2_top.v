`timescale 1ns/1ps

// TEST2 leaves the camera disconnected from the logic and exercises the
// actual preview buffer between the PLL configuration and pixel domains.
module hdmi_test2_top (
    input wire sys_clk,
    output wire rstn_out, iic_tx_scl,
    inout wire iic_tx_sda,
    output wire pix_clk, vs_out, hs_out, de_out,
    output wire [7:0] r_out, g_out, b_out
);
    wire cfg_clk, locked, cfg_reset_n, pix_reset_n, wr_reset_n;
    pll u_pll (
        .clkin1(sys_clk), .clkout0(pix_clk), .clkout1(cfg_clk),
        .clkout2(), .pll_lock(locked)
    );
    reset_sync pix_release (.clk(pix_clk), .async_reset_n(locked), .reset_n(pix_reset_n));
    reset_sync wr_release (.clk(cfg_clk), .async_reset_n(locked), .reset_n(wr_reset_n));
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

    // Start once per scan, well after the preceding vertical-blank ACK.
    // The request lasts an active line; the 57,600 writes finish during
    // the current scan while the preceding page is still being read.
    reg request;
    wire trigger;
    always @(posedge pix_clk or negedge pix_reset_n) begin
        if (!pix_reset_n) request <= 0;
        else request <= de && y == 12'd32;
    end
    preview_bit_sync request_sync (
        .clk(cfg_clk), .reset_n(wr_reset_n), .async_level(request), .level(trigger)
    );

    localparam [1:0] IDLE = 0, START = 1, WRITE = 2, DONE = 3;
    reg [1:0] state;
    reg last_trigger, tag;
    reg [8:0] column;
    reg [7:0] row;
    reg [15:0] sample_index;
    wire frame_start = state == START;
    wire frame_done = state == DONE;
    wire pixel_valid = state == WRITE;
    always @(posedge cfg_clk or negedge wr_reset_n) begin
        if (!wr_reset_n) begin
            state <= IDLE;
            last_trigger <= 0;
            tag <= 0;
            column <= 0;
            row <= 0;
            sample_index <= 0;
        end else begin
            last_trigger <= trigger;
            case (state)
                IDLE: if (trigger && !last_trigger) state <= START;
                START: state <= WRITE;
                WRITE: begin
                    sample_index <= sample_index + 1'b1;
                    if (column == 9'd319) begin
                        column <= 0;
                        if (row == 8'd179) state <= DONE;
                        else row <= row + 1'b1;
                    end else column <= column + 1'b1;
                end
                DONE: begin
                    state <= IDLE;
                    tag <= !tag;
                    row <= 0;
                    sample_index <= 0;
                end
            endcase
        end
    end

    localparam [15:0] DARK = 16'h1082, GREEN_MSB = 16'h0400;
    wire [5:0] gray = column[7:2];
    reg [15:0] pattern;
    always @* begin
        pattern = DARK;
        if (row < 60) begin
            if      (column < 40)  pattern = 16'hffff;
            else if (column < 80)  pattern = 16'hffe0;
            else if (column < 120) pattern = 16'h07ff;
            else if (column < 160) pattern = 16'h07e0;
            else if (column < 200) pattern = 16'hf81f;
            else if (column < 240) pattern = 16'hf800;
            else if (column < 280) pattern = 16'h001f;
            else                   pattern = 16'h0000;
        end else if (row < 100) begin
            if (column < 256) pattern = {gray[5:1],gray,gray[5:1]};
            else case (column[5:4])
                0: pattern = 16'hf800;
                1: pattern = 16'h07e0;
                2: pattern = 16'h001f;
                3: pattern = 16'hffff;
            endcase
        end else if (row < 140) begin
            if      (column < 80)  pattern = DARK;
            else if (column < 160) pattern = DARK | GREEN_MSB;
            else if (column < 240) pattern = DARK | (column[1] ? GREEN_MSB : 16'd0);
            else                   pattern = DARK | (column[0] ? GREEN_MSB : 16'd0);
        end else if (row < 160) begin
            if ((!tag && column >= 32 && column < 48) ||
                ( tag && column >= 272 && column < 288)) pattern = DARK | GREEN_MSB;
        end else begin
            pattern = sample_index ^ (tag ? 16'h5a5a : 16'h0000);
        end
    end

    // The existing buffer expects camera byte order (BGR) and swaps R/B.
    wire [15:0] pixel_data = {pattern[4:0],pattern[10:5],pattern[15:11]};
    wire [15:0] rgb;
    preview_buffer preview (
        .pclk(cfg_clk), .pclk_reset_n(wr_reset_n),
        .pixel_valid(pixel_valid), .pixel_data(pixel_data),
        .pixel_x({5'b0,column,2'b00}), .pixel_y({6'b0,row,2'b00}),
        .frame_start(frame_start), .frame_done(frame_done), .frame_good(frame_done),
        .pix_clk(pix_clk), .pix_reset_n(pix_reset_n), .hs(hs), .vs(vs), .de(de), .x(x), .y(y),
        .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out), .rgb565(rgb)
    );
    assign r_out = {rgb[15:11],3'b000};
    assign g_out = {rgb[10:5],2'b00};
    assign b_out = {rgb[4:0],3'b000};
endmodule
