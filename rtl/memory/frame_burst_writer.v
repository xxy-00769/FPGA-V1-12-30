`timescale 1ns/1ps

// One camera, one frame in progress. All transaction ports use the DDR user clock.
// A terminal report accounts for this client and the native user port only.
module frame_burst_writer #(
    parameter integer FRAME_BEATS = 57600,
    parameter [3:0] CLIENT_ID = 4'd0
) (
    input  wire         clk,
    input  wire         reset_n,
    input  wire         link_ready,
    input  wire         abort,
    input  wire         start_valid,
    output wire         start_ready,
    input  wire [27:0]  start_native_base,

    input  wire         beat_valid,
    output wire         beat_ready,
    input  wire [255:0] beat_data,
    input  wire [27:0]  beat_index,
    input  wire         beat_last,

    output wire         cmd_valid,
    input  wire         cmd_ready,
    output reg  [27:0]  cmd_addr,
    output wire [3:0]   cmd_len,
    output wire [3:0]   cmd_id,
    output wire         wr_valid,
    input  wire         wr_ready,
    output wire [255:0] wr_data,
    output wire [31:0]  wr_strb,
    output wire         txn_cancel,
    input  wire         txn_result_valid,
    output wire         txn_result_ready,
    input  wire [1:0]   txn_result_status,
    input  wire [3:0]   txn_result_id,
    input  wire         txn_result_write,
    input  wire         txn_fault,

    output wire         frame_result_valid,
    input  wire         frame_result_ready,
    output reg  [1:0]   frame_result_status,
    output reg          frame_needs_fence,
    output wire         fault
);
    localparam [2:0] IDLE = 0, STAGE = 1, REQUEST = 2, SEND = 3,
                     WAIT_RESULT = 4, REPORT = 5, FAULT = 6;
    localparam [1:0] FRAME_TRANSFERRED = 0, FRAME_CANCELED = 1,
                     FRAME_BAD_BEAT = 2, FRAME_REJECTED = 3;
    localparam [1:0] TX_TRANSFERRED = 0, TX_CANCELED = 1, TX_REJECTED = 2;
    localparam VALID_SIZE = FRAME_BEATS >= 16 && FRAME_BEATS <= 33554432 &&
                            FRAME_BEATS % 16 == 0;
    localparam [27:0] LAST_BEAT = FRAME_BEATS - 1;
    localparam [28:0] FRAME_EXTENT = FRAME_BEATS * 8;

    reg [2:0] state;
    reg [3:0] index;
    reg [27:0] expected_beat;
    reg last_burst, canceled;
    reg [255:0] staging [0:15];

    wire enabled = reset_n && link_ready && !txn_fault && state != FAULT;
    wire txn_owned = state == SEND || state == WAIT_RESULT;
    wire beat_fire = beat_valid && beat_ready;
    wire beat_order_ok = beat_index == expected_beat && beat_last == (expected_beat == LAST_BEAT);
    wire [28:0] frame_limit = {1'b0, start_native_base} + FRAME_EXTENT;
    wire valid_base = VALID_SIZE && start_native_base[6:0] == 0 && frame_limit <= 29'd268435456;

    assign start_ready = enabled && state == IDLE && !abort;
    assign beat_ready = enabled && state == STAGE && !abort;
    assign cmd_valid = enabled && state == REQUEST && !abort;
    assign cmd_len = 4'd15;
    assign cmd_id = CLIENT_ID;
    assign wr_valid = enabled && state == SEND && !(abort || canceled);
    assign wr_data = staging[index];
    assign wr_strb = 32'hffffffff;
    // Register-driven cancel breaks the combinational ring through arbiter/native_burst fault.
    // wr_valid already drops immediately on abort, so no further beat is supplied.
    assign txn_cancel = txn_owned && canceled;
    assign txn_result_ready = enabled && txn_owned;
    assign frame_result_valid = enabled && state == REPORT;
    assign fault = reset_n && (state == FAULT || txn_fault || (!link_ready && state != IDLE));

    always @(posedge clk) begin
        if (beat_fire && beat_order_ok)
            staging[index] <= beat_data;
    end

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state               <= IDLE;
            index               <= 0;
            expected_beat       <= 0;
            last_burst          <= 0;
            canceled            <= 0;
            cmd_addr            <= 0;
            frame_result_status <= FRAME_REJECTED;
            frame_needs_fence   <= 0;
        end else if (txn_fault || (!link_ready && state != IDLE)) begin
            // Without a trusted result, only coordinated reset can clear ownership.
            state <= FAULT;
        end else if (txn_result_valid && txn_result_ready) begin
            if (!txn_result_write || txn_result_id != CLIENT_ID ||
                txn_result_status == 2'd3 ||
                (txn_result_status == TX_TRANSFERRED && state != WAIT_RESULT)) begin
                state <= FAULT;
            end else if (abort || canceled || txn_result_status == TX_CANCELED) begin
                frame_result_status <= FRAME_CANCELED;
                state <= REPORT;
            end else if (txn_result_status == TX_REJECTED) begin
                frame_result_status <= FRAME_REJECTED;
                state <= REPORT;
            end else if (last_burst) begin
                frame_result_status <= FRAME_TRANSFERRED;
                state <= REPORT;
            end else begin
                cmd_addr <= cmd_addr + 28'd128;
                index <= 0;
                state <= STAGE;
            end
        end else begin
            case (state)
                IDLE: if (start_valid && start_ready) begin
                    cmd_addr          <= start_native_base;
                    index             <= 0;
                    expected_beat     <= 0;
                    last_burst        <= 0;
                    canceled          <= 0;
                    frame_needs_fence <= 0;
                    frame_result_status <= FRAME_REJECTED;
                    state <= valid_base ? STAGE : REPORT;
                end
                STAGE, REQUEST: begin
                    if (abort) begin
                        frame_result_status <= FRAME_CANCELED;
                        state <= REPORT;
                    end else if (state == STAGE && beat_fire) begin
                        if (!beat_order_ok) begin
                            frame_result_status <= FRAME_BAD_BEAT;
                            state <= REPORT;
                        end else begin
                            expected_beat <= expected_beat + 1'b1;
                            index <= index + 1'b1;
                            if (&index) begin
                                last_burst <= beat_last;
                                state <= REQUEST;
                            end
                        end
                    end else if (cmd_valid && cmd_ready) begin
                        // Conservatively keep a fence obligation even if later canceled in FILL.
                        frame_needs_fence <= 1'b1;
                        state <= SEND;
                    end
                end
                SEND, WAIT_RESULT: begin
                    if (abort) canceled <= 1'b1;
                    if (wr_valid && wr_ready) begin
                        index <= index + 1'b1;
                        if (&index) state <= WAIT_RESULT;
                    end
                end
                REPORT: if (frame_result_valid && frame_result_ready) state <= IDLE;
                default: state <= FAULT;
            endcase
        end
    end
endmodule
