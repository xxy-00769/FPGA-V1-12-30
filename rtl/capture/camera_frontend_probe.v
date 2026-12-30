`timescale 1ns/1ps
// Isolated mapping/observation shell, NOT a board top or an ARM protocol.
// Each selector/data pair stays in its named clock domain. These are live
// combinational views, not snapshots, a lossless stream or a CDC interface.
module camera_frontend_probe #(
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
    input wire [2:0] ctrl_word_select,
    output reg [31:0] ctrl_word,

    input wire pclk,
    input wire vsync,
    input wire href,
    input wire [7:0] data,
    input wire [2:0] pixel_word_select,
    output reg [31:0] pixel_word
);
    wire startup_ready, start_ready, init_busy, identified, configured, failed;
    wire [2:0] startup_phase, init_phase, error_stage;
    wire [15:0] sensor_id, confirmation_id, last_register;
    wire [7:0] init_error, expected_value, observed_value, compare_mask;
    wire [3:0] last_nacks;
    wire last_timeout, capture_allowed, capture_stopped, monitor_active;
    wire budget_error, pclk_progress, frame_progress, pclk_seen, frame_seen;
    wire pclk_timeout, frame_timeout, stream_healthy;
    wire [31:0] pclk_timeout_count, frame_timeout_count;

    wire pclk_reset_n, capture_enable, pixel_valid, frame_start;
    wire frame_done, frame_good;
    wire [15:0] pixel_data, pixel_x, pixel_y;
    wire [31:0] frame_id, result_frame_id, good_frames, bad_frames;
    wire [7:0] result_errors;

    camera_frontend #(
        .CLOCK_HZ(CLOCK_HZ), .SCCB_HZ(SCCB_HZ), .WAIT_TICKS(WAIT_TICKS),
        .ROTATE_180(ROTATE_180), .FRAME_WIDTH(FRAME_WIDTH),
        .FRAME_HEIGHT(FRAME_HEIGHT), .VSYNC_ACTIVE_HIGH(VSYNC_ACTIVE_HIGH),
        .HREF_ACTIVE_HIGH(HREF_ACTIVE_HIGH),
        .OFFICE_WB(OFFICE_WB), .LIMIT_GAIN(LIMIT_GAIN)
    ) frontend (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n), .power_ready(power_ready),
        .xclk_ready(xclk_ready), .init_start(init_start),
        .capture_request(capture_request), .monitor_request(monitor_request),
        .pclk_timeout_cycles(pclk_timeout_cycles),
        .frame_timeout_cycles(frame_timeout_cycles), .scl(scl), .sda(sda),
        .sensor_reset_n(sensor_reset_n), .startup_ready(startup_ready),
        .startup_phase(startup_phase), .start_ready(start_ready),
        .init_busy(init_busy), .identified(identified), .configured(configured),
        .failed(failed), .sensor_id(sensor_id), .confirmation_id(confirmation_id),
        .init_phase(init_phase), .error_stage(error_stage), .init_error(init_error),
        .last_register(last_register), .expected_value(expected_value),
        .observed_value(observed_value), .compare_mask(compare_mask),
        .last_nacks(last_nacks), .last_timeout(last_timeout),
        .capture_allowed(capture_allowed), .capture_stopped(capture_stopped),
        .monitor_active(monitor_active), .budget_error(budget_error),
        .pclk_progress(pclk_progress), .frame_progress(frame_progress),
        .pclk_seen(pclk_seen), .frame_seen(frame_seen),
        .pclk_timeout(pclk_timeout), .frame_timeout(frame_timeout),
        .stream_healthy(stream_healthy), .pclk_timeout_count(pclk_timeout_count),
        .frame_timeout_count(frame_timeout_count),
        .pclk(pclk), .vsync(vsync), .href(href), .data(data),
        .pclk_reset_n(pclk_reset_n), .capture_enable(capture_enable),
        .pixel_valid(pixel_valid), .pixel_data(pixel_data),
        .pixel_x(pixel_x), .pixel_y(pixel_y), .frame_start(frame_start),
        .frame_id(frame_id), .frame_done(frame_done), .frame_good(frame_good),
        .result_frame_id(result_frame_id), .result_errors(result_errors),
        .good_frames(good_frames), .bad_frames(bad_frames)
    );

    always @* begin
        case (ctrl_word_select)
            0: ctrl_word = {14'd0, sensor_reset_n, stream_healthy,
                frame_timeout, pclk_timeout, frame_seen, pclk_seen,
                frame_progress, pclk_progress, budget_error, monitor_active,
                capture_stopped, capture_allowed, failed, configured,
                identified, init_busy, start_ready, startup_ready};
            1: ctrl_word = {confirmation_id, sensor_id};
            2: ctrl_word = {10'd0, last_timeout, last_nacks, error_stage,
                init_phase, startup_phase, init_error};
            3: ctrl_word = {16'd0, last_register};
            4: ctrl_word = {8'd0, compare_mask, observed_value, expected_value};
            5: ctrl_word = pclk_timeout_count;
            6: ctrl_word = frame_timeout_count;
            default: ctrl_word = 0;
        endcase
    end

    always @* begin
        case (pixel_word_select)
            0: pixel_word = {18'd0, result_errors, frame_good, frame_done,
                frame_start, pixel_valid, capture_enable, pclk_reset_n};
            1: pixel_word = {16'd0, pixel_data};
            2: pixel_word = {pixel_y, pixel_x};
            3: pixel_word = frame_id;
            4: pixel_word = result_frame_id;
            5: pixel_word = good_frames;
            6: pixel_word = bad_frames;
            default: pixel_word = 0;
        endcase
    end
endmodule
