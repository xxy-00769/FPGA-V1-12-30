`timescale 1ns/1ps

// Multi-domain 1-Hz telemetry aggregator for 1080p OSD dashboard.
// Uses exact 50 MHz crystal 1-second gating (sec_toggle) with 0.5 s staggered
// pixel-domain capture (half_sec_toggle) so multi-bit snapshots are held static
// for ~500 ms before and after sampling. All cross-domain controls use 1-bit
// cdc_bit_sync; stopped PCLK/DDR domains automatically report 00 FPS.
// Zero combinational division: all display numbers are converted directly to BCD.
module osd_telemetry #(
    parameter integer SEC_CYCLES = 50000000
) (
    input  wire        sys_clk,
    input  wire        sys_reset_n,

    input  wire        cam0_pclk,
    input  wire        cam0_pclk_rst_n,
    input  wire [31:0] cam0_cap_good,
    input  wire [31:0] cam0_cap_bad,

    input  wire        cam1_pclk,
    input  wire        cam1_pclk_rst_n,
    input  wire [31:0] cam1_cap_good,
    input  wire [31:0] cam1_cap_bad,

    input  wire        ddr_clk,
    input  wire        ddr_rst_n,
    input  wire [31:0] cam0_pub_cnt,
    input  wire [31:0] cam1_pub_cnt,
    input  wire [1:0]  start_dropped,
    input  wire        ddr_fault,
    input  wire        storage_cfg,

    input  wire        pix_clk,
    input  wire        pix_rst_n,
    input  wire        vsync_in,
    input  wire [63:0] disp_distinct,
    input  wire [63:0] disp_incomplete,
    input  wire [1:0]  missing_line,

    input  wire        cam0_configured,
    input  wire        cam1_configured,
    input  wire        tx_ready,

    // All outputs are registered in pix_clk domain in BCD / clean status bits.
    output reg  [7:0]  cam0_cap_fps_bcd,
    output reg  [7:0]  cam0_ddr_fps_bcd,
    output reg  [7:0]  cam0_disp_fps_bcd,
    output reg  [7:0]  cam1_cap_fps_bcd,
    output reg  [7:0]  cam1_ddr_fps_bcd,
    output reg  [7:0]  cam1_disp_fps_bcd,
    output reg  [7:0]  hdmi_fps_bcd,

    output reg  [11:0] cam0_bad_bcd,
    output reg  [11:0] cam1_bad_bcd,
    output reg  [11:0] cam0_inc_bcd,
    output reg  [11:0] cam1_inc_bcd,
    output reg  [11:0] cam0_miss_bcd,
    output reg  [11:0] cam1_miss_bcd,
    output reg  [11:0] drop_bcd,

    output reg  [23:0] cam0_pub_bcd,
    output reg  [23:0] cam1_pub_bcd,
    output reg  [23:0] uptime_hhmmss_bcd,

    output wire        st_cam0_cfg,
    output wire        st_cam1_cfg,
    output wire        st_ddr_ok,
    output wire        st_fault,
    output wire        st_tx_ready,
    output reg         st_cam0_alive,
    output reg         st_cam1_alive
);
    localparam integer HALF_SEC = (SEC_CYCLES > 2) ? (SEC_CYCLES / 2) : 1;

    // -------------------------------------------------------------------------
    // 1. Exact 1-Hz & 0.5-Hz staggered triggers + HH:MM:SS BCD uptime (sys_clk)
    // -------------------------------------------------------------------------
    reg [25:0] sec_cnt;
    reg sec_toggle, cap_toggle;
    reg [3:0] u_s0, u_s1, u_m0, u_m1, u_h0, u_h1;

    always @(posedge sys_clk or negedge sys_reset_n) begin
        if (!sys_reset_n) begin
            sec_cnt <= 26'd0;
            sec_toggle <= 1'b0;
            cap_toggle <= 1'b0;
            {u_h1, u_h0, u_m1, u_m0, u_s1, u_s0} <= 24'd0;
        end else begin
            if (sec_cnt == HALF_SEC - 1) cap_toggle <= ~cap_toggle;
            if (sec_cnt >= SEC_CYCLES - 1) begin
                sec_cnt <= 26'd0;
                sec_toggle <= ~sec_toggle;
                if (u_s0 == 4'd9) begin
                    u_s0 <= 4'd0;
                    if (u_s1 == 4'd5) begin
                        u_s1 <= 4'd0;
                        if (u_m0 == 4'd9) begin
                            u_m0 <= 4'd0;
                            if (u_m1 == 4'd5) begin
                                u_m1 <= 4'd0;
                                if (u_h0 == 4'd9) begin
                                    u_h0 <= 4'd0;
                                    u_h1 <= (u_h1 == 4'd9) ? 4'd0 : (u_h1 + 4'd1);
                                end else u_h0 <= u_h0 + 4'd1;
                            end else u_m1 <= u_m1 + 4'd1;
                        end else u_m0 <= u_m0 + 4'd1;
                    end else u_s1 <= u_s1 + 4'd1;
                end else u_s0 <= u_s0 + 4'd1;
            end else begin
                sec_cnt <= sec_cnt + 26'd1;
            end
        end
    end

    // Helper: clamp 32-bit delta to 0..99 (7 bits)
    function [6:0] clamp99;
        input [31:0] v;
        begin
            clamp99 = (v > 32'd99) ? 7'd99 : v[6:0];
        end
    endfunction

    function [9:0] clamp999;
        input [31:0] v;
        begin
            clamp999 = (v > 32'd999) ? 10'd999 : v[9:0];
        end
    endfunction

    // -------------------------------------------------------------------------
    // 2. CAM0 PCLK domain snapshot (updated once/sec on sec_toggle)
    // -------------------------------------------------------------------------
    wire sec_c0;
    cdc_bit_sync u_sec_c0 (.clk(cam0_pclk), .reset_n(cam0_pclk_rst_n), .async_level(sec_toggle), .level(sec_c0));
    reg sec_c0_d, c0_ack;
    reg [31:0] c0_good_prev;
    reg [6:0] c0_cap_fps_snap;
    reg [9:0] c0_bad_snap;
    always @(posedge cam0_pclk or negedge cam0_pclk_rst_n) begin
        if (!cam0_pclk_rst_n) begin
            sec_c0_d <= 1'b0;
            c0_ack <= 1'b0;
            c0_good_prev <= 32'd0;
            c0_cap_fps_snap <= 7'd0;
            c0_bad_snap <= 10'd0;
        end else begin
            sec_c0_d <= sec_c0;
            if (sec_c0 != sec_c0_d) begin
                c0_cap_fps_snap <= clamp99(cam0_cap_good - c0_good_prev);
                c0_good_prev <= cam0_cap_good;
                c0_bad_snap <= clamp999(cam0_cap_bad);
                c0_ack <= ~c0_ack;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 3. CAM1 PCLK domain snapshot (updated once/sec on sec_toggle)
    // -------------------------------------------------------------------------
    wire sec_c1;
    cdc_bit_sync u_sec_c1 (.clk(cam1_pclk), .reset_n(cam1_pclk_rst_n), .async_level(sec_toggle), .level(sec_c1));
    reg sec_c1_d, c1_ack;
    reg [31:0] c1_good_prev;
    reg [6:0] c1_cap_fps_snap;
    reg [9:0] c1_bad_snap;
    always @(posedge cam1_pclk or negedge cam1_pclk_rst_n) begin
        if (!cam1_pclk_rst_n) begin
            sec_c1_d <= 1'b0;
            c1_ack <= 1'b0;
            c1_good_prev <= 32'd0;
            c1_cap_fps_snap <= 7'd0;
            c1_bad_snap <= 10'd0;
        end else begin
            sec_c1_d <= sec_c1;
            if (sec_c1 != sec_c1_d) begin
                c1_cap_fps_snap <= clamp99(cam1_cap_good - c1_good_prev);
                c1_good_prev <= cam1_cap_good;
                c1_bad_snap <= clamp999(cam1_cap_bad);
                c1_ack <= ~c1_ack;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 4. DDR domain snapshot (updated once/sec on sec_toggle, plus BCD pub counts)
    // -------------------------------------------------------------------------
    wire sec_ddr;
    cdc_bit_sync u_sec_ddr (.clk(ddr_clk), .reset_n(ddr_rst_n), .async_level(sec_toggle), .level(sec_ddr));
    reg sec_ddr_d, ddr_ack;
    reg [31:0] ddr_p0_prev, ddr_p1_prev;
    reg [9:0] ddr_drop_cnt;
    reg [6:0] ddr_fps0_snap, ddr_fps1_snap;
    reg [9:0] ddr_drop_snap;
    reg [23:0] pub0_bcd_run, pub1_bcd_run, pub0_bcd_snap, pub1_bcd_snap;
    reg [31:0] p0_seen, p1_seen;

    // Increment 6-digit BCD by 1 (zero division)
    function [23:0] bcd6_inc;
        input [23:0] x;
        reg [3:0] d0, d1, d2, d3, d4, d5;
        begin
            {d5, d4, d3, d2, d1, d0} = x;
            if (d0 == 4'd9) begin
                d0 = 4'd0;
                if (d1 == 4'd9) begin
                    d1 = 4'd0;
                    if (d2 == 4'd9) begin
                        d2 = 4'd0;
                        if (d3 == 4'd9) begin
                            d3 = 4'd0;
                            if (d4 == 4'd9) begin
                                d4 = 4'd0;
                                d5 = (d5 == 4'd9) ? 4'd0 : (d5 + 4'd1);
                            end else d4 = d4 + 4'd1;
                        end else d3 = d3 + 4'd1;
                    end else d2 = d2 + 4'd1;
                end else d1 = d1 + 4'd1;
            end else d0 = d0 + 4'd1;
            bcd6_inc = {d5, d4, d3, d2, d1, d0};
        end
    endfunction

    always @(posedge ddr_clk or negedge ddr_rst_n) begin
        if (!ddr_rst_n) begin
            sec_ddr_d <= 1'b0;
            ddr_ack <= 1'b0;
            ddr_p0_prev <= 32'd0;
            ddr_p1_prev <= 32'd0;
            ddr_drop_cnt <= 10'd0;
            ddr_fps0_snap <= 7'd0;
            ddr_fps1_snap <= 7'd0;
            ddr_drop_snap <= 10'd0;
            pub0_bcd_run <= 24'd0;
            pub1_bcd_run <= 24'd0;
            pub0_bcd_snap <= 24'd0;
            pub1_bcd_snap <= 24'd0;
            p0_seen <= 32'd0;
            p1_seen <= 32'd0;
        end else begin
            if ((|start_dropped) && ddr_drop_cnt < 10'd999)
                ddr_drop_cnt <= ddr_drop_cnt + 10'd1;
            if (cam0_pub_cnt != p0_seen) begin
                p0_seen <= p0_seen + 32'd1;
                pub0_bcd_run <= bcd6_inc(pub0_bcd_run);
            end
            if (cam1_pub_cnt != p1_seen) begin
                p1_seen <= p1_seen + 32'd1;
                pub1_bcd_run <= bcd6_inc(pub1_bcd_run);
            end
            sec_ddr_d <= sec_ddr;
            if (sec_ddr != sec_ddr_d) begin
                ddr_fps0_snap <= clamp99(cam0_pub_cnt - ddr_p0_prev);
                ddr_fps1_snap <= clamp99(cam1_pub_cnt - ddr_p1_prev);
                ddr_p0_prev <= cam0_pub_cnt;
                ddr_p1_prev <= cam1_pub_cnt;
                ddr_drop_snap <= ddr_drop_cnt;
                pub0_bcd_snap <= pub0_bcd_run;
                pub1_bcd_snap <= pub1_bcd_run;
                ddr_ack <= ~ddr_ack;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 5. PIX_CLK domain aggregation & sequential binary->BCD conversion
    // -------------------------------------------------------------------------
    wire sec_pix, cap_pix, c0_ack_pix, c1_ack_pix, ddr_ack_pix;
    cdc_bit_sync u_sec_pix (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(sec_toggle), .level(sec_pix));
    cdc_bit_sync u_cap_pix (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(cap_toggle), .level(cap_pix));
    cdc_bit_sync u_ack0_pix (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(c0_ack), .level(c0_ack_pix));
    cdc_bit_sync u_ack1_pix (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(c1_ack), .level(c1_ack_pix));
    cdc_bit_sync u_ackd_pix (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(ddr_ack), .level(ddr_ack_pix));

    wire st_storage_cfg;
    cdc_bit_sync u_st_c0 (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(cam0_configured), .level(st_cam0_cfg));
    cdc_bit_sync u_st_c1 (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(cam1_configured), .level(st_cam1_cfg));
    cdc_bit_sync u_st_ddr (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(storage_cfg), .level(st_storage_cfg));
    cdc_bit_sync u_st_flt (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(ddr_fault), .level(st_fault));
    cdc_bit_sync u_st_tx (.clk(pix_clk), .reset_n(pix_rst_n), .async_level(tx_ready), .level(st_tx_ready));
    assign st_ddr_ok = st_storage_cfg && !st_fault;

    reg sec_pix_d, cap_pix_d, vsync_d;
    reg c0_ack_prev, c1_ack_prev, ddr_ack_prev;
    reg [31:0] dist0_prev, dist1_prev, vsync_cnt, vsync_prev;
    reg [9:0] miss0_cnt, miss1_cnt;

    // Raw binary values latched once/sec in pix_clk, converted sequentially (10 cycles each)
    reg [9:0] raw_val [0:13];
    reg [3:0] conv_idx;
    reg [3:0] conv_bit;
    reg       conv_active;
    reg [9:0] conv_shift;
    reg [11:0] conv_bcd;

    function [3:0] dabble;
        input [3:0] n;
        begin
            dabble = (n >= 4'd5) ? (n + 4'd3) : n;
        end
    endfunction

    wire [11:0] bcd_adj = {dabble(conv_bcd[11:8]), dabble(conv_bcd[7:4]), dabble(conv_bcd[3:0])};
    wire [11:0] bcd_next = {bcd_adj[10:0], conv_shift[9]};

    integer k;
    always @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            sec_pix_d <= 1'b0;
            cap_pix_d <= 1'b0;
            vsync_d <= 1'b0;
            c0_ack_prev <= 1'b0;
            c1_ack_prev <= 1'b0;
            ddr_ack_prev <= 1'b0;
            dist0_prev <= 32'd0;
            dist1_prev <= 32'd0;
            vsync_cnt <= 32'd0;
            vsync_prev <= 32'd0;
            miss0_cnt <= 10'd0;
            miss1_cnt <= 10'd0;
            for (k = 0; k < 14; k = k + 1) raw_val[k] <= 10'd0;
            conv_idx <= 4'd0;
            conv_bit <= 4'd0;
            conv_active <= 1'b0;
            conv_shift <= 10'd0;
            conv_bcd <= 12'd0;
            cam0_cap_fps_bcd <= 8'd0;
            cam0_ddr_fps_bcd <= 8'd0;
            cam0_disp_fps_bcd <= 8'd0;
            cam1_cap_fps_bcd <= 8'd0;
            cam1_ddr_fps_bcd <= 8'd0;
            cam1_disp_fps_bcd <= 8'd0;
            hdmi_fps_bcd <= 8'd0;
            cam0_bad_bcd <= 12'd0;
            cam1_bad_bcd <= 12'd0;
            cam0_inc_bcd <= 12'd0;
            cam1_inc_bcd <= 12'd0;
            cam0_miss_bcd <= 12'd0;
            cam1_miss_bcd <= 12'd0;
            drop_bcd <= 12'd0;
            cam0_pub_bcd <= 24'd0;
            cam1_pub_bcd <= 24'd0;
            uptime_hhmmss_bcd <= 24'd0;
            st_cam0_alive <= 1'b0;
            st_cam1_alive <= 1'b0;
        end else begin
            vsync_d <= vsync_in;
            if (vsync_in && !vsync_d) vsync_cnt <= vsync_cnt + 32'd1;
            if (missing_line[0] && miss0_cnt < 10'd999) miss0_cnt <= miss0_cnt + 10'd1;
            if (missing_line[1] && miss1_cnt < 10'd999) miss1_cnt <= miss1_cnt + 10'd1;

            sec_pix_d <= sec_pix;
            if (sec_pix != sec_pix_d) begin
                raw_val[2]  <= {3'd0, clamp99(disp_distinct[31:0]  - dist0_prev)};
                raw_val[5]  <= {3'd0, clamp99(disp_distinct[63:32] - dist1_prev)};
                raw_val[6]  <= {3'd0, clamp99(vsync_cnt - vsync_prev)};
                dist0_prev  <= disp_distinct[31:0];
                dist1_prev  <= disp_distinct[63:32];
                vsync_prev  <= vsync_cnt;
                raw_val[9]  <= clamp999(disp_incomplete[31:0]);
                raw_val[10] <= clamp999(disp_incomplete[63:32]);
                raw_val[11] <= miss0_cnt;
                raw_val[12] <= miss1_cnt;
            end

            // Half a second after sec_toggle, all external snapshots have been static for ~500 ms.
            cap_pix_d <= cap_pix;
            if (cap_pix != cap_pix_d) begin
                st_cam0_alive <= (c0_ack_pix != c0_ack_prev);
                st_cam1_alive <= (c1_ack_pix != c1_ack_prev);
                raw_val[0]  <= (c0_ack_pix != c0_ack_prev) ? {3'd0, c0_cap_fps_snap} : 10'd0;
                raw_val[7]  <= (c0_ack_pix != c0_ack_prev) ? c0_bad_snap : raw_val[7];
                raw_val[3]  <= (c1_ack_pix != c1_ack_prev) ? {3'd0, c1_cap_fps_snap} : 10'd0;
                raw_val[8]  <= (c1_ack_pix != c1_ack_prev) ? c1_bad_snap : raw_val[8];
                raw_val[1]  <= (ddr_ack_pix != ddr_ack_prev) ? {3'd0, ddr_fps0_snap} : 10'd0;
                raw_val[4]  <= (ddr_ack_pix != ddr_ack_prev) ? {3'd0, ddr_fps1_snap} : 10'd0;
                raw_val[13] <= (ddr_ack_pix != ddr_ack_prev) ? ddr_drop_snap : raw_val[13];
                if (ddr_ack_pix != ddr_ack_prev) begin
                    cam0_pub_bcd <= pub0_bcd_snap;
                    cam1_pub_bcd <= pub1_bcd_snap;
                end
                uptime_hhmmss_bcd <= {u_h1, u_h0, u_m1, u_m0, u_s1, u_s0};
                c0_ack_prev  <= c0_ack_pix;
                c1_ack_prev  <= c1_ack_pix;
                ddr_ack_prev <= ddr_ack_pix;

                // Kick off sequential 14x10-cycle Double-Dabble conversion (140 cycles = <1 us!)
                conv_active <= 1'b1;
                conv_idx <= 4'd0;
                conv_bit <= 4'd0;
                conv_bcd <= 12'd0;
                conv_shift <= (c0_ack_pix != c0_ack_prev) ? {3'd0, c0_cap_fps_snap} : 10'd0;
            end else if (conv_active) begin
                conv_bcd <= bcd_next;
                conv_shift <= {conv_shift[8:0], 1'b0};
                if (conv_bit == 4'd9) begin
                    case (conv_idx)
                        4'd0:  cam0_cap_fps_bcd  <= bcd_next[7:0];
                        4'd1:  cam0_ddr_fps_bcd  <= bcd_next[7:0];
                        4'd2:  cam0_disp_fps_bcd <= bcd_next[7:0];
                        4'd3:  cam1_cap_fps_bcd  <= bcd_next[7:0];
                        4'd4:  cam1_ddr_fps_bcd  <= bcd_next[7:0];
                        4'd5:  cam1_disp_fps_bcd <= bcd_next[7:0];
                        4'd6:  hdmi_fps_bcd      <= bcd_next[7:0];
                        4'd7:  cam0_bad_bcd      <= bcd_next;
                        4'd8:  cam1_bad_bcd      <= bcd_next;
                        4'd9:  cam0_inc_bcd      <= bcd_next;
                        4'd10: cam1_inc_bcd      <= bcd_next;
                        4'd11: cam0_miss_bcd     <= bcd_next;
                        4'd12: cam1_miss_bcd     <= bcd_next;
                        4'd13: drop_bcd          <= bcd_next;
                        default: ;
                    endcase
                    if (conv_idx == 4'd13) begin
                        conv_active <= 1'b0;
                    end else begin
                        conv_idx <= conv_idx + 4'd1;
                        conv_bit <= 4'd0;
                        conv_bcd <= 12'd0;
                        conv_shift <= raw_val[conv_idx + 4'd1];
                    end
                end else begin
                    conv_bit <= conv_bit + 4'd1;
                end
            end
        end
    end
endmodule
