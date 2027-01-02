`timescale 1ns/1ps

// Route-A board top for Dual-Camera 1920x1080@60Hz (CAM0 1280x720 top-left +
// CAM1 640x360 top-right + reserved bottom/bottom-right OSD area) through DDR3 to HDMI.
// Reuses the verified S2/S3/S4 production RTL, board-verified r4 Simple AWB OV5640
// profile on both cameras, 05_hdmi_test 148.4375 MHz PLL / MS7210 config, and the
// MES50HP DDR3_50H IP (with controller local 3-stage reset sync in build).
// Note: Route-A pragmatic bringup uses timed post-burst drain fences and official
// DDR PHY clock-group boundaries; not a formal vendor PHY/fence signoff.
module dual_cam_1080p_top #(
    parameter integer FRAME_WIDTH = 1280,
    parameter integer FRAME_HEIGHT = 720,
    parameter integer H_ACTIVE = 1920,
    parameter integer H_FRONT = 88,
    parameter integer H_SYNC = 44,
    parameter integer H_BACK = 148,
    parameter integer V_ACTIVE = 1080,
    parameter integer V_FRONT = 4,
    parameter integer V_SYNC = 5,
    parameter integer V_BACK = 36,
    parameter integer POR_HOLD_CYCLES = 50000,
    parameter integer DDR_RESET_HOLD_CYCLES = 50000,
    parameter integer DDR_CLOCK_TIMEOUT_CYCLES = 50000,
    parameter integer CLEAR_WAIT_CYCLES = 64,
    parameter integer FENCE_DRAIN_CYCLES = 64,
    parameter integer CAM0_ROTATE_180 = 0,
    parameter integer CAM1_ROTATE_180 = 0,
    parameter integer SIMPLE_AWB = 1,
    parameter integer CAM0_EV_TRIM = 1,
    parameter integer CAM1_EV_TRIM = 0,
    parameter integer LIMIT_GAIN = 0,
    parameter integer CAPTURE_ON_NEGEDGE = 1,
    parameter integer ENABLE_OSD = 1,
    parameter integer OSD_SEC_CYCLES = 50000000,
    parameter integer KEY_DEB_CYCLES = 1000000
) (
    input wire sys_clk,
    input wire [3:0] key_n,
    output wire [3:0] status_led,
    output wire [3:0] mode_led,

    // CAM0 / FRONT (cmos1_*, T12 PCLK, right lens -> top-left 1280x720)
    input wire cmos1_pclk,
    input wire cmos1_vsync,
    input wire cmos1_href,
    input wire [7:0] cmos1_data,
    inout wire cmos1_scl,
    inout wire cmos1_sda,
    output wire cmos1_reset,

    // CAM1 / REAR (cmos2_*, W6 PCLK, left lens -> top-right 640x360)
    input wire cmos2_pclk,
    input wire cmos2_vsync,
    input wire cmos2_href,
    input wire [7:0] cmos2_data,
    inout wire cmos2_scl,
    inout wire cmos2_sda,
    output wire cmos2_reset,

    // MS7210 HDMI TX (1920x1080@60Hz RGB888 SDR)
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
    // Six non-overlapping 2 MiB-aligned native 720p frame slots (3-slot triple buffer per camera:
    // each 1280x720 RGB565 frame = 460,800 units = 0x70800; 12 MiB total of 1 GiB DDR3 = 1.17%).
    localparam [27:0] CAM0_SLOT0 = 28'h0000000;
    localparam [27:0] CAM0_SLOT1 = 28'h0080000;
    localparam [27:0] CAM0_SLOT2 = 28'h0100000;
    localparam [27:0] CAM1_SLOT0 = 28'h0180000;
    localparam [27:0] CAM1_SLOT1 = 28'h0200000;
    localparam [27:0] CAM1_SLOT2 = 28'h0280000;

    wire video_pll_lock, cfg_clk, cfg_reset_n, tx_init_over;
    wire warm_por, ctrl_reset_n, sys_reset_n;

    pll_1080p u_pll (
        .clkin1(sys_clk),
        .clkout0(pix_clk),
        .clkout1(cfg_clk),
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

    // Independent CAM0 & CAM1 startup and OV5640 initialization (Simple AWB + LENC off).
    wire cam0_startup_ready, cam0_start_ready, cam0_configured, cam0_init_failed;
    wire cam1_startup_ready, cam1_start_ready, cam1_configured, cam1_init_failed;
    reg cam0_init_issued, cam1_init_issued;

    always @(posedge sys_clk or negedge ctrl_reset_n) begin
        if (!ctrl_reset_n) begin
            cam0_init_issued <= 1'b0;
            cam1_init_issued <= 1'b0;
        end else begin
            if (cam0_start_ready) cam0_init_issued <= 1'b1;
            if (cam1_start_ready) cam1_init_issued <= 1'b1;
        end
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
        .ROTATE_180(CAM0_ROTATE_180),
        .OFFICE_WB(0),
        .LIMIT_GAIN(LIMIT_GAIN),
        .SENSOR_COLOR_BAR(0),
        .RUNTIME_COLOR_BAR(0),
        .SIMPLE_AWB(SIMPLE_AWB),
        .EV_TRIM(CAM0_EV_TRIM)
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

    camera_startup_ctrl u_cam1_startup (
        .clk(sys_clk),
        .reset_n(ctrl_reset_n),
        .power_ready(warm_por),
        .xclk_ready(warm_por),
        .sensor_reset_n(cmos2_reset),
        .startup_ready(cam1_startup_ready),
        .phase()
    );

    camera_ov5640_init #(
        .ROTATE_180(CAM1_ROTATE_180),
        .OFFICE_WB(0),
        .LIMIT_GAIN(LIMIT_GAIN),
        .SENSOR_COLOR_BAR(0),
        .RUNTIME_COLOR_BAR(0),
        .SIMPLE_AWB(SIMPLE_AWB),
        .EV_TRIM(CAM1_EV_TRIM)
    ) u_cam1_init (
        .clk(sys_clk),
        .reset_n(ctrl_reset_n),
        .start(cam1_start_ready && !cam1_init_issued),
        .startup_ready(cam1_startup_ready),
        .start_ready(cam1_start_ready),
        .scl(cmos2_scl),
        .sda(cmos2_sda),
        .busy(),
        .identified(),
        .configured(cam1_configured),
        .failed(cam1_init_failed),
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

    // DDR3 controller & session guard
    wire ddr_clk, ddr_pll_lock, ddr_init_done;
    wire controller_reset_n, session_reset_n;
    wire [27:0] axi_awaddr, axi_araddr;
    wire [3:0] axi_awlen, axi_awuser_id, axi_arlen, axi_aruser_id;
    wire axi_awvalid, axi_awready, axi_wready, axi_wusero_last;
    wire [3:0] axi_wusero_id, axi_rid;
    wire [255:0] axi_wdata, axi_rdata;
    wire [31:0] axi_wstrb;
    wire axi_arvalid, axi_arready, axi_rlast, axi_rvalid;

    // Route-A session clear responder (sys_clk domain)
    wire clear_req_valid;
    wire [31:0] clear_req_ticket;
    reg clear_busy, clear_rsp_valid;
    reg [15:0] clear_cnt;
    reg [31:0] clear_ticket_lat;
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

    reg pipeline_fault;
    ddr_session_guard #(
        .RESET_HOLD_CYCLES(DDR_RESET_HOLD_CYCLES),
        .CLOCK_TIMEOUT_CYCLES(DDR_CLOCK_TIMEOUT_CYCLES),
        .COLD_CONTROLLER_ONLY(0)
    ) u_guard (
        .sys_clk(sys_clk),
        .sys_reset_n(sys_reset_n),
        .ddr_clk(ddr_clk),
        .pll_lock(ddr_pll_lock),
        .init_done(ddr_init_done),
        .fault_ddr(pipeline_fault),
        .restart_sys(1'b0),
        .source_lost_sys(1'b0),
        .controller_reset_n(controller_reset_n),
        .session_reset_n(session_reset_n),
        .transport_ready_sys(),
        .clear_req_valid(clear_req_valid),
        .clear_req_ready(clear_req_ready),
        .clear_req_ticket(clear_req_ticket),
        .clear_rsp_valid(clear_rsp_valid),
        .clear_rsp_cleared(1'b1),
        .clear_rsp_ticket(clear_ticket_lat),
        .clear_rsp_rejected(),
        .last_loss()
    );

    wire ddr_power_n, ddr_session_n, pixel_reset_n, launch_reset_n;
    reset_sync u_ddr_power (.clk(ddr_clk), .async_reset_n(sys_reset_n), .reset_n(ddr_power_n));
    reset_sync u_ddr_session (.clk(ddr_clk), .async_reset_n(session_reset_n), .reset_n(ddr_session_n));
    reset_sync u_pixel_session (.clk(pix_clk), .async_reset_n(session_reset_n), .reset_n(pixel_reset_n));
    // Dedicated low-fanout reset sync right next to HDMI IOL launch registers for clean recovery slack.
    reset_sync u_launch_reset (.clk(pix_clk), .async_reset_n(session_reset_n), .reset_n(launch_reset_n));

    reg previous_live;
    reg [31:0] epoch;
    wire ddr_live = ddr_session_n && previous_live;
    always @(posedge ddr_clk or negedge ddr_power_n) begin
        if (!ddr_power_n) begin
            epoch <= 32'd0;
            previous_live <= 1'b0;
        end else begin
            previous_live <= ddr_session_n;
            if (ddr_session_n && !previous_live) epoch <= epoch + 32'd1;
        end
    end

    // Dual-camera DVP capture into DDR domain (CAM0 on lane 0, CAM1 on lane 1).
    wire storage_configured;
    wire [1:0] cfg_ddr, stream_ready, stream_fault, event_valid, event_ready;
    wire [247:0] event_data;
    wire cam0_pclk_rst_n, cam1_pclk_rst_n;
    wire [31:0] cam0_cap_good, cam0_cap_bad, cam1_cap_good, cam1_cap_bad;

    cdc_bit_sync u_cfg0_ddr (
        .clk(ddr_clk), .reset_n(ddr_session_n), .async_level(cam0_configured), .level(cfg_ddr[0])
    );
    cdc_bit_sync u_cfg1_ddr (
        .clk(ddr_clk), .reset_n(ddr_session_n), .async_level(cam1_configured), .level(cfg_ddr[1])
    );

    cam0_ddr_capture #(
        .FRAME_WIDTH(FRAME_WIDTH),
        .FRAME_HEIGHT(FRAME_HEIGHT),
        .CAPTURE_ON_NEGEDGE(CAPTURE_ON_NEGEDGE)
    ) u_cam0_cap (
        .session_reset_n(session_reset_n),
        .pclk(cmos1_pclk),
        .ddr_clk(ddr_clk),
        .capture_grant(cfg_ddr[0] && storage_configured && ddr_live),
        .dvp_vsync(cmos1_vsync),
        .dvp_href(cmos1_href),
        .dvp_d(cmos1_data),
        .event_valid(event_valid[0]),
        .event_ready(event_ready[0]),
        .event_data(event_data[123:0]),
        .stream_ready(stream_ready[0]),
        .stream_fault(stream_fault[0]),
        .pclk_reset_n(cam0_pclk_rst_n),
        .frame_done(),
        .frame_good(),
        .good_frames(cam0_cap_good),
        .bad_frames(cam0_cap_bad)
    );

    cam0_ddr_capture #(
        .FRAME_WIDTH(FRAME_WIDTH),
        .FRAME_HEIGHT(FRAME_HEIGHT),
        .CAPTURE_ON_NEGEDGE(CAPTURE_ON_NEGEDGE)
    ) u_cam1_cap (
        .session_reset_n(session_reset_n),
        .pclk(cmos2_pclk),
        .ddr_clk(ddr_clk),
        .capture_grant(cfg_ddr[1] && storage_configured && ddr_live),
        .dvp_vsync(cmos2_vsync),
        .dvp_href(cmos2_href),
        .dvp_d(cmos2_data),
        .event_valid(event_valid[1]),
        .event_ready(event_ready[1]),
        .event_data(event_data[247:124]),
        .stream_ready(stream_ready[1]),
        .stream_fault(stream_fault[1]),
        .pclk_reset_n(cam1_pclk_rst_n),
        .frame_done(),
        .frame_good(),
        .good_frames(cam1_cap_good),
        .bad_frames(cam1_cap_bad)
    );

    // Two independent Route-A post-burst write-drain fence responders (one per camera lane, 2-bit slot ID).
    wire [1:0] fence_req_valid, fence_req_complete, fence_req_ready;
    wire [3:0] fence_req_slot, fence_rsp_slot;
    wire [63:0] fence_req_epoch, fence_req_frame_id;
    wire [55:0] fence_req_base;
    wire [1:0] fence_rsp_valid, fence_rsp_quiescent, fence_rsp_visible;
    wire [1:0] fence_rsp_ready;
    wire [63:0] fence_rsp_epoch, fence_rsp_frame_id;

    localparam [1:0] FENCE_IDLE = 2'd0, FENCE_WAIT = 2'd1, FENCE_SEND = 2'd2;
    genvar ch;
    generate for (ch = 0; ch < 2; ch = ch + 1) begin : fence_ch
        reg [1:0] f_state;
        reg [15:0] f_cnt;
        reg [1:0] f_slot;
        reg f_complete;
        reg [31:0] f_epoch, f_frame_id;

        assign fence_req_ready[ch] = ddr_session_n && (f_state == FENCE_IDLE);
        assign fence_rsp_valid[ch] = ddr_session_n && (f_state == FENCE_SEND);
        assign fence_rsp_slot[2*ch +: 2] = f_slot;
        assign fence_rsp_quiescent[ch] = 1'b1;
        assign fence_rsp_visible[ch] = f_complete;
        assign fence_rsp_epoch[32*ch +: 32] = f_epoch;
        assign fence_rsp_frame_id[32*ch +: 32] = f_frame_id;

        always @(posedge ddr_clk or negedge ddr_session_n) begin
            if (!ddr_session_n) begin
                f_state <= FENCE_IDLE;
                f_cnt <= 16'd0;
                f_slot <= 2'd0;
                f_complete <= 1'b0;
                f_epoch <= 32'd0;
                f_frame_id <= 32'd0;
            end else begin
                case (f_state)
                    FENCE_IDLE: if (fence_req_valid[ch] && fence_req_ready[ch]) begin
                        f_slot <= fence_req_slot[2*ch +: 2];
                        f_complete <= fence_req_complete[ch];
                        f_epoch <= fence_req_epoch[32*ch +: 32];
                        f_frame_id <= fence_req_frame_id[32*ch +: 32];
                        f_cnt <= 16'd0;
                        f_state <= FENCE_WAIT;
                    end
                    FENCE_WAIT: begin
                        if (f_cnt >= FENCE_DRAIN_CYCLES - 1) f_state <= FENCE_SEND;
                        else f_cnt <= f_cnt + 16'd1;
                    end
                    FENCE_SEND: if (fence_rsp_valid[ch] && fence_rsp_ready[ch]) begin
                        f_state <= FENCE_IDLE;
                    end
                    default: f_state <= FENCE_IDLE;
                endcase
            end
        end
    end endgenerate

    wire [1:0] lane_fault, start_dropped, missing_line;
    wire shared_fault, scan_fault;
    wire [5:0] published;
    wire core_de, core_hsync, core_vsync;
    wire [23:0] core_rgb;
    wire [63:0] disp_distinct, disp_incomplete;

    always @(posedge ddr_clk or negedge ddr_session_n) begin
        if (!ddr_session_n) pipeline_fault <= 1'b0;
        else if ((|stream_fault) || (|lane_fault) || shared_fault || scan_fault)
            pipeline_fault <= 1'b1;
    end

    reg [31:0] cam0_pub_cnt, cam1_pub_cnt, total_pub_cnt;
    always @(posedge ddr_clk or negedge ddr_session_n) begin
        if (!ddr_session_n) begin
            cam0_pub_cnt <= 32'd0;
            cam1_pub_cnt <= 32'd0;
            total_pub_cnt <= 32'd0;
        end else begin
            if (|published[2:0]) cam0_pub_cnt <= cam0_pub_cnt + published[0] + published[1] + published[2];
            if (|published[5:3]) cam1_pub_cnt <= cam1_pub_cnt + published[3] + published[4] + published[5];
            total_pub_cnt <= total_pub_cnt + published[0] + published[1] + published[2] +
                                             published[3] + published[4] + published[5];
        end
    end

    dual_camera_video_core #(
        .FRAME_WIDTH(FRAME_WIDTH),
        .FRAME_HEIGHT(FRAME_HEIGHT),
        .H_ACTIVE(H_ACTIVE),
        .H_FRONT(H_FRONT),
        .H_SYNC(H_SYNC),
        .H_BACK(H_BACK),
        .V_ACTIVE(V_ACTIVE),
        .V_FRONT(V_FRONT),
        .V_SYNC(V_SYNC),
        .V_BACK(V_BACK),
        .ENABLE_CAM1(1),
        .RETAIN_NATIVE_ON_SESSION_RESET(0),
        .SLOTS_PER_CAM(3),
        .OUTPUT_PIPE(1)
    ) u_core (
        .ddr_clk(ddr_clk),
        .pixel_clk(pix_clk),
        .reset_n(session_reset_n),
        .ddr_ready(ddr_live),
        .transport_reset_n(ddr_power_n),
        .transport_link_ready(1'b0),
        .transport_admit(1'b0),
        .config_valid(ddr_live && !storage_configured),
        .config_ready(),
        .config_bases({CAM1_SLOT2, CAM1_SLOT1, CAM1_SLOT0, CAM0_SLOT2, CAM0_SLOT1, CAM0_SLOT0}),
        .config_rejected(),
        .storage_configured(storage_configured),
        .stream_ready(stream_ready),
        .invalidate(stream_fault),
        .active_epoch({epoch, epoch}),
        .stream_epoch({epoch, epoch}),
        .event_valid(event_valid),
        .event_ready(event_ready),
        .frame_start_ready(),
        .event_data(event_data),
        .fence_req_valid(fence_req_valid),
        .fence_req_slot(fence_req_slot),
        .fence_req_complete(fence_req_complete),
        .fence_req_ready(fence_req_ready),
        .fence_req_epoch(fence_req_epoch),
        .fence_req_frame_id(fence_req_frame_id),
        .fence_req_base(fence_req_base),
        .fence_rsp_valid(fence_rsp_valid),
        .fence_rsp_slot(fence_rsp_slot),
        .fence_rsp_quiescent(fence_rsp_quiescent),
        .fence_rsp_visible(fence_rsp_visible),
        .fence_rsp_ready(fence_rsp_ready),
        .fence_rsp_rejected(),
        .fence_rsp_epoch(fence_rsp_epoch),
        .fence_rsp_frame_id(fence_rsp_frame_id),
        .display_valid(),
        .display_updated(),
        .display_frame_id(),
        .published(published),
        .start_dropped(start_dropped),
        .bad_frame_end(),
        .lane_fault(lane_fault),
        .shared_fault(shared_fault),
        .scan_fault(scan_fault),
        .video_de(core_de),
        .video_hsync(core_hsync),
        .video_vsync(core_vsync),
        .video_camera_valid(),
        .video_rgb888(core_rgb),
        .missing_line(missing_line),
        .presented(),
        .distinct_presented(),
        .incomplete(),
        .presented_count(),
        .distinct_count(disp_distinct),
        .incomplete_count(disp_incomplete),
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

    // Multi-domain 1-Hz telemetry aggregator + 2-stage pipelined 1080p OSD dashboard.
    wire [7:0]  osd_c0_cap_fps, osd_c0_ddr_fps, osd_c0_disp_fps;
    wire [7:0]  osd_c1_cap_fps, osd_c1_ddr_fps, osd_c1_disp_fps, osd_hdmi_fps;
    wire [11:0] osd_c0_bad, osd_c1_bad, osd_c0_inc, osd_c1_inc;
    wire [11:0] osd_c0_miss, osd_c1_miss, osd_drop;
    wire [23:0] osd_c0_pub, osd_c1_pub, osd_uptime;
    wire        osd_st_c0_cfg, osd_st_c1_cfg, osd_st_ddr_ok, osd_st_fault;
    wire        osd_st_tx, osd_st_c0_alive, osd_st_c1_alive;

    osd_telemetry #(.SEC_CYCLES(OSD_SEC_CYCLES)) u_telemetry (
        .sys_clk(sys_clk),
        .sys_reset_n(sys_reset_n),
        .cam0_pclk(cmos1_pclk),
        .cam0_pclk_rst_n(cam0_pclk_rst_n),
        .cam0_cap_good(cam0_cap_good),
        .cam0_cap_bad(cam0_cap_bad),
        .cam1_pclk(cmos2_pclk),
        .cam1_pclk_rst_n(cam1_pclk_rst_n),
        .cam1_cap_good(cam1_cap_good),
        .cam1_cap_bad(cam1_cap_bad),
        .ddr_clk(ddr_clk),
        .ddr_rst_n(ddr_session_n),
        .cam0_pub_cnt(cam0_pub_cnt),
        .cam1_pub_cnt(cam1_pub_cnt),
        .start_dropped(start_dropped),
        .ddr_fault(pipeline_fault),
        .storage_cfg(storage_configured),
        .pix_clk(pix_clk),
        .pix_rst_n(pixel_reset_n),
        .vsync_in(core_vsync),
        .disp_distinct(disp_distinct),
        .disp_incomplete(disp_incomplete),
        .missing_line(missing_line),
        .cam0_configured(cam0_configured),
        .cam1_configured(cam1_configured),
        .tx_ready(tx_init_over),
        .cam0_cap_fps_bcd(osd_c0_cap_fps),
        .cam0_ddr_fps_bcd(osd_c0_ddr_fps),
        .cam0_disp_fps_bcd(osd_c0_disp_fps),
        .cam1_cap_fps_bcd(osd_c1_cap_fps),
        .cam1_ddr_fps_bcd(osd_c1_ddr_fps),
        .cam1_disp_fps_bcd(osd_c1_disp_fps),
        .hdmi_fps_bcd(osd_hdmi_fps),
        .cam0_bad_bcd(osd_c0_bad),
        .cam1_bad_bcd(osd_c1_bad),
        .cam0_inc_bcd(osd_c0_inc),
        .cam1_inc_bcd(osd_c1_inc),
        .cam0_miss_bcd(osd_c0_miss),
        .cam1_miss_bcd(osd_c1_miss),
        .drop_bcd(osd_drop),
        .cam0_pub_bcd(osd_c0_pub),
        .cam1_pub_bcd(osd_c1_pub),
        .uptime_hhmmss_bcd(osd_uptime),
        .st_cam0_cfg(osd_st_c0_cfg),
        .st_cam1_cfg(osd_st_c1_cfg),
        .st_ddr_ok(osd_st_ddr_ok),
        .st_fault(osd_st_fault),
        .st_tx_ready(osd_st_tx),
        .st_cam0_alive(osd_st_c0_alive),
        .st_cam1_alive(osd_st_c1_alive)
    );

    // Step 5: 4-key debouncer -> real-time ISP (RAW/GRAY/GAUSS/SOBEL/EDGE+, FULL/SPLIT)
    //         -> in-video ADAS warning overlay (SAFE/FCW/BSW/RCW) -> 1080p OSD dashboard.
    wire [2:0] key_isp_mode, active_isp_mode;
    wire       key_isp_split, active_isp_split;
    wire [1:0] key_warn_mode, active_warn_mode;
    wire       key_warn_blink, key_ack_led;

    key_ctrl #(
        .DEB_CYCLES(KEY_DEB_CYCLES)
    ) u_keys (
        .sys_clk(sys_clk),
        .sys_reset_n(sys_reset_n),
        .key_n(key_n),
        .isp_mode(key_isp_mode),
        .isp_split(key_isp_split),
        .warn_mode(key_warn_mode),
        .warn_blink(key_warn_blink),
        .key_ack_led(key_ack_led)
    );

    // Zero-logic isolation register between u_core BRAM output mux and u_isp BT.601 adders
    // so 148.4375 MHz closes cleanly without pulling u_core/scanout BRAMs across the die.
    reg        pipe0_de    /* synthesis syn_preserve = 1 */;
    reg        pipe0_hsync /* synthesis syn_preserve = 1 */;
    reg        pipe0_vsync /* synthesis syn_preserve = 1 */;
    reg [23:0] pipe0_rgb   /* synthesis syn_preserve = 1 */;
    always @(posedge pix_clk or negedge pixel_reset_n) begin
        if (!pixel_reset_n) begin
            pipe0_de    <= 1'b0;
            pipe0_hsync <= 1'b0;
            pipe0_vsync <= 1'b0;
            pipe0_rgb   <= 24'd0;
        end else begin
            pipe0_de    <= core_de;
            pipe0_hsync <= core_hsync;
            pipe0_vsync <= core_vsync;
            pipe0_rgb   <= core_rgb;
        end
    end

    wire isp_de, isp_hsync, isp_vsync;
    wire [23:0] isp_rgb;
    video_isp_pipeline u_isp (
        .pix_clk(pix_clk),
        .pix_rst_n(pixel_reset_n),
        .isp_mode_async(key_isp_mode),
        .isp_split_async(key_isp_split),
        .in_de(pipe0_de),
        .in_hsync(pipe0_hsync),
        .in_vsync(pipe0_vsync),
        .in_rgb(pipe0_rgb),
        .active_isp_mode(active_isp_mode),
        .active_isp_split(active_isp_split),
        .out_de(isp_de),
        .out_hsync(isp_hsync),
        .out_vsync(isp_vsync),
        .out_rgb(isp_rgb)
    );

    wire ov_de, ov_hsync, ov_vsync;
    wire [23:0] ov_rgb;
    adas_overlay u_overlay (
        .pix_clk(pix_clk),
        .pix_rst_n(pixel_reset_n),
        .warn_mode_async(key_warn_mode),
        .warn_blink_async(key_warn_blink),
        .in_de(isp_de),
        .in_hsync(isp_hsync),
        .in_vsync(isp_vsync),
        .in_rgb(isp_rgb),
        .active_warn_mode(active_warn_mode),
        .out_de(ov_de),
        .out_hsync(ov_hsync),
        .out_vsync(ov_vsync),
        .out_rgb(ov_rgb)
    );

    wire osd_de, osd_hsync, osd_vsync;
    wire [23:0] osd_rgb;
    osd_dashboard #(.ENABLE_OSD(ENABLE_OSD), .CAM0_EV_TRIM(CAM0_EV_TRIM)) u_osd (
        .pix_clk(pix_clk),
        .pix_rst_n(pixel_reset_n),
        .in_de(ov_de),
        .in_hsync(ov_hsync),
        .in_vsync(ov_vsync),
        .in_rgb(ov_rgb),
        .cam0_cap_fps_bcd(osd_c0_cap_fps),
        .cam0_ddr_fps_bcd(osd_c0_ddr_fps),
        .cam0_disp_fps_bcd(osd_c0_disp_fps),
        .cam1_cap_fps_bcd(osd_c1_cap_fps),
        .cam1_ddr_fps_bcd(osd_c1_ddr_fps),
        .cam1_disp_fps_bcd(osd_c1_disp_fps),
        .hdmi_fps_bcd(osd_hdmi_fps),
        .cam0_bad_bcd(osd_c0_bad),
        .cam1_bad_bcd(osd_c1_bad),
        .cam0_inc_bcd(osd_c0_inc),
        .cam1_inc_bcd(osd_c1_inc),
        .cam0_miss_bcd(osd_c0_miss),
        .cam1_miss_bcd(osd_c1_miss),
        .drop_bcd(osd_drop),
        .cam0_pub_bcd(osd_c0_pub),
        .cam1_pub_bcd(osd_c1_pub),
        .uptime_hhmmss_bcd(osd_uptime),
        .st_cam0_cfg(osd_st_c0_cfg),
        .st_cam1_cfg(osd_st_c1_cfg),
        .st_ddr_ok(osd_st_ddr_ok),
        .st_fault(osd_st_fault),
        .st_tx_ready(osd_st_tx),
        .st_cam0_alive(osd_st_c0_alive),
        .st_cam1_alive(osd_st_c1_alive),
        .isp_mode(active_isp_mode),
        .isp_split(active_isp_split),
        .warn_mode(active_warn_mode),
        .out_de(osd_de),
        .out_hsync(osd_hsync),
        .out_vsync(osd_vsync),
        .out_rgb(osd_rgb)
    );

    // Preserved final posedge stage right next to IOL pad edge before falling-edge hdmi_sdr_launch.
    reg pipe1_de    /* synthesis syn_preserve = 1 */;
    reg pipe1_hsync /* synthesis syn_preserve = 1 */;
    reg pipe1_vsync /* synthesis syn_preserve = 1 */;
    reg [23:0] pipe1_rgb /* synthesis syn_preserve = 1 */;
    always @(posedge pix_clk or negedge launch_reset_n) begin
        if (!launch_reset_n) begin
            pipe1_de <= 1'b0;
            pipe1_hsync <= 1'b0;
            pipe1_vsync <= 1'b0;
            pipe1_rgb <= 24'd0;
        end else begin
            pipe1_de <= osd_de;
            pipe1_hsync <= osd_hsync;
            pipe1_vsync <= osd_vsync;
            pipe1_rgb <= osd_rgb;
        end
    end

    wire [23:0] hdmi_rgb;
    hdmi_sdr_launch u_launch (
        .pixel_clk(pix_clk),
        .pixel_reset_n(launch_reset_n),
        .video_de(pipe1_de),
        .video_hsync(pipe1_hsync),
        .video_vsync(pipe1_vsync),
        .video_rgb(pipe1_rgb),
        .hdmi_de(de_out),
        .hdmi_hsync(hs_out),
        .hdmi_vsync(vs_out),
        .hdmi_rgb(hdmi_rgb)
    );
    assign r_out = hdmi_rgb[23:16];
    assign g_out = hdmi_rgb[15:8];
    assign b_out = hdmi_rgb[7:0];

    // Status LEDs (active high, B2/A2/B3/A3 = LED1..LED4):
    //   LED1 (B2): MS7210 TX initialized AND DDR3 4-slot session active without fault
    //   LED2 (A2): CAM0 (front/right, cmos1) ID + 257 writes + 47 readbacks (Simple AWB + -0.5EV)
    //   LED3 (B3): CAM1 (rear/left,  cmos2) ID + 257 writes + 46 readbacks (Simple AWB + 0.0EV)
    //   LED4 (A3): Combined dual-cam DDR publish heartbeat (~0.94 Hz when both run @ 30 fps)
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
        .clk(sys_clk), .reset_n(sys_reset_n), .async_level(total_pub_cnt[5]), .level(pub_blink_sys)
    );

    assign status_led[0] = tx_ready_sys && session_reset_n && storage_cfg_sys && !fault_sys;
    assign status_led[1] = cam0_configured;
    assign status_led[2] = cam1_configured;
    assign status_led[3] = pub_blink_sys;

    // Extended interactive indicator LEDs (LED5..LED8 = C5/A5/F7/F8, active high):
    //   LED5 (C5): Hardware ISP active (GRAY / GAUSS / SOBEL / EDGE+)
    //   LED6 (A5): Split-screen RAW|ISP comparison active
    //   LED7 (F7): ADAS warning / fault alert (~4 Hz blink when FCW/BSW/RCW or fault)
    //   LED8 (F8): Key-press debounce acknowledge flash (150 ms)
    assign mode_led[0] = (key_isp_mode != 3'd0);
    assign mode_led[1] = key_isp_split;
    assign mode_led[2] = ((key_warn_mode != 2'd0) || fault_sys) && key_warn_blink;
    assign mode_led[3] = key_ack_led;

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
