`timescale 1ns/1ps

// One camera, NUM_SLOTS (2 or 3) frame slots; every port is synchronous to clk
// except reset assertion.
//   NUM_SLOTS = 2 (default): classic 2-slot double-buffer semantics (100% legacy compatible).
//   NUM_SLOTS = 3          : triple-buffer semantics — keeps 1 DISPLAYING + 1 freshest PENDING
//                            + 1 FREE slot so asynchronous 30 Hz capture never drops on 60 Hz
//                            display; any older superseded PENDING slot is released immediately.
module frame_slot_owner #(
    parameter integer NUM_SLOTS = 2,
    parameter integer SLOT_BITS = (NUM_SLOTS > 2) ? 2 : 1
) (
    input  wire                 clk,
    input  wire                 reset_n,
    input  wire [31:0]          active_epoch,
    input  wire                 invalidate,

    input  wire                 frame_start,
    input  wire [31:0]          start_frame_id,
    output wire                 start_granted,
    output wire [SLOT_BITS-1:0] start_slot,
    output wire                 start_dropped,
    output wire                 slot_available,

    input  wire                 frame_end,
    input  wire [SLOT_BITS-1:0] end_slot,
    input  wire [31:0]          end_epoch,
    input  wire [31:0]          end_frame_id,
    input  wire                 end_good,

    input  wire                 write_retired,
    input  wire [SLOT_BITS-1:0] retired_slot,
    input  wire [31:0]          retired_epoch,
    input  wire [31:0]          retired_frame_id,
    input  wire                 retired_complete,
    input  wire                 retired_visible,
    output wire [NUM_SLOTS-1:0] write_discard,
    output reg  [NUM_SLOTS-1:0] published,

    input  wire                 display_boundary,
    input  wire                 display_idle,
    output wire                 display_owned,
    output wire                 display_valid,
    output wire [SLOT_BITS-1:0] display_slot,
    output wire [31:0]          display_epoch,
    output wire [31:0]          display_frame_id,
    output reg                  display_updated
);
    localparam [1:0] FREE = 2'd0, WRITING = 2'd1, PENDING = 2'd2, DISPLAYING = 2'd3;
    reg [1:0] state [0:NUM_SLOTS-1];
    reg [31:0] epoch [0:NUM_SLOTS-1];
    reg [31:0] frame_id [0:NUM_SLOTS-1];
    // Exact wrap-free pairwise grant age order (older_ab = 1 means slot a was granted before slot b).
    reg older_01, older_02, older_12;
    reg [NUM_SLOTS-1:0] invalidated, end_seen, retire_seen;
    wire [NUM_SLOTS-1:0] free_slot, writing, pending, showing, live, duplicate_start;
    wire [NUM_SLOTS-1:0] contenders = live & (writing | pending);

    wire [2:0] cont3;
    wire [2:0] pend3;
    wire [SLOT_BITS-1:0] candidate;
    wire [2:0] pend_superseded;

    generate if (NUM_SLOTS > 2) begin : gen_slot3_sel
        assign cont3 = contenders[2:0];
        assign pend3 = live[2:0] & pending[2:0];
        wire oldest_1 = cont3[1] && (!cont3[0] || !older_01) && (!cont3[2] || older_12);
        wire oldest_2 = cont3[2] && (!cont3[0] || !older_02) && (!cont3[1] || !older_12);
        assign candidate = oldest_2 ? 2'd2 : (oldest_1 ? 2'd1 : 2'd0);
        assign start_slot = free_slot[0] ? 2'd0 : (free_slot[1] ? 2'd1 : 2'd2);
        assign pend_superseded[0] = pend3[0] && ((pend3[1] && older_01) || (pend3[2] && older_02));
        assign pend_superseded[1] = pend3[1] && ((pend3[0] && !older_01) || (pend3[2] && older_12));
        assign pend_superseded[2] = pend3[2] && ((pend3[0] && !older_02) || (pend3[1] && !older_12));
    end else begin : gen_slot2_sel
        assign cont3 = {1'b0, contenders[1:0]};
        assign pend3 = 3'b000;
        assign candidate = (&contenders) ? (!older_01) : contenders[1];
        assign start_slot = !free_slot[0];
        assign pend_superseded = 3'b000;
    end endgenerate

    // Cycle-exact FF mirror of the active DISPLAYING slot descriptor so display_owned,
    // display_slot, display_epoch, display_frame_id and display_valid drive frame_row_reader
    // directly from flip-flops instead of 3-slot combinational state decoders & 64-bit muxes.
    reg                 disp_owned_r;
    reg [SLOT_BITS-1:0] disp_slot_r;
    reg [31:0]          disp_epoch_r;
    reg [31:0]          disp_frame_id_r;
    reg                 disp_inv_r;
    wire                disp_live = !disp_inv_r && !invalidate && disp_epoch_r == active_epoch;

    wire boundary_idle = display_boundary && display_idle;
    wire acquire_display = boundary_idle && contenders[candidate] && pending[candidate];
    wire release_display = boundary_idle && (!display_valid || acquire_display);

    assign slot_available = |free_slot;
    assign start_granted = reset_n && frame_start && !invalidate &&
                           slot_available && !(|duplicate_start);
    assign start_dropped = reset_n && frame_start && !start_granted;
    assign display_owned = disp_owned_r;
    assign display_slot = disp_slot_r;
    assign display_valid = reset_n && disp_owned_r && disp_live;
    assign display_epoch = disp_epoch_r;
    assign display_frame_id = disp_frame_id_r;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            older_01        <= 1'b1;
            older_02        <= 1'b1;
            older_12        <= 1'b1;
            display_updated <= 1'b0;
            disp_owned_r    <= 1'b0;
            disp_slot_r     <= {SLOT_BITS{1'b0}};
            disp_epoch_r    <= 32'd0;
            disp_frame_id_r <= 32'd0;
            disp_inv_r      <= 1'b0;
        end else begin
            if (start_granted) begin
                if (start_slot == {SLOT_BITS{1'b0}}) begin
                    older_01 <= 1'b0;
                    older_02 <= 1'b0;
                end else if (start_slot == {{(SLOT_BITS-1){1'b0}}, 1'b1}) begin
                    older_01 <= 1'b1;
                    older_12 <= 1'b0;
                end else begin
                    older_02 <= 1'b1;
                    older_12 <= 1'b1;
                end
            end
            display_updated <= acquire_display;
            if (acquire_display) begin
                disp_owned_r    <= 1'b1;
                disp_slot_r     <= candidate;
                disp_epoch_r    <= epoch[candidate];
                disp_frame_id_r <= frame_id[candidate];
                disp_inv_r      <= 1'b0;
            end else if (release_display) begin
                disp_owned_r    <= 1'b0;
                disp_slot_r     <= {SLOT_BITS{1'b0}};
                disp_epoch_r    <= 32'd0;
                disp_frame_id_r <= 32'd0;
                disp_inv_r      <= 1'b0;
            end else if (disp_owned_r && !disp_live) begin
                disp_inv_r      <= 1'b1;
            end
        end
    end

    genvar i;
    generate for (i = 0; i < NUM_SLOTS; i = i + 1) begin : slot
        localparam [SLOT_BITS-1:0] SLOT_ID = i;
        wire take_end = frame_end && end_slot == SLOT_ID && !end_seen[i] &&
                        end_epoch == epoch[i] && end_frame_id == frame_id[i];
        wire take_retire = write_retired && retired_slot == SLOT_ID && !retire_seen[i] &&
                           retired_epoch == epoch[i] && retired_frame_id == frame_id[i];
        wire discard = !live[i] || (take_end && !end_good) ||
                       (take_retire && !(retired_complete && retired_visible));
        wire drained = retire_seen[i] || take_retire;

        assign free_slot[i] = state[i] == FREE;
        assign writing[i] = state[i] == WRITING;
        assign pending[i] = state[i] == PENDING;
        assign showing[i] = state[i] == DISPLAYING;
        assign live[i] = !invalidated[i] && !invalidate && epoch[i] == active_epoch;
        assign duplicate_start[i] = !free_slot[i] && epoch[i] == active_epoch &&
                                    frame_id[i] == start_frame_id;
        assign write_discard[i] = writing[i] && discard;

        always @(posedge clk or negedge reset_n) begin
            if (!reset_n) begin
                state[i]       <= FREE;
                epoch[i]       <= 32'd0;
                frame_id[i]    <= 32'd0;
                invalidated[i] <= 1'b0;
                end_seen[i]    <= 1'b0;
                retire_seen[i] <= 1'b0;
                published[i]   <= 1'b0;
            end else begin
                published[i] <= 1'b0;
                case (state[i])
                    FREE: if (start_granted && start_slot == SLOT_ID) begin
                        state[i]       <= WRITING;
                        epoch[i]       <= active_epoch;
                        frame_id[i]    <= start_frame_id;
                        invalidated[i] <= 1'b0;
                        end_seen[i]    <= 1'b0;
                        retire_seen[i] <= 1'b0;
                    end
                    WRITING: begin
                        if (take_end)
                            end_seen[i] <= 1'b1;
                        if (take_retire)
                            retire_seen[i] <= 1'b1;
                        if (discard) begin
                            invalidated[i] <= 1'b1;
                            if (drained)
                                state[i] <= FREE;
                        end else if ((end_seen[i] || take_end) && drained) begin
                            state[i] <= PENDING;
                            published[i] <= 1'b1;
                        end
                    end
                    PENDING: begin
                        if (!live[i])
                            state[i] <= FREE;
                        else if (acquire_display && candidate == SLOT_ID)
                            state[i] <= DISPLAYING;
                        else if ((NUM_SLOTS > 2) && pend_superseded[i])
                            state[i] <= FREE;
                    end
                    DISPLAYING: begin
                        if (!live[i])
                            invalidated[i] <= 1'b1;
                        if (release_display)
                            state[i] <= FREE;
                    end
                endcase
            end
        end
    end endgenerate
endmodule
