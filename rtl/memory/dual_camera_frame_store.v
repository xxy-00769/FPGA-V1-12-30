`timescale 1ns/1ps

// DDR-user-domain dual-camera frame storage. The PCLK event FIFOs, the
// hardware fence provider, the display CDC and the DDR PHY are outside.
// SLOTS_PER_CAM = 2 (default, 4 slots total) or 3 (6-slot triple buffering).
module dual_camera_frame_store #(
    parameter integer FRAME_WIDTH = 1280,
    parameter integer FRAME_HEIGHT = 720,
    parameter integer ENABLE_CAM1 = 1,
    parameter integer RETAIN_NATIVE_ON_SESSION_RESET = 0,
    parameter integer SLOTS_PER_CAM = 2,
    parameter integer SLOT_BITS = (SLOTS_PER_CAM > 2) ? 2 : 1,
    parameter integer TOTAL_SLOTS = 2 * SLOTS_PER_CAM
) (
    input wire clk, reset_n, ddr_ready,
    input wire transport_reset_n, transport_link_ready, transport_admit,
    input wire config_valid,
    output wire config_ready,
    input wire [TOTAL_SLOTS*28-1:0] config_bases,
    output reg config_rejected,
    output reg storage_configured,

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

    input wire [1:0] display_boundary, display_idle,
    output wire [1:0] display_owned, display_valid, display_updated,
    output wire [2*SLOT_BITS-1:0] display_slot,
    output wire [63:0] display_epoch, display_frame_id,
    output wire [55:0] display_native_base,
    output wire [TOTAL_SLOTS-1:0] published,
    output wire [1:0] start_dropped, bad_frame_end, lane_fault,
    output wire shared_fault,

    input wire read_cmd_valid, read_cancel,
    output wire read_cmd_ready,
    input wire [27:0] read_cmd_addr,
    input wire [3:0] read_cmd_len,
    output wire read_valid, read_last,
    input wire read_ready,
    output wire [255:0] read_data,
    output wire read_result_valid,
    input wire read_result_ready,
    output wire [1:0] read_result_status,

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
    localparam integer FRAME_BEATS = (FRAME_WIDTH / 16) * FRAME_HEIGHT;
    localparam [28:0] FRAME_EXTENT = FRAME_BEATS * 8;
    localparam integer NUM_PAIRS = TOTAL_SLOTS * (TOTAL_SLOTS - 1) / 2;
    localparam integer CAM0_PAIRS = SLOTS_PER_CAM * (SLOTS_PER_CAM - 1) / 2;
    localparam VALID_SIZE = FRAME_WIDTH >= 16 && FRAME_WIDTH <= 65534 &&
                            (FRAME_WIDTH % 16 == 0) &&
                            FRAME_HEIGHT >= 1 && FRAME_HEIGHT <= 65534 &&
                            FRAME_BEATS >= 16 && FRAME_BEATS <= 33554432 &&
                            (FRAME_BEATS % 16 == 0);
    reg [TOTAL_SLOTS*28-1:0] bases;
    wire [28:0] start_addr [0:TOTAL_SLOTS-1], limit_addr [0:TOTAL_SLOTS-1];
    wire [TOTAL_SLOTS-1:0] in_range;
    wire [NUM_PAIRS-1:0] separated;
    wire map_valid = VALID_SIZE && (&in_range[SLOTS_PER_CAM-1:0]) && (&separated[CAM0_PAIRS-1:0]) &&
                     (!ENABLE_CAM1 || ((&in_range[TOTAL_SLOTS-1:SLOTS_PER_CAM]) &&
                                       (&separated[NUM_PAIRS-1:CAM0_PAIRS])));
    assign config_ready = reset_n && !storage_configured && !shared_fault;

    genvar a, b;
    generate for (a = 0; a < TOTAL_SLOTS; a = a + 1) begin : addr
        assign start_addr[a] = {1'b0, config_bases[a*28 +: 28]};
        assign limit_addr[a] = start_addr[a] + FRAME_EXTENT;
        assign in_range[a] = start_addr[a][6:0] == 0 && limit_addr[a] <= 29'd268435456;
        for (b = 0; b < a; b = b + 1) begin : pair
            localparam PAIR = a*(a-1)/2 + b;
            assign separated[PAIR] = limit_addr[a] <= start_addr[b] ||
                                     limit_addr[b] <= start_addr[a];
        end
    end endgenerate

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            storage_configured <= 0;
            config_rejected    <= 0;
            bases              <= 0;
        end else begin
            config_rejected <= config_ready && config_valid && !map_valid;
            if (config_ready && config_valid && map_valid) begin
                storage_configured <= 1;
                bases <= config_bases;
            end
        end
    end

    wire [2:0] cancel, c_cmd_valid, c_cmd_ready, c_wr_valid, c_wr_ready;
    wire [2:0] c_rd_valid, c_result_valid, c_result_ready;
    wire [83:0] c_cmd_addr;
    wire [11:0] c_cmd_len, c_cmd_id;
    wire [767:0] c_wr_data;
    wire [95:0] c_wr_strb;
    wire [1:0] result_status;
    wire [3:0] result_id;
    wire result_write;
    wire n_cancel, n_cmd_valid, n_cmd_ready, n_cmd_write, n_wr_valid, n_wr_ready;
    wire [27:0] n_cmd_addr;
    wire [3:0] n_cmd_len, n_cmd_id;
    wire [255:0] n_wr_data, n_rd_data;
    wire [31:0] n_wr_strb;
    wire n_rd_valid, n_rd_ready, n_rd_last, n_result_valid, n_result_ready, n_result_write;
    wire transport_result_valid;
    wire [1:0] n_result_status;
    wire [3:0] n_result_id;
    wire [2:0] n_fault;
    wire arb_fault;
    reg ddr_seen_ready, ddr_lost;
    wire link_lost = ddr_lost || (ddr_seen_ready && !ddr_ready);
    wire link_ready = ddr_ready && !ddr_lost;
    assign shared_fault = arb_fault || link_lost;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            ddr_seen_ready <= 0;
            ddr_lost <= 0;
        end else if (ddr_ready)
            ddr_seen_ready <= 1;
        else if (ddr_seen_ready)
            ddr_lost <= 1;
    end

    genvar ch;
    generate for (ch = 0; ch < (ENABLE_CAM1 ? 2 : 1); ch = ch + 1) begin : lane
        localparam [3:0] ID = ch;
        wire [27:0] lane_slot0 = bases[(ch*SLOTS_PER_CAM + 0)*28 +: 28];
        wire [27:0] lane_slot1 = bases[(ch*SLOTS_PER_CAM + 1)*28 +: 28];
        wire [27:0] lane_slot2;
        if (SLOTS_PER_CAM > 2) begin : s2_en
            assign lane_slot2 = bases[(ch*SLOTS_PER_CAM + 2)*28 +: 28];
        end else begin : s2_dis
            assign lane_slot2 = 28'd0;
        end
        camera_frame_ingress #(
            .FRAME_WIDTH(FRAME_WIDTH), .FRAME_HEIGHT(FRAME_HEIGHT),
            .CLIENT_ID(ID), .NUM_SLOTS(SLOTS_PER_CAM), .SLOT_BITS(SLOT_BITS)
        ) ingress (
            .clk(clk), .reset_n(reset_n), .storage_configured(storage_configured),
            .slot0_native_base(lane_slot0), .slot1_native_base(lane_slot1),
            .slot2_native_base(lane_slot2),
            .ddr_ready(link_ready), .txn_fault(shared_fault),
            .stream_ready(stream_ready[ch]), .invalidate(invalidate[ch]),
            .active_epoch(active_epoch[32*ch +: 32]), .stream_epoch(stream_epoch[32*ch +: 32]),
            .event_valid(event_valid[ch]), .event_ready(event_ready[ch]), .event_data(event_data[124*ch +: 124]),
            .frame_start_ready(frame_start_ready[ch]),
            .cmd_valid(c_cmd_valid[ch]), .cmd_ready(c_cmd_ready[ch]), .cmd_addr(c_cmd_addr[28*ch +: 28]),
            .cmd_len(c_cmd_len[4*ch +: 4]), .cmd_id(c_cmd_id[4*ch +: 4]),
            .wr_valid(c_wr_valid[ch]), .wr_ready(c_wr_ready[ch]),
            .wr_data(c_wr_data[256*ch +: 256]), .wr_strb(c_wr_strb[32*ch +: 32]),
            .txn_cancel(cancel[ch]), .txn_result_valid(c_result_valid[ch]),
            .txn_result_ready(c_result_ready[ch]), .txn_result_status(result_status),
            .txn_result_id(result_id), .txn_result_write(result_write),
            .fence_req_valid(fence_req_valid[ch]), .fence_req_ready(fence_req_ready[ch]),
            .fence_req_slot(fence_req_slot[SLOT_BITS*ch +: SLOT_BITS]),
            .fence_req_epoch(fence_req_epoch[32*ch +: 32]),
            .fence_req_frame_id(fence_req_frame_id[32*ch +: 32]), .fence_req_base(fence_req_base[28*ch +: 28]),
            .fence_req_complete(fence_req_complete[ch]), .fence_rsp_valid(fence_rsp_valid[ch]),
            .fence_rsp_ready(fence_rsp_ready[ch]), .fence_rsp_slot(fence_rsp_slot[SLOT_BITS*ch +: SLOT_BITS]),
            .fence_rsp_epoch(fence_rsp_epoch[32*ch +: 32]), .fence_rsp_frame_id(fence_rsp_frame_id[32*ch +: 32]),
            .fence_rsp_quiescent(fence_rsp_quiescent[ch]), .fence_rsp_visible(fence_rsp_visible[ch]),
            .fence_rsp_rejected(fence_rsp_rejected[ch]),
            .display_boundary(display_boundary[ch]), .display_idle(display_idle[ch]),
            .display_owned(display_owned[ch]), .display_valid(display_valid[ch]),
            .display_slot(display_slot[SLOT_BITS*ch +: SLOT_BITS]),
            .display_epoch(display_epoch[32*ch +: 32]), .display_frame_id(display_frame_id[32*ch +: 32]),
            .display_native_base(display_native_base[28*ch +: 28]), .display_updated(display_updated[ch]),
            .published(published[SLOTS_PER_CAM*ch +: SLOTS_PER_CAM]),
            .start_dropped(start_dropped[ch]), .bad_frame_end(bad_frame_end[ch]),
            .fault(lane_fault[ch])
        );
    end endgenerate

    generate if (!ENABLE_CAM1) begin : rear_disabled
        assign {cancel[1], c_cmd_valid[1], c_cmd_addr[55:28], c_cmd_len[7:4], c_cmd_id[7:4],
                c_wr_valid[1], c_wr_data[511:256], c_wr_strb[63:32], c_result_ready[1]} = 0;
        assign {event_ready[1], frame_start_ready[1], fence_req_valid[1],
                fence_req_slot[2*SLOT_BITS-1:SLOT_BITS], fence_req_complete[1],
                fence_req_epoch[63:32], fence_req_frame_id[63:32], fence_req_base[55:28],
                fence_rsp_ready[1], fence_rsp_rejected[1], display_owned[1], display_valid[1],
                display_slot[2*SLOT_BITS-1:SLOT_BITS], display_updated[1],
                display_epoch[63:32], display_frame_id[63:32],
                display_native_base[55:28], published[TOTAL_SLOTS-1:SLOTS_PER_CAM],
                start_dropped[1], bad_frame_end[1], lane_fault[1]} = 0;
    end endgenerate

    assign cancel[2] = read_cancel;
    assign c_cmd_valid[2] = read_cmd_valid && storage_configured && !shared_fault;
    assign c_cmd_addr[83:56] = read_cmd_addr;
    assign c_cmd_len[11:8] = read_cmd_len;
    assign c_cmd_id[11:8] = 4'd2;
    assign c_wr_valid[2] = 0;
    assign c_wr_data[767:512] = 0;
    assign c_wr_strb[95:64] = 0;
    assign c_result_ready[2] = read_result_ready;
    assign read_cmd_ready = c_cmd_ready[2];
    assign read_valid = c_rd_valid[2];
    assign read_result_valid = c_result_valid[2];
    assign read_result_status = result_status;

    ddr_burst_arbiter arbiter (
        .clk(clk), .reset_n(reset_n), .link_ready(link_ready), .client_cancel(cancel),
        .client_cmd_valid(c_cmd_valid), .client_cmd_ready(c_cmd_ready), .client_cmd_write(3'b011),
        .client_cmd_addr(c_cmd_addr), .client_cmd_len(c_cmd_len), .client_cmd_id(c_cmd_id),
        .client_wr_valid(c_wr_valid), .client_wr_ready(c_wr_ready),
        .client_wr_data(c_wr_data), .client_wr_strb(c_wr_strb),
        .client_rd_valid(c_rd_valid), .client_rd_ready({read_ready, 2'b00}),
        .client_rd_data(read_data), .client_rd_last(read_last),
        .client_result_valid(c_result_valid), .client_result_ready(c_result_ready),
        .client_result_status(result_status), .client_result_id(result_id), .client_result_write(result_write),
        .native_cancel(n_cancel), .native_cmd_valid(n_cmd_valid), .native_cmd_ready(n_cmd_ready),
        .native_cmd_write(n_cmd_write), .native_cmd_addr(n_cmd_addr), .native_cmd_len(n_cmd_len), .native_cmd_id(n_cmd_id),
        .native_wr_valid(n_wr_valid), .native_wr_ready(n_wr_ready), .native_wr_data(n_wr_data), .native_wr_strb(n_wr_strb),
        .native_rd_valid(n_rd_valid), .native_rd_ready(n_rd_ready), .native_rd_data(n_rd_data), .native_rd_last(n_rd_last),
        .native_result_valid(n_result_valid), .native_result_ready(n_result_ready), .native_result_status(n_result_status),
        .native_result_id(n_result_id), .native_result_write(n_result_write), .native_fault(|n_fault), .fault(arb_fault)
    );

    // The transport already buffers a whole write before AW. With no client
    // left, finish the offered transaction and discard its local result.
    wire abandon = RETAIN_NATIVE_ON_SESSION_RESET && (!transport_admit || !reset_n);
    assign n_result_valid = transport_result_valid && !abandon;
    ddr_native_burst transport (
        .clk(clk), .reset_n(RETAIN_NATIVE_ON_SESSION_RESET ? transport_reset_n : reset_n),
        .link_ready(RETAIN_NATIVE_ON_SESSION_RESET ? transport_link_ready : link_ready),
        .cancel(n_cancel || abandon),
        .cmd_valid(n_cmd_valid), .cmd_ready(n_cmd_ready), .cmd_write(n_cmd_write),
        .cmd_addr(n_cmd_addr), .cmd_len(n_cmd_len), .cmd_id(n_cmd_id),
        .wr_valid(n_wr_valid), .wr_ready(n_wr_ready), .wr_data(n_wr_data), .wr_strb(n_wr_strb),
        .rd_valid(n_rd_valid), .rd_ready(n_rd_ready), .rd_data(n_rd_data), .rd_last(n_rd_last),
        .result_valid(transport_result_valid), .result_ready(n_result_ready || abandon),
        .result_status(n_result_status),
        .result_id(n_result_id), .result_write(n_result_write), .fault_code(n_fault),
        .axi_awaddr(axi_awaddr), .axi_awlen(axi_awlen), .axi_awuser_id(axi_awuser_id),
        .axi_awvalid(axi_awvalid), .axi_awready(axi_awready), .axi_wdata(axi_wdata), .axi_wstrb(axi_wstrb),
        .axi_wready(axi_wready), .axi_wusero_id(axi_wusero_id), .axi_wusero_last(axi_wusero_last),
        .axi_araddr(axi_araddr), .axi_arlen(axi_arlen), .axi_aruser_id(axi_aruser_id), .axi_arvalid(axi_arvalid),
        .axi_arready(axi_arready), .axi_rdata(axi_rdata), .axi_rid(axi_rid), .axi_rlast(axi_rlast), .axi_rvalid(axi_rvalid)
    );
endmodule
