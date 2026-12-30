`timescale 1ns/1ps
// RGB565 demo path only. One row may drain while the next is collected.
// A late completion invalidates the incoming frame, never the in-flight row.
module iq_write_lines #(
    parameter WIDTH = 1280, HEIGHT = 720,
    parameter TAG_FIRST_ROW = 0,
    parameter TRACK_FRAME_END = 0
) (
    input wire wr_clk, live_wr, frame_wr, armed_wr, wr_en,
    input wire [15:0] wr_data,
    output wire frame_allowed,
    output reg [11:0] wr_addr,
    output reg [31:0] write_data,
    output reg write_en,
    input wire ddr_clk, live_core, ddr_wdone,
    output wire rd_trig, rd_first,
    input wire vs_aligned, rd_skip, frame_byte_error,
    output wire rd_end, rd_good
);
    localparam TOKEN_BITS = TRACK_FRAME_END ? 4 : TAG_FIRST_ROW ? 2 : 1;
    reg [11:0] x, rows;
    reg [15:0] first;
    reg invalid, draining;
    reg [TOKEN_BITS-1:0] ack;
    wire [TOKEN_BITS-1:0] request, request_core, ack_wr;
    wire [TOKEN_BITS-1:0] changed = request_core ^ ack;
    wire close_frame, send_end, end_pending;

    // Only one toggle may be in flight. The changed bit identifies the row
    // as first/ordinary without a separately sampled frame pulse or tag bus.
    genvar i;
    generate for (i = 0; i < TOKEN_BITS; i = i + 1) begin : token
        cdc_bit_sync to_core (
            .clk(ddr_clk), .reset_n(live_core), .async_level(request[i]), .level(request_core[i])
        );
        cdc_bit_sync to_writer (
            .clk(wr_clk), .reset_n(live_wr), .async_level(ack[i]), .level(ack_wr[i])
        );
    end endgenerate
    assign frame_allowed = request == ack_wr && !end_pending;
    assign rd_trig = live_core && !draining && (|changed) && !rd_end;
    assign rd_first = TAG_FIRST_ROW && rd_trig &&
                      (|(changed & 2'b10));
    always @(posedge ddr_clk) begin
        if (!live_core) begin
            draining <= 0;
            ack <= 0;
        end else if (rd_end || (TRACK_FRAME_END && rd_trig && rd_skip)) begin
            ack <= request_core;
        end else if (rd_trig) begin
            draining <= 1;
        end else if (draining && ddr_wdone) begin
            draining <= 0;
            ack <= request_core;
        end
    end

    generate if (TRACK_FRAME_END) begin : frame_result
        reg vs_d, open, pending, pending_good, good_token, bad_token;
        wire ready = request == ack_wr;
        wire frame_ok = !invalid && x == 0 && rows == HEIGHT && !wr_en && !frame_byte_error;
        assign close_frame = open && vs_aligned && !vs_d;
        wire finish_frame = close_frame && rows != 0;
        assign end_pending = pending;
        assign send_end = live_wr && ready && (pending || finish_frame);
        assign rd_end = live_core && !draining && (|changed[3:2]);
        assign rd_good = rd_end && changed[2] && !changed[3];
        assign request[3:2] = {bad_token,good_token};

        // Queue EOF behind the previous row's real ACK, even if this VS
        // cannot arm a new frame. The verdict is held in one of two tokens.
        always @(posedge wr_clk) begin
            if (!live_wr) begin
                vs_d <= 1;
                open <= 0;
                pending <= 0;
                pending_good <= 0;
                good_token <= 0;
                bad_token <= 0;
            end else begin
                vs_d <= vs_aligned;
                if (frame_wr) open <= 1;
                else if (close_frame) open <= 0;
                if (send_end) begin
                    pending <= 0;
                    if (pending ? pending_good : frame_ok) good_token <= !good_token;
                    else bad_token <= !bad_token;
                end else if (finish_frame) begin
                    pending <= 1;
                    pending_good <= frame_ok;
                end
            end
        end
    end else begin : no_result
        assign close_frame = 1'b0;
        assign end_pending = 1'b0;
        assign send_end = 1'b0;
        assign rd_end = 1'b0;
        assign rd_good = 1'b0;
    end endgenerate

    localparam ROW_BITS = TAG_FIRST_ROW ? 2 : 1;
    reg [ROW_BITS-1:0] row_token;
    assign request[ROW_BITS-1:0] = row_token;
    always @(posedge wr_clk) begin
        write_en <= 0;
        if (!live_wr) row_token <= 0;
        if (!live_wr || frame_wr) begin
            wr_addr <= 0;
            x <= 0;
            rows <= 0;
            invalid <= wr_en;
        end else if (armed_wr && !invalid && !close_frame) begin
            if (write_en) wr_addr <= wr_addr + 1'b1;
            if (wr_en) begin
                if (x >= WIDTH || rows >= HEIGHT) begin
                    invalid <= 1;
                end else begin
                    x <= x + 1'b1;
                    if (!x[0]) first <= wr_data;
                    else begin
                        write_data <= {wr_data,first};
                        write_en <= 1;
                    end
                end
            end else if (x != 0) begin
                // The last packed word enters RAM at this edge. No request
                // can reach the reader until after the two-stage crossing.
                x <= 0;
                if (x == WIDTH && write_en && frame_allowed && !send_end) begin
                    rows <= rows + 1'b1;
                    if (TAG_FIRST_ROW && rows == 0)
                        row_token[ROW_BITS-1] <= !row_token[ROW_BITS-1];
                    else
                        row_token[0] <= !row_token[0];
                end else invalid <= 1;
            end
        end
    end

    // synthesis translate_off
    initial if (WIDTH != 1280 || HEIGHT != 720 || (TRACK_FRAME_END && !TAG_FIRST_ROW))
        $fatal(1, "Expected demo 720p geometry and tagged rows for EOF");
    // synthesis translate_on
endmodule
