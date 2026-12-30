`timescale 1ns/1ps

// DDR-domain adapter for the official demo's line transport. A qualified EOF
// and delivery of all rows are not a write-visibility or drain certificate.
module iq_frame_slots #(
    parameter [11:0] HEIGHT = 12'd720
) (
    input wire clk, cold_reset_n, ddr_ready,
    input wire [31:0] session_epoch,
    input wire row_offer, row_first, row_done, frame_end, frame_good,
    output wire write_take, write_slot,
    input wire display_boundary, display_idle, read_fault,
    output wire display_valid, display_slot, scan_request, slots_closed,
    output wire fence_req_valid, fence_req_slot, fence_req_complete,
    output wire [31:0] fence_req_epoch, fence_req_frame_id,
    input wire fence_req_ready,
    input wire fence_rsp_valid, fence_rsp_slot,
    input wire [31:0] fence_rsp_epoch, fence_rsp_frame_id,
    input wire fence_rsp_quiescent, fence_rsp_visible,
    output wire fence_rsp_ready
);
    localparam [1:0] IDLE = 0, CAPTURE = 1, OFFER = 2, WAIT_PROOF = 3;
    reg [1:0] state;
    reg ready_seen, frozen, scan_armed;
    reg [31:0] epoch, frame_id;
    reg capture_slot, row_active, complete;
    reg [11:0] rows_done;
    wire ready_local;
    reset_sync ready_capture (
        .clk(clk), .async_reset_n(cold_reset_n && ddr_ready), .reset_n(ready_local)
    );

    wire row_fault = (row_done && !(state == CAPTURE && row_active)) ||
                     (state == CAPTURE && ((row_offer && row_first) ||
                                         (frame_end && row_active)));
    wire fault = read_fault || (ready_seen && (!ready_local || epoch != session_epoch || row_fault));
    assign slots_closed = frozen || fault;
    wire online = cold_reset_n && ready_local && ready_seen && !slots_closed;
    wire start = online && state == IDLE && row_offer && row_first && !(&frame_id);
    wire [31:0] new_frame_id = frame_id + 1'b1;
    wire grant, granted_slot, owner_valid;
    wire [1:0] published;
    wire close_frame = online && state == CAPTURE && frame_end;
    wire good_frame = frame_good && rows_done == HEIGHT;

    assign write_take = grant || (online && state == CAPTURE && !row_active &&
                                  row_offer && !row_first && rows_done < HEIGHT);
    assign write_slot = grant ? granted_slot : capture_slot;
    assign display_valid = owner_valid && online;
    assign scan_request = online && scan_armed;

    assign fence_req_valid = online && state == OFFER;
    assign fence_req_slot = capture_slot;
    assign fence_req_epoch = epoch;
    assign fence_req_frame_id = frame_id;
    assign fence_req_complete = complete;
    assign fence_rsp_ready = online && state == WAIT_PROOF;
    wire retire = fence_rsp_valid && fence_rsp_ready && fence_rsp_quiescent &&
                  fence_rsp_slot == capture_slot && fence_rsp_epoch == epoch &&
                  fence_rsp_frame_id == frame_id;

    // Never reset ownership on loss of calibration. No live reset, reused
    // IDs, or implicit retirement after re-calibration is allowed.
    always @(posedge clk or negedge cold_reset_n) begin
        if (!cold_reset_n) begin
            state <= IDLE;
            ready_seen <= 0;
            frozen <= 0;
            scan_armed <= 0;
            epoch <= 0;
            frame_id <= 0;
            capture_slot <= 0;
            row_active <= 0;
            complete <= 0;
            rows_done <= 0;
        end else begin
            if (!ready_seen && ready_local) begin
                ready_seen <= 1;
                epoch <= session_epoch;
            end
            if (fault) frozen <= 1;
            if (online) begin
                if (|published) scan_armed <= 1;
                case (state)
                    IDLE: if (grant) begin
                        capture_slot <= granted_slot;
                        frame_id <= new_frame_id;
                        row_active <= 1;
                        rows_done <= 0;
                        complete <= 0;
                        state <= CAPTURE;
                    end
                    CAPTURE: begin
                        if (write_take) row_active <= 1;
                        if (row_done) begin
                            row_active <= 0;
                            rows_done <= rows_done + 1'b1;
                        end
                        if (close_frame) begin
                            complete <= good_frame;
                            state <= OFFER;
                        end
                    end
                    OFFER: if (fence_req_ready) state <= WAIT_PROOF;
                    WAIT_PROOF: if (retire) state <= IDLE;
                endcase
            end
        end
    end

    frame_slot_owner owner (
        .clk(clk), .reset_n(cold_reset_n), .active_epoch(epoch), .invalidate(!online),
        .frame_start(start), .start_frame_id(new_frame_id),
        .start_granted(grant), .start_slot(granted_slot), .start_dropped(), .slot_available(),
        .frame_end(close_frame), .end_slot(capture_slot), .end_epoch(epoch),
        .end_frame_id(frame_id), .end_good(good_frame),
        .write_retired(retire), .retired_slot(capture_slot), .retired_epoch(epoch),
        .retired_frame_id(frame_id), .retired_complete(complete), .retired_visible(fence_rsp_visible),
        .write_discard(), .published(published),
        .display_boundary(display_boundary && online), .display_idle(display_idle),
        .display_owned(), .display_valid(owner_valid), .display_slot(display_slot),
        .display_epoch(), .display_frame_id(), .display_updated()
    );
endmodule
