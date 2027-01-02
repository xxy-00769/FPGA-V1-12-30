`timescale 1ns/1ps

// One line slot, shared reset. The header is stored in the dual-clock RAM;
// only the request/acknowledge toggles cross as fabric signals.
module display_row_mailbox #(
    parameter integer FRAME_WIDTH = 1280,
    parameter integer DESC_WIDTH = 82
) (
    input  wire         write_clk,
    input  wire         pixel_clk,
    input  wire         reset_n,

    input  wire         begin_valid,
    output wire         begin_ready,
    input  wire [DESC_WIDTH-1:0] begin_desc,
    input  wire         beat_valid,
    output wire         beat_ready,
    input  wire [255:0] beat_data,
    input  wire [11:0]  beat_index,
    input  wire         result_valid,
    output wire         result_ready,
    input  wire [DESC_WIDTH-1:0] result_desc,
    input  wire         result_good,
    input  wire         abort_line,
    output reg          row_committed,
    output reg          row_discarded,

    output wire         line_valid,
    output reg  [DESC_WIDTH-1:0] line_desc,
    input  wire         line_release,
    input  wire         pixel_request,
    input  wire [12:0]  pixel_x,
    output reg          pixel_valid,
    output wire [15:0]  pixel_rgb565
);
    localparam [9:0] LINE_BEATS = FRAME_WIDTH / 16;
    localparam [8:0] HEADER_ADDR = 9'h1ff;
    localparam LEGAL_WIDTH = FRAME_WIDTH >= 16 && FRAME_WIDTH <= 8176 && FRAME_WIDTH % 16 == 0 &&
                             DESC_WIDTH > 0 && DESC_WIDTH <= 256;
    localparam [1:0] WR_IDLE = 0, WR_FILL = 1, WR_HEADER = 2, WR_HELD = 3;
    localparam [1:0] PX_IDLE = 0, PX_READ_HEADER = 1, PX_LATCH_HEADER = 2, PX_HELD = 3;

    wire write_reset_n, pixel_reset_n;
    reset_sync wr_reset (.clk(write_clk), .async_reset_n(reset_n), .reset_n(write_reset_n));
    reset_sync px_reset (.clk(pixel_clk), .async_reset_n(reset_n), .reset_n(pixel_reset_n));

    reg publish_token, release_token;
    wire token_at_pixel, token_at_write;
    cdc_bit_sync publish_sync (
        .clk(pixel_clk), .reset_n(pixel_reset_n), .async_level(publish_token), .level(token_at_pixel)
    );
    cdc_bit_sync release_sync (
        .clk(write_clk), .reset_n(write_reset_n), .async_level(release_token), .level(token_at_write)
    );

    reg [1:0] write_state, pixel_state;
    reg [DESC_WIDTH-1:0] write_desc;
    reg [9:0] written;
    reg poisoned;
    reg [3:0] pixel_lane;
    wire beat_fire = beat_valid && beat_ready;
    wire index_ok = written < LINE_BEATS && beat_index == {2'b0, written};
    wire write_beat = beat_fire && index_ok && !poisoned && !abort_line;
    wire final_beat = beat_fire && index_ok && written + 1'b1 == LINE_BEATS;
    wire full_line = (written == LINE_BEATS || final_beat) && (!beat_fire || index_ok);
    wire write_header = write_reset_n && write_state == WR_HEADER && !abort_line;
    wire read_header = pixel_reset_n && pixel_state == PX_READ_HEADER;
    wire read_pixel = line_valid && !line_release && pixel_request && pixel_x < FRAME_WIDTH;
    wire [255:0] read_data;

    assign begin_ready = write_reset_n && LEGAL_WIDTH && write_state == WR_IDLE;
    assign beat_ready = write_reset_n && write_state == WR_FILL;
    assign result_ready = beat_ready;
    assign line_valid = pixel_reset_n && pixel_state == PX_HELD;
    assign pixel_rgb565 = pixel_valid ? read_data[16*pixel_lane +: 16] : 16'd0;

    ipml_sdpram_v1_13_event_fifo #(
        .c_WR_ADDR_WIDTH(9), .c_WR_DATA_WIDTH(256),
        .c_RD_ADDR_WIDTH(9), .c_RD_DATA_WIDTH(256), .c_OUTPUT_REG(0),
        .c_WR_CLK_EN(1), .c_RD_CLK_EN(1), .c_RESET_TYPE("ASYNC_RESET")
    ) rows (
        // Key the 256-bit data/addr muxes on local write_state (not abort_line) to avoid
        // fanning abort_line out across 256 BRAM data inputs; wr_en still gates on write_header.
        .wr_data((write_state == WR_HEADER) ? {{(256-DESC_WIDTH){1'b0}}, write_desc} : beat_data),
        .wr_addr((write_state == WR_HEADER) ? HEADER_ADDR : written[8:0]), .wr_en(write_header || write_beat),
        .wr_clk(write_clk), .wr_clk_en(1'b1), .wr_rst(!write_reset_n),
        .wr_byte_en(4'b1111), .wr_addr_strobe(1'b0),
        // Enable BRAM read whenever the mailbox owns the read side (header fetch or held line);
        // pixel_valid/pixel_rgb565 still gate strictly on read_pixel, keeping output bit-exact
        // while removing the multi-level line_desc/scan_y comparator from all 32 BRAM CEB pins.
        .rd_data(read_data), .rd_addr(read_header ? HEADER_ADDR : pixel_x[12:4]),
        .rd_clk(pixel_clk), .rd_clk_en(read_header || line_valid), .rd_rst(!pixel_reset_n),
        .rd_oce(1'b1), .rd_addr_strobe(1'b0)
    );

    always @(posedge write_clk or negedge write_reset_n) begin
        if (!write_reset_n) begin
            write_state <= WR_IDLE;
            publish_token <= 0;
            write_desc <= 0;
            written <= 0;
            poisoned <= 0;
            row_committed <= 0;
            row_discarded <= 0;
        end else begin
            row_committed <= 0;
            row_discarded <= 0;
            case (write_state)
                WR_IDLE: if (begin_valid && begin_ready && !abort_line) begin
                    write_desc <= begin_desc;
                    written <= 0;
                    poisoned <= 0;
                    write_state <= WR_FILL;
                end
                WR_FILL: begin
                    if (abort_line || (beat_fire && !index_ok)) poisoned <= 1;
                    if (write_beat) written <= written + 1'b1;
                    if (result_valid && result_ready) begin
                        if (full_line && result_good && result_desc == write_desc &&
                            !poisoned && !abort_line)
                            write_state <= WR_HEADER;
                        else begin
                            row_discarded <= 1;
                            write_state <= WR_IDLE;
                        end
                    end
                end
                WR_HEADER: begin
                    if (write_header) begin
                        publish_token <= !publish_token;
                        row_committed <= 1;
                        write_state <= WR_HELD;
                    end else begin
                        row_discarded <= 1;
                        write_state <= WR_IDLE;
                    end
                end
                WR_HELD: if (token_at_write == publish_token) write_state <= WR_IDLE;
            endcase
        end
    end

    always @(posedge pixel_clk or negedge pixel_reset_n) begin
        if (!pixel_reset_n) begin
            pixel_state <= PX_IDLE;
            release_token <= 0;
            pixel_valid <= 0;
            pixel_lane <= 0;
            line_desc <= 0;
        end else begin
            pixel_valid <= read_pixel;
            if (read_pixel) pixel_lane <= pixel_x[3:0];
            case (pixel_state)
                PX_IDLE: if (token_at_pixel != release_token) pixel_state <= PX_READ_HEADER;
                PX_READ_HEADER: pixel_state <= PX_LATCH_HEADER;
                PX_LATCH_HEADER: begin
                    line_desc <= read_data[DESC_WIDTH-1:0];
                    pixel_state <= PX_HELD;
                end
                PX_HELD: if (line_release) begin
                    release_token <= token_at_pixel;
                    pixel_state <= PX_IDLE;
                end
            endcase
        end
    end
endmodule
