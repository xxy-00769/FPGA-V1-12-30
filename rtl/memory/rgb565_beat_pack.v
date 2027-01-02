`timescale 1ns/1ps

// Packs one raster per start. Data and completion remain tentative.
module rgb565_beat_pack #(
    parameter FRAME_WIDTH = 1280,
    parameter FRAME_HEIGHT = 720
) (
    input  wire         clk,
    input  wire         reset_n,
    input  wire         start_valid,
    output wire         start_ready,
    input  wire         abort,
    input  wire         pixel_valid,
    output wire         pixel_ready,
    input  wire [15:0]  pixel_x,
    input  wire [15:0]  pixel_y,
    input  wire [15:0]  pixel_data,
    output wire         beat_valid,
    input  wire         beat_ready,
    output reg  [255:0] beat_data,
    output reg  [27:0]  beat_index,
    output wire         beat_last,
    output reg          packed_frame_done,
    output reg          geometry_error
);
    localparam LEGAL_GEOMETRY = FRAME_WIDTH >= 16 && FRAME_WIDTH <= 65536 &&
                                FRAME_WIDTH % 16 == 0 &&
                                FRAME_HEIGHT >= 1 && FRAME_HEIGHT <= 65536;
    localparam [15:0] LAST_X = FRAME_WIDTH - 1;
    localparam [15:0] LAST_Y = FRAME_HEIGHT - 1;

    reg [15:0] next_x, next_y;
    reg active, raster_done, beat_pending;
    wire enabled = reset_n && !abort;
    wire beat_fire = beat_valid && beat_ready;
    wire pixel_fire = pixel_valid && pixel_ready;
    wire coord_ok = pixel_x == next_x && pixel_y == next_y;
    wire last_in_row = next_x == LAST_X;
    wire last_lane = next_x[3:0] == 4'd15;

    assign start_ready = enabled && LEGAL_GEOMETRY && !active;
    assign pixel_ready = enabled && active && !raster_done && (!beat_pending || beat_ready);
    assign beat_valid = enabled && beat_pending;
    assign beat_last = beat_valid && raster_done;

    // Gate beat_data lane registers on local state only (next_x advances solely on valid
    // pixel_fire && coord_ok && !abort, so overwriting the active unadvanced lane is harmless
    // while removing the 12-level arb_fault/pixel_ready chain from all 256 beat_data CE pins).
    // Invariant: beat_pending can only be 1 when next_x[3:0] == 4'd0, so lanes 1..15 never
    // need beat_ready at all; lane 0 allows simultaneous beat handoff + next beat pixel 0.
    wire lane0_write_en  = active && !raster_done && (!beat_pending || beat_ready);
    wire lane1p_write_en = active && !raster_done && !beat_pending;

    genvar i;
    generate for (i = 0; i < 16; i = i + 1) begin : rgb_lane
        localparam [3:0] LANE = i;
        if (i == 0) begin : l0
            always @(posedge clk) begin
                if (lane0_write_en && next_x[3:0] == 4'd0)
                    beat_data[15:0] <= pixel_data;
            end
        end else begin : l1p
            always @(posedge clk) begin
                if (lane1p_write_en && next_x[3:0] == LANE)
                    beat_data[16*i +: 16] <= pixel_data;
            end
        end
    end endgenerate

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            next_x            <= 16'd0;
            next_y            <= 16'd0;
            active            <= 1'b0;
            raster_done       <= 1'b0;
            beat_pending      <= 1'b0;
            beat_index        <= 28'd0;
            packed_frame_done <= 1'b0;
            geometry_error    <= 1'b0;
        end else begin
            packed_frame_done <= 1'b0;
            if (abort) begin
                active       <= 1'b0;
                raster_done  <= 1'b0;
                beat_pending <= 1'b0;
            end else if (start_valid && start_ready) begin
                active         <= 1'b1;
                next_x         <= 16'd0;
                next_y         <= 16'd0;
                beat_index     <= 28'd0;
                geometry_error <= 1'b0;
            end else begin
                if (beat_fire) begin
                    beat_pending <= 1'b0;
                    if (raster_done) begin
                        active            <= 1'b0;
                        raster_done       <= 1'b0;
                        packed_frame_done <= 1'b1;
                    end else
                        beat_index <= beat_index + 1'b1;
                end
                if (pixel_fire) begin
                    if (!coord_ok) begin
                        geometry_error <= 1'b1;
                        active         <= 1'b0;
                        beat_pending   <= 1'b0;
                    end else begin
                        if (last_lane)
                            beat_pending <= 1'b1;
                        if (last_in_row) begin
                            next_x <= 16'd0;
                            if (next_y == LAST_Y)
                                raster_done <= 1'b1;
                            else
                                next_y <= next_y + 1'b1;
                        end else
                            next_x <= next_x + 1'b1;
                    end
                end
            end
        end
    end
endmodule
