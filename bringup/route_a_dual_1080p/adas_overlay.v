`timescale 1ns/1ps

// 2-stage pipelined real-time in-video ADAS warning graphics overlay (148.4375 MHz).
// Sits cleanly between video_isp_pipeline and osd_dashboard.
//   warn_mode = 0 (SAFE): 100% transparent bit-exact pass-through
//   warn_mode = 1 (FCW) : Forward Collision Warning box + corner brackets + red top alert bar on CAM0
//   warn_mode = 2 (BSW) : Blind Spot Warning pulsing amber/red side warning strips on CAM0 & CAM1
//   warn_mode = 3 (RCW) : Rear Collision Warning 3-zone distance guide lines + danger frame on CAM1
// Designed so future Stage-2 ARM UART/UDP warning outputs plug directly into this overlay engine.
module adas_overlay (
    input  wire        pix_clk,
    input  wire        pix_rst_n,

    input  wire [1:0]  warn_mode_async,
    input  wire        warn_blink_async,

    input  wire        in_de,
    input  wire        in_hsync,
    input  wire        in_vsync,
    input  wire [23:0] in_rgb,

    output reg  [1:0]  active_warn_mode,
    output reg         out_de,
    output reg         out_hsync,
    output reg         out_vsync,
    output reg  [23:0] out_rgb
);
    localparam [1:0]
        WARN_SAFE = 2'd0,
        WARN_FCW  = 2'd1,
        WARN_BSW  = 2'd2,
        WARN_RCW  = 2'd3;

    wire [1:0] wm_sync;
    wire       blink_sync;
    cdc_bit_sync u_wm0 (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(warn_mode_async[0]), .level(wm_sync[0]));
    cdc_bit_sync u_wm1 (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(warn_mode_async[1]), .level(wm_sync[1]));
    cdc_bit_sync u_blk (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(warn_blink_async),   .level(blink_sync));

    reg vsync_d, active_blink;
    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            vsync_d          <= 1'b0;
            active_warn_mode <= WARN_SAFE;
            active_blink     <= 1'b0;
        end else begin
            vsync_d <= in_vsync;
            if (in_vsync && !vsync_d) begin
                active_warn_mode <= wm_sync;
                active_blink     <= blink_sync;
            end
        end
    end

    // Local raster coordinate counter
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

    // Stage 0: Geometry pre-decode (~2-3 LUT levels)
    wire in_cam0 = (x < 12'd1280) && (y < 12'd720);
    wire in_cam1 = (x >= 12'd1280) && (x < 12'd1920) && (y < 12'd360);

    // FCW geometry on CAM0: center box x=460..819, y=220..539 + top alert banner y=0..27
    wire fcw_in_box  = (x >= 12'd460) && (x <= 12'd819) && (y >= 12'd220) && (y <= 12'd539);
    wire fcw_box_brd = fcw_in_box && (x <= 12'd463 || x >= 12'd816 || y <= 12'd223 || y >= 12'd536);
    wire fcw_corner  = fcw_in_box &&
                       ((x <= 12'd492 || x >= 12'd787) && (y <= 12'd227 || y >= 12'd532) ||
                        (y <= 12'd252 || y >= 12'd507) && (x <= 12'd467 || x >= 12'd812));
    wire fcw_cross   = (y >= 12'd378 && y <= 12'd381 && x >= 12'd624 && x <= 12'd655) ||
                       (x >= 12'd638 && x <= 12'd641 && y >= 12'd364 && y <= 12'd395);
    wire fcw_tint    = in_cam0 && (y < 12'd28);

    // BSW geometry on CAM0 (left/right side strips) & CAM1 (right flank strip)
    wire bsw_c0_strip = in_cam0 && (x < 12'd28 || x >= 12'd1252);
    wire bsw_c0_edge  = in_cam0 && (x == 12'd28 || x == 12'd29 || x == 12'd1250 || x == 12'd1251);
    wire bsw_c1_strip = in_cam1 && (x >= 12'd1892);
    wire bsw_c1_edge  = in_cam1 && (x == 12'd1890 || x == 12'd1891);

    // RCW geometry on CAM1: 3-zone reverse guide lines (green/amber/red) + pulsing outer border
    wire rcw_frame   = in_cam1 && (x <= 12'd1285 || x >= 12'd1914 || y <= 12'd5 || y >= 12'd354);
    wire rcw_line_g  = in_cam1 && (y >= 12'd168 && y <= 12'd171) && (x >= 12'd1420 && x <= 12'd1779);
    wire rcw_line_a  = in_cam1 && (y >= 12'd236 && y <= 12'd239) && (x >= 12'd1370 && x <= 12'd1829);
    wire rcw_line_r  = in_cam1 && (y >= 12'd304 && y <= 12'd307) && (x >= 12'd1320 && x <= 12'd1879);
    // Vertical guide rails at edges of the 3 zones
    wire rcw_rail    = in_cam1 && (y >= 12'd168 && y <= 12'd307) &&
                       ((x >= 12'd1420 && x <= 12'd1423 && y <= 12'd239) ||
                        (x >= 12'd1776 && x <= 12'd1779 && y <= 12'd239) ||
                        (x >= 12'd1370 && x <= 12'd1373 && y >= 12'd236) ||
                        (x >= 12'd1826 && x <= 12'd1829 && y >= 12'd236));

    // Overlay action codes (3-bit compact token -> RGB blend in Stage 1)
    localparam [2:0]
        OV_PASS      = 3'd0,
        OV_RED_SOLID = 3'd1, // #EF4444 bright danger red
        OV_AMB_SOLID = 3'd2, // #F59E0B warning amber
        OV_GRN_SOLID = 3'd3, // #22C55E safe guide green
        OV_RED_TINT  = 3'd4, // 50% translucent red blend over live video
        OV_AMB_TINT  = 3'd5; // 50% translucent amber blend over live video

    reg [2:0] ov_tok_w;
    always @* begin
        ov_tok_w = OV_PASS;
        case (active_warn_mode)
            WARN_FCW: begin
                if (fcw_corner || fcw_cross)
                    ov_tok_w = OV_RED_SOLID;
                else if (fcw_box_brd)
                    ov_tok_w = active_blink ? OV_RED_SOLID : OV_AMB_SOLID;
                else if (fcw_tint)
                    ov_tok_w = active_blink ? OV_RED_TINT : OV_PASS;
            end
            WARN_BSW: begin
                if (bsw_c0_edge || bsw_c1_edge)
                    ov_tok_w = active_blink ? OV_RED_SOLID : OV_AMB_SOLID;
                else if (bsw_c0_strip || bsw_c1_strip)
                    ov_tok_w = active_blink ? OV_RED_TINT : OV_AMB_TINT;
            end
            WARN_RCW: begin
                if (rcw_frame)
                    ov_tok_w = active_blink ? OV_RED_SOLID : OV_AMB_SOLID;
                else if (rcw_line_r)
                    ov_tok_w = OV_RED_SOLID;
                else if (rcw_line_a || rcw_rail)
                    ov_tok_w = OV_AMB_SOLID;
                else if (rcw_line_g)
                    ov_tok_w = OV_GRN_SOLID;
            end
            default: ov_tok_w = OV_PASS;
        endcase
    end

    reg        p0_de, p0_hs, p0_vs;
    reg [23:0] p0_rgb;
    reg [2:0]  p0_tok;

    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            p0_de  <= 1'b0; p0_hs <= 1'b0; p0_vs <= 1'b0;
            p0_rgb <= 24'd0;
            p0_tok <= OV_PASS;
        end else begin
            p0_de  <= in_de;
            p0_hs  <= in_hsync;
            p0_vs  <= in_vsync;
            p0_rgb <= in_rgb;
            p0_tok <= in_de ? ov_tok_w : OV_PASS;
        end
    end

    // Stage 1: Final pixel blend / pass-through
    wire [7:0] r_in = p0_rgb[23:16];
    wire [7:0] g_in = p0_rgb[15:8];
    wire [7:0] b_in = p0_rgb[7:0];

    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            out_de    <= 1'b0;
            out_hsync <= 1'b0;
            out_vsync <= 1'b0;
            out_rgb   <= 24'd0;
        end else begin
            out_de    <= p0_de;
            out_hsync <= p0_hs;
            out_vsync <= p0_vs;
            if (!p0_de) begin
                out_rgb <= 24'd0;
            end else begin
                case (p0_tok)
                    OV_RED_SOLID: out_rgb <= 24'hEF4444;
                    OV_AMB_SOLID: out_rgb <= 24'hF59E0B;
                    OV_GRN_SOLID: out_rgb <= 24'h22C55E;
                    OV_RED_TINT:  out_rgb <= {{1'b1, r_in[7:1]}, {1'b0, g_in[7:1]}, {1'b0, b_in[7:1]}};
                    OV_AMB_TINT:  out_rgb <= {{1'b1, r_in[7:1]}, ({1'b0, g_in[7:1]} + 8'd80), {1'b0, b_in[7:1]}};
                    default:      out_rgb <= p0_rgb;
                endcase
            end
        end
    end
endmodule
