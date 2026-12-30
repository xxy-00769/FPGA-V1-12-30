`timescale 1ns/1ps

// Lab-only comparison using the same DVP and display path in both modes.
module preview_mode_switch #(
    parameter integer HOLD_CYCLES = 600000000,
    parameter integer SETTLE_CYCLES = 12500000,
    parameter integer FREEZE_CYCLES = 0
) (
    input wire clk, reset_n, configured, failed,
    input wire pclk, pclk_reset_n, capture_enable,
    input wire runtime_ready, runtime_done,
    output reg capture_grant, runtime_request, runtime_bars,
    output reg applied_bars, frozen
);
    localparam [3:0] WAIT_CONFIG=0, WAIT_ACTIVE=1, OBSERVE=2, WAIT_PAUSE=3,
        REQUEST=4, VERIFY=5, SETTLE=6, HALTED=7, FREEZE=8;
    localparam integer MODE_MAX = HOLD_CYCLES > SETTLE_CYCLES ? HOLD_CYCLES : SETTLE_CYCLES;
    localparam integer MAX_CYCLES = MODE_MAX > FREEZE_CYCLES ? MODE_MAX : FREEZE_CYCLES;
    localparam integer COUNT_BITS = MAX_CYCLES > 1 ? $clog2(MAX_CYCLES) : 1;
    localparam [COUNT_BITS-1:0] HOLD_LAST = HOLD_CYCLES - 1, SETTLE_LAST = SETTLE_CYCLES - 1;
    localparam [COUNT_BITS-1:0] FREEZE_LAST = FREEZE_CYCLES > 0 ? FREEZE_CYCLES - 1 : 0;
    reg [3:0] state;
    reg [COUNT_BITS-1:0] elapsed;
    reg capture_dispatched, capture_applied;
    wire active_sys;

    // First edge: the receiver accepts the grant or aborts the open frame.
    // Second edge: the frame buffer consumes that result. Do not reset its pages.
    always @(posedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) begin
            capture_dispatched <= 0;
            capture_applied <= 0;
        end else begin
            capture_dispatched <= capture_enable;
            capture_applied <= capture_dispatched;
        end
    end
    preview_bit_sync applied_sync (
        .clk(clk), .reset_n(reset_n), .async_level(capture_applied), .level(active_sys)
    );

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= WAIT_CONFIG;
            elapsed <= 0;
            capture_grant <= 0;
            runtime_request <= 0;
            runtime_bars <= 0;
            applied_bars <= 0;
            frozen <= 0;
        end else begin
            runtime_request <= 0;
            if (failed || (state != WAIT_CONFIG && !configured)) begin
                capture_grant <= 0;
                frozen <= 0;
                state <= HALTED;
            end else case (state)
                WAIT_CONFIG: if (configured) begin
                    capture_grant <= 1;
                    state <= WAIT_ACTIVE;
                end
                // Requiring a fresh high ACK avoids mistaking the reset-low
                // value of a stopped PCLK domain for a successful pause.
                WAIT_ACTIVE: if (active_sys) begin
                    elapsed <= 0;
                    state <= OBSERVE;
                end
                OBSERVE: if (elapsed == HOLD_LAST) begin
                    capture_grant <= 0;
                    runtime_bars <= !runtime_bars;
                    state <= WAIT_PAUSE;
                end else elapsed <= elapsed + 1'b1;
                WAIT_PAUSE: if (!active_sys) begin
                    if (FREEZE_CYCLES != 0) begin
                        elapsed <= 0;
                        frozen <= 1;
                        state <= FREEZE;
                    end else state <= REQUEST;
                end
                FREEZE: if (elapsed == FREEZE_LAST) begin
                    frozen <= 0;
                    state <= REQUEST;
                end else elapsed <= elapsed + 1'b1;
                REQUEST: if (runtime_ready) begin
                    runtime_request <= 1;
                    state <= VERIFY;
                end
                VERIFY: if (runtime_done) begin
                    applied_bars <= runtime_bars;
                    elapsed <= 0;
                    state <= SETTLE;
                end
                SETTLE: if (elapsed == SETTLE_LAST) begin
                    capture_grant <= 1;
                    state <= WAIT_ACTIVE;
                end else elapsed <= elapsed + 1'b1;
                HALTED: capture_grant <= 0;
            endcase
        end
    end
endmodule
