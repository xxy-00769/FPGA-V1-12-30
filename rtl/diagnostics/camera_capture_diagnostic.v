`timescale 1ns/1ps

// Internal CAM0 diagnostic. Commands, readiness declarations and all diagnostic
// outputs belong to ctrl_clk. A snapshot is a sample of counters, not health.
module camera_capture_diagnostic #(
    parameter integer CLOCK_HZ = 50000000,
    parameter integer SCCB_HZ = 100000,
    parameter integer WAIT_TICKS = 400,
    parameter ROTATE_180 = 0,
    parameter integer FRAME_WIDTH = 1280,
    parameter integer FRAME_HEIGHT = 720,
    parameter VSYNC_ACTIVE_HIGH = 1,
    parameter HREF_ACTIVE_HIGH = 1
) (
    input  wire        ctrl_clk,
    input  wire        async_reset_n,
    input  wire        power_ready,
    input  wire        xclk_ready,
    input  wire        init_start,
    input  wire        capture_request,
    input  wire        monitor_request,
    input  wire [31:0] pclk_timeout_cycles,
    input  wire [31:0] frame_timeout_cycles,
    input  wire        pclk,
    input  wire        vsync,
    input  wire        href,
    input  wire [7:0]  data,
    inout  wire        scl,
    inout  wire        sda,
    output wire        sensor_reset_n,
    output wire        start_ready,
    output wire        configured,
    output wire        failed,
    output wire [7:0]  init_error,
    output wire [15:0] last_register,
    output wire        capture_stopped,
    output wire        budget_error,
    output wire        pclk_timeout,
    output wire        frame_timeout,
    output wire        stream_healthy,
    output reg  [3:0]  diagnostic_status,
    input  wire        snapshot_request_valid,
    output wire        snapshot_request_ready,
    output wire        snapshot_response_valid,
    input  wire        snapshot_response_ready,
    output wire [31:0] snapshot_good,
    output wire [31:0] snapshot_bad,
    output wire        snapshot_first_pixel_valid,
    output wire [15:0] snapshot_first_pixel,
    output wire [63:0] snapshot_request_tick,
    output wire [63:0] snapshot_return_tick
);
    localparam [3:0] WAIT_READY = 0, WAIT_START = 1, INITIALIZING = 2,
        NOT_MONITORING = 3, WAIT_STREAM = 4, STREAM_OK = 5,
        INIT_FAILED = 8, NO_PCLK = 9, NO_GOOD_FRAME = 10, BAD_BUDGET = 11;
    wire ctrl_reset_n, pclk_reset_n, init_busy, monitor_active;
    wire [31:0] good_frames, bad_frames;
    wire pixel_valid, frame_start, frame_done, frame_good;
    wire [15:0] pixel_data;
    reg first_pixel_seen;
    reg [15:0] pending_first_pixel;
    reg [16:0] last_good_first_pixel;
    // The counter has already advanced when frame_done is visible. Forward
    // the committed pixel if a snapshot is written on that same edge.
    wire [16:0] first_pixel_sample = frame_done && frame_good && first_pixel_seen
                                   ? {1'b1, pending_first_pixel} : last_good_first_pixel;
    reset_sync control_reset (
        .clk(ctrl_clk), .async_reset_n(async_reset_n), .reset_n(ctrl_reset_n)
    );

    camera_frontend #(
        .CLOCK_HZ(CLOCK_HZ), .SCCB_HZ(SCCB_HZ), .WAIT_TICKS(WAIT_TICKS),
        .ROTATE_180(ROTATE_180), .FRAME_WIDTH(FRAME_WIDTH),
        .FRAME_HEIGHT(FRAME_HEIGHT), .VSYNC_ACTIVE_HIGH(VSYNC_ACTIVE_HIGH),
        .HREF_ACTIVE_HIGH(HREF_ACTIVE_HIGH)
    ) frontend (
        .ctrl_clk(ctrl_clk), .reset_n(ctrl_reset_n), .power_ready(power_ready),
        .xclk_ready(xclk_ready), .init_start(init_start),
        .capture_request(capture_request), .monitor_request(monitor_request),
        .pclk_timeout_cycles(pclk_timeout_cycles), .frame_timeout_cycles(frame_timeout_cycles),
        .scl(scl), .sda(sda), .sensor_reset_n(sensor_reset_n),
        .startup_ready(), .startup_phase(), .start_ready(start_ready), .init_busy(init_busy),
        .identified(), .configured(configured), .failed(failed), .sensor_id(),
        .confirmation_id(), .init_phase(), .error_stage(), .init_error(init_error),
        .last_register(last_register), .expected_value(), .observed_value(), .compare_mask(),
        .last_nacks(), .last_timeout(), .capture_allowed(), .capture_stopped(capture_stopped),
        .monitor_active(monitor_active), .budget_error(budget_error),
        .pclk_progress(), .frame_progress(),
        .pclk_seen(), .frame_seen(), .pclk_timeout(pclk_timeout), .frame_timeout(frame_timeout),
        .stream_healthy(stream_healthy), .pclk_timeout_count(), .frame_timeout_count(),
        .pclk(pclk), .vsync(vsync), .href(href), .data(data), .pclk_reset_n(pclk_reset_n),
        .capture_enable(), .pixel_valid(pixel_valid), .pixel_data(pixel_data), .pixel_x(), .pixel_y(),
        .frame_start(frame_start), .frame_id(), .frame_done(frame_done),
        .frame_good(frame_good), .result_frame_id(),
        .result_errors(), .good_frames(good_frames), .bad_frames(bad_frames)
    );

    always @(posedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) begin
            first_pixel_seen <= 0;
            pending_first_pixel <= 0;
            last_good_first_pixel <= 0;
        end else begin
            if (frame_start || frame_done) first_pixel_seen <= 0;
            else if (pixel_valid && !first_pixel_seen) begin
                first_pixel_seen <= 1;
                pending_first_pixel <= pixel_data;
            end
            last_good_first_pixel <= first_pixel_sample;
        end
    end

    // Registered for observation only. A missing PCLK takes priority over
    // its consequential frame timeout; neither state changes capture control.
    always @(posedge ctrl_clk or negedge ctrl_reset_n) begin
        if (!ctrl_reset_n) diagnostic_status <= WAIT_READY;
        else if (failed) diagnostic_status <= INIT_FAILED;
        else if (init_busy) diagnostic_status <= INITIALIZING;
        else if (start_ready) diagnostic_status <= WAIT_START;
        else if (!configured) diagnostic_status <= WAIT_READY;
        else if (!monitor_active) diagnostic_status <= NOT_MONITORING;
        else if (budget_error) diagnostic_status <= BAD_BUDGET;
        else if (pclk_timeout) diagnostic_status <= NO_PCLK;
        else if (frame_timeout) diagnostic_status <= NO_GOOD_FRAME;
        else if (stream_healthy) diagnostic_status <= STREAM_OK;
        else diagnostic_status <= WAIT_STREAM;
    end

    camera_stats_snapshot #(.INCLUDE_FIRST_PIXEL(1)) counters (
        .ctrl_clk(ctrl_clk), .pclk(pclk),
        .ctrl_reset_n(ctrl_reset_n), .pclk_reset_n(pclk_reset_n),
        .good_frames(good_frames), .bad_frames(bad_frames),
        .first_pixel_sample(first_pixel_sample),
        .request_valid(snapshot_request_valid), .request_ready(snapshot_request_ready),
        .response_valid(snapshot_response_valid), .response_ready(snapshot_response_ready),
        .snapshot_good(snapshot_good), .snapshot_bad(snapshot_bad),
        .snapshot_first_pixel({snapshot_first_pixel_valid, snapshot_first_pixel}),
        .snapshot_request_tick(snapshot_request_tick), .snapshot_return_tick(snapshot_return_tick)
    );
endmodule
