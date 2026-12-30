`timescale 1ns/1ps

// Behavioral stub for DDR3_50H native interface + simple SDRAM array for fast
// top-level integration check of cam0_ddr_720p_top (glue, clear/fence, init, DVP->DDR->HDMI).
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

    // Associative-like compact RAM: 2 slots x 1024 beats (handles 256x4 = 64 beats/slot easily)
    reg [255:0] mem [0:2047];
    function [10:0] map_idx;
        input [27:0] native_addr;
        begin
            // Slot 0 = 0x0000000, Slot 1 = 0x0080000 (bit 19 selects slot), beat = native_addr[12:3]
            map_idx = {native_addr[19], native_addr[12:3]};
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

module cam0_ddr_720p_top_tb;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    localparam integer W = 256;
    localparam integer H = 4;
    reg sys_clk = 0;
    reg cmos1_pclk = 0;
    reg cmos1_vsync = 0;
    reg cmos1_href = 0;
    reg [7:0] cmos1_data = 0;
    wire [3:0] status_led;
    wire cmos1_reset, cmos2_reset, rstn_out, iic_tx_scl, pix_clk, vs_out, hs_out, de_out;
    wire [7:0] r_out, g_out, b_out;
    tri1 cmos1_scl, cmos1_sda, iic_tx_sda;

    always #10 sys_clk = ~sys_clk;      // 50 MHz
    always #6  cmos1_pclk = ~cmos1_pclk; // ~83.3 MHz

    // Fake MS7210 I2C responder (ACKs everything and returns 0x5A on read)
    // Minimal check: keep iic_tx_sda pulled up; we verify camera + DDR + HDMI pixel stream.
    ov5640_sccb_model sccb_slave (
        .reset_n(cmos1_reset),
        .scl(cmos1_scl),
        .sda(cmos1_sda),
        .read_count(),
        .write_count()
    );

    cam0_ddr_720p_top #(
        .FRAME_WIDTH(W),
        .FRAME_HEIGHT(H),
        .H_FRONT(16), .H_SYNC(8), .H_BACK(16),
        .V_FRONT(2), .V_SYNC(2), .V_BACK(2),
        .POR_HOLD_CYCLES(16),
        .DDR_RESET_HOLD_CYCLES(16),
        .DDR_CLOCK_TIMEOUT_CYCLES(200),
        .CLEAR_WAIT_CYCLES(8),
        .FENCE_DRAIN_CYCLES(8)
    ) dut (
        .sys_clk(sys_clk),
        .status_led(status_led),
        .cmos1_pclk(cmos1_pclk),
        .cmos1_vsync(cmos1_vsync),
        .cmos1_href(cmos1_href),
        .cmos1_data(cmos1_data),
        .cmos1_scl(cmos1_scl),
        .cmos1_sda(cmos1_sda),
        .cmos1_reset(cmos1_reset),
        .cmos2_reset(cmos2_reset),
        .rstn_out(rstn_out),
        .iic_tx_scl(iic_tx_scl),
        .iic_tx_sda(iic_tx_sda),
        .pix_clk(pix_clk),
        .vs_out(vs_out),
        .hs_out(hs_out),
        .de_out(de_out),
        .r_out(r_out),
        .g_out(g_out),
        .b_out(b_out),
        .mem_rst_n(), .mem_ck(), .mem_ck_n(), .mem_cke(), .mem_cs_n(),
        .mem_ras_n(), .mem_cas_n(), .mem_we_n(), .mem_odt(),
        .mem_a(), .mem_ba(), .mem_dqs(), .mem_dqs_n(), .mem_dq(), .mem_dm()
    );

    // Accelerate startup/init waits for simulation only using defparam is avoided;
    // instead test with real startup? No: 26ms + 200ms in sim takes ~10 seconds in ModelSim,
    // OR we can force cam0_configured in TB or test real TEST_PATTERN + DVP.
    // Wait: let's actually drive real DVP frames once DDR session is active!
    function [15:0] make_rgb565;
        input integer f, x, y;
        reg [4:0] r5, b5;
        reg [5:0] g6;
        begin
            r5 = (f * 7 + x[4:0]) & 5'h1f;
            g6 = (f * 11 + y[2:0] * 5 + x[5:0]) & 6'h3f;
            b5 = (f * 5 + y[4:0] + x[7:3]) & 5'h1f;
            make_rgb565 = {r5, g6, b5};
        end
    endfunction

    task send_dvp_frame;
        input integer f;
        integer y, x;
        reg [15:0] rgb, sensor_word;
        begin
            @(negedge cmos1_pclk);
            cmos1_vsync = 1'b1;
            cmos1_href = 1'b0;
            repeat (8) @(negedge cmos1_pclk);
            cmos1_vsync = 1'b0;
            repeat (16) @(negedge cmos1_pclk);
            for (y = 0; y < H; y = y + 1) begin
                for (x = 0; x < W; x = x + 1) begin
                    rgb = make_rgb565(f, x, y);
                    // OV5640 0x4300=0x60 outputs {B5, G6, R5}; cam0_ddr_capture swaps R/B back.
                    sensor_word = {rgb[4:0], rgb[10:5], rgb[15:11]};
                    cmos1_href = 1'b1;
                    cmos1_data = sensor_word[15:8];
                    @(negedge cmos1_pclk);
                    cmos1_data = sensor_word[7:0];
                    @(negedge cmos1_pclk);
                end
                cmos1_href = 1'b0;
                cmos1_data = 8'h00;
                repeat (24) @(negedge cmos1_pclk);
            end
            repeat (24) @(negedge cmos1_pclk);
        end
    endtask

    integer seen_px, matched_f1, matched_f2, mismatches;
    integer sx, sy;
    reg prev_de, prev_vs;
    reg [15:0] exp_rgb;
    reg [23:0] exp_rgb888;
    reg [23:0] got_rgb888;
    integer checked_frames;

    initial begin
        seen_px = 0;
        matched_f1 = 0;
        matched_f2 = 0;
        mismatches = 0;
        checked_frames = 0;

        // Wait for DDR session active (status_led[2] == 1)
        wait (status_led[2] === 1'b1);
        $display("TB: DDR session active (LED=%b) at t=%0t", status_led, $time);
        if (cmos2_reset !== 1'b0) $fatal(1, "Expected cmos2_reset held low");

        // Force sensor configured after startup reset check to keep simulation fast (~1 ms)
        force dut.cam0_configured = 1'b1;
        repeat (40) @(posedge cmos1_pclk);

        // Send 3 frames so frame 0 closes and publishes, frame 1 closes and publishes
        send_dvp_frame(1);
        send_dvp_frame(2);
        // Closing VSYNC for frame 2
        @(negedge cmos1_pclk);
        cmos1_vsync = 1'b1;
        repeat (8) @(negedge cmos1_pclk);
        cmos1_vsync = 1'b0;

        // Wait for at least 2 complete published frames
        wait (dut.ddr_published_count >= 32'd2);
        $display("TB: Published frames = %0d at t=%0t", dut.ddr_published_count, $time);

        // Capture a full active HDMI frame on rising pix_clk (MS7210 SDR sampling edge)
        @(posedge vs_out);
        @(negedge vs_out);
        for (sy = 0; sy < H; sy = sy + 1) begin
            for (sx = 0; sx < W; sx = sx + 1) begin
                @(posedge pix_clk);
                while (!de_out) @(posedge pix_clk);
                exp_rgb = make_rgb565(2, sx, sy);
                exp_rgb888 = {exp_rgb[15:11], exp_rgb[15:13],
                              exp_rgb[10:5],  exp_rgb[10:9],
                              exp_rgb[4:0],   exp_rgb[4:2]};
                got_rgb888 = {r_out, g_out, b_out};
                if (got_rgb888 !== exp_rgb888) begin
                    if (mismatches < 8)
                        $display("MISMATCH (%0d,%0d): got=%h exp=%h", sx, sy, got_rgb888, exp_rgb888);
                    mismatches = mismatches + 1;
                end else begin
                    matched_f2 = matched_f2 + 1;
                end
            end
        end

        if (mismatches != 0 || matched_f2 != W * H)
            $fatal(1, "Pixel check failed: matched=%0d mismatches=%0d", matched_f2, mismatches);
        if (dut.pipeline_fault !== 1'b0)
            $fatal(1, "Unexpected pipeline fault");
        $display("PASS cam0_ddr_720p_top_tb matched=%0d published=%0d LED=%b",
                 matched_f2, dut.ddr_published_count, status_led);
        $finish;
    end

    initial begin
        #5000000;
        $fatal(1, "TIMEOUT LED=%b pub=%0d fault=%b cfg=%b",
               status_led, dut.ddr_published_count, dut.pipeline_fault, dut.storage_configured);
    end
endmodule
