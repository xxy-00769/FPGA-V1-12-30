`timescale 1ns/1ps

// 4-slot behavioral DDR3_50H stub for end-to-end dual-camera integration testing.
module DDR3_50H #(
    parameter DFI_CLK_PERIOD = 10000,
    parameter MEM_ROW_WIDTH = 15,
    parameter MEM_COLUMN_WIDTH = 10,
    parameter MEM_BANK_WIDTH = 3,
    parameter MEM_DQ_WIDTH = 32,
    parameter MEM_DM_WIDTH = 4,
    parameter MEM_DQS_WIDTH = 4,
    parameter REGION_NUM = 3,
    parameter CTRL_ADDR_WIDTH = 28
) (
    input wire ref_clk,
    input wire resetn,
    output reg ddr_init_done,
    output reg ddrphy_clkin,
    output reg pll_lock,
    input wire [CTRL_ADDR_WIDTH-1:0] axi_awaddr,
    input wire axi_awuser_ap,
    input wire [3:0] axi_awuser_id,
    input wire [3:0] axi_awlen,
    output wire axi_awready,
    input wire axi_awvalid,
    input wire [MEM_DQ_WIDTH*8-1:0] axi_wdata,
    input wire [MEM_DQ_WIDTH-1:0] axi_wstrb,
    output wire axi_wready,
    output wire [3:0] axi_wusero_id,
    output wire axi_wusero_last,
    input wire [CTRL_ADDR_WIDTH-1:0] axi_araddr,
    input wire axi_aruser_ap,
    input wire [3:0] axi_aruser_id,
    input wire [3:0] axi_arlen,
    output wire axi_arready,
    input wire axi_arvalid,
    output reg [8*MEM_DQ_WIDTH-1:0] axi_rdata,
    output reg [3:0] axi_rid,
    output reg axi_rlast,
    output reg axi_rvalid,
    input wire apb_clk, apb_rst_n, apb_sel, apb_enable, apb_write,
    input wire [7:0] apb_addr,
    output wire apb_ready, apb_int,
    input wire [15:0] apb_wdata,
    output wire [15:0] apb_rdata,
    output wire [34*MEM_DQS_WIDTH-1:0] debug_data,
    output wire [13*MEM_DQS_WIDTH-1:0] debug_slice_state,
    output wire [21:0] debug_calib_ctrl,
    output wire [7:0] ck_dly_set_bin, dll_step,
    input wire force_ck_dly_en, force_read_clk_ctrl, ddrphy_gate_update_en, rd_fake_stop,
    input wire [7:0] force_ck_dly_set_bin,
    output wire dll_lock,
    input wire [1:0] init_read_clk_ctrl,
    input wire [3:0] init_slip_step,
    output wire [MEM_DQS_WIDTH-1:0] update_com_val_err_flag,
    output wire mem_rst_n, mem_ck, mem_ck_n, mem_cke, mem_cs_n, mem_ras_n, mem_cas_n, mem_we_n, mem_odt,
    output wire [MEM_ROW_WIDTH-1:0] mem_a,
    output wire [MEM_BANK_WIDTH-1:0] mem_ba,
    inout wire [MEM_DQS_WIDTH-1:0] mem_dqs, mem_dqs_n,
    inout wire [MEM_DQ_WIDTH-1:0] mem_dq,
    output wire [MEM_DM_WIDTH-1:0] mem_dm
);
    assign {apb_ready, apb_int, apb_rdata, debug_data, debug_slice_state, debug_calib_ctrl,
            ck_dly_set_bin, dll_step, dll_lock, update_com_val_err_flag,
            mem_rst_n, mem_ck, mem_ck_n, mem_cke, mem_cs_n, mem_ras_n, mem_cas_n, mem_we_n, mem_odt,
            mem_a, mem_ba, mem_dm} = 0;

    initial ddrphy_clkin = 1'b0;
    always #5 ddrphy_clkin = ~ddrphy_clkin; // 100 MHz

    reg [7:0] boot_cnt;
    always @(posedge ddrphy_clkin or negedge resetn) begin
        if (!resetn) begin
            boot_cnt <= 0;
            pll_lock <= 0;
            ddr_init_done <= 0;
        end else begin
            if (boot_cnt < 8'd20) boot_cnt <= boot_cnt + 1'b1;
            if (boot_cnt >= 8'd5) pll_lock <= 1'b1;
            if (boot_cnt >= 8'd15) ddr_init_done <= 1'b1;
        end
    end

    // 6+ slots x 1024 beats: bits [21:19] select 0x0000000..0x0280000 (slots 0..5).
    reg [255:0] mem [0:8191];
    function [12:0] map_idx;
        input [27:0] native_addr;
        begin
            map_idx = {native_addr[21:19], native_addr[12:3]};
        end
    endfunction

    reg wr_busy, rd_busy;
    reg [27:0] wr_addr, rd_addr;
    reg [3:0] wr_len, wr_beat, wr_id;
    reg [3:0] rd_len, rd_beat, rd_id;
    reg [2:0] rd_wait;

    assign axi_awready = ddr_init_done && !wr_busy && !rd_busy;
    assign axi_arready = ddr_init_done && !wr_busy && !rd_busy && !axi_awvalid;
    assign axi_wready = wr_busy;
    assign axi_wusero_id = wr_id;
    assign axi_wusero_last = wr_busy && (wr_beat == wr_len);

    always @(posedge ddrphy_clkin or negedge resetn) begin
        if (!resetn) begin
            wr_busy <= 0;
            rd_busy <= 0;
            axi_rvalid <= 0;
            axi_rlast <= 0;
            axi_rid <= 0;
            axi_rdata <= 0;
            rd_wait <= 0;
        end else begin
            axi_rvalid <= 0;
            axi_rlast <= 0;
            if (axi_awvalid && axi_awready) begin
                wr_busy <= 1;
                wr_addr <= axi_awaddr;
                wr_len <= axi_awlen;
                wr_id <= axi_awuser_id;
                wr_beat <= 0;
            end else if (wr_busy) begin
                mem[map_idx(wr_addr + {21'd0, wr_beat, 3'b0})] <= axi_wdata;
                if (wr_beat == wr_len) wr_busy <= 0;
                else wr_beat <= wr_beat + 1'b1;
            end

            if (axi_arvalid && axi_arready) begin
                rd_busy <= 1;
                rd_addr <= axi_araddr;
                rd_len <= axi_arlen;
                rd_id <= axi_aruser_id;
                rd_beat <= 0;
                rd_wait <= 3'd3;
            end else if (rd_busy) begin
                if (rd_wait != 0) rd_wait <= rd_wait - 1'b1;
                else begin
                    axi_rvalid <= 1'b1;
                    axi_rid <= rd_id;
                    axi_rdata <= mem[map_idx(rd_addr + {21'd0, rd_beat, 3'b0})];
                    axi_rlast <= (rd_beat == rd_len);
                    if (rd_beat == rd_len) rd_busy <= 0;
                    else rd_beat <= rd_beat + 1'b1;
                end
            end
        end
    end
endmodule

module dual_cam_1080p_top_tb;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    localparam integer W = 256;
    localparam integer H = 4;
    localparam integer H_ACT = 384; // 256 (CAM0) + 128 (CAM1 1/2 width)
    localparam integer V_ACT = 6;   // 4 (CAM0 height) + 2 (bottom reserved black OSD area)

    reg sys_clk = 0;
    reg cmos1_pclk = 0, cmos1_vsync = 0, cmos1_href = 0;
    reg [7:0] cmos1_data = 0;
    reg cmos2_pclk = 0, cmos2_vsync = 0, cmos2_href = 0;
    reg [7:0] cmos2_data = 0;

    wire [3:0] status_led, mode_led;
    reg  [3:0] key_n = 4'b1111;
    wire cmos1_reset, cmos2_reset, rstn_out, iic_tx_scl, pix_clk, vs_out, hs_out, de_out;
    wire [7:0] r_out, g_out, b_out;
    tri1 cmos1_scl, cmos1_sda, cmos2_scl, cmos2_sda, iic_tx_sda;

    always #10  sys_clk = ~sys_clk;       // 50 MHz
    always #6   cmos1_pclk = ~cmos1_pclk; // 83.33 MHz
    always #6.5 cmos2_pclk = ~cmos2_pclk; // 76.92 MHz (asynchronous to CAM0!)

    ov5640_sccb_model #(.SIMPLE_AWB(1), .EV_TRIM(1)) sccb0 (
        .reset_n(cmos1_reset), .scl(cmos1_scl), .sda(cmos1_sda),
        .read_count(), .write_count()
    );
    ov5640_sccb_model #(.SIMPLE_AWB(1), .EV_TRIM(0)) sccb1 (
        .reset_n(cmos2_reset), .scl(cmos2_scl), .sda(cmos2_sda),
        .read_count(), .write_count()
    );

    dual_cam_1080p_top #(
        .FRAME_WIDTH(W),
        .FRAME_HEIGHT(H),
        .H_ACTIVE(H_ACT), .H_FRONT(32), .H_SYNC(16), .H_BACK(32),
        .V_ACTIVE(V_ACT), .V_FRONT(2),  .V_SYNC(2),  .V_BACK(4),
        .POR_HOLD_CYCLES(16),
        .DDR_RESET_HOLD_CYCLES(16),
        .DDR_CLOCK_TIMEOUT_CYCLES(200),
        .CLEAR_WAIT_CYCLES(8),
        .FENCE_DRAIN_CYCLES(8),
        .SIMPLE_AWB(1),
        .CAM0_EV_TRIM(1),
        .CAM1_EV_TRIM(0),
        .ENABLE_OSD(1),
        .OSD_SEC_CYCLES(200),
        .KEY_DEB_CYCLES(8)
    ) dut (
        .sys_clk(sys_clk),
        .key_n(key_n),
        .status_led(status_led),
        .mode_led(mode_led),
        .cmos1_pclk(cmos1_pclk), .cmos1_vsync(cmos1_vsync),
        .cmos1_href(cmos1_href), .cmos1_data(cmos1_data),
        .cmos1_scl(cmos1_scl), .cmos1_sda(cmos1_sda), .cmos1_reset(cmos1_reset),
        .cmos2_pclk(cmos2_pclk), .cmos2_vsync(cmos2_vsync),
        .cmos2_href(cmos2_href), .cmos2_data(cmos2_data),
        .cmos2_scl(cmos2_scl), .cmos2_sda(cmos2_sda), .cmos2_reset(cmos2_reset),
        .rstn_out(rstn_out), .iic_tx_scl(iic_tx_scl), .iic_tx_sda(iic_tx_sda),
        .pix_clk(pix_clk), .vs_out(vs_out), .hs_out(hs_out), .de_out(de_out),
        .r_out(r_out), .g_out(g_out), .b_out(b_out),
        .mem_rst_n(), .mem_ck(), .mem_ck_n(), .mem_cke(), .mem_cs_n(),
        .mem_ras_n(), .mem_cas_n(), .mem_we_n(), .mem_odt(),
        .mem_a(), .mem_ba(), .mem_dqs(), .mem_dqs_n(), .mem_dq(), .mem_dm()
    );

    function [15:0] make_cam_rgb565;
        input integer cam, f, x, y;
        reg [4:0] r5, b5;
        reg [5:0] g6;
        begin
            if (cam == 0) begin
                r5 = (5'd3 + f * 5 + x[4:0]) & 5'h1f;
                g6 = (6'd7 + f * 9 + y[2:0] * 5 + x[5:0]) & 6'h3f;
                b5 = (5'd2 + f * 3 + y[3:0] + x[7:3]) & 5'h1f;
            end else begin
                r5 = (5'd19 + f * 3 + y[2:0] * 3 + x[5:1]) & 5'h1f;
                g6 = (6'd29 + f * 5 + x[6:1]) & 6'h3f;
                b5 = (5'd11 + f * 7 + y[2:0] + x[7:3]) & 5'h1f;
            end
            make_cam_rgb565 = {r5, g6, b5};
        end
    endfunction

    function [23:0] expand_rgb888;
        input [15:0] rgb565;
        begin
            expand_rgb888 = {rgb565[15:11], rgb565[15:13],
                             rgb565[10:5],  rgb565[10:9],
                             rgb565[4:0],   rgb565[4:2]};
        end
    endfunction

    task send_cam0_frame;
        input integer f;
        integer y, x;
        reg [15:0] rgb, sw;
        begin
            // Launch on posedge pclk so falling-edge capture sees a clean half-cycle setup/hold.
            @(posedge cmos1_pclk);
            cmos1_vsync = 1'b1; cmos1_href = 1'b0;
            repeat (8) @(posedge cmos1_pclk);
            cmos1_vsync = 1'b0;
            repeat (16) @(posedge cmos1_pclk);
            for (y = 0; y < H; y = y + 1) begin
                for (x = 0; x < W; x = x + 1) begin
                    rgb = make_cam_rgb565(0, f, x, y);
                    sw = {rgb[4:0], rgb[10:5], rgb[15:11]};
                    cmos1_href = 1'b1; cmos1_data = sw[15:8];
                    @(posedge cmos1_pclk);
                    cmos1_data = sw[7:0];
                    @(posedge cmos1_pclk);
                end
                cmos1_href = 1'b0; cmos1_data = 8'h00;
                repeat (24) @(posedge cmos1_pclk);
            end
            repeat (24) @(posedge cmos1_pclk);
        end
    endtask

    task send_cam1_frame;
        input integer f;
        integer y, x;
        reg [15:0] rgb, sw;
        begin
            @(posedge cmos2_pclk);
            cmos2_vsync = 1'b1; cmos2_href = 1'b0;
            repeat (8) @(posedge cmos2_pclk);
            cmos2_vsync = 1'b0;
            repeat (16) @(posedge cmos2_pclk);
            for (y = 0; y < H; y = y + 1) begin
                for (x = 0; x < W; x = x + 1) begin
                    rgb = make_cam_rgb565(1, f, x, y);
                    sw = {rgb[4:0], rgb[10:5], rgb[15:11]};
                    cmos2_href = 1'b1; cmos2_data = sw[15:8];
                    @(posedge cmos2_pclk);
                    cmos2_data = sw[7:0];
                    @(posedge cmos2_pclk);
                end
                cmos2_href = 1'b0; cmos2_data = 8'h00;
                repeat (24) @(posedge cmos2_pclk);
            end
            repeat (24) @(posedge cmos2_pclk);
        end
    endtask

    integer sx, sy, mismatches, front_ok, rear_ok, black_ok;
    reg [23:0] exp_rgb, got_rgb;

    initial begin
        mismatches = 0;
        front_ok = 0;
        rear_ok = 0;
        black_ok = 0;

        // Wait for DDR 4-slot storage configured & session active
        wait (dut.storage_configured === 1'b1 && dut.session_reset_n === 1'b1);
        $display("TB: DDR 4-slot session active at t=%0t", $time);

        // Accelerate SCCB init wait in top-level video test (SCCB itself is verified by camera_init_tb)
        force dut.cam0_configured = 1'b1;
        force dut.cam1_configured = 1'b1;
        repeat (40) @(posedge cmos1_pclk);

        // Drive both cameras concurrently across 5 consecutive frames (>3 slots -> tests full 3-slot wrap & 0 drops!)
        fork
            begin
                send_cam0_frame(1);
                send_cam0_frame(2);
                send_cam0_frame(3);
                send_cam0_frame(4);
                send_cam0_frame(5);
                @(posedge cmos1_pclk); cmos1_vsync = 1'b1;
                repeat (8) @(posedge cmos1_pclk); cmos1_vsync = 1'b0;
            end
            begin
                send_cam1_frame(1);
                send_cam1_frame(2);
                send_cam1_frame(3);
                send_cam1_frame(4);
                send_cam1_frame(5);
                @(posedge cmos2_pclk); cmos2_vsync = 1'b1;
                repeat (8) @(posedge cmos2_pclk); cmos2_vsync = 1'b0;
            end
        join

        wait (dut.cam0_pub_cnt >= 32'd5 && dut.cam1_pub_cnt >= 32'd5);
        $display("TB: Published cam0=%0d cam1=%0d total=%0d drop_cnt=%0d at t=%0t",
                 dut.cam0_pub_cnt, dut.cam1_pub_cnt, dut.total_pub_cnt, dut.u_telemetry.ddr_drop_cnt, $time);
        if (dut.u_telemetry.ddr_drop_cnt !== 10'd0)
            $fatal(1, "Triple-buffer unexpectedly dropped frames: drop_cnt=%0d", dut.u_telemetry.ddr_drop_cnt);

        // Wait two blanking boundaries so display latches the latest frame 5 for BOTH cameras
        @(posedge vs_out);
        @(negedge vs_out);
        @(posedge vs_out);
        @(negedge vs_out);

        for (sy = 0; sy < V_ACT; sy = sy + 1) begin
            for (sx = 0; sx < H_ACT; sx = sx + 1) begin
                @(posedge pix_clk);
                while (!de_out) @(posedge pix_clk);
                if (sx < W && sy < H)
                    exp_rgb = expand_rgb888(make_cam_rgb565(0, 5, sx, sy));
                else if (sx >= W && sx < W + (W / 2) && sy < (H / 2))
                    exp_rgb = expand_rgb888(make_cam_rgb565(1, 5, (sx - W) * 2, sy * 2));
                else
                    exp_rgb = 24'h000000;

                got_rgb = {r_out, g_out, b_out};
                if (got_rgb !== exp_rgb) begin
                    if (mismatches < 10)
                        $display("MISMATCH (%0d,%0d): got=%h exp=%h", sx, sy, got_rgb, exp_rgb);
                    mismatches = mismatches + 1;
                end else begin
                    if (sx < W && sy < H) front_ok = front_ok + 1;
                    else if (sx >= W && sx < W + (W / 2) && sy < (H / 2)) rear_ok = rear_ok + 1;
                    else black_ok = black_ok + 1;
                end
            end
        end

        if (mismatches != 0 || front_ok != W * H || rear_ok != (W / 2) * (H / 2) ||
            black_ok != (H_ACT * V_ACT - W * H - (W / 2) * (H / 2)))
            $fatal(1, "Pixel check failed: front=%0d rear=%0d black=%0d mismatches=%0d",
                   front_ok, rear_ok, black_ok, mismatches);
        if (dut.pipeline_fault !== 1'b0)
            $fatal(1, "Unexpected pipeline fault");
        $display("PASS dual_cam_1080p_top_tb front=%0d rear=%0d black=%0d cam0_pub=%0d cam1_pub=%0d",
                 front_ok, rear_ok, black_ok, dut.cam0_pub_cnt, dut.cam1_pub_cnt);
        $finish;
    end

    initial begin
        #5000000;
        $fatal(1, "TIMEOUT storage=%b pub0=%0d pub1=%0d fault=%b",
               dut.storage_configured, dut.cam0_pub_cnt, dut.cam1_pub_cnt, dut.pipeline_fault);
    end
endmodule
