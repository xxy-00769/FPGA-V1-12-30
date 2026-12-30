`timescale 1ns/1ps

// Optional readout only: channels 0/1/2 are capture/DDR/display.
// Use the counter producers' local resets, all asserted by the same session
// reset and synchronously released in each domain. The consumer must discard
// pre-reset samples when ctrl_reset_n asserts; ticks are not session IDs.
module cam0_video_stats (
    input wire ctrl_clk, ctrl_reset_n,
    input wire pclk, pclk_reset_n,
    input wire ddr_clk, ddr_reset_n,
    input wire pixel_clk, pixel_reset_n,
    input wire [31:0] camera_good_count, camera_bad_count,
    input wire [31:0] ddr_published_count, display_distinct_count,
    input wire [2:0] request_valid, response_ready,
    output wire [2:0] request_ready, response_valid,
    output wire [31:0] snapshot_camera_good, snapshot_camera_bad,
    output wire [31:0] snapshot_ddr_published, snapshot_display_distinct,
    // Slice [64*channel +: 64] bounds the sample edge in ctrl_clk ticks.
    // Only use the pair and payload while that channel's response_valid is high.
    output wire [191:0] snapshot_request_ticks, snapshot_return_ticks
);
    camera_stats_snapshot capture (
        .ctrl_clk(ctrl_clk), .ctrl_reset_n(ctrl_reset_n),
        .pclk(pclk), .pclk_reset_n(pclk_reset_n),
        .good_frames(camera_good_count), .bad_frames(camera_bad_count),
        .first_pixel_sample(17'd0), .snapshot_first_pixel(),
        .request_valid(request_valid[0]), .request_ready(request_ready[0]),
        .response_valid(response_valid[0]), .response_ready(response_ready[0]),
        .snapshot_good(snapshot_camera_good), .snapshot_bad(snapshot_camera_bad),
        .snapshot_request_tick(snapshot_request_ticks[0 +: 64]),
        .snapshot_return_tick(snapshot_return_ticks[0 +: 64])
    );

    camera_stats_snapshot publish (
        .ctrl_clk(ctrl_clk), .ctrl_reset_n(ctrl_reset_n),
        .pclk(ddr_clk), .pclk_reset_n(ddr_reset_n),
        .good_frames(ddr_published_count), .bad_frames(32'd0),
        .first_pixel_sample(17'd0), .snapshot_first_pixel(),
        .request_valid(request_valid[1]), .request_ready(request_ready[1]),
        .response_valid(response_valid[1]), .response_ready(response_ready[1]),
        .snapshot_good(snapshot_ddr_published), .snapshot_bad(),
        .snapshot_request_tick(snapshot_request_ticks[64 +: 64]),
        .snapshot_return_tick(snapshot_return_ticks[64 +: 64])
    );

    camera_stats_snapshot display_stats (
        .ctrl_clk(ctrl_clk), .ctrl_reset_n(ctrl_reset_n),
        .pclk(pixel_clk), .pclk_reset_n(pixel_reset_n),
        .good_frames(display_distinct_count), .bad_frames(32'd0),
        .first_pixel_sample(17'd0), .snapshot_first_pixel(),
        .request_valid(request_valid[2]), .request_ready(request_ready[2]),
        .response_valid(response_valid[2]), .response_ready(response_ready[2]),
        .snapshot_good(snapshot_display_distinct), .snapshot_bad(),
        .snapshot_request_tick(snapshot_request_ticks[128 +: 64]),
        .snapshot_return_tick(snapshot_return_ticks[128 +: 64])
    );
endmodule
