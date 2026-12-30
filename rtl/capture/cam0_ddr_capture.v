`timescale 1ns/1ps

// Tentative CAM0 events for the DDR domain. The caller owns session revocation:
// dropping grant is not a substitute for resetting both ends and invalidating
// downstream transactions on DDR loss, overflow, or a stopped clock.
module cam0_ddr_capture #(
    parameter integer FRAME_WIDTH = 1280,
    parameter integer FRAME_HEIGHT = 720,
    parameter integer CAPTURE_ON_NEGEDGE = 0
) (
    input wire session_reset_n,
    input wire pclk, ddr_clk,
    input wire capture_grant,  // DDR-clock level, held during a live session
    input wire dvp_vsync, dvp_href,
    input wire [7:0] dvp_d,
    input wire event_ready,
    output wire stream_ready, stream_fault,  // DDR domain, independent of grant
    output wire event_valid,
    output wire [123:0] event_data,
    output wire pclk_reset_n,
    output wire frame_done, frame_good,       // PCLK-local verdict
    output wire [31:0] good_frames, bad_frames  // PCLK-local DVP verdicts
);
    wire ddr_reset_n, grant_pclk, source_ready;
    reg grant_ddr, capture_started;
    wire pixel_valid, frame_start;
    wire [15:0] raw_pixel, pixel_x, pixel_y;
    wire [31:0] frame_id, result_frame_id;
    wire [7:0] result_errors;

    reset_sync cam_release (.clk(pclk), .async_reset_n(session_reset_n),
        .reset_n(pclk_reset_n));
    reset_sync grant_release (.clk(ddr_clk), .async_reset_n(session_reset_n),
        .reset_n(ddr_reset_n));
    always @(posedge ddr_clk or negedge ddr_reset_n) begin
        if (!ddr_reset_n) grant_ddr <= 0;
        else grant_ddr <= capture_grant && stream_ready;
    end
    cdc_bit_sync grant_sync (.clk(pclk), .reset_n(pclk_reset_n),
        .async_level(grant_ddr), .level(grant_pclk));

    // Wait for both FIFO ends once. Later FIFO full is an event loss with a
    // sticky fault, not permission to hide events from an unstoppable sensor.
    always @(posedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) capture_started <= 0;
        else if (!grant_pclk) capture_started <= 0;
        else if (source_ready) capture_started <= 1;
    end

    // First stage DVP input sampling. When CAPTURE_ON_NEGEDGE=1, sample pins on
    // falling PCLK (placing both T12 and W6 clock insertion delays in the center of
    // the 84 MHz OV5640 data eye), then re-register on posedge with zero LUTs.
    reg [7:0] data;
    reg href, vsync;
    generate if (CAPTURE_ON_NEGEDGE) begin : negedge_capture
        reg [7:0] data_neg;
        reg href_neg, vsync_neg;
        always @(negedge pclk) begin
            data_neg <= dvp_d;
            href_neg <= dvp_href;
            vsync_neg <= dvp_vsync;
        end
        always @(posedge pclk) begin
            data <= data_neg;
            href <= href_neg;
            vsync <= vsync_neg;
        end
    end else begin : posedge_capture
        always @(posedge pclk) begin
            data <= dvp_d;
            href <= dvp_href;
            vsync <= dvp_vsync;
        end
    end endgenerate
    camera_dvp_rx #(.FRAME_WIDTH(FRAME_WIDTH), .FRAME_HEIGHT(FRAME_HEIGHT)) receiver (
        .pclk(pclk), .reset_n(pclk_reset_n),
        .capture_enable(capture_started && grant_pclk),
        .data(data), .href(href), .vsync(vsync),
        .pixel_valid(pixel_valid), .pixel_data(raw_pixel), .pixel_x(pixel_x), .pixel_y(pixel_y),
        .frame_start(frame_start), .frame_id(frame_id), .frame_done(frame_done),
        .frame_good(frame_good), .result_frame_id(result_frame_id), .result_errors(result_errors),
        .good_frames(good_frames), .bad_frames(bad_frames)
    );

    // The one TEST5 sensor-space to RGB565 swap, before the frame store.
    wire [15:0] rgb565 = {raw_pixel[4:0], raw_pixel[10:5], raw_pixel[15:11]};
    camera_event_cdc events (
        .reset_n(session_reset_n), .pclk(pclk),
        .pixel_valid(pixel_valid), .pixel_data(rgb565), .pixel_x(pixel_x), .pixel_y(pixel_y),
        .frame_start(frame_start), .frame_id(frame_id), .frame_done(frame_done),
        .frame_good(frame_good), .result_frame_id(result_frame_id), .result_errors(result_errors),
        .source_ready(source_ready), .source_overflow(), .source_fault(),
        .sink_clk(ddr_clk), .sink_cancel(1'b0), .sink_fault(stream_fault),
        .sink_link_ready(stream_ready), .event_valid(event_valid),
        .event_ready(event_ready), .event_data(event_data)
    );
endmodule
