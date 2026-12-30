`timescale 1ns/1ps

// A sidecar for the existing video pages, not a second DVP receiver. Each
// fingerprint tests one bit plane of the stored (not discarded) pixels.
module preview_page_check #(
    parameter integer SAMPLES = 57600
) (
    input wire wr_clk, wr_reset_n, wr_sample, wr_start, wr_done, wr_good,
    input wire wr_aborted, wr_bars, wr_publish, wr_page,
    input wire [15:0] wr_word,
    input wire rd_clk, rd_reset_n, rd_sample, rd_boundary, rd_select, rd_page, rd_held,
    input wire [15:0] rd_word,
    output reg stats_valid, bars, held, checked, scan_invalid, crc_fault,
    output reg [6:0] good_frames, bad_frames,
    output reg [127:0] lane_counts
);
    localparam [15:0] SAMPLE_COUNT = SAMPLES;
    localparam integer META_WIDTH = 144;
    reg [127:0] write_crc, read_crc, expected_crc;
    reg [6:0] good, bad;
    reg frame_bars, select_d;
    reg [15:0] observed;
    wire [6:0] next_good = (&good) ? good : good + 1'b1;

    function [127:0] crc_step(input [127:0] previous, input [15:0] word_in);
        integer lane;
        reg [7:0] lane_crc;
        begin
            for (lane = 0; lane < 16; lane = lane + 1) begin
                lane_crc = previous[8*lane +: 8];
                crc_step[8*lane +: 8] = {lane_crc[6:0],1'b0} ^
                    ((lane_crc[7] ^ word_in[lane]) ? 8'h07 : 8'h00);
            end
        end
    endfunction

    always @(posedge wr_clk or negedge wr_reset_n) begin
        if (!wr_reset_n) begin
            write_crc <= 0;
            frame_bars <= 0;
            good <= 0;
            bad <= 0;
        end else begin
            if (wr_start) frame_bars <= wr_bars;
            if (wr_start || wr_done) write_crc <= 0;
            else if (wr_sample) write_crc <= crc_step(write_crc, wr_word);
            if (wr_start && wr_bars != frame_bars) begin
                good <= 0;
                bad <= 0;
            end else if (wr_done) begin
                if (wr_good) good <= next_good;
                else if (!wr_aborted && !(&bad)) bad <= bad + 1'b1;
            end
        end
    end

    // The same publish/ACK handshake as the video RAM owns these two words.
    // On publish the sidecar records the old frame's CRC before it is reset.
    wire [META_WIDTH-1:0] selected;
    ipml_sdpram_v1_13_event_fifo #(
        .c_WR_ADDR_WIDTH(9), .c_WR_DATA_WIDTH(META_WIDTH),
        .c_RD_ADDR_WIDTH(9), .c_RD_DATA_WIDTH(META_WIDTH), .c_OUTPUT_REG(0),
        .c_WR_CLK_EN(1), .c_RD_CLK_EN(1), .c_RESET_TYPE("ASYNC_RESET")
    ) reference (
        .wr_data({1'b0, frame_bars, next_good, bad, write_crc}),
        .wr_addr({8'b0,wr_page}), .wr_en(wr_publish),
        .wr_clk(wr_clk), .wr_clk_en(1'b1), .wr_rst(!wr_reset_n),
        .wr_byte_en(4'b1111), .wr_addr_strobe(1'b0),
        .rd_data(selected), .rd_addr({8'b0,rd_page}), .rd_clk(rd_clk),
        .rd_clk_en(rd_select), .rd_rst(!rd_reset_n), .rd_oce(1'b1), .rd_addr_strobe(1'b0)
    );

    integer i;
    always @(posedge rd_clk or negedge rd_reset_n) begin
        if (!rd_reset_n) begin
            select_d <= 0;
            stats_valid <= 0;
            bars <= 0;
            held <= 0;
            checked <= 0;
            scan_invalid <= 0;
            crc_fault <= 0;
            good_frames <= 0;
            bad_frames <= 0;
            read_crc <= 0;
            expected_crc <= 0;
            observed <= 0;
            lane_counts <= 0;
        end else begin
            select_d <= rd_select;
            if (rd_boundary) begin
                held <= rd_held;
                if (stats_valid && observed == SAMPLE_COUNT) begin
                    checked <= 1;
                    if (read_crc != expected_crc) crc_fault <= 1;
                    for (i = 0; i < 16; i = i + 1)
                        if (read_crc[8*i +: 8] != expected_crc[8*i +: 8] &&
                            !(&lane_counts[8*i +: 8]))
                            lane_counts[8*i +: 8] <= lane_counts[8*i +: 8] + 1'b1;
                end else if (stats_valid) scan_invalid <= 1;
                observed <= 0;
                read_crc <= 0;
            end else if (rd_sample && stats_valid && observed <= SAMPLE_COUNT) begin
                observed <= observed + 1'b1;
                read_crc <= crc_step(read_crc, rd_word);
            end
            if (select_d) begin
                {bars, good_frames, bad_frames, expected_crc} <= selected[142:0];
                stats_valid <= 1;
                if (!stats_valid || bars != selected[142]) begin
                    checked <= 0;
                    scan_invalid <= 0;
                    crc_fault <= 0;
                    lane_counts <= 0;
                end
            end
        end
    end
endmodule
