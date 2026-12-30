`timescale 1ns/1ps

// Test frames in the DDR user domain. EOF describes the input, not DDR visibility.
module ddr_test_pattern_source #(
    parameter integer FRAME_WIDTH = 1280,
    parameter integer FRAME_HEIGHT = 720
) (
    input wire clk,
    input wire reset_n,
    input wire start_valid,
    output wire start_ready,
    input wire sink_start_ready,
    input wire [31:0] start_frame_id,
    output wire event_valid,
    input wire event_ready,
    output reg [123:0] event_data
);
    localparam LEGAL_GEOMETRY = FRAME_WIDTH >= 16 && FRAME_WIDTH <= 2048 &&
                                FRAME_WIDTH % 16 == 0 &&
                                FRAME_HEIGHT >= 1 && FRAME_HEIGHT <= 1024;
    localparam [10:0] LAST_X = FRAME_WIDTH - 1;
    localparam [9:0] LAST_Y = FRAME_HEIGHT - 1, HALF_HEIGHT = FRAME_HEIGHT / 2;
    localparam integer BAR_WIDTH = FRAME_WIDTH / 8;
    localparam [1:0] IDLE = 0, SOF = 1, PIXEL = 2, EOF = 3;
    reg [1:0] state;
    reg [31:0] frame_id;
    reg [10:0] x;
    reg [9:0] y;

    // Constant thresholds also support legal widths that are not powers of two.
    wire [15:0] bars = x <     BAR_WIDTH ? 16'h0000 :
                       x < 2 * BAR_WIDTH ? 16'hffff :
                       x < 3 * BAR_WIDTH ? 16'hf800 :
                       x < 4 * BAR_WIDTH ? 16'h07e0 :
                       x < 5 * BAR_WIDTH ? 16'h001f :
                       x < 6 * BAR_WIDTH ? 16'hffe0 :
                       x < 7 * BAR_WIDTH ? 16'h07ff : 16'hf81f;
    wire [15:0] ramp = {x[4:0], y[4:0] ^ x[9:5], x[10], y[9:5]};
    wire border = x == 0 || x == LAST_X || y == 0 || y == LAST_Y;
    // The first and last DDR beats identify the frame even on same-parity slot reuse.
    wire [15:0] pixel = y == 0 && x == 11'd1 ? frame_id[15:0] :
                        y == 0 && x == 11'd2 ? frame_id[31:16] :
                        y == LAST_Y && x == LAST_X-11'd1 ? ~frame_id[31:16] :
                        y == LAST_Y && x == LAST_X ? ~frame_id[15:0] :
                        border ? (frame_id[0] ? 16'hf81f : 16'hffff) :
                        y < HALF_HEIGHT ? bars : (frame_id[0] ? ~ramp : ramp);

    assign start_ready = reset_n && LEGAL_GEOMETRY && state == IDLE && sink_start_ready;
    assign event_valid = reset_n && LEGAL_GEOMETRY && state != IDLE;
    always @* begin
        // Keep the flags, result ID, event ID and payload in camera_event_cdc order.
        case (state)
            SOF:   event_data = {4'b1000, 8'd0, 32'd0, frame_id, 48'd0};
            PIXEL: event_data = {4'b0001, 8'd0, 32'd0, frame_id, 6'd0, y, 5'd0, x, pixel};
            EOF:   event_data = {4'b0110, 8'd0, frame_id, 32'd0, 48'd0};
            default: event_data = 124'd0;
        endcase
    end

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= IDLE;
            frame_id <= 0;
            x <= 0;
            y <= 0;
        end else if (start_valid && start_ready) begin
            state <= SOF;
            frame_id <= start_frame_id;
            x <= 0;
            y <= 0;
        end else if (event_valid && event_ready) begin
            case (state)
                SOF: state <= PIXEL;
                PIXEL: begin
                    if (x != LAST_X) x <= x + 1'b1;
                    else if (y != LAST_Y) begin
                        x <= 0;
                        y <= y + 1'b1;
                    end else state <= EOF;
                end
                EOF: state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule
