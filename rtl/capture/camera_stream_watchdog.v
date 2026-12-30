`timescale 1ns/1ps
// Per-camera activity evidence, not an FPS meter or a frame publication gate.
// All inputs except PCLK/frame verdict belong to ctrl_clk. Budgets stay stable
// while enabled; zero is invalid. reset_n must release synchronously to ctrl_clk.
module camera_stream_watchdog (
    input wire ctrl_clk,
    input wire reset_n,
    input wire monitor_enable,
    input wire [31:0] pclk_timeout_cycles,
    input wire [31:0] frame_timeout_cycles,
    input wire pclk,
    input wire frame_done,
    input wire frame_good,
    output wire budget_error,
    output reg pclk_progress,
    output reg frame_progress,
    output reg pclk_seen,
    output reg frame_seen,
    output reg pclk_timeout,
    output reg frame_timeout,
    output wire stream_healthy,
    output reg [31:0] pclk_timeout_count,
    output reg [31:0] frame_timeout_count
);
    wire pixel_reset_n;
    reg pclk_request, frame_request;
    wire pclk_request_pixel, frame_request_pixel;
    reg pclk_ack, frame_ack;
    wire pclk_ack_ctrl, frame_ack_ctrl;
    reg pclk_qualified, frame_qualified;
    reg [31:0] pclk_age, frame_age;
    wire armed = monitor_enable && !budget_error;
    wire pclk_reply = pclk_request == pclk_ack_ctrl;
    wire frame_reply = frame_request == frame_ack_ctrl;
    wire pclk_observed = armed && pclk_qualified && pclk_reply;
    wire frame_observed = armed && frame_qualified && frame_reply;
    wire pclk_expired = armed && !pclk_observed && !pclk_timeout &&
        (pclk_age >= pclk_timeout_cycles - 1'b1);
    wire frame_expired = armed && !frame_observed && !frame_timeout &&
        (frame_age >= frame_timeout_cycles - 1'b1);
    wire activity_expired = pclk_expired || frame_expired;

    assign budget_error = monitor_enable &&
        ((pclk_timeout_cycles == 0) || (frame_timeout_cycles == 0));
    assign stream_healthy = armed && pclk_seen && frame_seen &&
        !pclk_timeout && !frame_timeout;

    reset_sync pixel_reset (
        .clk(pclk), .async_reset_n(reset_n), .reset_n(pixel_reset_n)
    );
    cdc_bit_sync pclk_request_sync (
        .clk(pclk), .reset_n(pixel_reset_n),
        .async_level(pclk_request), .level(pclk_request_pixel)
    );
    cdc_bit_sync frame_request_sync (
        .clk(pclk), .reset_n(pixel_reset_n),
        .async_level(frame_request), .level(frame_request_pixel)
    );
    always @(posedge pclk or negedge pixel_reset_n) begin
        if (!pixel_reset_n) begin
            pclk_ack <= 0;
            frame_ack <= 0;
        end else begin
            pclk_ack <= pclk_request_pixel;
            if (frame_done && frame_good) frame_ack <= frame_request_pixel;
        end
    end
    cdc_bit_sync pclk_ack_sync (
        .clk(ctrl_clk), .reset_n(reset_n),
        .async_level(pclk_ack), .level(pclk_ack_ctrl)
    );
    cdc_bit_sync frame_ack_sync (
        .clk(ctrl_clk), .reset_n(reset_n),
        .async_level(frame_ack), .level(frame_ack_ctrl)
    );

    // Never reset one end of a live toggle handshake on monitor disable.
    // Discard its outstanding reply, then issue a fresh, qualified challenge.
    always @(posedge ctrl_clk or negedge reset_n) begin
        if (!reset_n) begin
            pclk_request <= 1;
            frame_request <= 1;
            pclk_qualified <= 0;
            frame_qualified <= 0;
        end else begin
            if (!armed) begin
                pclk_qualified <= 0;
                frame_qualified <= 0;
            end
            if (pclk_reply) begin
                pclk_request <= !pclk_request;
                pclk_qualified <= armed;
            end
            if (frame_reply) begin
                frame_request <= !frame_request;
                frame_qualified <= armed;
            end
            // A held DVP verdict may survive a stopped PCLK. After any timeout,
            // drain both old replies before accepting new activity evidence.
            if (activity_expired) begin
                pclk_qualified <= 0;
                frame_qualified <= 0;
            end
        end
    end

    always @(posedge ctrl_clk or negedge reset_n) begin
        if (!reset_n) begin
            pclk_progress <= 0;
            frame_progress <= 0;
            pclk_seen <= 0;
            frame_seen <= 0;
            pclk_timeout <= 0;
            frame_timeout <= 0;
            pclk_age <= 0;
            frame_age <= 0;
            pclk_timeout_count <= 0;
            frame_timeout_count <= 0;
        end else begin
            pclk_progress <= pclk_observed;
            frame_progress <= frame_observed;
            if (!armed) begin
                pclk_seen <= 0;
                frame_seen <= 0;
                pclk_timeout <= 0;
                frame_timeout <= 0;
                pclk_age <= 0;
                frame_age <= 0;
            end else begin
                if (pclk_observed) begin
                    pclk_age <= 0;
                    pclk_seen <= 1;
                    pclk_timeout <= 0;
                end else if (pclk_age >= pclk_timeout_cycles - 1'b1) begin
                    pclk_timeout <= 1;
                    if (!pclk_timeout && pclk_timeout_count != 32'hffffffff)
                        pclk_timeout_count <= pclk_timeout_count + 1'b1;
                end else pclk_age <= pclk_age + 1'b1;
                if (frame_observed) begin
                    frame_age <= 0;
                    frame_seen <= 1;
                    frame_timeout <= 0;
                end else if (frame_age >= frame_timeout_cycles - 1'b1) begin
                    frame_timeout <= 1;
                    if (!frame_timeout && frame_timeout_count != 32'hffffffff)
                        frame_timeout_count <= frame_timeout_count + 1'b1;
                end else frame_age <= frame_age + 1'b1;
                if (activity_expired) begin
                    pclk_seen <= 0;
                    frame_seen <= 0;
                end
            end
        end
    end
endmodule
