`timescale 1ns/1ps
// Single PCLK domain. Pixels are tentative until frame_done && frame_good.
// reset_n release and capture_enable must already be synchronized to pclk.
// Supported dimensions: 1..65534. The first byte is the high byte, no RGB swap.
module camera_dvp_rx #(
    parameter integer FRAME_WIDTH = 1280,
    parameter integer FRAME_HEIGHT = 720,
    parameter VSYNC_ACTIVE_HIGH = 1,
    parameter HREF_ACTIVE_HIGH = 1
) (
    input wire pclk,
    input wire reset_n,
    input wire capture_enable,
    input wire vsync,
    input wire href,
    input wire [7:0] data,
    output reg pixel_valid,
    output reg [15:0] pixel_data,
    output reg [15:0] pixel_x,
    output reg [15:0] pixel_y,
    output reg frame_start,
    output reg [31:0] frame_id,
    output reg frame_done,
    output reg frame_good,
    output reg [31:0] result_frame_id,
    output reg [7:0] result_errors,
    output reg [31:0] good_frames,
    output reg [31:0] bad_frames
);
    localparam [7:0] ERR_ODD = 8'h01, ERR_WIDTH = 8'h02,
                     ERR_HEIGHT = 8'h04, ERR_SYNC = 8'h08,
                     ERR_ABORT = 8'h10;
    localparam [15:0] WIDTH_LIMIT = FRAME_WIDTH + 1;
    localparam [15:0] HEIGHT_LIMIT = FRAME_HEIGHT + 1;

    reg vsync_d, href_d, opened, half_byte;
    reg [7:0] high_byte, frame_errors;
    reg [15:0] line_pixels, lines;
    reg [31:0] next_frame_id;
    wire blank = VSYNC_ACTIVE_HIGH ? vsync : !vsync;
    wire line_active = HREF_ACTIVE_HIGH ? href : !href;
    wire boundary = blank && !vsync_d;
    wire line_close = href_d && (!line_active || blank);
    reg [7:0] observed_errors, closing_errors;
    reg [15:0] closed_lines;

    // Include line end on the same edge as VSYNC in the closing verdict.
    always @* begin
        observed_errors = frame_errors;
        closed_lines = lines;
        if (line_close) begin
            if (half_byte) observed_errors = observed_errors | ERR_ODD;
            if (line_pixels != FRAME_WIDTH)
                observed_errors = observed_errors | ERR_WIDTH;
            if (lines < HEIGHT_LIMIT) closed_lines = lines + 1'b1;
        end
        if (line_active && blank) observed_errors = observed_errors | ERR_SYNC;
        if (line_active && !blank && lines >= FRAME_HEIGHT)
            observed_errors = observed_errors | ERR_HEIGHT;
        if (line_active && !blank && half_byte && line_pixels >= FRAME_WIDTH)
            observed_errors = observed_errors | ERR_WIDTH;
        closing_errors = observed_errors;
        if (closed_lines != FRAME_HEIGHT)
            closing_errors = closing_errors | ERR_HEIGHT;
    end

    always @(posedge pclk or negedge reset_n) begin
        if (!reset_n) begin
            vsync_d <= 0;
            href_d <= 0;
            opened <= 0;
            half_byte <= 0;
            high_byte <= 0;
            frame_errors <= 0;
            line_pixels <= 0;
            lines <= 0;
            next_frame_id <= 0;
            pixel_valid <= 0;
            pixel_data <= 0;
            pixel_x <= 0;
            pixel_y <= 0;
            frame_start <= 0;
            frame_id <= 0;
            frame_done <= 0;
            frame_good <= 0;
            result_frame_id <= 0;
            result_errors <= 0;
            good_frames <= 0;
            bad_frames <= 0;
        end else begin
            vsync_d <= blank;
            href_d <= line_active && !blank && capture_enable;
            pixel_valid <= 0;
            frame_start <= 0;
            frame_done <= 0;
            if (!capture_enable) begin
                if (opened) begin
                    frame_done <= 1;
                    frame_good <= 0;
                    result_frame_id <= frame_id;
                    result_errors <= observed_errors | ERR_ABORT;
                    bad_frames <= bad_frames + 1'b1;
                end
                opened <= 0;
                half_byte <= 0;
                frame_errors <= 0;
                line_pixels <= 0;
                lines <= 0;
            end else if (boundary) begin
                if (opened) begin
                    frame_done <= 1;
                    frame_good <= closing_errors == 0;
                    result_frame_id <= frame_id;
                    result_errors <= closing_errors;
                    if (closing_errors == 0) good_frames <= good_frames + 1'b1;
                    else bad_frames <= bad_frames + 1'b1;
                end
                opened <= 1;
                frame_start <= 1;
                frame_id <= next_frame_id;
                next_frame_id <= next_frame_id + 1'b1;
                half_byte <= 0;
                line_pixels <= 0;
                lines <= 0;
                frame_errors <= line_active ? ERR_SYNC : 8'd0;
            end else if (opened) begin
                frame_errors <= observed_errors;
                if (blank) begin
                    half_byte <= 0;
                end else if (line_active) begin
                    half_byte <= !half_byte;
                    if (!half_byte) high_byte <= data;
                    else begin
                        if (line_pixels < WIDTH_LIMIT)
                            line_pixels <= line_pixels + 1'b1;
                        if (observed_errors == 0) begin
                            pixel_valid <= 1;
                            pixel_data <= {high_byte, data};
                            pixel_x <= line_pixels;
                            pixel_y <= lines;
                        end
                    end
                end else begin
                    half_byte <= 0;
                    line_pixels <= 0;
                    if (line_close) lines <= closed_lines;
                end
            end
        end
    end
endmodule
