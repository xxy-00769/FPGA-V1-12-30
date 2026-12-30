`timescale 1ns/1ps
// One instance per camera. Source inputs belong to ctrl_clk.
// Ordinary disable uses a stop handshake, not the receiver's hard reset.
module camera_capture_ctrl (
    input wire ctrl_clk,
    input wire reset_n,
    input wire configured,
    input wire capture_request,
    input wire pclk,
    output wire pclk_reset_n,
    output wire capture_enable,
    output wire capture_stopped
);
    localparam [1:0] OFF=0, RUN=1, STOP_HIGH=2, STOP_LOW=3;
    reg [1:0] state;
    reg grant_source, stop_source;
    wire grant_pclk, stop_pclk, stopped_ctrl;
    reg stopped_pclk;

    reset_sync pixel_reset (
        .clk(pclk), .async_reset_n(reset_n), .reset_n(pclk_reset_n)
    );
    cdc_bit_sync grant_sync (
        .clk(pclk), .reset_n(pclk_reset_n),
        .async_level(grant_source), .level(grant_pclk)
    );
    cdc_bit_sync stop_sync (
        .clk(pclk), .reset_n(pclk_reset_n),
        .async_level(stop_source), .level(stop_pclk)
    );
    assign capture_enable = grant_pclk && !stop_pclk;

    // ACK only after observing grant low too, so clearing STOP cannot re-enable
    // an old grant. On this edge the DVP receiver also consumes disable.
    always @(posedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) stopped_pclk <= 0;
        else stopped_pclk <= stop_pclk && !grant_pclk;
    end
    cdc_bit_sync stopped_sync (
        .clk(ctrl_clk), .reset_n(reset_n),
        .async_level(stopped_pclk), .level(stopped_ctrl)
    );
    assign capture_stopped = state == OFF;

    // Four-phase STOP survives a short source-domain revocation while PCLK
    // is stopped. Finish both ACK phases before granting again.
    always @(posedge ctrl_clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= STOP_HIGH;
            grant_source <= 0;
            stop_source <= 1;
        end else case (state)
            STOP_HIGH: if (stopped_ctrl) begin
                stop_source <= 0;
                state <= STOP_LOW;
            end
            STOP_LOW: if (!stopped_ctrl) state <= OFF;
            OFF: if (configured && capture_request) begin
                grant_source <= 1;
                state <= RUN;
            end
            RUN: if (!configured || !capture_request) begin
                grant_source <= 0;
                stop_source <= 1;
                state <= STOP_HIGH;
            end
            default: begin
                state <= STOP_HIGH;
                grant_source <= 0;
                stop_source <= 1;
            end
        endcase
    end
endmodule
