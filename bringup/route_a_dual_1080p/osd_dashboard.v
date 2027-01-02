`timescale 1ns/1ps

// 3-stage pipelined 1920x1080 hardware OSD dashboard (zero obstruction of CAM0
// 0..1279 x 0..719 and CAM1 1280..1919 x 0..359).
// Uses power-of-2 aligned 16x16 and 32x32 character cells with zero-adder bit
// slices (including half-cell vertical centering via ~y[3] / ~y[4]) for clean
// 148.4375 MHz timing closure on PGL50H-6.
//
// Pipeline:
//   Stage 0 (p0_*): Region/card/border/grid coordinate pre-decode & unified offsets
//   Stage 1 (p1_*): Shared CAM0/CAM1 + Card 2/3 ASCII & palette token decode
//   Stage 2 (out_*): 8x8 font ROM lookup, palette expansion & video pass-through mux
module osd_dashboard #(
    parameter integer ENABLE_OSD = 1,
    parameter integer CAM0_EV_TRIM = 1
) (
    input  wire        pix_clk,
    input  wire        pix_rst_n,

    input  wire        in_de,
    input  wire        in_hsync,
    input  wire        in_vsync,
    input  wire [23:0] in_rgb,

    input  wire [7:0]  cam0_cap_fps_bcd,
    input  wire [7:0]  cam0_ddr_fps_bcd,
    input  wire [7:0]  cam0_disp_fps_bcd,
    input  wire [7:0]  cam1_cap_fps_bcd,
    input  wire [7:0]  cam1_ddr_fps_bcd,
    input  wire [7:0]  cam1_disp_fps_bcd,
    input  wire [7:0]  hdmi_fps_bcd,

    input  wire [11:0] cam0_bad_bcd,
    input  wire [11:0] cam1_bad_bcd,
    input  wire [11:0] cam0_inc_bcd,
    input  wire [11:0] cam1_inc_bcd,
    input  wire [11:0] cam0_miss_bcd,
    input  wire [11:0] cam1_miss_bcd,
    input  wire [11:0] drop_bcd,

    input  wire [23:0] cam0_pub_bcd,
    input  wire [23:0] cam1_pub_bcd,
    input  wire [23:0] uptime_hhmmss_bcd,

    input  wire        st_cam0_cfg,
    input  wire        st_cam1_cfg,
    input  wire        st_ddr_ok,
    input  wire        st_fault,
    input  wire        st_tx_ready,
    input  wire        st_cam0_alive,
    input  wire        st_cam1_alive,

    input  wire [2:0]  isp_mode,
    input  wire        isp_split,
    input  wire [1:0]  warn_mode,

    output reg         out_de,
    output reg         out_hsync,
    output reg         out_vsync,
    output reg  [23:0] out_rgb
);
    // Local pixel coordinate counter locked cleanly to core DE/VSYNC.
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

    // Card ID tokens
    localparam [2:0]
        CARD_CANVAS = 3'd0,
        CARD_SEP    = 3'd1,
        CARD_C0     = 3'd2,
        CARD_C1     = 3'd3,
        CARD_C2     = 3'd4,
        CARD_C3     = 3'd5;

    // Color palette IDs (4-bit compact tokens -> 24-bit RGB in stage 2)
    localparam [3:0]
        COL_CANVAS = 4'd0,  // #060A12 deep midnight background
        COL_CARD   = 4'd1,  // #0F172A dark slate card surface
        COL_BORDER = 4'd2,  // #334155 crisp card border
        COL_HDR0   = 4'd3,  // #0B3B4E CAM0 cyan header fill
        COL_HDR1   = 4'd4,  // #162E5C CAM1 blue header fill
        COL_HDR2   = 4'd5,  // #0B3D32 Pipeline emerald header fill
        COL_HDR3   = 4'd6,  // #172A46 ADAS navy header fill
        COL_WHITE  = 4'd7,  // #F1F5F9 crisp primary text
        COL_CYAN   = 4'd8,  // #38BDF8 sky/cyan highlight
        COL_GREEN  = 4'd9,  // #22C55E healthy/safe green
        COL_AMBER  = 4'd10, // #F59E0B standby/warn amber
        COL_RED    = 4'd11, // #EF4444 fault/error red
        COL_MUTED  = 4'd12, // #94A3B8 secondary label text
        COL_SAFEBG = 4'd13, // #092B1E safe banner fill
        COL_ERRBG  = 4'd14, // #450A0A fault banner fill
        COL_ACCENT = 4'd15; // #0EA5E9 bright accent stripe

    function [23:0] palette;
        input [3:0] id;
        begin
            case (id)
                COL_CANVAS: palette = 24'h060A12;
                COL_CARD:   palette = 24'h0F172A;
                COL_BORDER: palette = 24'h334155;
                COL_HDR0:   palette = 24'h0B3B4E;
                COL_HDR1:   palette = 24'h162E5C;
                COL_HDR2:   palette = 24'h0B3D32;
                COL_HDR3:   palette = 24'h172A46;
                COL_WHITE:  palette = 24'hF1F5F9;
                COL_CYAN:   palette = 24'h38BDF8;
                COL_GREEN:  palette = 24'h22C55E;
                COL_AMBER:  palette = 24'hF59E0B;
                COL_RED:    palette = 24'hEF4444;
                COL_MUTED:  palette = 24'h94A3B8;
                COL_SAFEBG: palette = 24'h092B1E;
                COL_ERRBG:  palette = 24'h450A0A;
                COL_ACCENT: palette = 24'h0EA5E9;
                default:    palette = 24'h060A12;
            endcase
        end
    endfunction

    function [7:0] bcd_ascii;
        input [3:0] d;
        begin
            bcd_ascii = {4'h3, d}; // 0x30 + d
        end
    endfunction

    // =========================================================================
    // Stage 0: Region / Card / Border / Grid Pre-Decode (shallow, ~2-3 LUTs)
    // =========================================================================
    wire in_cam0 = (x < 12'd1280) && (y < 12'd720);
    wire in_cam1 = (x >= 12'd1280) && (x < 12'd1920) && (y < 12'd360);
    wire in_osd_w = ENABLE_OSD && in_de && !in_cam0 && !in_cam1;

    // 4 Card bounding boxes (exact 16-px grid aligned):
    //   Card 3 (ADAS): x=1296..1903, y=368..703  (header 368..399, text 376..391)
    //   Card 0 (CAM0): x=  16.. 623, y=736..1055 (header 736..767, text 744..759)
    //   Card 1 (CAM1): x= 656..1263, y=736..1055
    //   Card 2 (SYS ): x=1296..1903, y=736..1055
    wire in_x0 = (x >= 12'd16)   && (x <= 12'd623);
    wire in_x1 = (x >= 12'd656)  && (x <= 12'd1263);
    wire in_x2 = (x >= 12'd1296) && (x <= 12'd1903);
    wire in_bot_y = (y >= 12'd736) && (y <= 12'd1055);
    wire in_c3_y  = (y >= 12'd368) && (y <= 12'd703);

    wire in_c0 = in_bot_y && in_x0;
    wire in_c1 = in_bot_y && in_x1;
    wire in_c2 = in_bot_y && in_x2;
    wire in_c3 = in_c3_y  && in_x2;

    wire vid_sep = ((y == 12'd720 || y == 12'd721) && x < 12'd1920) ||
                   ((y == 12'd360 || y == 12'd361) && x >= 12'd1280);

    wire border_c0 = in_c0 && (x <= 12'd17   || x >= 12'd622  || y <= 12'd737 || y >= 12'd1054);
    wire border_c1 = in_c1 && (x <= 12'd657  || x >= 12'd1262 || y <= 12'd737 || y >= 12'd1054);
    wire border_c2 = in_c2 && (x <= 12'd1297 || x >= 12'd1902 || y <= 12'd737 || y >= 12'd1054);
    wire border_c3 = in_c3 && (x <= 12'd1297 || x >= 12'd1902 || y <= 12'd369 || y >= 12'd702);

    wire top_stripe_w = (in_bot_y && y <= 12'd737) || (in_c3_y && y <= 12'd369);
    wire hdr_bar_w    = (in_bot_y && y <= 12'd767) || (in_c3_y && y <= 12'd399);
    wire hdr_txt_w    = (in_bot_y && y >= 12'd744 && y <= 12'd759) ||
                        (in_c3_y  && y >= 12'd376 && y <= 12'd391);
    wire bot_div_w    = in_bot_y && (y == 12'd888);

    // Big 32x32 FPS rows on bottom cards:
    //   Big A: y=784..815 (centered below header with 16px margin; py = {~y[4], y[3:2]})
    //   Big B: y=832..863 (16px gap below Big A; py = y[4:2])
    wire in_big_x = (in_c0 && x >= 12'd32   && x <= 12'd607)  ||
                    (in_c1 && x >= 12'd672  && x <= 12'd1247) ||
                    (in_c2 && x >= 12'd1312 && x <= 12'd1887);
    wire in_big_a_w = in_big_x && (y >= 12'd784) && (y <= 12'd815);
    wire in_big_b_w = in_big_x && (y >= 12'd832) && (y <= 12'd863);
    wire in_big_w   = in_big_a_w || in_big_b_w;

    // Card 3 inner warning banner box (x=1328..1871, y=608..671; text centered y=632..647)
    wire warn_box_w    = in_c3 && (x >= 12'd1328) && (x <= 12'd1871) &&
                                  (y >= 12'd608)  && (y <= 12'd671);
    wire warn_border_w = warn_box_w && (x <= 12'd1329 || x >= 12'd1870 ||
                                        y <= 12'd609  || y >= 12'd670);
    wire warn_txt_w    = warn_box_w && (y >= 12'd632) && (y <= 12'd647);

    // Local power-of-2 grid offsets
    wire [6:0] col16 = x[10:4];
    wire [6:0] row16 = y[10:4];
    wire [5:0] col32 = x[10:5];

    wire [5:0] c0_col  = col16 - 7'd1;
    wire [5:0] c1_col  = col16 - 7'd41;
    wire [5:0] c2_col  = col16 - 7'd81;
    wire [4:0] bot_row = row16 - 7'd46; // 0..19
    wire [4:0] c3_row  = row16 - 7'd23; // 0..20
    wire [4:0] b0_col  = col32 - 6'd1;
    wire [4:0] b1_col  = col32 - 6'd21;
    wire [4:0] b2_col  = col32 - 6'd41;

    reg        p0_de, p0_hs, p0_vs, p0_in_osd;
    reg [23:0] p0_rgb;
    reg [2:0]  p0_card;
    reg        p0_border, p0_top_stripe, p0_hdr_bar, p0_hdr_txt, p0_bot_div;
    reg        p0_big_a, p0_big_b;
    reg        p0_warn_box, p0_warn_border, p0_warn_txt;
    reg [5:0]  p0_col;
    reg [4:0]  p0_row;
    reg [4:0]  p0_bcol;
    reg [2:0]  p0_px, p0_py;

    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            p0_de <= 1'b0;
            p0_hs <= 1'b0;
            p0_vs <= 1'b0;
            p0_in_osd <= 1'b0;
            p0_rgb <= 24'd0;
            p0_card <= CARD_CANVAS;
            p0_border <= 1'b0;
            p0_top_stripe <= 1'b0;
            p0_hdr_bar <= 1'b0;
            p0_hdr_txt <= 1'b0;
            p0_bot_div <= 1'b0;
            p0_big_a <= 1'b0;
            p0_big_b <= 1'b0;
            p0_warn_box <= 1'b0;
            p0_warn_border <= 1'b0;
            p0_warn_txt <= 1'b0;
            p0_col <= 6'd0;
            p0_row <= 5'd0;
            p0_bcol <= 5'd0;
            p0_px <= 3'd0;
            p0_py <= 3'd0;
        end else begin
            p0_de <= in_de;
            p0_hs <= in_hsync;
            p0_vs <= in_vsync;
            p0_in_osd <= in_osd_w;
            p0_rgb <= in_rgb;

            if (vid_sep)    p0_card <= CARD_SEP;
            else if (in_c0) p0_card <= CARD_C0;
            else if (in_c1) p0_card <= CARD_C1;
            else if (in_c2) p0_card <= CARD_C2;
            else if (in_c3) p0_card <= CARD_C3;
            else            p0_card <= CARD_CANVAS;

            p0_border      <= border_c0 || border_c1 || border_c2 || border_c3;
            p0_top_stripe  <= top_stripe_w;
            p0_hdr_bar     <= hdr_bar_w;
            p0_hdr_txt     <= hdr_txt_w;
            p0_bot_div     <= bot_div_w;
            p0_big_a       <= in_big_a_w;
            p0_big_b       <= in_big_b_w;
            p0_warn_box    <= warn_box_w;
            p0_warn_border <= warn_border_w;
            p0_warn_txt    <= warn_txt_w;

            p0_col  <= in_c0 ? c0_col : (in_c1 ? c1_col : c2_col);
            p0_row  <= in_c3 ? c3_row : bot_row;
            p0_bcol <= in_c0 ? b0_col : (in_c1 ? b1_col : b2_col);

            p0_px <= in_big_w ? x[4:2] : x[3:1];
            if (hdr_txt_w || warn_txt_w)
                p0_py <= {~y[3], y[2:1]}; // exact 0..7 for y mod 16 = 8..15, 0..7
            else if (in_big_a_w)
                p0_py <= {~y[4], y[3:2]}; // exact 0..7 for y = 784..815
            else if (in_big_b_w)
                p0_py <= y[4:2];          // exact 0..7 for y = 832..863
            else
                p0_py <= y[3:1];
        end
    end

    // =========================================================================
    // Stage 1: Character & Color Decode (shared CAM0/CAM1 logic -> compact & fast)
    // =========================================================================
    wire is_cam1 = (p0_card == CARD_C1);
    wire [7:0]  sel_cap_fps  = is_cam1 ? cam1_cap_fps_bcd  : cam0_cap_fps_bcd;
    wire [7:0]  sel_ddr_fps  = is_cam1 ? cam1_ddr_fps_bcd  : cam0_ddr_fps_bcd;
    wire [7:0]  sel_disp_fps = is_cam1 ? cam1_disp_fps_bcd : cam0_disp_fps_bcd;
    wire [23:0] sel_pub_bcd  = is_cam1 ? cam1_pub_bcd      : cam0_pub_bcd;
    wire [11:0] sel_bad_bcd  = is_cam1 ? cam1_bad_bcd      : cam0_bad_bcd;
    wire [11:0] sel_inc_bcd  = is_cam1 ? cam1_inc_bcd      : cam0_inc_bcd;
    wire [11:0] sel_miss_bcd = is_cam1 ? cam1_miss_bcd     : cam0_miss_bcd;
    wire        sel_alive    = is_cam1 ? st_cam1_alive     : st_cam0_alive;
    wire        sel_err_bad  = (sel_bad_bcd  != 12'd0);
    wire        sel_err_inc  = (sel_inc_bcd  != 12'd0);
    wire        sel_err_miss = (sel_miss_bcd != 12'd0);
    wire        sys_err_drp  = (drop_bcd     != 12'd0);

    function [7:0] cam_big_a_char;
        input [4:0] bc;
        input [7:0] cap_bcd, ddr_bcd;
        begin
            case (bc)
                5'd2:  cam_big_a_char = "C";
                5'd3:  cam_big_a_char = "A";
                5'd4:  cam_big_a_char = "P";
                5'd5:  cam_big_a_char = ":";
                5'd6:  cam_big_a_char = bcd_ascii(cap_bcd[7:4]);
                5'd7:  cam_big_a_char = bcd_ascii(cap_bcd[3:0]);
                5'd10: cam_big_a_char = "D";
                5'd11: cam_big_a_char = "D";
                5'd12: cam_big_a_char = "R";
                5'd13: cam_big_a_char = ":";
                5'd14: cam_big_a_char = bcd_ascii(ddr_bcd[7:4]);
                5'd15: cam_big_a_char = bcd_ascii(ddr_bcd[3:0]);
                default: cam_big_a_char = " ";
            endcase
        end
    endfunction

    function [7:0] cam_big_b_char;
        input [4:0] bc;
        input [7:0] disp_bcd;
        begin
            case (bc)
                5'd2:  cam_big_b_char = "D";
                5'd3:  cam_big_b_char = "I";
                5'd4:  cam_big_b_char = "S";
                5'd5:  cam_big_b_char = "P";
                5'd6:  cam_big_b_char = ":";
                5'd7:  cam_big_b_char = bcd_ascii(disp_bcd[7:4]);
                5'd8:  cam_big_b_char = bcd_ascii(disp_bcd[3:0]);
                5'd11: cam_big_b_char = "F";
                5'd12: cam_big_b_char = "P";
                5'd13: cam_big_b_char = "S";
                default: cam_big_b_char = " ";
            endcase
        end
    endfunction

    function [7:0] cam_hdr_char;
        input       cam1;
        input [5:0] c;
        begin
            case (c)
                6'd2:  cam_hdr_char = "C";
                6'd3:  cam_hdr_char = "A";
                6'd4:  cam_hdr_char = "M";
                6'd5:  cam_hdr_char = cam1 ? "1" : "0";
                6'd7:  cam_hdr_char = cam1 ? "R" : "F";
                6'd8:  cam_hdr_char = cam1 ? "E" : "R";
                6'd9:  cam_hdr_char = cam1 ? "A" : "O";
                6'd10: cam_hdr_char = cam1 ? "R" : "N";
                6'd11: cam_hdr_char = cam1 ? " " : "T";
                6'd28: cam_hdr_char = cam1 ? " " : "1";
                6'd29: cam_hdr_char = cam1 ? "6" : "2";
                6'd30: cam_hdr_char = cam1 ? "4" : "8";
                6'd31: cam_hdr_char = "0";
                6'd32: cam_hdr_char = "X";
                6'd33: cam_hdr_char = cam1 ? "3" : "7";
                6'd34: cam_hdr_char = cam1 ? "6" : "2";
                6'd35: cam_hdr_char = "0";
                default: cam_hdr_char = " ";
            endcase
        end
    endfunction

    function [7:0] cam_detail_char;
        input       cam1;
        input [4:0] r;
        input [5:0] c;
        input [23:0] pub_bcd;
        input [11:0] bad_bcd, inc_bcd, miss_bcd;
        begin
            cam_detail_char = " ";
            case (r)
                5'd11: begin // PUB FRAMES : 001234
                    case (c)
                        6'd2:  cam_detail_char = "P";
                        6'd3:  cam_detail_char = "U";
                        6'd4:  cam_detail_char = "B";
                        6'd6:  cam_detail_char = "F";
                        6'd7:  cam_detail_char = "R";
                        6'd8:  cam_detail_char = "A";
                        6'd9:  cam_detail_char = "M";
                        6'd10: cam_detail_char = "E";
                        6'd11: cam_detail_char = "S";
                        6'd13: cam_detail_char = ":";
                        6'd15: cam_detail_char = bcd_ascii(pub_bcd[23:20]);
                        6'd16: cam_detail_char = bcd_ascii(pub_bcd[19:16]);
                        6'd17: cam_detail_char = bcd_ascii(pub_bcd[15:12]);
                        6'd18: cam_detail_char = bcd_ascii(pub_bcd[11:8]);
                        6'd19: cam_detail_char = bcd_ascii(pub_bcd[7:4]);
                        6'd20: cam_detail_char = bcd_ascii(pub_bcd[3:0]);
                        default: cam_detail_char = " ";
                    endcase
                end
                5'd13: begin // BAD : 000      INC : 000
                    case (c)
                        6'd2:  cam_detail_char = "B";
                        6'd3:  cam_detail_char = "A";
                        6'd4:  cam_detail_char = "D";
                        6'd6:  cam_detail_char = ":";
                        6'd8:  cam_detail_char = bcd_ascii(bad_bcd[11:8]);
                        6'd9:  cam_detail_char = bcd_ascii(bad_bcd[7:4]);
                        6'd10: cam_detail_char = bcd_ascii(bad_bcd[3:0]);
                        6'd18: cam_detail_char = "I";
                        6'd19: cam_detail_char = "N";
                        6'd20: cam_detail_char = "C";
                        6'd22: cam_detail_char = ":";
                        6'd24: cam_detail_char = bcd_ascii(inc_bcd[11:8]);
                        6'd25: cam_detail_char = bcd_ascii(inc_bcd[7:4]);
                        6'd26: cam_detail_char = bcd_ascii(inc_bcd[3:0]);
                        default: cam_detail_char = " ";
                    endcase
                end
                5'd15: begin // MISS: 000      EV  : -0.5 / 0.0
                    case (c)
                        6'd2:  cam_detail_char = "M";
                        6'd3:  cam_detail_char = "I";
                        6'd4:  cam_detail_char = "S";
                        6'd5:  cam_detail_char = "S";
                        6'd6:  cam_detail_char = ":";
                        6'd8:  cam_detail_char = bcd_ascii(miss_bcd[11:8]);
                        6'd9:  cam_detail_char = bcd_ascii(miss_bcd[7:4]);
                        6'd10: cam_detail_char = bcd_ascii(miss_bcd[3:0]);
                        6'd18: cam_detail_char = "E";
                        6'd19: cam_detail_char = "V";
                        6'd22: cam_detail_char = ":";
                        6'd24: cam_detail_char = (!cam1 && CAM0_EV_TRIM) ? "-" : " ";
                        6'd25: cam_detail_char = "0";
                        6'd26: cam_detail_char = ".";
                        6'd27: cam_detail_char = (!cam1 && CAM0_EV_TRIM) ? "5" : "0";
                        default: cam_detail_char = " ";
                    endcase
                end
                5'd17: begin // AWB : SIMPLE   DVP : NEG
                    case (c)
                        6'd2:  cam_detail_char = "A";
                        6'd3:  cam_detail_char = "W";
                        6'd4:  cam_detail_char = "B";
                        6'd6:  cam_detail_char = ":";
                        6'd8:  cam_detail_char = "S";
                        6'd9:  cam_detail_char = "I";
                        6'd10: cam_detail_char = "M";
                        6'd11: cam_detail_char = "P";
                        6'd12: cam_detail_char = "L";
                        6'd13: cam_detail_char = "E";
                        6'd18: cam_detail_char = "D";
                        6'd19: cam_detail_char = "V";
                        6'd20: cam_detail_char = "P";
                        6'd22: cam_detail_char = ":";
                        6'd24: cam_detail_char = "N";
                        6'd25: cam_detail_char = "E";
                        6'd26: cam_detail_char = "G";
                        default: cam_detail_char = " ";
                    endcase
                end
                default: cam_detail_char = " ";
            endcase
        end
    endfunction

    reg [7:0] dec_ascii;
    reg [3:0] dec_fg, dec_bg;

    always @* begin
        dec_ascii = " ";
        dec_fg = COL_WHITE;
        dec_bg = COL_CANVAS;

        case (p0_card)
            CARD_SEP: begin
                dec_bg = COL_BORDER;
            end

            CARD_C0, CARD_C1: begin
                dec_bg = p0_hdr_bar ? (is_cam1 ? COL_HDR1 : COL_HDR0) : COL_CARD;
                if (p0_border) begin
                    dec_bg = p0_top_stripe ? (is_cam1 ? COL_ACCENT : COL_CYAN) : COL_BORDER;
                end else if (p0_hdr_txt) begin
                    dec_ascii = cam_hdr_char(is_cam1, p0_col);
                    dec_fg = (p0_col >= 6'd28) ? COL_CYAN : COL_WHITE;
                end else if (p0_bot_div) begin
                    dec_bg = COL_BORDER;
                end else if (p0_big_a) begin
                    dec_ascii = cam_big_a_char(p0_bcol, sel_cap_fps, sel_ddr_fps);
                    dec_fg = (p0_bcol == 5'd6 || p0_bcol == 5'd7 || p0_bcol == 5'd14 || p0_bcol == 5'd15) ?
                             (sel_alive ? COL_CYAN : COL_AMBER) : COL_MUTED;
                end else if (p0_big_b) begin
                    dec_ascii = cam_big_b_char(p0_bcol, sel_disp_fps);
                    dec_fg = (p0_bcol == 5'd7 || p0_bcol == 5'd8) ? COL_GREEN : COL_MUTED;
                end else begin
                    dec_ascii = cam_detail_char(is_cam1, p0_row, p0_col,
                                                sel_pub_bcd, sel_bad_bcd, sel_inc_bcd, sel_miss_bcd);
                    if (p0_row == 5'd11 && p0_col >= 6'd15) dec_fg = COL_WHITE;
                    else if (p0_row == 5'd13 && p0_col >= 6'd8  && p0_col <= 6'd10) dec_fg = sel_err_bad  ? COL_RED   : COL_GREEN;
                    else if (p0_row == 5'd13 && p0_col >= 6'd24 && p0_col <= 6'd26) dec_fg = sel_err_inc  ? COL_AMBER : COL_GREEN;
                    else if (p0_row == 5'd15 && p0_col >= 6'd8  && p0_col <= 6'd10) dec_fg = sel_err_miss ? COL_AMBER : COL_GREEN;
                    else if (p0_row == 5'd15 && p0_col >= 6'd24) dec_fg = (!is_cam1 && CAM0_EV_TRIM) ? COL_CYAN : COL_WHITE;
                    else if (p0_row == 5'd17 && ((p0_col >= 6'd8 && p0_col <= 6'd13) || p0_col >= 6'd24)) dec_fg = COL_WHITE;
                    else dec_fg = COL_MUTED;
                end
            end

            CARD_C2: begin
                dec_bg = p0_hdr_bar ? COL_HDR2 : COL_CARD;
                if (p0_border) begin
                    dec_bg = p0_top_stripe ? COL_GREEN : COL_BORDER;
                end else if (p0_hdr_txt) begin
                    dec_fg = (p0_col >= 6'd29) ? COL_GREEN : COL_WHITE;
                    case (p0_col)
                        6'd2:  dec_ascii = "D"; 6'd3:  dec_ascii = "I"; 6'd4:  dec_ascii = "S";
                        6'd5:  dec_ascii = "P"; 6'd6:  dec_ascii = "L"; 6'd7:  dec_ascii = "A";
                        6'd8:  dec_ascii = "Y"; 6'd10: dec_ascii = "+"; 6'd12: dec_ascii = "P";
                        6'd13: dec_ascii = "I"; 6'd14: dec_ascii = "P"; 6'd15: dec_ascii = "E";
                        6'd16: dec_ascii = "L"; 6'd17: dec_ascii = "I"; 6'd18: dec_ascii = "N";
                        6'd19: dec_ascii = "E";
                        6'd29: dec_ascii = "1"; 6'd30: dec_ascii = "0"; 6'd31: dec_ascii = "8";
                        6'd32: dec_ascii = "0"; 6'd33: dec_ascii = "P"; 6'd34: dec_ascii = "6";
                        6'd35: dec_ascii = "0";
                        default: dec_ascii = " ";
                    endcase
                end else if (p0_bot_div) begin
                    dec_bg = COL_BORDER;
                end else if (p0_big_a) begin
                    case (p0_bcol)
                        5'd2:  dec_ascii = "H";
                        5'd3:  dec_ascii = "D";
                        5'd4:  dec_ascii = "M";
                        5'd5:  dec_ascii = "I";
                        5'd6:  dec_ascii = ":";
                        5'd7:  dec_ascii = bcd_ascii(hdmi_fps_bcd[7:4]);
                        5'd8:  dec_ascii = bcd_ascii(hdmi_fps_bcd[3:0]);
                        5'd11: dec_ascii = "F";
                        5'd12: dec_ascii = "P";
                        5'd13: dec_ascii = "S";
                        default: dec_ascii = " ";
                    endcase
                    dec_fg = (p0_bcol == 5'd7 || p0_bcol == 5'd8) ? COL_GREEN : COL_MUTED;
                end else if (p0_big_b) begin
                    case (p0_bcol)
                        5'd2:  dec_ascii = "U";
                        5'd3:  dec_ascii = "P";
                        5'd5:  dec_ascii = bcd_ascii(uptime_hhmmss_bcd[23:20]);
                        5'd6:  dec_ascii = bcd_ascii(uptime_hhmmss_bcd[19:16]);
                        5'd7:  dec_ascii = ":";
                        5'd8:  dec_ascii = bcd_ascii(uptime_hhmmss_bcd[15:12]);
                        5'd9:  dec_ascii = bcd_ascii(uptime_hhmmss_bcd[11:8]);
                        5'd10: dec_ascii = ":";
                        5'd11: dec_ascii = bcd_ascii(uptime_hhmmss_bcd[7:4]);
                        5'd12: dec_ascii = bcd_ascii(uptime_hhmmss_bcd[3:0]);
                        default: dec_ascii = " ";
                    endcase
                    dec_fg = (p0_bcol >= 5'd5) ? COL_WHITE : COL_MUTED;
                end else begin
                    case (p0_row)
                        5'd11: begin // DDR3 : 6-SLOT  800MBPS
                            dec_fg = (p0_col >= 6'd9) ? COL_WHITE : COL_MUTED;
                            case (p0_col)
                                6'd2:  dec_ascii = "D"; 6'd3:  dec_ascii = "D"; 6'd4:  dec_ascii = "R";
                                6'd5:  dec_ascii = "3"; 6'd7:  dec_ascii = ":"; 6'd9:  dec_ascii = "6";
                                6'd10: dec_ascii = "-"; 6'd11: dec_ascii = "S"; 6'd12: dec_ascii = "L";
                                6'd13: dec_ascii = "O"; 6'd14: dec_ascii = "T"; 6'd17: dec_ascii = "8";
                                6'd18: dec_ascii = "0"; 6'd19: dec_ascii = "0"; 6'd20: dec_ascii = "M";
                                6'd21: dec_ascii = "B"; 6'd22: dec_ascii = "P"; 6'd23: dec_ascii = "S";
                                default: dec_ascii = " ";
                            endcase
                        end
                        5'd13: begin // DROP : 000     FAULT: 0
                            if (p0_col >= 6'd9 && p0_col <= 6'd11) dec_fg = sys_err_drp ? COL_AMBER : COL_GREEN;
                            else if (p0_col == 6'd24) dec_fg = st_fault ? COL_RED : COL_GREEN;
                            else dec_fg = COL_MUTED;
                            case (p0_col)
                                6'd2:  dec_ascii = "D"; 6'd3:  dec_ascii = "R"; 6'd4:  dec_ascii = "O";
                                6'd5:  dec_ascii = "P"; 6'd7:  dec_ascii = ":";
                                6'd9:  dec_ascii = bcd_ascii(drop_bcd[11:8]);
                                6'd10: dec_ascii = bcd_ascii(drop_bcd[7:4]);
                                6'd11: dec_ascii = bcd_ascii(drop_bcd[3:0]);
                                6'd17: dec_ascii = "F"; 6'd18: dec_ascii = "A"; 6'd19: dec_ascii = "U";
                                6'd20: dec_ascii = "L"; 6'd21: dec_ascii = "T"; 6'd22: dec_ascii = ":";
                                6'd24: dec_ascii = st_fault ? "1" : "0";
                                default: dec_ascii = " ";
                            endcase
                        end
                        5'd15: begin // ISP  : RAW   / FULL (live hardware ISP & split indicator)
                            if (p0_col >= 6'd9 && p0_col <= 6'd13)
                                dec_fg = (isp_mode == 3'd0) ? COL_WHITE : COL_CYAN;
                            else if (p0_col >= 6'd17 && p0_col <= 6'd21)
                                dec_fg = isp_split ? COL_AMBER : COL_GREEN;
                            else
                                dec_fg = COL_MUTED;
                            case (p0_col)
                                6'd2:  dec_ascii = "I"; 6'd3:  dec_ascii = "S"; 6'd4:  dec_ascii = "P";
                                6'd7:  dec_ascii = ":";
                                6'd9:  dec_ascii = (isp_mode == 3'd0) ? "R" :
                                                   (isp_mode == 3'd1) ? "G" :
                                                   (isp_mode == 3'd2) ? "G" :
                                                   (isp_mode == 3'd3) ? "S" : "E";
                                6'd10: dec_ascii = (isp_mode == 3'd0) ? "A" :
                                                   (isp_mode == 3'd1) ? "R" :
                                                   (isp_mode == 3'd2) ? "A" :
                                                   (isp_mode == 3'd3) ? "O" : "D";
                                6'd11: dec_ascii = (isp_mode == 3'd0) ? "W" :
                                                   (isp_mode == 3'd1) ? "A" :
                                                   (isp_mode == 3'd2) ? "U" :
                                                   (isp_mode == 3'd3) ? "B" : "G";
                                6'd12: dec_ascii = (isp_mode == 3'd0) ? " " :
                                                   (isp_mode == 3'd1) ? "Y" :
                                                   (isp_mode == 3'd2) ? "S" :
                                                   (isp_mode == 3'd3) ? "E" : "E";
                                6'd13: dec_ascii = (isp_mode == 3'd2) ? "S" :
                                                   (isp_mode == 3'd3) ? "L" :
                                                   (isp_mode == 3'd4) ? "+" : " ";
                                6'd15: dec_ascii = "/";
                                6'd17: dec_ascii = isp_split ? "S" : "F";
                                6'd18: dec_ascii = isp_split ? "P" : "U";
                                6'd19: dec_ascii = isp_split ? "L" : "L";
                                6'd20: dec_ascii = isp_split ? "I" : "L";
                                6'd21: dec_ascii = isp_split ? "T" : " ";
                                default: dec_ascii = " ";
                            endcase
                        end
                        5'd17: begin // K1:ISP K2:WRN K3:SPL K4:RST
                            dec_fg = (p0_col == 6'd2 || p0_col == 6'd3 || p0_col == 6'd9 || p0_col == 6'd10 ||
                                      p0_col == 6'd16 || p0_col == 6'd17 || p0_col == 6'd23 || p0_col == 6'd24) ?
                                     COL_CYAN : COL_MUTED;
                            case (p0_col)
                                6'd2:  dec_ascii = "K"; 6'd3:  dec_ascii = "1"; 6'd4:  dec_ascii = ":";
                                6'd5:  dec_ascii = "I"; 6'd6:  dec_ascii = "S"; 6'd7:  dec_ascii = "P";
                                6'd9:  dec_ascii = "K"; 6'd10: dec_ascii = "2"; 6'd11: dec_ascii = ":";
                                6'd12: dec_ascii = "W"; 6'd13: dec_ascii = "R"; 6'd14: dec_ascii = "N";
                                6'd16: dec_ascii = "K"; 6'd17: dec_ascii = "3"; 6'd18: dec_ascii = ":";
                                6'd19: dec_ascii = "S"; 6'd20: dec_ascii = "P"; 6'd21: dec_ascii = "L";
                                6'd23: dec_ascii = "K"; 6'd24: dec_ascii = "4"; 6'd25: dec_ascii = ":";
                                6'd26: dec_ascii = "R"; 6'd27: dec_ascii = "S"; 6'd28: dec_ascii = "T";
                                default: dec_ascii = " ";
                            endcase
                        end
                        default: ;
                    endcase
                end
            end

            CARD_C3: begin
                dec_bg = p0_hdr_bar ? COL_HDR3 : COL_CARD;
                if (p0_border) begin
                    dec_bg = p0_top_stripe ? COL_CYAN : COL_BORDER;
                end else if (p0_hdr_txt) begin
                    dec_fg = (p0_col >= 6'd30) ? COL_WHITE : COL_CYAN;
                    case (p0_col)
                        6'd2:  dec_ascii = "A"; 6'd3:  dec_ascii = "D"; 6'd4:  dec_ascii = "A";
                        6'd5:  dec_ascii = "S"; 6'd7:  dec_ascii = "D"; 6'd8:  dec_ascii = "U";
                        6'd9:  dec_ascii = "A"; 6'd10: dec_ascii = "L"; 6'd11: dec_ascii = "-";
                        6'd12: dec_ascii = "C"; 6'd13: dec_ascii = "A"; 6'd14: dec_ascii = "M";
                        6'd16: dec_ascii = "S"; 6'd17: dec_ascii = "Y"; 6'd18: dec_ascii = "S";
                        6'd19: dec_ascii = "T"; 6'd20: dec_ascii = "E"; 6'd21: dec_ascii = "M";
                        6'd30: dec_ascii = "P"; 6'd31: dec_ascii = "G"; 6'd32: dec_ascii = "L";
                        6'd33: dec_ascii = "5"; 6'd34: dec_ascii = "0"; 6'd35: dec_ascii = "H";
                        default: dec_ascii = " ";
                    endcase
                end else if (p0_warn_box) begin
                    if (st_fault || warn_mode == 2'd1 || warn_mode == 2'd3) begin
                        dec_bg = p0_warn_border ? COL_RED : COL_ERRBG;
                        dec_fg = COL_RED;
                    end else if (warn_mode == 2'd2) begin
                        dec_bg = p0_warn_border ? COL_AMBER : COL_HDR3;
                        dec_fg = COL_AMBER;
                    end else begin
                        dec_bg = p0_warn_border ? COL_GREEN : COL_SAFEBG;
                        dec_fg = COL_GREEN;
                    end
                    if (p0_warn_txt) begin
                        if (st_fault) begin
                            case (p0_col)
                                6'd9:  dec_ascii = "S"; 6'd10: dec_ascii = "Y"; 6'd11: dec_ascii = "S";
                                6'd12: dec_ascii = "T"; 6'd13: dec_ascii = "E"; 6'd14: dec_ascii = "M";
                                6'd16: dec_ascii = "F"; 6'd17: dec_ascii = "A"; 6'd18: dec_ascii = "U";
                                6'd19: dec_ascii = "L"; 6'd20: dec_ascii = "T"; 6'd22: dec_ascii = "[";
                                6'd23: dec_ascii = "C"; 6'd24: dec_ascii = "H"; 6'd25: dec_ascii = "E";
                                6'd26: dec_ascii = "C"; 6'd27: dec_ascii = "K"; 6'd28: dec_ascii = "]";
                                default: dec_ascii = " ";
                            endcase
                        end else if (warn_mode == 2'd1) begin // FCW WARN: [ FRONT ! ]
                            case (p0_col)
                                6'd8:  dec_ascii = "F"; 6'd9:  dec_ascii = "C"; 6'd10: dec_ascii = "W";
                                6'd12: dec_ascii = "W"; 6'd13: dec_ascii = "A"; 6'd14: dec_ascii = "R";
                                6'd15: dec_ascii = "N"; 6'd16: dec_ascii = ":"; 6'd18: dec_ascii = "[";
                                6'd20: dec_ascii = "F"; 6'd21: dec_ascii = "R"; 6'd22: dec_ascii = "O";
                                6'd23: dec_ascii = "N"; 6'd24: dec_ascii = "T"; 6'd26: dec_ascii = "!";
                                6'd28: dec_ascii = "]";
                                default: dec_ascii = " ";
                            endcase
                        end else if (warn_mode == 2'd2) begin // BSW WARN: [ BLIND ! ]
                            case (p0_col)
                                6'd8:  dec_ascii = "B"; 6'd9:  dec_ascii = "S"; 6'd10: dec_ascii = "W";
                                6'd12: dec_ascii = "W"; 6'd13: dec_ascii = "A"; 6'd14: dec_ascii = "R";
                                6'd15: dec_ascii = "N"; 6'd16: dec_ascii = ":"; 6'd18: dec_ascii = "[";
                                6'd20: dec_ascii = "B"; 6'd21: dec_ascii = "L"; 6'd22: dec_ascii = "I";
                                6'd23: dec_ascii = "N"; 6'd24: dec_ascii = "D"; 6'd26: dec_ascii = "!";
                                6'd28: dec_ascii = "]";
                                default: dec_ascii = " ";
                            endcase
                        end else if (warn_mode == 2'd3) begin // RCW WARN: [ REAR  ! ]
                            case (p0_col)
                                6'd8:  dec_ascii = "R"; 6'd9:  dec_ascii = "C"; 6'd10: dec_ascii = "W";
                                6'd12: dec_ascii = "W"; 6'd13: dec_ascii = "A"; 6'd14: dec_ascii = "R";
                                6'd15: dec_ascii = "N"; 6'd16: dec_ascii = ":"; 6'd18: dec_ascii = "[";
                                6'd20: dec_ascii = "R"; 6'd21: dec_ascii = "E"; 6'd22: dec_ascii = "A";
                                6'd23: dec_ascii = "R"; 6'd26: dec_ascii = "!"; 6'd28: dec_ascii = "]";
                                default: dec_ascii = " ";
                            endcase
                        end else begin
                            case (p0_col)
                                6'd7:  dec_ascii = "A"; 6'd8:  dec_ascii = "D"; 6'd9:  dec_ascii = "A";
                                6'd10: dec_ascii = "S"; 6'd12: dec_ascii = "W"; 6'd13: dec_ascii = "A";
                                6'd14: dec_ascii = "R"; 6'd15: dec_ascii = "N"; 6'd16: dec_ascii = ":";
                                6'd18: dec_ascii = "["; 6'd20: dec_ascii = "S"; 6'd21: dec_ascii = "A";
                                6'd22: dec_ascii = "F"; 6'd23: dec_ascii = "E"; 6'd25: dec_ascii = "/";
                                6'd27: dec_ascii = "O"; 6'd28: dec_ascii = "K"; 6'd30: dec_ascii = "]";
                                default: dec_ascii = " ";
                            endcase
                        end
                    end
                end else begin
                    case (p0_row)
                        5'd3: begin // DDR3  : ONLINE  (or FAULT/INIT)
                            dec_fg = (p0_col >= 6'd10) ? (st_fault ? COL_RED : (st_ddr_ok ? COL_GREEN : COL_AMBER)) : COL_MUTED;
                            case (p0_col)
                                6'd2:  dec_ascii = "D"; 6'd3:  dec_ascii = "D"; 6'd4:  dec_ascii = "R";
                                6'd5:  dec_ascii = "3"; 6'd8:  dec_ascii = ":";
                                6'd10: dec_ascii = st_fault ? "F" : (st_ddr_ok ? "O" : "I");
                                6'd11: dec_ascii = st_fault ? "A" : (st_ddr_ok ? "N" : "N");
                                6'd12: dec_ascii = st_fault ? "U" : (st_ddr_ok ? "L" : "I");
                                6'd13: dec_ascii = st_fault ? "L" : (st_ddr_ok ? "I" : "T");
                                6'd14: dec_ascii = st_fault ? "T" : (st_ddr_ok ? "N" : " ");
                                6'd15: dec_ascii = st_fault ? " " : (st_ddr_ok ? "E" : " ");
                                default: dec_ascii = " ";
                            endcase
                        end
                        5'd5: begin // CAM0  : OK   LIVE (or BOOT/IDLE)
                            dec_fg = (p0_col >= 6'd10) ? ((st_cam0_cfg && st_cam0_alive) ? COL_GREEN : COL_AMBER) : COL_MUTED;
                            case (p0_col)
                                6'd2:  dec_ascii = "C"; 6'd3:  dec_ascii = "A"; 6'd4:  dec_ascii = "M";
                                6'd5:  dec_ascii = "0"; 6'd8:  dec_ascii = ":";
                                6'd10: dec_ascii = st_cam0_cfg ? "O" : "B";
                                6'd11: dec_ascii = st_cam0_cfg ? "K" : "O";
                                6'd12: dec_ascii = st_cam0_cfg ? " " : "O";
                                6'd13: dec_ascii = st_cam0_cfg ? " " : "T";
                                6'd15: dec_ascii = st_cam0_alive ? "L" : "I";
                                6'd16: dec_ascii = st_cam0_alive ? "I" : "D";
                                6'd17: dec_ascii = st_cam0_alive ? "V" : "L";
                                6'd18: dec_ascii = st_cam0_alive ? "E" : "E";
                                default: dec_ascii = " ";
                            endcase
                        end
                        5'd7: begin // CAM1  : OK   LIVE
                            dec_fg = (p0_col >= 6'd10) ? ((st_cam1_cfg && st_cam1_alive) ? COL_GREEN : COL_AMBER) : COL_MUTED;
                            case (p0_col)
                                6'd2:  dec_ascii = "C"; 6'd3:  dec_ascii = "A"; 6'd4:  dec_ascii = "M";
                                6'd5:  dec_ascii = "1"; 6'd8:  dec_ascii = ":";
                                6'd10: dec_ascii = st_cam1_cfg ? "O" : "B";
                                6'd11: dec_ascii = st_cam1_cfg ? "K" : "O";
                                6'd12: dec_ascii = st_cam1_cfg ? " " : "O";
                                6'd13: dec_ascii = st_cam1_cfg ? " " : "T";
                                6'd15: dec_ascii = st_cam1_alive ? "L" : "I";
                                6'd16: dec_ascii = st_cam1_alive ? "I" : "D";
                                6'd17: dec_ascii = st_cam1_alive ? "V" : "L";
                                6'd18: dec_ascii = st_cam1_alive ? "E" : "E";
                                default: dec_ascii = " ";
                            endcase
                        end
                        5'd9: begin // HDMI  : LOCKED
                            dec_fg = (p0_col >= 6'd10) ? (st_tx_ready ? COL_GREEN : COL_AMBER) : COL_MUTED;
                            case (p0_col)
                                6'd2:  dec_ascii = "H"; 6'd3:  dec_ascii = "D"; 6'd4:  dec_ascii = "M";
                                6'd5:  dec_ascii = "I"; 6'd8:  dec_ascii = ":";
                                6'd10: dec_ascii = st_tx_ready ? "L" : "I";
                                6'd11: dec_ascii = st_tx_ready ? "O" : "N";
                                6'd12: dec_ascii = st_tx_ready ? "C" : "I";
                                6'd13: dec_ascii = st_tx_ready ? "K" : "T";
                                6'd14: dec_ascii = st_tx_ready ? "E" : " ";
                                6'd15: dec_ascii = st_tx_ready ? "D" : " ";
                                default: dec_ascii = " ";
                            endcase
                        end
                        5'd11: begin // ARM   : STANDBY (STAGE 2)
                            dec_fg = (p0_col >= 6'd10) ? COL_AMBER : COL_MUTED;
                            case (p0_col)
                                6'd2:  dec_ascii = "A"; 6'd3:  dec_ascii = "R"; 6'd4:  dec_ascii = "M";
                                6'd8:  dec_ascii = ":"; 6'd10: dec_ascii = "S"; 6'd11: dec_ascii = "T";
                                6'd12: dec_ascii = "A"; 6'd13: dec_ascii = "N"; 6'd14: dec_ascii = "D";
                                6'd15: dec_ascii = "B"; 6'd16: dec_ascii = "Y"; 6'd18: dec_ascii = "(";
                                6'd19: dec_ascii = "S"; 6'd20: dec_ascii = "T"; 6'd21: dec_ascii = "A";
                                6'd22: dec_ascii = "G"; 6'd23: dec_ascii = "E"; 6'd25: dec_ascii = "2";
                                6'd26: dec_ascii = ")";
                                default: dec_ascii = " ";
                            endcase
                        end
                        5'd13: begin // AI    : FCW / BSW / RCW [DEMO/RESV]
                            dec_fg = (p0_col >= 6'd10) ? ((warn_mode != 2'd0) ? COL_AMBER : COL_CYAN) : COL_MUTED;
                            case (p0_col)
                                6'd2:  dec_ascii = "A"; 6'd3:  dec_ascii = "I"; 6'd8:  dec_ascii = ":";
                                6'd10: dec_ascii = "F"; 6'd11: dec_ascii = "C"; 6'd12: dec_ascii = "W";
                                6'd14: dec_ascii = "/"; 6'd16: dec_ascii = "B"; 6'd17: dec_ascii = "S";
                                6'd18: dec_ascii = "W"; 6'd20: dec_ascii = "/"; 6'd22: dec_ascii = "R";
                                6'd23: dec_ascii = "C"; 6'd24: dec_ascii = "W"; 6'd26: dec_ascii = "[";
                                6'd27: dec_ascii = (warn_mode != 2'd0) ? "D" : "R";
                                6'd28: dec_ascii = "E";
                                6'd29: dec_ascii = (warn_mode != 2'd0) ? "M" : "S";
                                6'd30: dec_ascii = (warn_mode != 2'd0) ? "O" : "V";
                                6'd31: dec_ascii = "]";
                                default: dec_ascii = " ";
                            endcase
                        end
                        default: ;
                    endcase
                end
            end

            default: begin
                dec_bg = COL_CANVAS;
            end
        endcase
    end

    reg        p1_de, p1_hs, p1_vs, p1_in_osd;
    reg [23:0] p1_rgb;
    reg [7:0]  p1_ascii;
    reg [3:0]  p1_fg, p1_bg;
    reg [2:0]  p1_px, p1_py;

    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            p1_de <= 1'b0;
            p1_hs <= 1'b0;
            p1_vs <= 1'b0;
            p1_in_osd <= 1'b0;
            p1_rgb <= 24'd0;
            p1_ascii <= 8'h20;
            p1_fg <= COL_WHITE;
            p1_bg <= COL_CANVAS;
            p1_px <= 3'd0;
            p1_py <= 3'd0;
        end else begin
            p1_de <= p0_de;
            p1_hs <= p0_hs;
            p1_vs <= p0_vs;
            p1_in_osd <= p0_in_osd;
            p1_rgb <= p0_rgb;
            p1_ascii <= dec_ascii;
            p1_fg <= dec_fg;
            p1_bg <= dec_bg;
            p1_px <= p0_px;
            p1_py <= p0_py;
        end
    end

    // =========================================================================
    // Stage 2: Font ROM lookup + Palette expansion + Video pass-through mux
    // =========================================================================
    wire [7:0] glyph_bits;
    osd_font8x8 u_font (
        .ascii(p1_ascii),
        .row(p1_py),
        .bits(glyph_bits)
    );
    wire glyph_on = glyph_bits[3'd7 - p1_px];

    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            out_de <= 1'b0;
            out_hsync <= 1'b0;
            out_vsync <= 1'b0;
            out_rgb <= 24'd0;
        end else begin
            out_de <= p1_de;
            out_hsync <= p1_hs;
            out_vsync <= p1_vs;
            if (!p1_de)
                out_rgb <= 24'd0;
            else if (p1_in_osd)
                out_rgb <= glyph_on ? palette(p1_fg) : palette(p1_bg);
            else
                out_rgb <= p1_rgb;
        end
    end
endmodule
