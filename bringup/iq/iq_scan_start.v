`timescale 1ns/1ps
// The legacy IRQ is not a write receipt. A checked, persistent publish
// request can instead arrive before the pixel side has confirmed STOP.
module iq_scan_start #(
    parameter REQUIRE_LOW_BEFORE_START = 1
) (
    input  wire ddr_clk,
    input  wire pix_clk,
    input  wire pll_locked,
    input  wire ddr_ready,
    input  wire frame_wirq,
    output wire read_enable,
    output wire pixel_ram_ready,
    output wire scan_enable
);
    wire link_n = pll_locked && ddr_ready;
    wire core_reset_n, pix_reset_n;
    wire session_pix, request_pix, stopped_core;
    reg session, seen_low, start_held, publish_revoked;
    reg [3:0] idle_pipe;

    reset_sync core_release (
        .clk(ddr_clk), .async_reset_n(link_n), .reset_n(core_reset_n)
    );
    reset_sync pix_release (
        .clk(pix_clk), .async_reset_n(pll_locked), .reset_n(pix_reset_n)
    );

    // Loss of readiness drops both requests in the core domain. Even if
    // pix_clk stops, hold STOP until the raster has actually seen it.
    cdc_bit_sync session_to_pixel (
        .clk(pix_clk), .reset_n(pix_reset_n),
        .async_level(session), .level(session_pix)
    );
    cdc_bit_sync start_to_pixel (
        .clk(pix_clk), .reset_n(pix_reset_n),
        .async_level(start_held), .level(request_pix)
    );
    assign pixel_ram_ready = session_pix;
    assign scan_enable = session_pix && request_pix;
    // Drain sync_vg, the two read-enable stages and the output register.
    // This is not an acknowledgment of outstanding memory transactions.
    always @(posedge pix_clk or negedge pix_reset_n) begin
        if (!pix_reset_n)
            idle_pipe <= 4'b0;
        else if (session_pix || request_pix)
            idle_pipe <= 4'b0;
        else
            idle_pipe <= {idle_pipe[2:0], 1'b1};
    end
    cdc_bit_sync stopped_to_core (
        .clk(ddr_clk), .reset_n(core_reset_n),
        .async_level(idle_pipe[3]), .level(stopped_core)
    );

    // A returned high followed by low distinguishes a new session from
    // the reset value of the ACK synchronizer. Ignore a pre-existing IRQ.
    always @(posedge ddr_clk or negedge core_reset_n) begin
        if (!core_reset_n) begin
            session <= 1'b0;
            seen_low <= 1'b0;
            start_held <= 1'b0;
            publish_revoked <= 1'b0;
        end else if (!REQUIRE_LOW_BEFORE_START &&
                     (publish_revoked || (start_held && !frame_wirq))) begin
            // A persistent request is a lease. Revoking it stops the raster
            // without resetting or acknowledging any native DDR transaction.
            session <= 1'b0;
            start_held <= 1'b0;
            publish_revoked <= 1'b1;
        end else if (!session) begin
            session <= stopped_core;
        end else if (stopped_core) begin
            seen_low <= 1'b0;
        end else if (!frame_wirq) begin
            seen_low <= 1'b1;
        end else if (!REQUIRE_LOW_BEFORE_START || seen_low) begin
            start_held <= 1'b1;
        end
    end

    assign read_enable = start_held;
endmodule
