`timescale 1ns/1ps
// One camera, no automatic start/retry, board assumptions or frame publication.
// reset_n asserts asynchronously and MUST release synchronously to ctrl_clk;
// it resets both ends of every handshake. Ready declarations are ctrl_clk levels,
// not physical power/XCLK probes. Budgets change only with monitoring disabled.
module camera_frontend #(
    parameter integer CLOCK_HZ = 50000000,
    parameter integer SCCB_HZ = 100000,
    parameter integer WAIT_TICKS = 400,
    parameter ROTATE_180 = 0,
    parameter integer FRAME_WIDTH = 1280,
    parameter integer FRAME_HEIGHT = 720,
    parameter VSYNC_ACTIVE_HIGH = 1,
    parameter HREF_ACTIVE_HIGH = 1,
    parameter OFFICE_WB = 0,
    parameter LIMIT_GAIN = 0
) (
    input wire ctrl_clk,
    input wire reset_n,
    input wire power_ready,
    input wire xclk_ready,
    input wire init_start,
    input wire capture_request,
    input wire monitor_request,
    input wire [31:0] pclk_timeout_cycles,
    input wire [31:0] frame_timeout_cycles,
    inout wire scl,
    inout wire sda,
    output wire sensor_reset_n,

    // ctrl_clk domain: no raw pixel-domain flags or multi-bit counters here.
    output wire startup_ready,
    output wire [2:0] startup_phase,
    output wire start_ready,
    output wire init_busy,
    output wire identified,
    output wire configured,
    output wire failed,
    output wire [15:0] sensor_id,
    output wire [15:0] confirmation_id,
    output wire [2:0] init_phase,
    output wire [2:0] error_stage,
    output wire [7:0] init_error,
    output wire [15:0] last_register,
    output wire [7:0] expected_value,
    output wire [7:0] observed_value,
    output wire [7:0] compare_mask,
    output wire [3:0] last_nacks,
    output wire last_timeout,
    output wire capture_allowed,
    output wire capture_stopped,
    output wire monitor_active,
    output wire budget_error,
    output wire pclk_progress,
    output wire frame_progress,
    output wire pclk_seen,
    output wire frame_seen,
    output wire pclk_timeout,
    output wire frame_timeout,
    output wire stream_healthy,
    output wire [31:0] pclk_timeout_count,
    output wire [31:0] frame_timeout_count,

    // PCLK domain ONLY: tentative pixels, final verdict and local statistics.
    // Consumers in another domain need FIFO/descriptors/coherent snapshots.
    input wire pclk,
    input wire vsync,
    input wire href,
    input wire [7:0] data,
    output wire pclk_reset_n,
    output wire capture_enable,
    output wire pixel_valid,
    output wire [15:0] pixel_data,
    output wire [15:0] pixel_x,
    output wire [15:0] pixel_y,
    output wire frame_start,
    output wire [31:0] frame_id,
    output wire frame_done,
    output wire frame_good,
    output wire [31:0] result_frame_id,
    output wire [7:0] result_errors,
    output wire [31:0] good_frames,
    output wire [31:0] bad_frames
);
    // Direct declarations revoke the ctrl-domain permission before the
    // registered startup/configured status catches up. PCLK still has CDC delay.
    assign capture_allowed = configured && startup_ready &&
        power_ready && xclk_ready && !failed;
    assign monitor_active = monitor_request && capture_request && capture_allowed;

    camera_startup_ctrl #(.CLOCK_HZ(CLOCK_HZ)) startup (
        .clk(ctrl_clk), .reset_n(reset_n), .power_ready(power_ready),
        .xclk_ready(xclk_ready), .sensor_reset_n(sensor_reset_n),
        .startup_ready(startup_ready), .phase(startup_phase)
    );
    camera_ov5640_init #(
        .CLOCK_HZ(CLOCK_HZ), .SCCB_HZ(SCCB_HZ),
        .WAIT_TICKS(WAIT_TICKS), .ROTATE_180(ROTATE_180),
        .OFFICE_WB(OFFICE_WB), .LIMIT_GAIN(LIMIT_GAIN)
    ) initializer (
        .clk(ctrl_clk), .reset_n(reset_n), .start(init_start),
        .startup_ready(startup_ready), .start_ready(start_ready),
        .scl(scl), .sda(sda), .busy(init_busy), .identified(identified),
        .configured(configured), .failed(failed), .sensor_id(sensor_id),
        .confirmation_id(confirmation_id), .phase(init_phase),
        .error_stage(error_stage), .error_code(init_error),
        .last_register(last_register), .expected_value(expected_value),
        .observed_value(observed_value), .compare_mask(compare_mask),
        .last_nacks(last_nacks), .last_timeout(last_timeout),
        .runtime_request(1'b0), .runtime_bars(1'b0), .runtime_ready(), .runtime_done()
    );
    camera_capture_ctrl control (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n), .configured(capture_allowed),
        .capture_request(capture_request), .pclk(pclk),
        .pclk_reset_n(pclk_reset_n), .capture_enable(capture_enable),
        .capture_stopped(capture_stopped)
    );
    camera_dvp_rx #(
        .FRAME_WIDTH(FRAME_WIDTH), .FRAME_HEIGHT(FRAME_HEIGHT),
        .VSYNC_ACTIVE_HIGH(VSYNC_ACTIVE_HIGH), .HREF_ACTIVE_HIGH(HREF_ACTIVE_HIGH)
    ) receiver (
        .pclk(pclk), .reset_n(pclk_reset_n), .capture_enable(capture_enable),
        .vsync(vsync), .href(href), .data(data),
        .pixel_valid(pixel_valid), .pixel_data(pixel_data),
        .pixel_x(pixel_x), .pixel_y(pixel_y),
        .frame_start(frame_start), .frame_id(frame_id),
        .frame_done(frame_done), .frame_good(frame_good),
        .result_frame_id(result_frame_id), .result_errors(result_errors),
        .good_frames(good_frames), .bad_frames(bad_frames)
    );
    // Diagnostic health must not feed back into capture permission.
    camera_stream_watchdog watchdog (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n), .monitor_enable(monitor_active),
        .pclk_timeout_cycles(pclk_timeout_cycles),
        .frame_timeout_cycles(frame_timeout_cycles),
        .pclk(pclk), .frame_done(frame_done), .frame_good(frame_good),
        .budget_error(budget_error), .pclk_progress(pclk_progress),
        .frame_progress(frame_progress), .pclk_seen(pclk_seen),
        .frame_seen(frame_seen), .pclk_timeout(pclk_timeout),
        .frame_timeout(frame_timeout), .stream_healthy(stream_healthy),
        .pclk_timeout_count(pclk_timeout_count),
        .frame_timeout_count(frame_timeout_count)
    );
endmodule
