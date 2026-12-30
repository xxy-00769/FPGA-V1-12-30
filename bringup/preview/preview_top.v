`timescale 1ns/1ps

// Warm-JTAG diagnostic only. The host must establish that module power and
// its oscillator are stable before configuration. Neither is sensed here.
module preview_top #(
    parameter integer MODE_HOLD_CYCLES = 600000000,
    parameter integer MODE_SETTLE_CYCLES = 12500000,
    parameter integer MODE_FREEZE_CYCLES = 150000000
) (
    input wire sys_clk, cmos1_pclk, cmos1_vsync, cmos1_href,
    input wire [7:0] cmos1_data,
    inout wire cmos1_scl, cmos1_sda,
    output wire cmos1_reset,
    output wire rstn_out, iic_tx_scl,
    inout wire iic_tx_sda,
    output wire pix_clk, vs_out, hs_out, de_out,
    output wire [7:0] r_out, g_out, b_out
);
    `include "preview_settings.vh"
    wire locked, cfg_clk, cfg_reset_n, warm_por, ctrl_reset_n, pix_reset_n, pclk_reset_n;
    pll u_pll (
        .clkin1(sys_clk), .clkout0(pix_clk), .clkout1(cfg_clk),
        .clkout2(), .pll_lock(locked)
    );
    power_on_reset warm_delay (.clk(sys_clk), .reset_n(warm_por));
    // A single asynchronous source; do not fan out a sys_clk-domain POR
    // register to the asynchronous reset pins of the two other domains.
    reset_sync ctrl_release (.clk(sys_clk), .async_reset_n(locked), .reset_n(ctrl_reset_n));
    reset_sync pix_release (.clk(pix_clk), .async_reset_n(locked), .reset_n(pix_reset_n));
    reset_sync cam_release (.clk(cmos1_pclk), .async_reset_n(locked), .reset_n(pclk_reset_n));
    hdmi720_reset tx_reset (
        .cfg_clk(cfg_clk), .locked(locked), .cfg_reset_n(cfg_reset_n), .rstn_out(rstn_out)
    );
    hdmi720_tx tx (
        .clk(cfg_clk), .rst_n(rstn_out), .scl(iic_tx_scl), .sda(iic_tx_sda), .init_over_tx()
    );

    reg [7:0] data;
    reg href, vsync;
    always @(posedge cmos1_pclk) begin
        data <= cmos1_data;
        href <= cmos1_href;
        vsync <= cmos1_vsync;
    end
    wire startup_ready, start_ready, configured, failed, capture_enable;
    wire runtime_request, runtime_bars, runtime_ready, runtime_done, capture_grant;
    wire applied_bars, frozen, diag_bars, diag_held;
    wire valid, frame_start, frame_done, frame_good;
    wire [7:0] frame_errors;
    wire [15:0] pixel, column, row;
    reg issued;
    always @(posedge sys_clk or negedge ctrl_reset_n) begin
        if (!ctrl_reset_n) issued <= 0;
        else if (start_ready) issued <= 1;
    end
    camera_startup_ctrl startup (
        .clk(sys_clk), .reset_n(ctrl_reset_n), .power_ready(warm_por), .xclk_ready(warm_por),
        .sensor_reset_n(cmos1_reset), .startup_ready(startup_ready), .phase()
    );
    camera_ov5640_init #(
        .OFFICE_WB(OFFICE_WB), .LIMIT_GAIN(LIMIT_GAIN), .SENSOR_COLOR_BAR(SENSOR_COLOR_BAR),
        .RUNTIME_COLOR_BAR(PREVIEW_RUNTIME_COLOR_BAR)
    ) initializer (
        .clk(sys_clk), .reset_n(ctrl_reset_n), .start(start_ready && !issued),
        .startup_ready(startup_ready), .start_ready(start_ready),
        .scl(cmos1_scl), .sda(cmos1_sda), .configured(configured), .failed(failed),
        .busy(), .identified(), .sensor_id(), .confirmation_id(), .phase(), .error_stage(),
        .error_code(), .last_register(), .expected_value(), .observed_value(),
        .compare_mask(), .last_nacks(), .last_timeout(),
        .runtime_request(runtime_request), .runtime_bars(runtime_bars),
        .runtime_ready(runtime_ready), .runtime_done(runtime_done)
    );
    generate if (PREVIEW_RUNTIME_COLOR_BAR) begin : mode_diag
        preview_mode_switch #(
            .HOLD_CYCLES(MODE_HOLD_CYCLES), .SETTLE_CYCLES(MODE_SETTLE_CYCLES),
            .FREEZE_CYCLES(PREVIEW_PAGE_CHECK ? MODE_FREEZE_CYCLES : 0)
        )
        controller (
            .clk(sys_clk), .reset_n(ctrl_reset_n), .configured(configured), .failed(failed),
            .pclk(cmos1_pclk), .pclk_reset_n(pclk_reset_n), .capture_enable(capture_enable),
            .capture_grant(capture_grant), .runtime_request(runtime_request),
            .runtime_bars(runtime_bars), .runtime_ready(runtime_ready), .runtime_done(runtime_done),
            .applied_bars(applied_bars), .frozen(frozen)
        );
    end else begin : snapshot
        assign capture_grant = configured;
        assign runtime_request = 1'b0;
        assign runtime_bars = 1'b0;
        assign applied_bars = 1'b0;
        assign frozen = 1'b0;
    end endgenerate
    generate if (PREVIEW_PAGE_CHECK) begin : page_diag
        preview_bit_sync applied_bars_sync (
            .clk(cmos1_pclk), .reset_n(pclk_reset_n), .async_level(applied_bars), .level(diag_bars)
        );
        preview_bit_sync frozen_sync (
            .clk(pix_clk), .reset_n(pix_reset_n), .async_level(frozen), .level(diag_held)
        );
    end else begin : no_page_diag
        assign diag_bars = 0;
        assign diag_held = 0;
    end endgenerate
    preview_bit_sync grant_sync (
        .clk(cmos1_pclk), .reset_n(pclk_reset_n),
        .async_level(capture_grant), .level(capture_enable)
    );
    camera_dvp_rx receiver (
        .pclk(cmos1_pclk), .reset_n(pclk_reset_n), .capture_enable(capture_enable),
        .data(data), .href(href), .vsync(vsync), .pixel_valid(valid), .pixel_data(pixel),
        .pixel_x(column), .pixel_y(row), .frame_start(frame_start),
        .frame_done(frame_done), .frame_good(frame_good), .frame_id(),
        .result_frame_id(), .result_errors(frame_errors), .good_frames(), .bad_frames()
    );

    wire hs, vs, de;
    wire [11:0] x, y;
    wire [15:0] rgb;
    sync_vg raster (
        .clk(pix_clk), .rstn(pix_reset_n),
        .vs_out(vs), .hs_out(hs), .de_out(de), .de_re(), .x_act(x), .y_act(y)
    );
    preview_buffer #(.PAGE_CHECK(PREVIEW_PAGE_CHECK)) preview (
        .pclk(cmos1_pclk), .pclk_reset_n(pclk_reset_n),
        .pixel_valid(valid), .pixel_data(pixel), .pixel_x(column), .pixel_y(row),
        .frame_start(frame_start), .frame_done(frame_done), .frame_good(frame_good),
        .pix_clk(pix_clk), .pix_reset_n(pix_reset_n), .hs(hs), .vs(vs), .de(de), .x(x), .y(y),
        .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out), .rgb565(rgb),
        .diag_bars(diag_bars), .diag_aborted(frame_errors[4]), .diag_held(diag_held)
    );
    // Keep the reference demo's zero-extension for all three comparisons.
    assign r_out = {rgb[15:11],3'b000};
    assign g_out = {rgb[10:5],2'b00};
    assign b_out = {rgb[4:0],3'b000};
endmodule
