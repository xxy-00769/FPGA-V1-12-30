`timescale 1ns/1ps

// Internal 720p integration, not a pin-level top. Clock generation, OV5640
// startup/config, MS7210, PHY, and both physical DDR proofs are external.
module cam0_ddr_video #(
    parameter integer FRAME_WIDTH = 1280, FRAME_HEIGHT = 720,
    parameter integer H_FRONT = 110, H_SYNC = 40, H_BACK = 220,
    parameter integer V_FRONT = 5, V_SYNC = 5, V_BACK = 20,
    parameter integer RESET_HOLD_CYCLES = 0, CLOCK_TIMEOUT_CYCLES = 0,
    parameter integer CAM0_PCLK_TIMEOUT_CYCLES = 0, CAM0_FRAME_TIMEOUT_CYCLES = 0,
    parameter integer NATIVE_PROGRESS_TIMEOUT_CYCLES = 0,
    parameter integer TEST_PATTERN = 0,
    parameter integer COLD_CONTROLLER_ONLY = 0
) (
    input wire sys_clk, sys_reset_n, ddr_clk, pixel_clk,
    input wire pll_lock, init_done, restart_sys,
    output wire controller_reset_n, session_reset_n,
    output wire clear_req_valid,
    input wire clear_req_ready,
    output wire [31:0] clear_req_ticket,
    input wire clear_rsp_valid, clear_rsp_cleared,
    input wire [31:0] clear_rsp_ticket,
    output wire clear_rsp_rejected,
    output wire [2:0] last_loss,

    input wire pclk, sensor_configured, dvp_vsync, dvp_href,
    input wire [7:0] dvp_d,
    input wire pattern_start_valid,
    input wire [31:0] pattern_frame_id,
    output wire pattern_start_ready,

    // Address configuration and frame fence are DDR-domain handshakes.
    // Fence traffic is scoped to session_reset_n; a provider must discard
    // outstanding proofs on session revocation, not carry them into a new epoch.
    input wire config_valid,
    input wire [55:0] config_bases,
    output wire config_ready, config_rejected, storage_configured,
    output wire fence_req_valid, fence_req_slot, fence_req_complete,
    input wire fence_req_ready,
    output wire [31:0] fence_req_epoch, fence_req_frame_id,
    output wire [27:0] fence_req_base,
    input wire fence_rsp_valid, fence_rsp_slot, fence_rsp_quiescent, fence_rsp_visible,
    input wire [31:0] fence_rsp_epoch, fence_rsp_frame_id,
    output wire fence_rsp_ready, fence_rsp_rejected,

    output wire camera_pclk_reset_n,
    output wire [31:0] camera_good_count, camera_bad_count, // PCLK
    output wire [31:0] session_epoch,                     // DDR clock
    output reg [31:0] ddr_published_count,                 // DDR clock
    output wire start_dropped, bad_frame_end,
    output reg pipeline_fault,                            // DDR clock
    output wire [31:0] display_presented, display_distinct, display_incomplete, // pixel clock
    output wire hdmi_de, hdmi_hsync, hdmi_vsync,
    output wire [23:0] hdmi_rgb,

    output wire [27:0] axi_awaddr,
    output wire [3:0] axi_awlen, axi_awuser_id,
    output wire axi_awvalid,
    input wire axi_awready,
    output wire [255:0] axi_wdata,
    output wire [31:0] axi_wstrb,
    input wire axi_wready,
    input wire [3:0] axi_wusero_id,
    input wire axi_wusero_last,
    output wire [27:0] axi_araddr,
    output wire [3:0] axi_arlen, axi_aruser_id,
    output wire axi_arvalid,
    input wire axi_arready,
    input wire [255:0] axi_rdata,
    input wire [3:0] axi_rid,
    input wire axi_rlast, axi_rvalid
);
    wire source_lost_sys, transport_ready_sys;
    ddr_session_guard #(.RESET_HOLD_CYCLES(RESET_HOLD_CYCLES),
        .CLOCK_TIMEOUT_CYCLES(CLOCK_TIMEOUT_CYCLES), .COLD_CONTROLLER_ONLY(COLD_CONTROLLER_ONLY)
    ) guard (
        .sys_clk(sys_clk), .sys_reset_n(sys_reset_n), .ddr_clk(ddr_clk),
        .pll_lock(pll_lock), .init_done(init_done), .fault_ddr(pipeline_fault),
        .restart_sys(restart_sys), .source_lost_sys(source_lost_sys),
        .controller_reset_n(controller_reset_n),
        .session_reset_n(session_reset_n), .transport_ready_sys(transport_ready_sys),
        .clear_req_valid(clear_req_valid),
        .clear_req_ready(clear_req_ready), .clear_req_ticket(clear_req_ticket),
        .clear_rsp_valid(clear_rsp_valid), .clear_rsp_cleared(clear_rsp_cleared),
        .clear_rsp_ticket(clear_rsp_ticket), .clear_rsp_rejected(clear_rsp_rejected),
        .last_loss(last_loss)
    );
    wire ddr_power_n, ddr_session_n, pixel_reset_n, business_reset_n;
    wire transport_ready_ddr, transport_admit_ddr;
    reset_sync ddr_power (.clk(ddr_clk), .async_reset_n(sys_reset_n), .reset_n(ddr_power_n));
    reset_sync ddr_session (.clk(ddr_clk), .async_reset_n(business_reset_n), .reset_n(ddr_session_n));
    // Assert on raw revocation, but start the SDR launch with the raster.
    reset_sync pixel_session (.clk(pixel_clk),
        .async_reset_n(session_reset_n && business_reset_n), .reset_n(pixel_reset_n));
    generate if (COLD_CONTROLLER_ONLY) begin : cold_isolation
        // Keep the business-to-transport handoff local to DDR even when sys
        // revokes it with DDR stopped. HDMI blanks from the raw session reset.
        cdc_bit_sync grant_to_ddr (.clk(ddr_clk), .reset_n(ddr_power_n),
            .async_level(session_reset_n), .level(business_reset_n));
        // Close admission before a stopped DDR clock resumes. This does not
        // gate already offered addresses or an accepted command's data beats.
        reset_sync transport_admission (.clk(ddr_clk),
            .async_reset_n(session_reset_n), .reset_n(transport_admit_ddr));
        reset_sync transport_release (.clk(ddr_clk),
            .async_reset_n(transport_ready_sys), .reset_n(transport_ready_ddr));
    end else begin : modeled_restart
        assign business_reset_n = session_reset_n;
        assign transport_ready_ddr = 1'b0;
        assign transport_admit_ddr = 1'b0;
    end endgenerate

    // Local generation: the proof ticket stays in sys_clk; never sample its
    // 32 bits in DDR. Release provides clock edges with ddr_session_n still low
    // even if DDR was stopped throughout the invalidation.
    reg previous_live;
    reg [31:0] epoch;
    wire ddr_live = ddr_session_n && previous_live;
    always @(posedge ddr_clk or negedge ddr_power_n) begin
        if (!ddr_power_n) begin
            epoch <= 0;
            previous_live <= 0;
        end else begin
            previous_live <= ddr_session_n;
            if (ddr_session_n && !previous_live) epoch <= epoch + 1'b1;
        end
    end
    assign session_epoch = epoch;

    wire stream_ready, stream_fault, event_valid, start_ready;
    wire [1:0] event_ready;
    wire [123:0] event_data;
    generate if (TEST_PATTERN) begin : pattern_input
        ddr_test_pattern_source #(.FRAME_WIDTH(FRAME_WIDTH), .FRAME_HEIGHT(FRAME_HEIGHT)) source (
            .clk(ddr_clk), .reset_n(ddr_session_n), .start_valid(pattern_start_valid),
            .start_ready(pattern_start_ready), .sink_start_ready(start_ready),
            .start_frame_id(pattern_frame_id), .event_valid(event_valid),
            .event_ready(event_ready[0]), .event_data(event_data)
        );
        assign {stream_fault, camera_pclk_reset_n, camera_good_count, camera_bad_count} = 0;
        assign stream_ready = ddr_live;
        assign source_lost_sys = 1'b0;
    end else begin : camera_input
        localparam MONITOR = CAM0_PCLK_TIMEOUT_CYCLES > 0 && CAM0_FRAME_TIMEOUT_CYCLES > 0;
        localparam CAPTURE_ALLOWED = MONITOR ||
            (CAM0_PCLK_TIMEOUT_CYCLES == 0 && CAM0_FRAME_TIMEOUT_CYCLES == 0);
        wire configured_ddr, frame_done, frame_good;
        cdc_bit_sync configured_status (.clk(ddr_clk), .reset_n(ddr_session_n),
            .async_level(sensor_configured), .level(configured_ddr));
        cam0_ddr_capture #(.FRAME_WIDTH(FRAME_WIDTH), .FRAME_HEIGHT(FRAME_HEIGHT)) capture (
            .session_reset_n(business_reset_n), .pclk(pclk), .ddr_clk(ddr_clk),
            .capture_grant(CAPTURE_ALLOWED && configured_ddr && storage_configured && ddr_live),
            .dvp_vsync(dvp_vsync), .dvp_href(dvp_href), .dvp_d(dvp_d),
            .event_valid(event_valid), .event_ready(event_ready[0]), .event_data(event_data),
            .stream_ready(stream_ready), .stream_fault(stream_fault),
            .pclk_reset_n(camera_pclk_reset_n), .frame_done(frame_done), .frame_good(frame_good),
            .good_frames(camera_good_count), .bad_frames(camera_bad_count)
        );
        assign pattern_start_ready = 0;

        if (MONITOR) begin : monitor_camera
            wire monitor_n, configured_sys, storage_sys, pclk_timeout, frame_timeout;
            reg armed;
            reset_sync monitor_reset (.clk(sys_clk), .async_reset_n(session_reset_n), .reset_n(monitor_n));
            cdc_bit_sync sensor_status (.clk(sys_clk), .reset_n(monitor_n),
                .async_level(sensor_configured), .level(configured_sys));
            cdc_bit_sync address_status (.clk(sys_clk), .reset_n(monitor_n),
                .async_level(storage_configured), .level(storage_sys));
            always @(posedge sys_clk or negedge monitor_n) begin
                if (!monitor_n) armed <= 1'b0;
                else if (configured_sys && storage_sys) armed <= 1'b1;
            end
            // Single-camera recovery discards the whole unproved session.
            // Do not use this policy to reset an unrelated camera lane.
            assign source_lost_sys = armed && (!configured_sys || pclk_timeout || frame_timeout);
            camera_stream_watchdog watchdog (
                .ctrl_clk(sys_clk), .reset_n(monitor_n), .monitor_enable(armed),
                .pclk_timeout_cycles(CAM0_PCLK_TIMEOUT_CYCLES),
                .frame_timeout_cycles(CAM0_FRAME_TIMEOUT_CYCLES),
                .pclk(pclk), .frame_done(frame_done), .frame_good(frame_good),
                .budget_error(), .pclk_progress(), .frame_progress(), .pclk_seen(), .frame_seen(),
                .pclk_timeout(pclk_timeout), .frame_timeout(frame_timeout), .stream_healthy(),
                .pclk_timeout_count(), .frame_timeout_count()
            );
        end else begin : monitor_disabled
            assign source_lost_sys = 1'b0;
        end
    end endgenerate

    wire native_stalled;
    generate if (NATIVE_PROGRESS_TIMEOUT_CYCLES > 0) begin : native_progress
        localparam integer AGE_BITS =
            NATIVE_PROGRESS_TIMEOUT_CYCLES > 1 ? $clog2(NATIVE_PROGRESS_TIMEOUT_CYCLES) : 1;
        localparam [AGE_BITS-1:0] LIMIT = NATIVE_PROGRESS_TIMEOUT_CYCLES - 1;
        reg [AGE_BITS-1:0] age;
        reg writing, reading, expired;
        wire aw = axi_awvalid && axi_awready;
        wire ar = axi_arvalid && axi_arready;
        wire w = (writing || aw) && axi_wready;
        wire r = (reading || ar) && axi_rvalid;
        // Observe only bus progress. Announce a fault through the session
        // guard; never withdraw an address or claim that old beats drained.
        always @(posedge ddr_clk or negedge ddr_session_n) begin
            if (!ddr_session_n) begin
                {writing, reading, expired} <= 0;
                age <= 0;
            end else begin
                if (aw) writing <= 1;
                if (w && axi_wusero_last) writing <= 0;
                if (ar) reading <= 1;
                if (r && axi_rlast) reading <= 0;
                if (!expired) begin
                    if (!(axi_awvalid || axi_arvalid || writing || reading) || aw || ar || w || r)
                        age <= 0;
                    else if (age == LIMIT)
                        expired <= 1;
                    else
                        age <= age + 1'b1;
                end
            end
        end
        assign native_stalled = expired;
    end else begin : native_progress_disabled
        assign native_stalled = 1'b0;
    end endgenerate

    wire core_config_ready, shared_fault, scan_fault;
    wire [1:0] start_allowed, dropped, bad, lane_fault, req, req_slot, req_complete;
    wire [1:0] rsp_ready, rsp_rejected;
    wire [3:0] published;
    wire [63:0] req_epoch, req_frame_id, displayed, distinct_count, incomplete;
    wire [55:0] req_base;
    wire video_de, video_hsync, video_vsync;
    wire [23:0] video_rgb;
    assign config_ready = ddr_live && core_config_ready;
    // All producers are in ddr_clk. Hold the fault until session reset so the
    // sys_clk synchronizer sees a registered level, not a combinational merge.
    always @(posedge ddr_clk or negedge ddr_session_n) begin
        if (!ddr_session_n) pipeline_fault <= 1'b0;
        else if (stream_fault || lane_fault[0] || shared_fault || scan_fault || native_stalled)
            pipeline_fault <= 1'b1;
    end
    assign {start_ready, start_dropped, bad_frame_end} = {start_allowed[0], dropped[0], bad[0]};
    // Close the proof interface before a stopped DDR clock resumes, even
    // while the synchronized business reset has not reached the frame store.
    wire fence_open = !COLD_CONTROLLER_ONLY || transport_admit_ddr;
    assign fence_req_valid = fence_open && req[0];
    assign {fence_req_slot, fence_req_complete} = {req_slot[0], req_complete[0]};
    assign fence_req_epoch = req_epoch[31:0];
    assign fence_req_frame_id = req_frame_id[31:0];
    assign fence_req_base = req_base[27:0];
    assign fence_rsp_ready = fence_open && rsp_ready[0];
    assign fence_rsp_rejected = rsp_rejected[0];
    assign display_presented = displayed[31:0];
    assign display_distinct = distinct_count[31:0];
    assign display_incomplete = incomplete[31:0];
    always @(posedge ddr_clk or negedge ddr_session_n) begin
        if (!ddr_session_n) ddr_published_count <= 0;
        else if (fence_open && (|published[1:0]))
            ddr_published_count <= ddr_published_count + published[0] + published[1];
    end

    dual_camera_video_core #(
        .FRAME_WIDTH(FRAME_WIDTH), .FRAME_HEIGHT(FRAME_HEIGHT), .ENABLE_CAM1(0),
        .RETAIN_NATIVE_ON_SESSION_RESET(COLD_CONTROLLER_ONLY),
        .H_ACTIVE(FRAME_WIDTH), .H_FRONT(H_FRONT), .H_SYNC(H_SYNC), .H_BACK(H_BACK),
        .V_ACTIVE(FRAME_HEIGHT), .V_FRONT(V_FRONT), .V_SYNC(V_SYNC), .V_BACK(V_BACK)
    ) core (
        .ddr_clk(ddr_clk), .pixel_clk(pixel_clk), .reset_n(business_reset_n), .ddr_ready(ddr_live),
        .transport_reset_n(ddr_power_n), .transport_link_ready(transport_ready_ddr),
        .transport_admit(transport_admit_ddr),
        .config_valid(ddr_live && config_valid), .config_ready(core_config_ready),
        .config_bases({56'd0, config_bases}), .config_rejected(config_rejected),
        .storage_configured(storage_configured), .stream_ready({1'b0, stream_ready}),
        .invalidate({1'b0, stream_fault}), .active_epoch({32'd0, epoch}), .stream_epoch({32'd0, epoch}),
        .event_valid({1'b0, event_valid}), .event_ready(event_ready),
        .frame_start_ready(start_allowed), .event_data({124'd0, event_data}),
        .fence_req_valid(req), .fence_req_slot(req_slot), .fence_req_complete(req_complete),
        .fence_req_ready({1'b0, fence_open && fence_req_ready}), .fence_req_epoch(req_epoch),
        .fence_req_frame_id(req_frame_id), .fence_req_base(req_base),
        .fence_rsp_valid({1'b0, fence_open && fence_rsp_valid}), .fence_rsp_slot({1'b0, fence_rsp_slot}),
        .fence_rsp_epoch({32'd0, fence_rsp_epoch}), .fence_rsp_frame_id({32'd0, fence_rsp_frame_id}),
        .fence_rsp_quiescent({1'b0, fence_rsp_quiescent}), .fence_rsp_visible({1'b0, fence_rsp_visible}),
        .fence_rsp_ready(rsp_ready), .fence_rsp_rejected(rsp_rejected),
        .display_valid(), .display_updated(), .display_frame_id(), .published(published),
        .start_dropped(dropped), .bad_frame_end(bad), .lane_fault(lane_fault),
        .shared_fault(shared_fault), .scan_fault(scan_fault),
        .video_de(video_de), .video_hsync(video_hsync), .video_vsync(video_vsync),
        .video_camera_valid(), .video_rgb888(video_rgb), .missing_line(),
        .presented(), .distinct_presented(), .incomplete(), .presented_count(displayed),
        .distinct_count(distinct_count), .incomplete_count(incomplete),
        .axi_awaddr(axi_awaddr), .axi_awlen(axi_awlen), .axi_awuser_id(axi_awuser_id),
        .axi_awvalid(axi_awvalid), .axi_awready(axi_awready), .axi_wdata(axi_wdata), .axi_wstrb(axi_wstrb),
        .axi_wready(axi_wready), .axi_wusero_id(axi_wusero_id), .axi_wusero_last(axi_wusero_last),
        .axi_araddr(axi_araddr), .axi_arlen(axi_arlen), .axi_aruser_id(axi_aruser_id),
        .axi_arvalid(axi_arvalid), .axi_arready(axi_arready), .axi_rdata(axi_rdata),
        .axi_rid(axi_rid), .axi_rlast(axi_rlast), .axi_rvalid(axi_rvalid)
    );
    hdmi_sdr_launch launch (
        .pixel_clk(pixel_clk), .pixel_reset_n(pixel_reset_n), .video_de(video_de),
        .video_hsync(video_hsync), .video_vsync(video_vsync), .video_rgb(video_rgb),
        .hdmi_de(hdmi_de), .hdmi_hsync(hdmi_hsync), .hdmi_vsync(hdmi_vsync), .hdmi_rgb(hdmi_rgb)
    );
endmodule
