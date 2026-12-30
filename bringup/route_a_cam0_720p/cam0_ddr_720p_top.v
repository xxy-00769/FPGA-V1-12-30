`timescale 1ns/1ps

// Route-A board top for CAM0 native 1280x720 RGB565 capture through DDR3 to HDMI.
// Reuses the verified S2/S3/S4 production RTL, TEST5 camera/HDMI I/O & init flow,
// and the MES50HP DDR3_50H IP (with controller local 3-stage reset sync in build).
// Note: Route-A pragmatic bringup uses timed post-burst drain fences and official
// DDR PHY clock-group boundaries; not a formal vendor PHY/fence signoff.
module cam0_ddr_720p_top #(
    parameter integer FRAME_WIDTH = 1280,
    parameter integer FRAME_HEIGHT = 720,
    parameter integer H_FRONT = 110,
    parameter integer H_SYNC = 40,
    parameter integer H_BACK = 220,
    parameter integer V_FRONT = 5,
    parameter integer V_SYNC = 5,
    parameter integer V_BACK = 20,
    parameter integer POR_HOLD_CYCLES = 50000,
    parameter integer DDR_RESET_HOLD_CYCLES = 50000,
    parameter integer DDR_CLOCK_TIMEOUT_CYCLES = 50000,
    parameter integer CLEAR_WAIT_CYCLES = 64,
    parameter integer FENCE_DRAIN_CYCLES = 64,
    parameter integer OFFICE_WB = 0,
    parameter integer LIMIT_GAIN = 0,
    parameter integer SENSOR_COLOR_BAR = 0,
    parameter integer SIMPLE_AWB = 0,
    parameter integer TEST_PATTERN = 0
) (
    input wire sys_clk,
    output wire [3:0] status_led,

    // CAM0 / FRONT (cmos1_*, T12 PCLK)
    input wire cmos1_pclk,
    input wire cmos1_vsync,
    input wire cmos1_href,
    input wire [7:0] cmos1_data,
    inout wire cmos1_scl,
    inout wire cmos1_sda,
    output wire cmos1_reset,

    // CAM1 / REAR held safely in reset during Step 2
    output wire cmos2_reset,

    // MS7210 HDMI TX
    output wire rstn_out,
    output wire iic_tx_scl,
    inout wire iic_tx_sda,
    output wire pix_clk,
    output wire vs_out,
    output wire hs_out,
    output wire de_out,
    output wire [7:0] r_out,
    output wire [7:0] g_out,
    output wire [7:0] b_out,

    // DDR3 x32
    output wire mem_rst_n,
    output wire mem_ck,
    output wire mem_ck_n,
    output wire mem_cke,
    output wire mem_cs_n,
    output wire mem_ras_n,
    output wire mem_cas_n,
    output wire mem_we_n,
    output wire mem_odt,
    output wire [14:0] mem_a,
    output wire [2:0] mem_ba,
    inout wire [3:0] mem_dqs,
    inout wire [3:0] mem_dqs_n,
    inout wire [31:0] mem_dq,
    output wire [3:0] mem_dm
);
    // Two non-overlapping 2 MiB-aligned native frame slots (each 720p frame = 460,800 units = 0x70800).
    // Leaves 0x0100000 / 0x0180000 free for CAM1 in Step 3.
    localparam [27:0] SLOT0_BASE = 28'h0000000;
    localparam [27:0] SLOT1_BASE = 28'h0080000;

    wire video_pll_lock, cfg_clk, cfg_reset_n, tx_init_over;
    wire warm_por, ctrl_reset_n, sys_reset_n;

    pll u_pll (
        .clkin1(sys_clk),
        .clkout0(pix_clk),
        .clkout1(cfg_clk),
        .clkout2(),
        .pll_lock(video_pll_lock)
    );

    power_on_reset #(.HOLD_CYCLES(POR_HOLD_CYCLES)) u_warm_por (
        .clk(sys_clk),
        .reset_n(warm_por)
    );

    reset_sync u_ctrl_release (
        .clk(sys_clk),
        .async_reset_n(video_pll_lock),
        .reset_n(ctrl_reset_n)
    );

    reset_sync u_sys_release (
        .clk(sys_clk),
        .async_reset_n(warm_por && video_pll_lock),
        .reset_n(sys_reset_n)
    );

    hdmi720_reset u_tx_reset (
        .cfg_clk(cfg_clk),
        .locked(video_pll_lock),
        .cfg_reset_n(cfg_reset_n),
        .rstn_out(rstn_out)
    );

    hdmi720_tx u_tx (
        .clk(cfg_clk),
        .rst_n(rstn_out),
        .scl(iic_tx_scl),
        .sda(iic_tx_sda),
        .init_over_tx(tx_init_over)
    );

    // CAM1 remains held in reset during CAM0 native 720p bringup.
    assign cmos2_reset = 1'b0;

    // CAM0 startup & OV5640 initialization (identical sequence to verified TEST5).
    wire cam0_startup_ready, cam0_start_ready, cam0_configured, cam0_init_failed;
    reg cam0_init_issued;
    always @(posedge sys_clk or negedge ctrl_reset_n) begin
        if (!ctrl_reset_n) cam0_init_issued <= 1'b0;
        else if (cam0_start_ready) cam0_init_issued <= 1'b1;
    end

    camera_startup_ctrl u_cam0_startup (
        .clk(sys_clk),
        .reset_n(ctrl_reset_n),
        .power_ready(warm_por),
        .xclk_ready(warm_por),
        .sensor_reset_n(cmos1_reset),
        .startup_ready(cam0_startup_ready),
        .phase()
    );

    camera_ov5640_init #(
        .OFFICE_WB(OFFICE_WB),
        .LIMIT_GAIN(LIMIT_GAIN),
        .SENSOR_COLOR_BAR(SENSOR_COLOR_BAR),
        .RUNTIME_COLOR_BAR(0),
        .SIMPLE_AWB(SIMPLE_AWB)
    ) u_cam0_init (
        .clk(sys_clk),
        .reset_n(ctrl_reset_n),
        .start(cam0_start_ready && !cam0_init_issued),
        .startup_ready(cam0_startup_ready),
        .start_ready(cam0_start_ready),
        .scl(cmos1_scl),
        .sda(cmos1_sda),
        .busy(),
        .identified(),
        .configured(cam0_configured),
        .failed(cam0_init_failed),
        .sensor_id(),
        .confirmation_id(),
        .phase(),
        .error_stage(),
        .error_code(),
        .last_register(),
        .expected_value(),
        .observed_value(),
        .compare_mask(),
        .last_nacks(),
        .last_timeout(),
        .runtime_request(1'b0),
        .runtime_bars(1'b0),
        .runtime_ready(),
        .runtime_done()
    );

    // DDR3 controller wires
    wire ddr_clk, ddr_pll_lock, ddr_init_done;
    wire controller_reset_n, session_reset_n;
    wire [27:0] axi_awaddr, axi_araddr;
    wire [3:0] axi_awlen, axi_awuser_id, axi_arlen, axi_aruser_id;
    wire axi_awvalid, axi_awready, axi_wready, axi_wusero_last;
    wire [3:0] axi_wusero_id, axi_rid;
    wire [255:0] axi_wdata, axi_rdata;
    wire [31:0] axi_wstrb;
    wire axi_arvalid, axi_arready, axi_rlast, axi_rvalid;

    // Route-A session clear responder (sys_clk domain): waits CLEAR_WAIT_CYCLES
    // after calibration & clock_seen before acknowledging clean session start.
    wire clear_req_valid;
    wire [31:0] clear_req_ticket;
    reg clear_busy;
    reg [15:0] clear_cnt;
    reg [31:0] clear_ticket_lat;
    reg clear_rsp_valid;
    wire clear_req_ready = !clear_busy && !clear_rsp_valid;

    always @(posedge sys_clk or negedge sys_reset_n) begin
        if (!sys_reset_n) begin
            clear_busy <= 1'b0;
            clear_cnt <= 16'd0;
            clear_ticket_lat <= 32'd0;
            clear_rsp_valid <= 1'b0;
        end else begin
            clear_rsp_valid <= 1'b0;
            if (!controller_reset_n) begin
                clear_busy <= 1'b0;
                clear_cnt <= 16'd0;
            end else if (!clear_busy) begin
                if (clear_req_valid && clear_req_ready) begin
                    clear_busy <= 1'b1;
                    clear_cnt <= 16'd0;
                    clear_ticket_lat <= clear_req_ticket;
                end
            end else begin
                if (clear_cnt >= CLEAR_WAIT_CYCLES - 1) begin
                    clear_busy <= 1'b0;
                    clear_rsp_valid <= 1'b1;
                end else begin
                    clear_cnt <= clear_cnt + 16'd1;
                end
            end
        end
    end

    // Route-A post-burst write-drain fence responder (ddr_clk domain, scoped to session_reset_n).
    // Waits FENCE_DRAIN_CYCLES (default 640 ns @ 100 MHz, ~18x the observed 35.55 ns tail DQS write)
    // after all write bursts of a frame finish before certifying quiescence & visibility.
    wire fence_ddr_rst_n;
    reset_sync u_fence_reset (
        .clk(ddr_clk),
        .async_reset_n(session_reset_n),
        .reset_n(fence_ddr_rst_n)
    );

    wire fence_req_valid, fence_req_slot, fence_req_complete;
    wire [31:0] fence_req_epoch, fence_req_frame_id;
    wire [27:0] fence_req_base;
    wire fence_rsp_ready;
    localparam [1:0] FENCE_IDLE = 2'd0, FENCE_WAIT = 2'd1, FENCE_SEND = 2'd2;
    reg [1:0] fence_state;
    reg [15:0] fence_cnt;
    reg fence_slot_r, fence_complete_r;
    reg [31:0] fence_epoch_r, fence_frame_id_r;

    wire fence_req_ready = fence_ddr_rst_n && (fence_state == FENCE_IDLE);
    wire fence_rsp_valid = fence_ddr_rst_n && (fence_state == FENCE_SEND);

    always @(posedge ddr_clk or negedge fence_ddr_rst_n) begin
        if (!fence_ddr_rst_n) begin
            fence_state <= FENCE_IDLE;
            fence_cnt <= 16'd0;
            fence_slot_r <= 1'b0;
            fence_complete_r <= 1'b0;
            fence_epoch_r <= 32'd0;
            fence_frame_id_r <= 32'd0;
        end else begin
            case (fence_state)
                FENCE_IDLE: if (fence_req_valid && fence_req_ready) begin
                    fence_slot_r <= fence_req_slot;
                    fence_complete_r <= fence_req_complete;
                    fence_epoch_r <= fence_req_epoch;
                    fence_frame_id_r <= fence_req_frame_id;
                    fence_cnt <= 16'd0;
                    fence_state <= FENCE_WAIT;
                end
                FENCE_WAIT: begin
                    if (fence_cnt >= FENCE_DRAIN_CYCLES - 1)
                        fence_state <= FENCE_SEND;
                    else
                        fence_cnt <= fence_cnt + 16'd1;
                end
                FENCE_SEND: if (fence_rsp_valid && fence_rsp_ready) begin
                    fence_state <= FENCE_IDLE;
                end
                default: fence_state <= FENCE_IDLE;
            endcase
        end
    end

    // Optional pattern frame ID generator (used only when TEST_PATTERN = 1)
    wire pattern_start_ready;
    reg [31:0] pattern_frame_id;
    always @(posedge ddr_clk or negedge fence_ddr_rst_n) begin
        if (!fence_ddr_rst_n) pattern_frame_id <= 32'd0;
        else if (TEST_PATTERN && pattern_start_ready)
            pattern_frame_id <= pattern_frame_id + 32'd1;
    end

    wire config_ready, config_rejected, storage_configured, pipeline_fault;
    wire [31:0] ddr_published_count;
    wire [23:0] hdmi_rgb;

    cam0_ddr_video #(
        .FRAME_WIDTH(FRAME_WIDTH),
        .FRAME_HEIGHT(FRAME_HEIGHT),
        .H_FRONT(H_FRONT),
        .H_SYNC(H_SYNC),
        .H_BACK(H_BACK),
        .V_FRONT(V_FRONT),
        .V_SYNC(V_SYNC),
        .V_BACK(V_BACK),
        .RESET_HOLD_CYCLES(DDR_RESET_HOLD_CYCLES),
        .CLOCK_TIMEOUT_CYCLES(DDR_CLOCK_TIMEOUT_CYCLES),
        .CAM0_PCLK_TIMEOUT_CYCLES(0),
        .CAM0_FRAME_TIMEOUT_CYCLES(0),
        .NATIVE_PROGRESS_TIMEOUT_CYCLES(0),
        .TEST_PATTERN(TEST_PATTERN),
        .COLD_CONTROLLER_ONLY(0)
    ) u_video (
        .sys_clk(sys_clk),
        .sys_reset_n(sys_reset_n),
        .ddr_clk(ddr_clk),
        .pixel_clk(pix_clk),
        .pll_lock(ddr_pll_lock),
        .init_done(ddr_init_done),
        .restart_sys(1'b0),
        .controller_reset_n(controller_reset_n),
        .session_reset_n(session_reset_n),
        .clear_req_valid(clear_req_valid),
        .clear_req_ready(clear_req_ready),
        .clear_req_ticket(clear_req_ticket),
        .clear_rsp_valid(clear_rsp_valid),
        .clear_rsp_cleared(1'b1),
        .clear_rsp_ticket(clear_ticket_lat),
        .clear_rsp_rejected(),
        .last_loss(),

        .pclk(cmos1_pclk),
        .sensor_configured(cam0_configured),
        .dvp_vsync(cmos1_vsync),
        .dvp_href(cmos1_href),
        .dvp_d(cmos1_data),
        .pattern_start_valid(TEST_PATTERN != 0),
        .pattern_frame_id(pattern_frame_id),
        .pattern_start_ready(pattern_start_ready),

        .config_valid(!storage_configured),
        .config_bases({SLOT1_BASE, SLOT0_BASE}),
        .config_ready(config_ready),
        .config_rejected(config_rejected),
        .storage_configured(storage_configured),

        .fence_req_valid(fence_req_valid),
        .fence_req_slot(fence_req_slot),
        .fence_req_complete(fence_req_complete),
        .fence_req_ready(fence_req_ready),
        .fence_req_epoch(fence_req_epoch),
        .fence_req_frame_id(fence_req_frame_id),
        .fence_req_base(fence_req_base),
        .fence_rsp_valid(fence_rsp_valid),
        .fence_rsp_slot(fence_slot_r),
        .fence_rsp_quiescent(1'b1),
        .fence_rsp_visible(fence_complete_r),
        .fence_rsp_epoch(fence_epoch_r),
        .fence_rsp_frame_id(fence_frame_id_r),
        .fence_rsp_ready(fence_rsp_ready),
        .fence_rsp_rejected(),

        .camera_pclk_reset_n(),
        .camera_good_count(),
        .camera_bad_count(),
        .session_epoch(),
        .ddr_published_count(ddr_published_count),
        .start_dropped(),
        .bad_frame_end(),
        .pipeline_fault(pipeline_fault),
        .display_presented(),
        .display_distinct(),
        .display_incomplete(),
        .hdmi_de(de_out),
        .hdmi_hsync(hs_out),
        .hdmi_vsync(vs_out),
        .hdmi_rgb(hdmi_rgb),

        .axi_awaddr(axi_awaddr),
        .axi_awlen(axi_awlen),
        .axi_awuser_id(axi_awuser_id),
        .axi_awvalid(axi_awvalid),
        .axi_awready(axi_awready),
        .axi_wdata(axi_wdata),
        .axi_wstrb(axi_wstrb),
        .axi_wready(axi_wready),
        .axi_wusero_id(axi_wusero_id),
        .axi_wusero_last(axi_wusero_last),
        .axi_araddr(axi_araddr),
        .axi_arlen(axi_arlen),
        .axi_aruser_id(axi_aruser_id),
        .axi_arvalid(axi_arvalid),
        .axi_arready(axi_arready),
        .axi_rdata(axi_rdata),
        .axi_rid(axi_rid),
        .axi_rlast(axi_rlast),
        .axi_rvalid(axi_rvalid)
    );

    assign r_out = hdmi_rgb[23:16];
    assign g_out = hdmi_rgb[15:8];
    assign b_out = hdmi_rgb[7:0];

    // Status LEDs (active high, B2/A2/B3/A3 = LED1..LED4):
    //   LED1 (B2): MS7210 HDMI TX init complete
    //   LED2 (A2): CAM0 OV5640 ID + 257 writes + 39 readbacks complete
    //   LED3 (B3): DDR3 session active & slot map configured without fault
    //   LED4 (A3): Blinks (~1 Hz @ 30 fps) as complete 720p frames publish through DDR3
    wire tx_ready_sys, storage_cfg_sys, fault_sys, pub_blink_sys;
    cdc_bit_sync u_led_tx (
        .clk(sys_clk), .reset_n(ctrl_reset_n), .async_level(tx_init_over), .level(tx_ready_sys)
    );
    cdc_bit_sync u_led_cfg (
        .clk(sys_clk), .reset_n(sys_reset_n), .async_level(storage_configured), .level(storage_cfg_sys)
    );
    cdc_bit_sync u_led_fault (
        .clk(sys_clk), .reset_n(sys_reset_n), .async_level(pipeline_fault), .level(fault_sys)
    );
    cdc_bit_sync u_led_pub (
        .clk(sys_clk), .reset_n(sys_reset_n), .async_level(ddr_published_count[4]), .level(pub_blink_sys)
    );

    assign status_led[0] = tx_ready_sys;
    assign status_led[1] = cam0_configured;
    assign status_led[2] = session_reset_n && storage_cfg_sys && !fault_sys;
    assign status_led[3] = pub_blink_sys;

    DDR3_50H u_DDR3_50H (
        .ref_clk(sys_clk),
        .resetn(controller_reset_n),
        .ddr_init_done(ddr_init_done),
        .ddrphy_clkin(ddr_clk),
        .pll_lock(ddr_pll_lock),
        .axi_awaddr(axi_awaddr),
        .axi_awuser_ap(1'b0),
        .axi_awuser_id(axi_awuser_id),
        .axi_awlen(axi_awlen),
        .axi_awready(axi_awready),
        .axi_awvalid(axi_awvalid),
        .axi_wdata(axi_wdata),
        .axi_wstrb(axi_wstrb),
        .axi_wready(axi_wready),
        .axi_wusero_id(axi_wusero_id),
        .axi_wusero_last(axi_wusero_last),
        .axi_araddr(axi_araddr),
        .axi_aruser_ap(1'b0),
        .axi_aruser_id(axi_aruser_id),
        .axi_arlen(axi_arlen),
        .axi_arready(axi_arready),
        .axi_arvalid(axi_arvalid),
        .axi_rdata(axi_rdata),
        .axi_rid(axi_rid),
        .axi_rlast(axi_rlast),
        .axi_rvalid(axi_rvalid),
        .apb_clk(1'b0),
        .apb_rst_n(1'b1),
        .apb_sel(1'b0),
        .apb_enable(1'b0),
        .apb_addr(8'd0),
        .apb_write(1'b0),
        .apb_ready(),
        .apb_wdata(16'd0),
        .apb_rdata(),
        .apb_int(),
        .debug_data(),
        .debug_slice_state(),
        .debug_calib_ctrl(),
        .ck_dly_set_bin(),
        .force_ck_dly_en(1'b0),
        .force_ck_dly_set_bin(8'h05),
        .dll_step(),
        .dll_lock(),
        .init_read_clk_ctrl(2'd0),
        .init_slip_step(4'd0),
        .force_read_clk_ctrl(1'b0),
        .ddrphy_gate_update_en(1'b0),
        .update_com_val_err_flag(),
        .rd_fake_stop(1'b0),
        .mem_rst_n(mem_rst_n),
        .mem_ck(mem_ck),
        .mem_ck_n(mem_ck_n),
        .mem_cke(mem_cke),
        .mem_cs_n(mem_cs_n),
        .mem_ras_n(mem_ras_n),
        .mem_cas_n(mem_cas_n),
        .mem_we_n(mem_we_n),
        .mem_odt(mem_odt),
        .mem_a(mem_a),
        .mem_ba(mem_ba),
        .mem_dqs(mem_dqs),
        .mem_dqs_n(mem_dqs_n),
        .mem_dq(mem_dq),
        .mem_dm(mem_dm)
    );
endmodule
