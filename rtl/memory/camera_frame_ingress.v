`timescale 1ns/1ps

// One camera in the DDR user domain. A fence completion is evidence supplied
// by the memory subsystem, not a write-transport acknowledgment.
module camera_frame_ingress #(
    parameter integer FRAME_WIDTH = 1280,
    parameter integer FRAME_HEIGHT = 720,
    parameter [3:0] CLIENT_ID = 4'd0,
    parameter integer NUM_SLOTS = 2,
    parameter integer SLOT_BITS = (NUM_SLOTS > 2) ? 2 : 1
) (
    input  wire                 clk,
    input  wire                 reset_n,
    input  wire                 storage_configured,
    input  wire [27:0]          slot0_native_base,
    input  wire [27:0]          slot1_native_base,
    input  wire [27:0]          slot2_native_base,
    input  wire                 ddr_ready,
    input  wire                 txn_fault,

    input  wire                 stream_ready,
    input  wire                 invalidate,
    input  wire [31:0]          active_epoch,
    input  wire [31:0]          stream_epoch,
    input  wire                 event_valid,
    output wire                 event_ready,
    input  wire [123:0]         event_data,
    output wire                 frame_start_ready,

    output wire                 cmd_valid,
    input  wire                 cmd_ready,
    output wire [27:0]          cmd_addr,
    output wire [3:0]           cmd_len,
    output wire [3:0]           cmd_id,
    output wire                 wr_valid,
    input  wire                 wr_ready,
    output wire [255:0]         wr_data,
    output wire [31:0]          wr_strb,
    output wire                 txn_cancel,
    input  wire                 txn_result_valid,
    output wire                 txn_result_ready,
    input  wire [1:0]           txn_result_status,
    input  wire [3:0]           txn_result_id,
    input  wire                 txn_result_write,

    output wire                 fence_req_valid,
    input  wire                 fence_req_ready,
    output reg  [SLOT_BITS-1:0] fence_req_slot,
    output wire [31:0]          fence_req_epoch,
    output wire [31:0]          fence_req_frame_id,
    output wire [27:0]          fence_req_base,
    output wire                 fence_req_complete,
    input  wire                 fence_rsp_valid,
    output wire                 fence_rsp_ready,
    input  wire [SLOT_BITS-1:0] fence_rsp_slot,
    input  wire [31:0]          fence_rsp_epoch,
    input  wire [31:0]          fence_rsp_frame_id,
    input  wire                 fence_rsp_quiescent,
    input  wire                 fence_rsp_visible,

    input  wire                 display_boundary,
    input  wire                 display_idle,
    output wire                 display_owned,
    output wire                 display_valid,
    output wire [SLOT_BITS-1:0] display_slot,
    output wire [31:0]          display_epoch,
    output wire [31:0]          display_frame_id,
    output wire [27:0]          display_native_base,
    output wire                 display_updated,
    output wire [NUM_SLOTS-1:0] published,
    output wire                 start_dropped,
    output wire                 bad_frame_end,
    output wire                 fence_rsp_rejected,
    output wire                 fault
);
    localparam integer FRAME_BEATS = (FRAME_WIDTH / 16) * FRAME_HEIGHT;
    localparam LEGAL_GEOMETRY = FRAME_WIDTH >= 16 && FRAME_WIDTH <= 65534 &&
                                (FRAME_WIDTH % 16 == 0) &&
                                FRAME_HEIGHT >= 1 && FRAME_HEIGHT <= 65534 &&
                                FRAME_BEATS >= 16 && FRAME_BEATS <= 33554432 &&
                                (FRAME_BEATS % 16 == 0);
    localparam [15:0] LAST_X = FRAME_WIDTH - 1, LAST_Y = FRAME_HEIGHT - 1;
    localparam [1:0] CHECK_IDLE = 0, CHECK_OFFER = 1, CHECK_WAIT = 2;

    reg ddr_seen_ready, ddr_lost;
    wire writer_fault;
    wire memory_ok = reset_n && ddr_ready && !fault;
    wire online = memory_ok && storage_configured && LEGAL_GEOMETRY &&
                  stream_ready && !invalidate && active_epoch == stream_epoch;

    reg pending_start;
    reg [31:0] pending_id, pending_epoch;
    reg writing, input_open, raster_end, input_good;
    reg [SLOT_BITS-1:0] writing_slot;
    reg [31:0] slot_epoch [0:NUM_SLOTS-1], slot_id [0:NUM_SLOTS-1];
    reg [27:0] slot_base [0:NUM_SLOTS-1];
    reg [NUM_SLOTS-1:0] check_pending, retire_pending, complete, readable;
    reg [1:0] check_state;

    wire [31:0] event_id = event_data[79:48];
    wire [31:0] result_id = event_data[111:80];
    wire sof = event_data[123], eof = event_data[122], pixel = event_data[120];
    wire plain_pixel = pixel && !(sof || eof);
    wire incoming = online && !pending_start && event_valid;
    wire receiving = writing && input_open;
    wire exact_pixel = !raster_end && event_id == slot_id[writing_slot];
    wire owner_start, slot_available, start_granted, owner_drop;
    wire [SLOT_BITS-1:0] granted_slot;
    wire pack_start_ready, writer_start_ready, pixel_ready, geometry_error;
    wire pack_valid, pack_ready, pack_last;
    wire [27:0] pack_index;
    wire [255:0] pack_data;
    wire writer_result, writer_result_ready, writer_needs_fence;
    wire [1:0] writer_status;
    wire failed_writer = writer_result && writer_status != 0;
    wire good_verdict = eof && !pixel && raster_end && event_data[121] &&
                        event_data[119:112] == 0 && result_id == slot_id[writing_slot];

    // An EOF/SOF word is consumed once. Hold its SOF during blanking so the
    // preceding write can retire and a display boundary can free its old slot.
    wire close_word = incoming && (sof || eof || (plain_pixel && !exact_pixel));
    wire writing_epoch_lost = slot_epoch[writing_slot] != stream_epoch;
    wire stream_bad = !online || writing_epoch_lost || geometry_error || failed_writer;
    wire close_input = receiving && (close_word || stream_bad);
    wire close_good = close_input && !stream_bad && close_word && good_verdict;
    wire stop_write = writing && (!online || writing_epoch_lost || (close_input && !close_good) ||
                                  (!input_open && !input_good));
    wire accept_pixel = incoming && receiving && plain_pixel && exact_pixel && !stream_bad;
    wire accepted_event = event_valid && event_ready;
    wire stale_start = pending_start && pending_epoch != stream_epoch;
    // The next queued event is the admission deadline. If there is still no
    // slot, discard this SOF before consuming pixels or the next boundary.
    wire drop_no_slot = online && pending_start && !stale_start && !slot_available && event_valid;

    assign event_ready = online && !pending_start &&
                         (!(plain_pixel && receiving && exact_pixel && !stream_bad) || pixel_ready);
    // Optional admission for a pausable source using a fresh frame ID. DVP keeps event_ready.
    assign frame_start_ready = online && !pending_start && !writing &&
                               slot_available && pack_start_ready && writer_start_ready;
    assign owner_start = online && pending_start && !stale_start && !writing && slot_available &&
                         pack_start_ready && writer_start_ready;
    assign start_dropped = drop_no_slot || owner_drop;
    assign bad_frame_end = close_input && !close_good;
    assign writer_result_ready = memory_ok && writing && (!input_open || close_input);
    wire finish_write = writer_result && writer_result_ready;
    wire retire = memory_ok && (|retire_pending);
    wire [SLOT_BITS-1:0] retire_slot;
    wire [SLOT_BITS-1:0] next_fence_slot;
    wire [27:0] new_base;
    generate if (NUM_SLOTS > 2) begin : slot3_mux
        assign retire_slot     = retire_pending[0] ? 2'd0 : (retire_pending[1] ? 2'd1 : 2'd2);
        assign next_fence_slot = check_pending[0]  ? 2'd0 : (check_pending[1]  ? 2'd1 : 2'd2);
        assign new_base        = (granted_slot == 2'd0) ? slot0_native_base :
                                 (granted_slot == 2'd1) ? slot1_native_base : slot2_native_base;
    end else begin : slot2_mux
        assign retire_slot     = !retire_pending[0];
        assign next_fence_slot = !check_pending[0];
        assign new_base        = granted_slot ? slot1_native_base : slot0_native_base;
    end endgenerate

    wire response_fire = fence_rsp_valid && fence_rsp_ready;
    wire response_matches = fence_rsp_slot == fence_req_slot &&
                            fence_rsp_epoch == fence_req_epoch &&
                            fence_rsp_frame_id == fence_req_frame_id;

    assign fault = reset_n && (writer_fault || ddr_lost || (ddr_seen_ready && !ddr_ready));
    assign fence_req_valid = memory_ok && check_state == CHECK_OFFER;
    assign fence_req_epoch = slot_epoch[fence_req_slot];
    assign fence_req_frame_id = slot_id[fence_req_slot];
    assign fence_req_base = slot_base[fence_req_slot];
    assign fence_req_complete = complete[fence_req_slot];
    assign fence_rsp_ready = memory_ok && check_state == CHECK_WAIT;
    assign fence_rsp_rejected = response_fire && (!response_matches || !fence_rsp_quiescent);
    assign display_native_base = slot_base[display_slot];

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            ddr_seen_ready <= 0;
            ddr_lost       <= 0;
            pending_start  <= 0;
            pending_id     <= 0;
            pending_epoch  <= 0;
            writing        <= 0;
            writing_slot   <= {SLOT_BITS{1'b0}};
            input_open     <= 0;
            raster_end     <= 0;
            input_good     <= 0;
            check_state    <= CHECK_IDLE;
            fence_req_slot <= {SLOT_BITS{1'b0}};
        end else begin
            if (ddr_ready)
                ddr_seen_ready <= 1;
            else if (ddr_seen_ready)
                ddr_lost <= 1;

            if (!online || stale_start || drop_no_slot || owner_start)
                pending_start <= 0;
            else if (accepted_event && sof && !pixel) begin
                pending_start <= 1;
                pending_id <= event_id;
                pending_epoch <= stream_epoch;
            end

            if (start_granted) begin
                writing      <= 1;
                writing_slot <= granted_slot;
                input_open   <= 1;
                raster_end   <= 0;
                input_good   <= 0;
            end else begin
                if (accept_pixel && pixel_ready && event_data[31:16] == LAST_X &&
                    event_data[47:32] == LAST_Y)
                    raster_end <= 1;
                if (close_input) begin
                    input_open <= 0;
                    input_good <= close_good;
                end
                if (finish_write)
                    writing <= 0;
            end

            if (memory_ok) begin
                case (check_state)
                    CHECK_IDLE: if (|check_pending) begin
                        fence_req_slot <= next_fence_slot;
                        check_state <= CHECK_OFFER;
                    end
                    CHECK_OFFER: if (fence_req_ready) check_state <= CHECK_WAIT;
                    CHECK_WAIT: if (response_fire && !fence_rsp_rejected) check_state <= CHECK_IDLE;
                    default: check_state <= CHECK_IDLE;
                endcase
            end
        end
    end

    genvar i;
    generate for (i = 0; i < NUM_SLOTS; i = i + 1) begin : slot
        localparam [SLOT_BITS-1:0] SLOT = i;
        always @(posedge clk or negedge reset_n) begin
            if (!reset_n) begin
                slot_epoch[i]     <= 0;
                slot_id[i]        <= 0;
                slot_base[i]      <= 0;
                check_pending[i]  <= 0;
                retire_pending[i] <= 0;
                complete[i]       <= 0;
                readable[i]       <= 0;
            end else if (start_granted && granted_slot == SLOT) begin
                slot_epoch[i] <= stream_epoch;
                slot_id[i]    <= pending_id;
                slot_base[i]  <= new_base;
            end else if (finish_write && writing_slot == SLOT) begin
                complete[i]       <= writer_status == 0 && !stop_write && (close_good || input_good);
                readable[i]       <= 0;
                check_pending[i]  <= writer_needs_fence;
                retire_pending[i] <= !writer_needs_fence;
            end else if (response_fire && !fence_rsp_rejected && fence_req_slot == SLOT) begin
                check_pending[i]  <= 0;
                retire_pending[i] <= 1;
                readable[i]       <= fence_rsp_visible;
            end else if (retire && retire_slot == SLOT) begin
                retire_pending[i] <= 0;
            end
        end
    end endgenerate

    frame_slot_owner #(.NUM_SLOTS(NUM_SLOTS), .SLOT_BITS(SLOT_BITS)) owner (
        .clk(clk), .reset_n(reset_n), .active_epoch(active_epoch), .invalidate(!online),
        .frame_start(owner_start), .start_frame_id(pending_id),
        .start_granted(start_granted), .start_slot(granted_slot),
        .start_dropped(owner_drop), .slot_available(slot_available),
        .frame_end(close_input), .end_slot(writing_slot), .end_epoch(slot_epoch[writing_slot]),
        .end_frame_id(slot_id[writing_slot]), .end_good(close_good),
        .write_retired(retire), .retired_slot(retire_slot), .retired_epoch(slot_epoch[retire_slot]),
        .retired_frame_id(slot_id[retire_slot]), .retired_complete(complete[retire_slot]),
        .retired_visible(readable[retire_slot]), .write_discard(), .published(published),
        .display_boundary(display_boundary), .display_idle(display_idle && memory_ok),
        .display_owned(display_owned), .display_valid(display_valid), .display_slot(display_slot),
        .display_epoch(display_epoch), .display_frame_id(display_frame_id), .display_updated(display_updated)
    );

    rgb565_beat_pack #(.FRAME_WIDTH(FRAME_WIDTH), .FRAME_HEIGHT(FRAME_HEIGHT)) packer (
        .clk(clk), .reset_n(reset_n), .start_valid(start_granted), .start_ready(pack_start_ready),
        .abort(stop_write), .pixel_valid(accept_pixel), .pixel_ready(pixel_ready),
        .pixel_x(event_data[31:16]), .pixel_y(event_data[47:32]), .pixel_data(event_data[15:0]),
        .beat_valid(pack_valid), .beat_ready(pack_ready), .beat_data(pack_data),
        .beat_index(pack_index), .beat_last(pack_last), .packed_frame_done(), .geometry_error(geometry_error)
    );

    frame_burst_writer #(.FRAME_BEATS(FRAME_BEATS), .CLIENT_ID(CLIENT_ID)) writer (
        .clk(clk), .reset_n(reset_n), .link_ready(ddr_ready), .abort(stop_write),
        .start_valid(start_granted), .start_ready(writer_start_ready), .start_native_base(new_base),
        .beat_valid(pack_valid), .beat_ready(pack_ready), .beat_data(pack_data),
        .beat_index(pack_index), .beat_last(pack_last), .cmd_valid(cmd_valid), .cmd_ready(cmd_ready),
        .cmd_addr(cmd_addr), .cmd_len(cmd_len), .cmd_id(cmd_id), .wr_valid(wr_valid),
        .wr_ready(wr_ready), .wr_data(wr_data), .wr_strb(wr_strb), .txn_cancel(txn_cancel),
        .txn_result_valid(txn_result_valid), .txn_result_ready(txn_result_ready),
        .txn_result_status(txn_result_status), .txn_result_id(txn_result_id),
        .txn_result_write(txn_result_write), .txn_fault(txn_fault || ddr_lost),
        .frame_result_valid(writer_result), .frame_result_ready(writer_result_ready),
        .frame_result_status(writer_status), .frame_needs_fence(writer_needs_fence), .fault(writer_fault)
    );
endmodule
