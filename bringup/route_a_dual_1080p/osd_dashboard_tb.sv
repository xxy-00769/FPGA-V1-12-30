`timescale 1ns/1ps

// Self-checking testbench for osd_telemetry + osd_dashboard (full 1920x1080 scan).
// Verifies:
//   1. Exact 1-Hz multi-domain FPS / error / 6-digit BCD publish / HH:MM:SS uptime capture
//   2. 100% bit-exact pass-through on every pixel of CAM0 (1280x720) & CAM1 (640x360)
//   3. Zero overlap between 2-px top accent borders and vertically centered card headers
//   4. Non-zero rendered glyphs across all 4 cards (headers, 32x32 big FPS, details, banner)
//   5. CAM0 EV "-0.5" vs CAM1 EV " 0.0" distinction
//   6. Stopped-PCLK detection dropping CAM1 CAP FPS to 00 & alive=0, plus FAULT status
module osd_dashboard_tb;
    reg sys_clk = 0;
    reg cam0_pclk = 0;
    reg cam1_pclk = 0;
    reg cam1_pclk_en = 1;
    reg ddr_clk = 0;
    reg pix_clk = 0;

    always #10    sys_clk   = ~sys_clk;                         // 50.00 MHz
    always #6     cam0_pclk = ~cam0_pclk;                       // 83.33 MHz
    always #6.5   if (cam1_pclk_en) cam1_pclk = ~cam1_pclk;     // 76.92 MHz (gatable)
    always #5     ddr_clk   = ~ddr_clk;                         // 100.0 MHz
    always #3.368 pix_clk   = ~pix_clk;                         // 148.45 MHz

    reg sys_reset_n = 0;
    reg cam0_rst_n = 0, cam1_rst_n = 0, ddr_rst_n = 0, pix_rst_n = 0;

    reg [31:0] cam0_cap_good = 0, cam0_cap_bad = 0;
    reg [31:0] cam1_cap_good = 0, cam1_cap_bad = 0;
    reg [31:0] cam0_pub_cnt = 0, cam1_pub_cnt = 0;
    reg [1:0]  start_dropped = 0;
    reg        ddr_fault = 0;
    reg        storage_cfg = 1;
    reg        vsync_in = 0;
    reg [63:0] disp_distinct = 0, disp_incomplete = 0;
    reg [1:0]  missing_line = 0;
    reg        cam0_configured = 1, cam1_configured = 1, tx_ready = 1;

    wire [7:0]  c0_cap_fps, c0_ddr_fps, c0_disp_fps;
    wire [7:0]  c1_cap_fps, c1_ddr_fps, c1_disp_fps, hdmi_fps;
    wire [11:0] c0_bad, c1_bad, c0_inc, c1_inc, c0_miss, c1_miss, drop_bcd;
    wire [23:0] c0_pub, c1_pub, uptime_bcd;
    wire        st_c0_cfg, st_c1_cfg, st_ddr_ok, st_fault, st_tx, st_c0_alive, st_c1_alive;

    osd_telemetry #(.SEC_CYCLES(200)) u_tel (
        .sys_clk(sys_clk), .sys_reset_n(sys_reset_n),
        .cam0_pclk(cam0_pclk), .cam0_pclk_rst_n(cam0_rst_n),
        .cam0_cap_good(cam0_cap_good), .cam0_cap_bad(cam0_cap_bad),
        .cam1_pclk(cam1_pclk), .cam1_pclk_rst_n(cam1_rst_n),
        .cam1_cap_good(cam1_cap_good), .cam1_cap_bad(cam1_cap_bad),
        .ddr_clk(ddr_clk), .ddr_rst_n(ddr_rst_n),
        .cam0_pub_cnt(cam0_pub_cnt), .cam1_pub_cnt(cam1_pub_cnt),
        .start_dropped(start_dropped), .ddr_fault(ddr_fault), .storage_cfg(storage_cfg),
        .pix_clk(pix_clk), .pix_rst_n(pix_rst_n),
        .vsync_in(vsync_in), .disp_distinct(disp_distinct),
        .disp_incomplete(disp_incomplete), .missing_line(missing_line),
        .cam0_configured(cam0_configured), .cam1_configured(cam1_configured),
        .tx_ready(tx_ready),
        .cam0_cap_fps_bcd(c0_cap_fps), .cam0_ddr_fps_bcd(c0_ddr_fps),
        .cam0_disp_fps_bcd(c0_disp_fps), .cam1_cap_fps_bcd(c1_cap_fps),
        .cam1_ddr_fps_bcd(c1_ddr_fps), .cam1_disp_fps_bcd(c1_disp_fps),
        .hdmi_fps_bcd(hdmi_fps),
        .cam0_bad_bcd(c0_bad), .cam1_bad_bcd(c1_bad),
        .cam0_inc_bcd(c0_inc), .cam1_inc_bcd(c1_inc),
        .cam0_miss_bcd(c0_miss), .cam1_miss_bcd(c1_miss),
        .drop_bcd(drop_bcd),
        .cam0_pub_bcd(c0_pub), .cam1_pub_bcd(c1_pub),
        .uptime_hhmmss_bcd(uptime_bcd),
        .st_cam0_cfg(st_c0_cfg), .st_cam1_cfg(st_c1_cfg),
        .st_ddr_ok(st_ddr_ok), .st_fault(st_fault),
        .st_tx_ready(st_tx), .st_cam0_alive(st_c0_alive), .st_cam1_alive(st_c1_alive)
    );

    reg        in_de = 0, in_hsync = 0, in_vsync = 0;
    reg [23:0] in_rgb = 0;
    wire       out_de, out_hsync, out_vsync;
    wire [23:0] out_rgb;

    osd_dashboard #(.ENABLE_OSD(1), .CAM0_EV_TRIM(1)) u_osd (
        .pix_clk(pix_clk), .pix_rst_n(pix_rst_n),
        .in_de(in_de), .in_hsync(in_hsync), .in_vsync(in_vsync), .in_rgb(in_rgb),
        .cam0_cap_fps_bcd(c0_cap_fps), .cam0_ddr_fps_bcd(c0_ddr_fps),
        .cam0_disp_fps_bcd(c0_disp_fps), .cam1_cap_fps_bcd(c1_cap_fps),
        .cam1_ddr_fps_bcd(c1_ddr_fps), .cam1_disp_fps_bcd(c1_disp_fps),
        .hdmi_fps_bcd(hdmi_fps),
        .cam0_bad_bcd(c0_bad), .cam1_bad_bcd(c1_bad),
        .cam0_inc_bcd(c0_inc), .cam1_inc_bcd(c1_inc),
        .cam0_miss_bcd(c0_miss), .cam1_miss_bcd(c1_miss),
        .drop_bcd(drop_bcd),
        .cam0_pub_bcd(c0_pub), .cam1_pub_bcd(c1_pub),
        .uptime_hhmmss_bcd(uptime_bcd),
        .st_cam0_cfg(st_c0_cfg), .st_cam1_cfg(st_c1_cfg),
        .st_ddr_ok(st_ddr_ok), .st_fault(st_fault),
        .st_tx_ready(st_tx), .st_cam0_alive(st_c0_alive), .st_cam1_alive(st_c1_alive),
        .isp_mode(3'd0), .isp_split(1'b0), .warn_mode(2'd0),
        .out_de(out_de), .out_hsync(out_hsync), .out_vsync(out_vsync), .out_rgb(out_rgb)
    );

    function [23:0] test_rgb;
        input integer px, py;
        begin
            test_rgb = {px[7:0], py[7:0], (px[3:0] ^ py[3:0]), 4'hA};
        end
    endfunction

    // Monitor output coordinates independently (checks 3-stage pipeline alignment!)
    integer mon_x, mon_y;
    reg mon_de_d;
    integer cam0_ok, cam1_ok, cam_err, blank_err, stripe_err;
    integer c0_hdr_fg, c0_big_fg, c0_det_fg;
    integer c1_hdr_fg, c1_big_fg, c1_det_fg;
    integer c2_hdr_fg, c2_big_fg, c2_det_fg;
    integer c3_hdr_fg, c3_st_fg, c3_warn_fg;
    integer c0_ev_minus_px, c1_ev_minus_px;
    reg scan_check_en = 0;

    always @(posedge pix_clk) begin
        if (!scan_check_en) begin
            mon_x <= 0;
            mon_y <= 0;
            mon_de_d <= 0;
        end else begin
            mon_de_d <= out_de;
            if (out_vsync) begin
                mon_x <= 0;
                mon_y <= 0;
            end else if (!out_de) begin
                if (out_rgb !== 24'h000000) blank_err <= blank_err + 1;
                if (mon_de_d) begin
                    mon_x <= 0;
                    mon_y <= mon_y + 1;
                end
            end else begin
                // Active pixel check
                if (mon_x < 1280 && mon_y < 720) begin
                    if (out_rgb !== test_rgb(mon_x, mon_y)) cam_err <= cam_err + 1;
                    else cam0_ok <= cam0_ok + 1;
                end else if (mon_x >= 1280 && mon_x < 1920 && mon_y < 360) begin
                    if (out_rgb !== test_rgb(mon_x, mon_y)) cam_err <= cam_err + 1;
                    else cam1_ok <= cam1_ok + 1;
                end else begin
                    // Verify top 2-px cyan accent stripe on Card 0 is never clipped by text
                    if (mon_y >= 736 && mon_y <= 737 && mon_x >= 16 && mon_x <= 623) begin
                        if (out_rgb !== 24'h38BDF8) stripe_err <= stripe_err + 1;
                    end
                    // Card 0 regions
                    if (mon_x >= 16 && mon_x <= 623) begin
                        if (mon_y >= 744 && mon_y <= 759 && out_rgb != 24'h0B3B4E && out_rgb != 24'h334155)
                            c0_hdr_fg <= c0_hdr_fg + 1;
                        if (mon_y >= 784 && mon_y <= 863 && out_rgb != 24'h0F172A && out_rgb != 24'h334155)
                            c0_big_fg <= c0_big_fg + 1;
                        if (mon_y >= 912 && mon_y <= 1023 && out_rgb != 24'h0F172A && out_rgb != 24'h334155)
                            c0_det_fg <= c0_det_fg + 1;
                        // Row 15 (y=976..991), col 24 (x = 16 + 24*16 = 400..415): '-' sign for -0.5 EV
                        if (mon_y >= 976 && mon_y <= 991 && mon_x >= 400 && mon_x <= 415 && out_rgb == 24'h38BDF8)
                            c0_ev_minus_px <= c0_ev_minus_px + 1;
                    end
                    // Card 1 regions
                    if (mon_x >= 656 && mon_x <= 1263) begin
                        if (mon_y >= 744 && mon_y <= 759 && out_rgb != 24'h162E5C && out_rgb != 24'h334155)
                            c1_hdr_fg <= c1_hdr_fg + 1;
                        if (mon_y >= 784 && mon_y <= 863 && out_rgb != 24'h0F172A && out_rgb != 24'h334155)
                            c1_big_fg <= c1_big_fg + 1;
                        if (mon_y >= 912 && mon_y <= 1023 && out_rgb != 24'h0F172A && out_rgb != 24'h334155)
                            c1_det_fg <= c1_det_fg + 1;
                        // Row 15, col 24 (x = 656 + 24*16 = 1040..1055): space for 0.0 EV
                        if (mon_y >= 976 && mon_y <= 991 && mon_x >= 1040 && mon_x <= 1055 && out_rgb != 24'h0F172A)
                            c1_ev_minus_px <= c1_ev_minus_px + 1;
                    end
                    // Card 2 regions
                    if (mon_x >= 1296 && mon_x <= 1903 && mon_y >= 736 && mon_y <= 1055) begin
                        if (mon_y >= 744 && mon_y <= 759 && out_rgb != 24'h0B3D32 && out_rgb != 24'h334155)
                            c2_hdr_fg <= c2_hdr_fg + 1;
                        if (mon_y >= 784 && mon_y <= 863 && out_rgb != 24'h0F172A && out_rgb != 24'h334155)
                            c2_big_fg <= c2_big_fg + 1;
                        if (mon_y >= 912 && mon_y <= 1023 && out_rgb != 24'h0F172A && out_rgb != 24'h334155)
                            c2_det_fg <= c2_det_fg + 1;
                    end
                    // Card 3 regions
                    if (mon_x >= 1296 && mon_x <= 1903 && mon_y >= 368 && mon_y <= 703) begin
                        if (mon_y >= 376 && mon_y <= 391 && out_rgb != 24'h172A46 && out_rgb != 24'h334155)
                            c3_hdr_fg <= c3_hdr_fg + 1;
                        if (mon_y >= 416 && mon_y <= 591 && out_rgb != 24'h0F172A && out_rgb != 24'h334155)
                            c3_st_fg <= c3_st_fg + 1;
                        if (mon_y >= 632 && mon_y <= 647 && mon_x >= 1330 && mon_x <= 1869 && out_rgb == 24'h22C55E)
                            c3_warn_fg <= c3_warn_fg + 1;
                    end
                end
                mon_x <= mon_x + 1;
            end
        end
    end

    integer i_ddr, i_pix, fx, fy;
    reg [23:0] uptime_before_stop;

    initial begin
        cam0_ok = 0; cam1_ok = 0; cam_err = 0; blank_err = 0; stripe_err = 0;
        c0_hdr_fg = 0; c0_big_fg = 0; c0_det_fg = 0;
        c1_hdr_fg = 0; c1_big_fg = 0; c1_det_fg = 0;
        c2_hdr_fg = 0; c2_big_fg = 0; c2_det_fg = 0;
        c3_hdr_fg = 0; c3_st_fg = 0; c3_warn_fg = 0;
        c0_ev_minus_px = 0; c1_ev_minus_px = 0;

        // Release resets
        #100;
        sys_reset_n = 1; cam0_rst_n = 1; cam1_rst_n = 1; ddr_rst_n = 1; pix_rst_n = 1;
        repeat (10) @(posedge sys_clk);

        // Phase A: Inject exact counts during the first 1-sec window (SEC_CYCLES=200)
        fork
            begin
                @(posedge cam0_pclk);
                cam0_cap_good <= 32'd30;
                cam0_cap_bad  <= 32'd2;
            end
            begin
                @(posedge cam1_pclk);
                cam1_cap_good <= 32'd29;
                cam1_cap_bad  <= 32'd0;
            end
            begin
                // Step DDR publish counts one-by-one so 6-digit BCD mirrors exact totals
                for (i_ddr = 1; i_ddr <= 30; i_ddr = i_ddr + 1) begin
                    @(posedge ddr_clk);
                    cam0_pub_cnt <= i_ddr;
                    if (i_ddr <= 28) cam1_pub_cnt <= i_ddr;
                    start_dropped <= (i_ddr <= 3) ? 2'b01 : 2'b00;
                end
                @(posedge ddr_clk);
                start_dropped <= 2'b00;
            end
            begin
                @(posedge pix_clk);
                disp_distinct   <= {32'd28, 32'd30};
                disp_incomplete <= {32'd4,  32'd1};
                for (i_pix = 0; i_pix < 60; i_pix = i_pix + 1) begin
                    @(posedge pix_clk); vsync_in <= 1'b1;
                    missing_line <= {(i_pix < 7), (i_pix < 5)};
                    @(posedge pix_clk); vsync_in <= 1'b0;
                    missing_line <= 2'b00;
                end
            end
        join

        // Wait past sec_toggle (cycle 200) + cap_toggle (cycle 300) + Double-Dabble (140 pix_clks)
        repeat (340) @(posedge sys_clk);

        if (c0_cap_fps !== 8'h30 || c0_ddr_fps !== 8'h30 || c0_disp_fps !== 8'h30)
            $fatal(1, "CAM0 FPS mismatch: cap=%h ddr=%h disp=%h", c0_cap_fps, c0_ddr_fps, c0_disp_fps);
        if (c1_cap_fps !== 8'h29 || c1_ddr_fps !== 8'h28 || c1_disp_fps !== 8'h28)
            $fatal(1, "CAM1 FPS mismatch: cap=%h ddr=%h disp=%h", c1_cap_fps, c1_ddr_fps, c1_disp_fps);
        if (hdmi_fps !== 8'h60)
            $fatal(1, "HDMI FPS mismatch: got=%h exp=60", hdmi_fps);
        if (c0_bad !== 12'h002 || c1_bad !== 12'h000 ||
            c0_inc !== 12'h001 || c1_inc !== 12'h004 ||
            c0_miss !== 12'h005 || c1_miss !== 12'h007 || drop_bcd !== 12'h003)
            $fatal(1, "Error counters mismatch: bad=%h/%h inc=%h/%h miss=%h/%h drop=%h",
                   c0_bad, c1_bad, c0_inc, c1_inc, c0_miss, c1_miss, drop_bcd);
        if (c0_pub !== 24'h000030 || c1_pub !== 24'h000028)
            $fatal(1, "PUB BCD mismatch: c0=%h c1=%h", c0_pub, c1_pub);
        if (uptime_bcd !== 24'h000001)
            $fatal(1, "Uptime mismatch: got=%h exp=000001", uptime_bcd);
        if (!st_c0_cfg || !st_c1_cfg || !st_ddr_ok || st_fault || !st_tx || !st_c0_alive || !st_c1_alive)
            $fatal(1, "Status bits mismatch");
        $display("TB Phase A PASS: all telemetry BCD & status bits exact!");

        // Phase B: Full 1920x1080 raster scan through 3-stage osd_dashboard
        @(posedge pix_clk);
        in_vsync <= 1'b1; in_de <= 1'b0; in_rgb <= 24'd0;
        repeat (8) @(posedge pix_clk);
        scan_check_en <= 1'b1;
        in_vsync <= 1'b0;
        repeat (8) @(posedge pix_clk);

        for (fy = 0; fy < 1080; fy = fy + 1) begin
            for (fx = 0; fx < 1920; fx = fx + 1) begin
                in_de  <= 1'b1;
                in_rgb <= test_rgb(fx, fy);
                @(posedge pix_clk);
            end
            in_de  <= 1'b0;
            in_rgb <= 24'hFFFFFF; // deliberately non-black during blanking to test blanking gate!
            repeat (8) @(posedge pix_clk);
        end
        repeat (10) @(posedge pix_clk);
        scan_check_en <= 1'b0;

        if (cam_err != 0 || blank_err != 0 || stripe_err != 0)
            $fatal(1, "Raster error: cam_err=%0d blank_err=%0d stripe_err=%0d", cam_err, blank_err, stripe_err);
        if (cam0_ok != 1280 * 720 || cam1_ok != 640 * 360)
            $fatal(1, "Pass-through count mismatch: cam0=%0d cam1=%0d", cam0_ok, cam1_ok);
        if (c0_hdr_fg == 0 || c0_big_fg == 0 || c0_det_fg == 0 ||
            c1_hdr_fg == 0 || c1_big_fg == 0 || c1_det_fg == 0 ||
            c2_hdr_fg == 0 || c2_big_fg == 0 || c2_det_fg == 0 ||
            c3_hdr_fg == 0 || c3_st_fg  == 0 || c3_warn_fg == 0)
            $fatal(1, "Missing OSD glyphs: c0=%0d/%0d/%0d c1=%0d/%0d/%0d c2=%0d/%0d/%0d c3=%0d/%0d/%0d",
                   c0_hdr_fg, c0_big_fg, c0_det_fg,
                   c1_hdr_fg, c1_big_fg, c1_det_fg,
                   c2_hdr_fg, c2_big_fg, c2_det_fg,
                   c3_hdr_fg, c3_st_fg,  c3_warn_fg);
        if (c0_ev_minus_px != 24 || c1_ev_minus_px != 0)
            $fatal(1, "EV trim minus sign check failed: c0=%0d (exp 24) c1=%0d (exp 0)",
                   c0_ev_minus_px, c1_ev_minus_px);
        $display("TB Phase B PASS: 1920x1080 cam0=%0d cam1=%0d stripe_err=0 c0_ev_minus=%0d c3_warn=%0d",
                 cam0_ok, cam1_ok, c0_ev_minus_px, c3_warn_fg);

        // Phase C: Stop CAM1 PCLK and assert ddr_fault; verify alive drops & CAP FPS -> 00
        uptime_before_stop = uptime_bcd;
        cam1_pclk_en = 1'b0;
        ddr_fault = 1'b1;
        repeat (450) @(posedge sys_clk);

        if (st_c1_alive !== 1'b0 || c1_cap_fps !== 8'h00)
            $fatal(1, "Stopped CAM1 not detected: alive=%b fps=%h", st_c1_alive, c1_cap_fps);
        if (st_c0_alive !== 1'b1 || st_fault !== 1'b1 || st_ddr_ok !== 1'b0)
            $fatal(1, "Fault/alive status mismatch: c0_alive=%b fault=%b ddr_ok=%b",
                   st_c0_alive, st_fault, st_ddr_ok);
        if (uptime_bcd <= uptime_before_stop)
            $fatal(1, "Uptime failed to advance: before=%h after=%h", uptime_before_stop, uptime_bcd);
        $display("TB Phase C PASS: stopped CAM1 -> alive=0 fps=00, fault=1 ddr_ok=0, uptime=%h", uptime_bcd);

        $display("PASS osd_dashboard_tb");
        $finish;
    end
endmodule
