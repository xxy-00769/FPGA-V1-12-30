`timescale 1ns/1ps

// Pixel domain only. Count a presentation only when the entire camera
// window was served, with the same epoch and frame ID on every line.
// When SINGLE_CYCLE_LINE=0 (any multi-pixel scanline where last_pixel never
// coincides with first_pixel or line_first), frame_key!=last_key is pre-evaluated
// into frame_diff_r during the scan window so last_pixel has zero 64-bit compare
// latency at 148.4375 MHz while preserving exact cycle-for-cycle pulse timing.
module display_frame_stats #(
    parameter integer SINGLE_CYCLE_LINE = 1
) (
    input  wire        clk,
    input  wire        reset_n,
    input  wire        in_window,
    input  wire        first_pixel,
    input  wire        last_pixel,
    input  wire        line_first,
    input  wire        lease_live,
    input  wire        pixel_used,
    input  wire [63:0] line_key,
    output reg         presented,
    output reg         distinct_presented,
    output reg         incomplete,
    output reg  [31:0] presented_count,
    output reg  [31:0] distinct_count,
    output reg  [31:0] incomplete_count
);
    reg all_used, attempted, have_last, frame_diff_r;
    reg [63:0] frame_key, last_key;
    wire [63:0] current_key = first_pixel ? line_key : frame_key;
    wire key_match = first_pixel || !line_first || (line_key == frame_key);
    wire sample_good = pixel_used && key_match;
    wire full_window = (first_pixel || all_used) && sample_good;
    wire full_last = SINGLE_CYCLE_LINE ? full_window : (all_used && pixel_used);
    wire use_expected = lease_live || pixel_used || (!first_pixel && attempted);

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            all_used <= 0;
            attempted <= 0;
            have_last <= 0;
            frame_diff_r <= 1'b1;
            frame_key <= 0;
            last_key <= 0;
            presented <= 0;
            distinct_presented <= 0;
            incomplete <= 0;
            presented_count <= 0;
            distinct_count <= 0;
            incomplete_count <= 0;
        end else begin
            if (presented) presented_count <= presented_count + 1'b1;
            if (distinct_presented) distinct_count <= distinct_count + 1'b1;
            if (incomplete) incomplete_count <= incomplete_count + 1'b1;
            presented <= 0;
            distinct_presented <= 0;
            incomplete <= 0;
            if (in_window) begin
                if (first_pixel) frame_key <= line_key;
                else frame_diff_r <= !have_last || (frame_key != last_key);
                all_used <= full_window;
                attempted <= use_expected;
                if (last_pixel) begin
                    presented <= full_last;
                    incomplete <= use_expected && !full_last;
                    if (full_last) begin
                        distinct_presented <= SINGLE_CYCLE_LINE ?
                            (!have_last || current_key != last_key) : frame_diff_r;
                        have_last <= 1'b1;
                        last_key <= SINGLE_CYCLE_LINE ? current_key : frame_key;
                    end
                end
            end
        end
    end
endmodule
