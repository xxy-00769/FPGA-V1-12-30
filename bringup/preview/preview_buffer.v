`timescale 1ns/1ps

// Two physical pages, one outstanding publication. Both local resets must
// assert together. An ACK at vertical blank releases the *previous* page.
module preview_buffer #(
    parameter PAGE_CHECK = 0
) (
    input wire pclk, pclk_reset_n, pixel_valid,
    input wire [15:0] pixel_data, pixel_x, pixel_y,
    input wire frame_start, frame_done, frame_good,
    input wire pix_clk, pix_reset_n, hs, vs, de,
    input wire [11:0] x, y,
    output reg hs_out, vs_out, de_out,
    output reg [15:0] rgb565,
    input wire diag_bars, diag_aborted, diag_held
);
    localparam [15:0] SAMPLES = 16'd57600;
    reg publish, display_page, visible, taking;
    reg [15:0] written;
    wire page_pix, ack_cam;
    preview_bit_sync ready_sync (
        .clk(pix_clk), .reset_n(pix_reset_n), .async_level(publish), .level(page_pix)
    );
    preview_bit_sync ack_sync (
        .clk(pclk), .reset_n(pclk_reset_n), .async_level(display_page), .level(ack_cam)
    );
    wire free_page = publish == ack_cam;
    wire commit = frame_done && frame_good && taking && written == SAMPLES;
    wire sample = pixel_valid && taking && written < SAMPLES &&
                  pixel_x[1:0] == 0 && pixel_y[1:0] == 0;
    wire [15:0] rgb = {pixel_data[4:0],pixel_data[10:5],pixel_data[15:11]};
    always @(posedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) begin
            publish <= 0;
            taking <= 0;
            written <= 0;
        end else if (frame_start || frame_done) begin
            if (commit) publish <= !publish;
            // The DVP receiver closes and opens frames on the same edge.
            // Do not start halfway through a frame when an ACK arrives.
            taking <= frame_start && free_page && !commit;
            written <= 0;
        end else if (sample) written <= written + 1'b1;
    end

    reg vs_d;
    wire scan_boundary = vs && !vs_d && !de;
    wire swap_page = scan_boundary && page_pix != display_page;
    always @(posedge pix_clk or negedge pix_reset_n) begin
        if (!pix_reset_n) begin
            vs_d <= 0;
            visible <= 0;
            display_page <= 0;
        end else begin
            vs_d <= vs;
            if (swap_page) begin
                display_page <= page_pix;
                visible <= 1;
            end
        end
    end

    wire [15:0] address = {y[9:2],8'b0} + {2'b0,y[9:2],6'b0} + {7'b0,x[10:2]};
    wire [15:0] page_data [0:1];
    wire reading = de && visible && pix_reset_n;
    genvar page;
    generate for (page = 0; page < 2; page = page + 1) begin : pages
        ipml_sdpram_v1_13_event_fifo #(
            .c_WR_ADDR_WIDTH(16), .c_WR_DATA_WIDTH(16),
            .c_RD_ADDR_WIDTH(16), .c_RD_DATA_WIDTH(16), .c_OUTPUT_REG(0),
            .c_WR_CLK_EN(1), .c_RD_CLK_EN(1), .c_RESET_TYPE("ASYNC_RESET")
        ) storage (
            .wr_data(rgb), .wr_addr(written), .wr_en(sample && publish != page),
            .wr_clk(pclk), .wr_clk_en(1'b1), .wr_rst(!pclk_reset_n),
            .wr_byte_en(4'b1111), .wr_addr_strobe(1'b0),
            .rd_data(page_data[page]), .rd_addr(address), .rd_clk(pix_clk),
            .rd_clk_en(reading && display_page == page), .rd_rst(!pix_reset_n),
            .rd_oce(1'b1), .rd_addr_strobe(1'b0)
        );
    end endgenerate

    reg [2:0] sync_ram, sync_pixel;
    reg read_valid, read_page;
    reg [15:0] color;
    wire [15:0] read_word = page_data[read_page];
    wire check_overlay;
    wire [15:0] check_color;
    generate if (PAGE_CHECK) begin : check_diag
        reg read_anchor;
        wire stats_valid, bars, held, checked, scan_invalid, crc_fault;
        wire [6:0] good_frames, bad_frames;
        wire [127:0] lane_counts;
        // One raster position per stored pixel, aligned with the RAM output.
        always @(posedge pix_clk)
            read_anchor <= x[1:0] == 0 && y[1:0] == 0;
        preview_page_check monitor (
            .wr_clk(pclk), .wr_reset_n(pclk_reset_n), .wr_sample(sample),
            .wr_start(frame_start), .wr_done(frame_done), .wr_good(frame_good),
            .wr_aborted(diag_aborted), .wr_bars(diag_bars), .wr_publish(commit),
            .wr_page(!publish), .wr_word({rgb[4:0],rgb[10:5],rgb[15:11]}),
            .rd_clk(pix_clk), .rd_reset_n(pix_reset_n), .rd_sample(read_valid && read_anchor),
            .rd_boundary(scan_boundary), .rd_select(swap_page), .rd_page(page_pix),
            .rd_held(diag_held), .rd_word({read_word[4:0],read_word[10:5],read_word[15:11]}),
            .stats_valid(stats_valid), .bars(bars), .held(held), .checked(checked),
            .scan_invalid(scan_invalid), .crc_fault(crc_fault),
            .good_frames(good_frames), .bad_frames(bad_frames),
            .lane_counts(lane_counts)
        );
        preview_check_panel panel (
            .pix_clk(pix_clk), .pix_reset_n(pix_reset_n),
            .x(x), .y(y), .stats_valid(stats_valid), .bars(bars), .held(held),
            .checked(checked), .scan_invalid(scan_invalid), .crc_fault(crc_fault), .good_frames(good_frames),
            .bad_frames(bad_frames), .lane_counts(lane_counts),
            .overlay(check_overlay), .color(check_color)
        );
    end else begin : no_check
        assign check_overlay = 0;
        assign check_color = 0;
    end endgenerate

    always @(posedge pix_clk) begin
        sync_ram <= pix_reset_n ? {hs,vs,de} : 3'd0;
        sync_pixel <= pix_reset_n ? sync_ram : 3'd0;
        read_valid <= reading;
        read_page <= display_page;
        color <= check_overlay && sync_ram[0] ? check_color : (read_valid ? read_word : 16'd0);
    end
    always @(negedge pix_clk) begin
        {hs_out,vs_out,de_out} <= sync_pixel;
        rgb565 <= color;
    end
endmodule
