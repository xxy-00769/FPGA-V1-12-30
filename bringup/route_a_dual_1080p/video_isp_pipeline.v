`timescale 1ns/1ps

// Real-time 148.4375 MHz display-side hardware ISP pipeline for dual-camera 1080p60.
// Operates strictly inside CAM0 (0..1279 x 0..719) and CAM1 (1280..1919 x 0..359);
// DDR3 continues storing 100% unmodified RGB565 frames for future ARM AI export.
// Mode switches latch cleanly on VSYNC so key presses never tear mid-frame.
//
// Modes (isp_mode):
//   3'd0 : RAW   - bit-exact pass-through (zero spatial shift)
//   3'd1 : GRAY  - BT.601 RGB->Y luminance (77*R + 150*G + 29*B + 128) >> 8
//   3'd2 : GAUSS - 3x3 separable Gaussian color denoising [1 2 1; 2 4 2; 1 2 1]/16
//   3'd3 : SOBEL - 3x3 Sobel gradient magnitude on BT.601 luminance
//   3'd4 : EDGE+ - Live color video overlaid with cyan Sobel contour highlights
//
// Split mode (isp_split=1):
//   On CAM0 (0..1279), left half (x < 640) shows unmodified video, x = 639..640 draws
//   a crisp cyan wipe divider, and right half (x > 640) shows the live filtered output.
//
// Line buffers use 2-line 2048x24-bit ({Y8, RGB565}) simple dual-port BRAMs with
// read-at-x / write-at-(x-1) offset so wr_addr NEVER equals rd_addr (zero hazard).
module video_isp_pipeline (
    input  wire        pix_clk,
    input  wire        pix_rst_n,

    input  wire [2:0]  isp_mode_async,
    input  wire        isp_split_async,

    input  wire        in_de,
    input  wire        in_hsync,
    input  wire        in_vsync,
    input  wire [23:0] in_rgb,

    output reg  [2:0]  active_isp_mode,
    output reg         active_isp_split,

    output reg         out_de,
    output reg         out_hsync,
    output reg         out_vsync,
    output reg  [23:0] out_rgb
);
    localparam [2:0]
        ISP_RAW   = 3'd0,
        ISP_GRAY  = 3'd1,
        ISP_GAUSS = 3'd2,
        ISP_SOBEL = 3'd3,
        ISP_EDGEP = 3'd4;

    // Synchronize slow key-control bits into pix_clk and latch cleanly on VSYNC
    wire [2:0] mode_sync;
    wire       split_sync;
    cdc_bit_sync u_ms0 (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(isp_mode_async[0]), .level(mode_sync[0]));
    cdc_bit_sync u_ms1 (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(isp_mode_async[1]), .level(mode_sync[1]));
    cdc_bit_sync u_ms2 (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(isp_mode_async[2]), .level(mode_sync[2]));
    cdc_bit_sync u_sp0 (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(isp_split_async),   .level(split_sync));

    reg vsync_d;
    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            vsync_d          <= 1'b0;
            active_isp_mode  <= ISP_RAW;
            active_isp_split <= 1'b0;
        end else begin
            vsync_d <= in_vsync;
            if (in_vsync && !vsync_d) begin
                active_isp_mode  <= mode_sync;
                active_isp_split <= split_sync;
            end
        end
    end

    // Local pixel coordinate tracker locked to core DE/VSYNC
    reg [11:0] x, y;
    reg de_d;
    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            x <= 12'd0;
            y <= 12'd0;
            de_d <= 1'b0;
        end else begin
            de_d <= in_de;
            if (in_vsync) begin
                x <= 12'd0;
                y <= 12'd0;
            end else if (in_de) begin
                x <= x + 12'd1;
            end else if (de_d) begin
                x <= 12'd0;
                y <= y + 12'd1;
            end
        end
    end

    // Helper: expand RGB565 back to bit-exact RGB888 (identical to dual_camera_video_core)
    function [23:0] rgb565_to_888;
        input [15:0] p;
        begin
            rgb565_to_888 = {p[15:11], p[15:13], p[10:5], p[10:9], p[4:0], p[4:2]};
        end
    endfunction

    // =========================================================================
    // Stage 0 & 1: BT.601 RGB -> Y luminance (2 shallow stages, zero multipliers)
    //   Y = (77*R + 150*G + 29*B + 128) >> 8
    //   77*R  = 64R + 8R + 4R + R
    //   150*G = 128G + 16G + 4G + 2G
    //   29*B  = 16B + 8B + 4B + B
    // =========================================================================
    wire [7:0] in_r = in_rgb[23:16];
    wire [7:0] in_g = in_rgb[15:8];
    wire [7:0] in_b = in_rgb[7:0];

    reg        c0_de, c0_hs, c0_vs;
    reg [11:0] c0_x, c0_y;
    reg [23:0] c0_rgb;
    reg [14:0] c0_yr;
    reg [15:0] c0_yg;
    reg [13:0] c0_yb;

    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            c0_de  <= 1'b0; c0_hs <= 1'b0; c0_vs <= 1'b0;
            c0_x   <= 12'd0; c0_y <= 12'd0;
            c0_rgb <= 24'd0;
            c0_yr  <= 15'd0; c0_yg <= 16'd0; c0_yb <= 14'd0;
        end else begin
            c0_de  <= in_de;
            c0_hs  <= in_hsync;
            c0_vs  <= in_vsync;
            c0_x   <= x;
            c0_y   <= y;
            c0_rgb <= in_rgb;
            c0_yr  <= {1'b0, in_r, 6'd0} + {4'd0, in_r, 3'd0} + {5'd0, in_r, 2'd0} + {7'd0, in_r};
            c0_yg  <= {1'b0, in_g, 7'd0} + {4'd0, in_g, 4'd0} + {6'd0, in_g, 2'd0} + {7'd0, in_g, 1'b0};
            c0_yb  <= {2'd0, in_b, 4'd0} + {3'd0, in_b, 3'd0} + {4'd0, in_b, 2'd0} + {6'd0, in_b};
        end
    end

    wire [16:0] y_sum_w = {2'd0, c0_yr} + {1'd0, c0_yg} + {3'd0, c0_yb} + 17'd128;
    wire [7:0]  y_sat_w = y_sum_w[16] ? 8'hFF : y_sum_w[15:8];
    wire [15:0] c0_rgb565 = {c0_rgb[23:19], c0_rgb[15:10], c0_rgb[7:3]};

    reg        c1_de, c1_hs, c1_vs;
    reg [11:0] c1_x, c1_y;
    reg [23:0] c1_rgb;
    reg [23:0] c1_pack; // {Y8, RGB565}

    // 2-line simple dual-port BRAMs storing {Y8, RGB565} (2048 x 24 bit each -> 6 DRM18K total).
    // Read uses c0_x on cycle c0->c1; write uses c1_x on cycle c1->c2 (always c1_x != c0_x -> zero hazard!).
    reg [23:0] lb0 [0:2047];
    reg [23:0] lb1 [0:2047];
    reg [23:0] lb0_q, lb1_q;

    always @(posedge pix_clk) begin
        if (c0_de) begin
            lb0_q <= lb0[c0_x[10:0]];
            lb1_q <= lb1[c0_x[10:0]];
        end
        if (c1_de) begin
            lb0[c1_x[10:0]] <= c1_pack;
            lb1[c1_x[10:0]] <= lb0_q;
        end
    end

    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            c1_de   <= 1'b0; c1_hs <= 1'b0; c1_vs <= 1'b0;
            c1_x    <= 12'd0; c1_y <= 12'd0;
            c1_rgb  <= 24'd0;
            c1_pack <= 24'd0;
        end else begin
            c1_de   <= c0_de;
            c1_hs   <= c0_hs;
            c1_vs   <= c0_vs;
            c1_x    <= c0_x;
            c1_y    <= c0_y;
            c1_rgb  <= c0_rgb;
            c1_pack <= {y_sat_w, c0_rgb565};
        end
    end

    // =========================================================================
    // Stage 2: 3x3 Shift Window (row0=lb1_q, row1=lb0_q, row2=c1_pack)
    // =========================================================================
    reg [23:0] w00, w01, w02;
    reg [23:0] w10, w11, w12;
    reg [23:0] w20, w21, w22;
    reg        c2_de, c2_hs, c2_vs;
    reg [11:0] c2_x, c2_y;
    reg [23:0] c2_rgb;

    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            w00 <= 24'd0; w01 <= 24'd0; w02 <= 24'd0;
            w10 <= 24'd0; w11 <= 24'd0; w12 <= 24'd0;
            w20 <= 24'd0; w21 <= 24'd0; w22 <= 24'd0;
            c2_de <= 1'b0; c2_hs <= 1'b0; c2_vs <= 1'b0;
            c2_x  <= 12'd0; c2_y <= 12'd0;
            c2_rgb <= 24'd0;
        end else begin
            c2_de  <= c1_de;
            c2_hs  <= c1_hs;
            c2_vs  <= c1_vs;
            c2_x   <= c1_x;
            c2_y   <= c1_y;
            c2_rgb <= c1_rgb;
            if (c1_de) begin
                w00 <= w01; w01 <= w02; w02 <= lb1_q;
                w10 <= w11; w11 <= w12; w12 <= lb0_q;
                w20 <= w21; w21 <= w22; w22 <= c1_pack;
            end
        end
    end

    // =========================================================================
    // Stage 3: Separable Horizontal Gaussian [1 2 1] + Sobel Partial Sums
    // =========================================================================
    wire [4:0] r00 = w00[15:11], r01 = w01[15:11], r02 = w02[15:11];
    wire [4:0] r10 = w10[15:11], r11 = w11[15:11], r12 = w12[15:11];
    wire [4:0] r20 = w20[15:11], r21 = w21[15:11], r22 = w22[15:11];

    wire [5:0] g00 = w00[10:5],  g01 = w01[10:5],  g02 = w02[10:5];
    wire [5:0] g10 = w10[10:5],  g11 = w11[10:5],  g12 = w12[10:5];
    wire [5:0] g20 = w20[10:5],  g21 = w21[10:5],  g22 = w22[10:5];

    wire [4:0] b00 = w00[4:0],   b01 = w01[4:0],   b02 = w02[4:0];
    wire [4:0] b10 = w10[4:0],   b11 = w11[4:0],   b12 = w12[4:0];
    wire [4:0] b20 = w20[4:0],   b21 = w21[4:0],   b22 = w22[4:0];

    wire [7:0] y00 = w00[23:16], y01 = w01[23:16], y02 = w02[23:16];
    wire [7:0] y10 = w10[23:16], y11 = w11[23:16], y12 = w12[23:16];
    wire [7:0] y20 = w20[23:16], y21 = w21[23:16], y22 = w22[23:16];

    // Valid interior of 3x3 window (prevents CAM0/CAM1 cross-seam bleed and edge artifacts)
    wire c2_in_cam0  = (c2_x < 12'd1280) && (c2_y < 12'd720);
    wire c2_in_cam1  = (c2_x >= 12'd1280) && (c2_x < 12'd1920) && (c2_y < 12'd360);
    wire c2_valid_c0 = (c2_x >= 12'd2) && (c2_x <= 12'd1279) && (c2_y >= 12'd2) && (c2_y <= 12'd719);
    wire c2_valid_c1 = (c2_x >= 12'd1282) && (c2_x <= 12'd1919) && (c2_y >= 12'd2) && (c2_y <= 12'd359);

    reg        c3_de, c3_hs, c3_vs;
    reg        c3_in_cam0, c3_in_cam1, c3_valid_3x3;
    reg        c3_split_left, c3_split_bar;
    reg [23:0] c3_rgb_raw;   // unmodified pixel at (x, y)
    reg [15:0] c3_rgb565_c;  // center pixel w11 (aligned with 3x3 filter)
    reg [7:0]  c3_y_raw;     // BT.601 Y at (x, y)
    reg [6:0]  hr0, hr1, hr2;
    reg [7:0]  hg0, hg1, hg2;
    reg [6:0]  hb0, hb1, hb2;
    reg [9:0]  gx_pos, gx_neg, gy_pos, gy_neg;

    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            c3_de <= 1'b0; c3_hs <= 1'b0; c3_vs <= 1'b0;
            c3_in_cam0 <= 1'b0; c3_in_cam1 <= 1'b0; c3_valid_3x3 <= 1'b0;
            c3_split_left <= 1'b0; c3_split_bar <= 1'b0;
            c3_rgb_raw <= 24'd0; c3_rgb565_c <= 16'd0; c3_y_raw <= 8'd0;
            hr0 <= 7'd0; hr1 <= 7'd0; hr2 <= 7'd0;
            hg0 <= 8'd0; hg1 <= 8'd0; hg2 <= 8'd0;
            hb0 <= 7'd0; hb1 <= 7'd0; hb2 <= 7'd0;
            gx_pos <= 10'd0; gx_neg <= 10'd0; gy_pos <= 10'd0; gy_neg <= 10'd0;
        end else begin
            c3_de         <= c2_de;
            c3_hs         <= c2_hs;
            c3_vs         <= c2_vs;
            c3_in_cam0    <= c2_in_cam0;
            c3_in_cam1    <= c2_in_cam1;
            c3_valid_3x3  <= c2_valid_c0 || c2_valid_c1;
            c3_split_left <= c2_in_cam0 && (c2_x < 12'd639);
            c3_split_bar  <= c2_in_cam0 && (c2_x == 12'd639 || c2_x == 12'd640);
            c3_rgb_raw    <= c2_rgb;
            c3_rgb565_c   <= w11[15:0];
            c3_y_raw      <= w22[23:16];

            hr0 <= {2'd0, r00} + {1'd0, r01, 1'b0} + {2'd0, r02};
            hr1 <= {2'd0, r10} + {1'd0, r11, 1'b0} + {2'd0, r12};
            hr2 <= {2'd0, r20} + {1'd0, r21, 1'b0} + {2'd0, r22};

            hg0 <= {2'd0, g00} + {1'd0, g01, 1'b0} + {2'd0, g02};
            hg1 <= {2'd0, g10} + {1'd0, g11, 1'b0} + {2'd0, g12};
            hg2 <= {2'd0, g20} + {1'd0, g21, 1'b0} + {2'd0, g22};

            hb0 <= {2'd0, b00} + {1'd0, b01, 1'b0} + {2'd0, b02};
            hb1 <= {2'd0, b10} + {1'd0, b11, 1'b0} + {2'd0, b12};
            hb2 <= {2'd0, b20} + {1'd0, b21, 1'b0} + {2'd0, b22};

            gx_pos <= {2'd0, y02} + {1'd0, y12, 1'b0} + {2'd0, y22};
            gx_neg <= {2'd0, y00} + {1'd0, y10, 1'b0} + {2'd0, y20};
            gy_pos <= {2'd0, y20} + {1'd0, y21, 1'b0} + {2'd0, y22};
            gy_neg <= {2'd0, y00} + {1'd0, y01, 1'b0} + {2'd0, y02};
        end
    end

    // =========================================================================
    // Stage 4: Vertical Gaussian Sum & Sobel |Gx| + |Gy|
    // =========================================================================
    wire [8:0]  vr_sum = {2'd0, hr0} + {1'd0, hr1, 1'b0} + {2'd0, hr2} + 9'd8;
    wire [9:0]  vg_sum = {2'd0, hg0} + {1'd0, hg1, 1'b0} + {2'd0, hg2} + 10'd8;
    wire [8:0]  vb_sum = {2'd0, hb0} + {1'd0, hb1, 1'b0} + {2'd0, hb2} + 9'd8;
    wire [9:0]  gx_abs = (gx_pos >= gx_neg) ? (gx_pos - gx_neg) : (gx_neg - gx_pos);
    wire [9:0]  gy_abs = (gy_pos >= gy_neg) ? (gy_pos - gy_neg) : (gy_neg - gy_pos);

    reg        c4_de, c4_hs, c4_vs;
    reg        c4_in_cam, c4_valid_3x3, c4_split_left, c4_split_bar;
    reg [23:0] c4_rgb_raw;
    reg [15:0] c4_rgb565_c;
    reg [15:0] c4_rgb565_gauss;
    reg [7:0]  c4_y_raw;
    reg [10:0] c4_sobel_sum;

    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            c4_de <= 1'b0; c4_hs <= 1'b0; c4_vs <= 1'b0;
            c4_in_cam <= 1'b0; c4_valid_3x3 <= 1'b0;
            c4_split_left <= 1'b0; c4_split_bar <= 1'b0;
            c4_rgb_raw <= 24'd0; c4_rgb565_c <= 16'd0; c4_rgb565_gauss <= 16'd0;
            c4_y_raw <= 8'd0; c4_sobel_sum <= 11'd0;
        end else begin
            c4_de           <= c3_de;
            c4_hs           <= c3_hs;
            c4_vs           <= c3_vs;
            c4_in_cam       <= c3_in_cam0 || c3_in_cam1;
            c4_valid_3x3    <= c3_valid_3x3;
            c4_split_left   <= c3_split_left;
            c4_split_bar    <= c3_split_bar;
            c4_rgb_raw      <= c3_rgb_raw;
            c4_rgb565_c     <= c3_rgb565_c;
            c4_rgb565_gauss <= {vr_sum[8:4], vg_sum[9:4], vb_sum[8:4]};
            c4_y_raw        <= c3_y_raw;
            c4_sobel_sum    <= {1'b0, gx_abs} + {1'b0, gy_abs};
        end
    end

    // =========================================================================
    // Stage 5: Mode & Split-Screen Output Mux
    // =========================================================================
    wire [7:0]  sobel_mag  = (|c4_sobel_sum[10:8]) ? 8'hFF : c4_sobel_sum[7:0];
    wire [23:0] rgb_center = rgb565_to_888(c4_rgb565_c);
    wire [23:0] rgb_gauss  = rgb565_to_888(c4_rgb565_gauss);

    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            out_de    <= 1'b0;
            out_hsync <= 1'b0;
            out_vsync <= 1'b0;
            out_rgb   <= 24'd0;
        end else begin
            out_de    <= c4_de;
            out_hsync <= c4_hs;
            out_vsync <= c4_vs;
            if (!c4_de || !c4_in_cam) begin
                out_rgb <= 24'd0;
            end else if (active_isp_mode == ISP_RAW) begin
                // Bit-exact pass-through (zero spatial offset)
                out_rgb <= c4_rgb_raw;
            end else if (active_isp_split && c4_split_bar) begin
                // Crisp vertical wipe divider on CAM0 center
                out_rgb <= 24'h38BDF8;
            end else if (active_isp_split && c4_split_left) begin
                // Left half unmodified reference (exact pixel-aligned with right half!)
                out_rgb <= (active_isp_mode == ISP_GRAY) ? c4_rgb_raw : rgb_center;
            end else begin
                case (active_isp_mode)
                    ISP_GRAY:  out_rgb <= {c4_y_raw, c4_y_raw, c4_y_raw};
                    ISP_GAUSS: out_rgb <= c4_valid_3x3 ? rgb_gauss : rgb_center;
                    ISP_SOBEL: out_rgb <= c4_valid_3x3 ? {sobel_mag, sobel_mag, sobel_mag} : 24'd0;
                    ISP_EDGEP: out_rgb <= (c4_valid_3x3 && sobel_mag >= 8'd96) ? 24'h38BDF8 : rgb_center;
                    default:   out_rgb <= c4_rgb_raw;
                endcase
            end
        end
    end
endmodule
