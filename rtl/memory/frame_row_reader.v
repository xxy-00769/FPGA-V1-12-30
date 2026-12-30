`timescale 1ns/1ps

// DDR user clock only. A row is tentative until its terminal result; this
// module does not acknowledge that a separate pixel-clock consumer is idle.
module frame_row_reader #(
    parameter integer FRAME_WIDTH = 1280,
    parameter integer FRAME_HEIGHT = 720,
    parameter integer SLOT_BITS = 1
) (
    input  wire                   clk,
    input  wire                   reset_n,
    input  wire                   ddr_ready,
    input  wire                   shared_fault,
    input  wire [1:0]             display_valid,
    input  wire [2*SLOT_BITS-1:0] display_slot,
    input  wire [63:0]            display_epoch,
    input  wire [63:0]            display_frame_id,
    input  wire [55:0]            display_native_base,
    output wire [1:0]             row_claim,
    output wire                   fault,

    input  wire                   row_valid,
    output wire                   row_ready,
    input  wire                   row_camera,
    input  wire [SLOT_BITS-1:0]   row_slot,
    input  wire [31:0]            row_epoch,
    input  wire [31:0]            row_frame_id,
    input  wire [15:0]            row_y,
    input  wire                   abort,

    output wire                   read_cmd_valid,
    input  wire                   read_cmd_ready,
    output reg  [27:0]            read_cmd_addr,
    output wire [3:0]             read_cmd_len,
    output wire                   read_cancel,
    input  wire                   read_valid,
    output wire                   read_ready,
    input  wire [255:0]           read_data,
    input  wire                   read_last,
    input  wire                   read_result_valid,
    output wire                   read_result_ready,
    input  wire [1:0]             read_result_status,

    output wire                   beat_valid,
    input  wire                   beat_ready,
    output wire [255:0]           beat_data,
    output reg  [11:0]            beat_index,
    output wire                   beat_row_last,
    output wire                   result_valid,
    input  wire                   result_ready,
    output reg  [1:0]             result_status,
    output reg                    result_camera,
    output reg  [SLOT_BITS-1:0]   result_slot,
    output reg  [31:0]            result_epoch,
    output reg  [31:0]            result_frame_id,
    output reg  [15:0]            result_y
);
    localparam integer ROW_ADDR_UNITS = FRAME_WIDTH / 2;
    localparam [31:0] FRAME_EXTENT = ROW_ADDR_UNITS * FRAME_HEIGHT;
    localparam [11:0] LAST_BEAT = FRAME_WIDTH/16 - 1;
    localparam VALID_GEOMETRY = FRAME_WIDTH >= 256 && FRAME_WIDTH <= 65536 &&
                                FRAME_WIDTH % 256 == 0 &&
                                FRAME_HEIGHT > 0 && FRAME_HEIGHT <= 65536 &&
                                FRAME_EXTENT <= 32'd268435456;
    localparam [2:0] IDLE = 0, OFFER = 1, IN_FLIGHT = 2, REPORT = 3, FAULT = 4;
    localparam [1:0] TRANSFERRED = 0, CANCELED = 1, REJECTED = 2;

    reg [2:0] state;
    reg seen_ready, canceled, burst_done, claimed;
    reg [27:0] claimed_base;

    wire [27:0] offer_base = display_native_base[28*row_camera +: 28];
    wire [32:0] frame_limit = {5'b0, offer_base} + {1'b0, FRAME_EXTENT};
    wire [31:0] row_offset = ROW_ADDR_UNITS * row_y;
    wire [27:0] row_addr = offer_base + row_offset[27:0];
    wire admitted = VALID_GEOMETRY && row_y < FRAME_HEIGHT && offer_base[6:0] == 0 &&
                    frame_limit <= 33'd268435456 && display_valid[row_camera] &&
                    display_slot[SLOT_BITS*row_camera +: SLOT_BITS] == row_slot &&
                    display_epoch[32*row_camera +: 32] == row_epoch &&
                    display_frame_id[32*row_camera +: 32] == row_frame_id;
    wire descriptor_live = display_valid[result_camera] &&
                           display_slot[SLOT_BITS*result_camera +: SLOT_BITS] == result_slot &&
                           display_epoch[32*result_camera +: 32] == result_epoch &&
                           display_frame_id[32*result_camera +: 32] == result_frame_id &&
                           display_native_base[28*result_camera +: 28] == claimed_base;
    wire stop = abort || canceled || !descriptor_live;
    wire burst_last = &beat_index[3:0];
    wire row_last = beat_index == LAST_BEAT;
    wire usable = reset_n && ddr_ready && !fault;
    wire beat_fire = beat_valid && beat_ready;

    assign fault = reset_n && (shared_fault || state == FAULT || (seen_ready && !ddr_ready));
    assign row_ready = usable && state == IDLE && !abort;
    assign row_claim = claimed ? (2'b01 << result_camera) : 2'b00;
    assign read_cmd_valid = usable && state == OFFER && !stop;
    assign read_cmd_len = 4'd15;
    // Register-driven cancel breaks the combinational ring through arbiter/native_burst fault.
    // read_ready and beat_valid already drop immediately on stop, so no stale beat is accepted.
    assign read_cancel = state == IN_FLIGHT && canceled;
    assign read_ready = usable && state == IN_FLIGHT && !stop && !burst_done && beat_ready;
    assign read_result_ready = usable && state == IN_FLIGHT;
    assign beat_valid = usable && state == IN_FLIGHT && !stop && !burst_done && read_valid;
    assign beat_data = read_data;
    assign beat_row_last = beat_valid && row_last;
    assign result_valid = usable && state == REPORT;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= IDLE;
            seen_ready <= 0;
            canceled <= 0;
            burst_done <= 0;
            claimed <= 0;
            claimed_base <= 0;
            read_cmd_addr <= 0;
            beat_index <= 0;
            result_status <= REJECTED;
            result_camera <= 0;
            result_slot <= 0;
            result_epoch <= 0;
            result_frame_id <= 0;
            result_y <= 0;
        end else begin
            if (ddr_ready) seen_ready <= 1;
            if (fault)
                state <= FAULT;
            else case (state)
                IDLE: if (row_valid && row_ready) begin
                    result_camera <= row_camera;
                    result_slot <= row_slot;
                    result_epoch <= row_epoch;
                    result_frame_id <= row_frame_id;
                    result_y <= row_y;
                    claimed_base <= offer_base;
                    read_cmd_addr <= row_addr;
                    claimed <= admitted;
                    canceled <= 0;
                    burst_done <= 0;
                    beat_index <= 0;
                    result_status <= REJECTED;
                    state <= admitted ? OFFER : REPORT;
                end
                OFFER: begin
                    if (stop) begin
                        result_status <= CANCELED;
                        state <= REPORT;
                    end else if (read_cmd_valid && read_cmd_ready)
                        state <= IN_FLIGHT;
                end
                IN_FLIGHT: begin
                    if (stop) canceled <= 1;
                    if ((beat_fire && read_last != burst_last) ||
                        (read_result_valid && read_result_status == 2'd3))
                        state <= FAULT;
                    else if (read_result_valid && read_result_ready) begin
                        if (stop || read_result_status == CANCELED) begin
                            result_status <= CANCELED;
                            state <= REPORT;
                        end else if (read_result_status == REJECTED) begin
                            result_status <= REJECTED;
                            state <= REPORT;
                        end else if (!burst_done)
                            state <= FAULT;
                        else if (row_last) begin
                            result_status <= TRANSFERRED;
                            state <= REPORT;
                        end else begin
                            read_cmd_addr <= read_cmd_addr + 28'd128;
                            beat_index <= beat_index + 1'b1;
                            burst_done <= 0;
                            state <= OFFER;
                        end
                    end else if (beat_fire) begin
                        if (burst_last)
                            burst_done <= 1;
                        else
                            beat_index <= beat_index + 1'b1;
                    end
                end
                REPORT: if (result_valid && result_ready) begin
                    claimed <= 0;
                    state <= IDLE;
                end
                default: state <= FAULT;
            endcase
        end
    end
endmodule
