`timescale 1ns/1ps

// Internal video core. Camera event FIFOs, the hardware write fence, DDR PHY,
// display clock generation, MS7210 initialization and pad constraints are external.
module dual_camera_video_core #(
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
    parameter integer ENABLE_CAM1 = 1,
    parameter integer RETAIN_NATIVE_ON_SESSION_RESET = 0,
    parameter integer SLOTS_PER_CAM = 2,
    parameter integer SLOT_BITS = (SLOTS_PER_CAM > 2) ? 2 : 1,
    parameter integer TOTAL_SLOTS = 2 * SLOTS_PER_CAM,
    parameter integer OUTPUT_PIPE = 0
) (
    input wire ddr_clk, pixel_clk, reset_n, ddr_ready,
    input wire transport_reset_n, transport_link_ready, transport_admit,
    input wire config_valid,
    output wire config_ready,
    input wire [TOTAL_SLOTS*28-1:0] config_bases,
    output wire config_rejected, storage_configured,
    input wire [1:0] stream_ready, invalidate, event_valid,
    input wire [63:0] active_epoch, stream_epoch,
    output wire [1:0] event_ready, frame_start_ready,
    input wire [247:0] event_data,

    output wire [1:0] fence_req_valid, fence_req_complete,
    output wire [2*SLOT_BITS-1:0] fence_req_slot,
    input wire [1:0] fence_req_ready,
    output wire [63:0] fence_req_epoch, fence_req_frame_id,
    output wire [55:0] fence_req_base,
    input wire [1:0] fence_rsp_valid, fence_rsp_quiescent, fence_rsp_visible,
    input wire [2*SLOT_BITS-1:0] fence_rsp_slot,
    output wire [1:0] fence_rsp_ready, fence_rsp_rejected,
    input wire [63:0] fence_rsp_epoch, fence_rsp_frame_id,

    output wire [1:0] display_valid, display_updated,
    output wire [63:0] display_frame_id,
    output wire [TOTAL_SLOTS-1:0] published,
    output wire [1:0] start_dropped, bad_frame_end, lane_fault,
    output wire shared_fault, scan_fault,

    output wire video_de, video_hsync, video_vsync, video_camera_valid,
    output wire [23:0] video_rgb888,
    output wire [1:0] missing_line,
    output wire [1:0] presented, distinct_presented, incomplete,
    output wire [63:0] presented_count, distinct_count, incomplete_count,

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
    localparam integer DISPLAY_WIDTH = FRAME_WIDTH + (ENABLE_CAM1 ? FRAME_WIDTH/2 : 0);
    localparam FITS = H_ACTIVE >= DISPLAY_WIDTH && V_ACTIVE >= FRAME_HEIGHT;
    wire store_reset_n, raster_reset_n;
    reset_sync store_reset (.clk(ddr_clk), .async_reset_n(reset_n), .reset_n(store_reset_n));
    reset_sync raster_reset (.clk(pixel_clk), .async_reset_n(reset_n), .reset_n(raster_reset_n));
    wire [1:0] display_boundary, display_idle;
    wire [2*SLOT_BITS-1:0] display_slot;
    wire [63:0] display_epoch;
    wire [55:0] display_base;
    wire read_cmd_valid, read_cmd_ready, read_cancel, read_valid, read_ready, read_last;
    wire read_result_valid, read_result_ready;
    wire [27:0] read_cmd_addr;
    wire [3:0] read_cmd_len;
    wire [255:0] read_data;
    wire [1:0] read_result_status;

    dual_camera_frame_store #(.FRAME_WIDTH(FRAME_WIDTH), .FRAME_HEIGHT(FRAME_HEIGHT),
        .ENABLE_CAM1(ENABLE_CAM1), .RETAIN_NATIVE_ON_SESSION_RESET(RETAIN_NATIVE_ON_SESSION_RESET),
        .SLOTS_PER_CAM(SLOTS_PER_CAM), .SLOT_BITS(SLOT_BITS), .TOTAL_SLOTS(TOTAL_SLOTS)
    ) store (
        .clk(ddr_clk), .reset_n(store_reset_n), .ddr_ready(ddr_ready), .config_valid(config_valid),
        .transport_reset_n(transport_reset_n), .transport_link_ready(transport_link_ready),
        .transport_admit(transport_admit),
        .config_ready(config_ready), .config_bases(config_bases), .config_rejected(config_rejected),
        .storage_configured(storage_configured), .stream_ready(stream_ready), .invalidate(invalidate),
        .event_valid(event_valid), .active_epoch(active_epoch), .stream_epoch(stream_epoch),
        .event_ready(event_ready), .event_data(event_data), .frame_start_ready(frame_start_ready),
        .fence_req_valid(fence_req_valid),
        .fence_req_slot(fence_req_slot), .fence_req_complete(fence_req_complete),
        .fence_req_ready(fence_req_ready), .fence_req_epoch(fence_req_epoch),
        .fence_req_frame_id(fence_req_frame_id), .fence_req_base(fence_req_base),
        .fence_rsp_valid(fence_rsp_valid), .fence_rsp_slot(fence_rsp_slot),
        .fence_rsp_quiescent(fence_rsp_quiescent), .fence_rsp_visible(fence_rsp_visible),
        .fence_rsp_ready(fence_rsp_ready), .fence_rsp_rejected(fence_rsp_rejected),
        .fence_rsp_epoch(fence_rsp_epoch), .fence_rsp_frame_id(fence_rsp_frame_id),
        .display_boundary(display_boundary), .display_idle(display_idle), .display_owned(),
        .display_valid(display_valid), .display_slot(display_slot), .display_updated(display_updated),
        .display_epoch(display_epoch), .display_frame_id(display_frame_id), .display_native_base(display_base),
        .published(published), .start_dropped(start_dropped), .bad_frame_end(bad_frame_end),
        .lane_fault(lane_fault), .shared_fault(shared_fault),
        .read_cmd_valid(read_cmd_valid), .read_cancel(read_cancel), .read_cmd_ready(read_cmd_ready),
        .read_cmd_addr(read_cmd_addr), .read_cmd_len(read_cmd_len), .read_valid(read_valid),
        .read_last(read_last), .read_ready(read_ready), .read_data(read_data),
        .read_result_valid(read_result_valid), .read_result_ready(read_result_ready),
        .read_result_status(read_result_status), .axi_awaddr(axi_awaddr), .axi_awlen(axi_awlen),
        .axi_awuser_id(axi_awuser_id), .axi_awvalid(axi_awvalid), .axi_awready(axi_awready),
        .axi_wdata(axi_wdata), .axi_wstrb(axi_wstrb), .axi_wready(axi_wready),
        .axi_wusero_id(axi_wusero_id), .axi_wusero_last(axi_wusero_last),
        .axi_araddr(axi_araddr), .axi_arlen(axi_arlen), .axi_aruser_id(axi_aruser_id),
        .axi_arvalid(axi_arvalid), .axi_arready(axi_arready), .axi_rdata(axi_rdata),
        .axi_rid(axi_rid), .axi_rlast(axi_rlast), .axi_rvalid(axi_rvalid)
    );

    wire [15:0] scan_x, scan_y, rgb565;
    wire scan_de, scan_hsync, scan_vsync, frame_prepare, frame_start;
    video_scan_timing #(.H_ACTIVE(H_ACTIVE), .H_FRONT(H_FRONT), .H_SYNC(H_SYNC), .H_BACK(H_BACK),
                       .V_ACTIVE(V_ACTIVE), .V_FRONT(V_FRONT), .V_SYNC(V_SYNC), .V_BACK(V_BACK)) raster (
        .clk(pixel_clk), .reset_n(raster_reset_n), .x(scan_x), .y(scan_y), .de(scan_de),
        .hsync(scan_hsync), .vsync(scan_vsync), .frame_prepare(frame_prepare), .frame_start(frame_start)
    );
    dual_camera_scanout #(.FRAME_WIDTH(FRAME_WIDTH), .FRAME_HEIGHT(FRAME_HEIGHT),
                          .ENABLE_CAM1(ENABLE_CAM1), .SLOT_BITS(SLOT_BITS),
                          .OUTPUT_PIPE(OUTPUT_PIPE)) scanout (
        .ddr_clk(ddr_clk), .pixel_clk(pixel_clk), .reset_n(reset_n), .ddr_ready(ddr_ready),
        .shared_fault(shared_fault), .display_valid(display_valid), .display_slot(display_slot),
        .display_epoch(display_epoch), .display_frame_id(display_frame_id),
        .display_native_base(display_base), .display_boundary(display_boundary),
        .display_idle(display_idle), .fault(scan_fault), .read_cmd_valid(read_cmd_valid),
        .read_cmd_ready(read_cmd_ready), .read_cmd_addr(read_cmd_addr), .read_cmd_len(read_cmd_len),
        .read_cancel(read_cancel), .read_valid(read_valid), .read_ready(read_ready),
        .read_data(read_data), .read_last(read_last), .read_result_valid(read_result_valid),
        .read_result_ready(read_result_ready), .read_result_status(read_result_status),
        .scan_x(scan_x), .scan_y(scan_y), .scan_de(scan_de), .scan_hsync(scan_hsync),
        .scan_vsync(scan_vsync), .frame_prepare(frame_prepare && FITS), .frame_start(frame_start),
        .video_de(video_de), .video_hsync(video_hsync), .video_vsync(video_vsync),
        .video_rgb565(rgb565), .video_camera_valid(video_camera_valid), .missing_line(missing_line),
        .presented(presented), .distinct_presented(distinct_presented), .incomplete(incomplete),
        .presented_count(presented_count), .distinct_count(distinct_count), .incomplete_count(incomplete_count)
    );
    assign video_rgb888 = {rgb565[15:11],rgb565[15:13],rgb565[10:5],rgb565[10:9],
                           rgb565[4:0],rgb565[4:2]};
endmodule
