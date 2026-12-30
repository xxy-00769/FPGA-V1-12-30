`timescale 1ns/1ps

// Business reset is separate from the controller's boot sequence. The proof
// provider shares sys_reset_n and must account for old commands AND responses.
// An unbound provider or unset timing budgets must leave the clients closed.
module ddr_session_guard #(
    parameter integer RESET_HOLD_CYCLES = 0,
    parameter integer CLOCK_TIMEOUT_CYCLES = 0,
    parameter integer COLD_CONTROLLER_ONLY = 0
) (
    input wire sys_clk, sys_reset_n, ddr_clk,
    input wire pll_lock, init_done,
    input wire fault_ddr, restart_sys, source_lost_sys,
    output reg controller_reset_n,
    output reg session_reset_n,
    output reg transport_ready_sys,
    // Both proof interfaces are in sys_clk. Responses are consumed on every
    // valid edge; a proof is eligible only AFTER its request was accepted.
    output wire clear_req_valid,
    input wire clear_req_ready,
    output reg [31:0] clear_req_ticket,
    input wire clear_rsp_valid, clear_rsp_cleared,
    input wire [31:0] clear_rsp_ticket,
    output wire clear_rsp_rejected,
    output reg [2:0] last_loss
);
    localparam [2:0] HOLD_RESET=0, WAIT_PHY=1, REQUEST_CLEAR=2, WAIT_CLEAR=3, ACTIVE=4, CLOSED=5;
    localparam [2:0] RESTART=1, PHY_LOST=2, CLOCK_STOPPED=3, CLIENT_FAULT=4, SOURCE_LOST=5;
    localparam LEGAL = RESET_HOLD_CYCLES >= 4 && CLOCK_TIMEOUT_CYCLES > 0;
    localparam integer HOLD_BITS = RESET_HOLD_CYCLES > 1 ? $clog2(RESET_HOLD_CYCLES) : 1;
    localparam integer AGE_BITS = CLOCK_TIMEOUT_CYCLES > 1 ? $clog2(CLOCK_TIMEOUT_CYCLES) : 1;
    localparam [HOLD_BITS-1:0] HOLD_LIMIT = LEGAL ? RESET_HOLD_CYCLES - 1 : 0;
    localparam [AGE_BITS-1:0] AGE_LIMIT = LEGAL ? CLOCK_TIMEOUT_CYCLES - 1 : 0;
    reg [2:0] state;
    reg [HOLD_BITS-1:0] reset_age;
    wire init_sys, ready_stretched, ready_sys, fault_sys;
    wire phy_ready = controller_reset_n && pll_lock && init_done;

    cdc_bit_sync init_status (.clk(sys_clk), .reset_n(sys_reset_n),
        .async_level(init_done), .level(init_sys));
    cdc_bit_sync fault_status (.clk(sys_clk), .reset_n(sys_reset_n),
        .async_level(fault_ddr), .level(fault_sys));
    reset_sync raw_loss (.clk(sys_clk),
        .async_reset_n(sys_reset_n && phy_ready), .reset_n(ready_stretched));
    cdc_bit_sync ready_status (.clk(sys_clk), .reset_n(sys_reset_n),
        .async_level(ready_stretched), .level(ready_sys));

    // A round trip avoids aliasing if the controller clock outruns sys_clk.
    // Reset of either endpoint is always sourced from the same monitor reset.
    wire monitor_ddr_n, challenge_ddr, reply_sys;
    reg challenge, reply, clock_seen, clock_expired;
    reg [AGE_BITS-1:0] clock_age;
    reset_sync monitor_release (.clk(ddr_clk),
        .async_reset_n(ready_stretched), .reset_n(monitor_ddr_n));
    cdc_bit_sync send_challenge (.clk(ddr_clk), .reset_n(monitor_ddr_n),
        .async_level(challenge), .level(challenge_ddr));
    cdc_bit_sync return_reply (.clk(sys_clk), .reset_n(ready_stretched),
        .async_level(reply), .level(reply_sys));
    always @(posedge ddr_clk or negedge monitor_ddr_n) begin
        if (!monitor_ddr_n) reply <= 0;
        else reply <= challenge_ddr;
    end
    always @(posedge sys_clk or negedge ready_stretched) begin
        if (!ready_stretched) begin
            challenge <= 1;
            clock_age <= 0;
            clock_seen <= 0;
            clock_expired <= 0;
        end else if (!clock_expired) begin
            if (reply_sys == challenge) begin
                challenge <= !challenge;
                clock_age <= 0;
                clock_seen <= 1;
            end else if (clock_age == AGE_LIMIT)
                clock_expired <= 1;
            else clock_age <= clock_age + 1'b1;
        end
    end

    wire lost_phy = controller_reset_n && state != WAIT_PHY && !ready_sys;
    wire stop = restart_sys ||
        (controller_reset_n && (lost_phy || clock_expired || fault_sys || source_lost_sys));
    wire accept_clear = sys_reset_n && ready_stretched && state == WAIT_CLEAR && !stop &&
        clear_rsp_valid && clear_rsp_cleared && clear_rsp_ticket == clear_req_ticket;
    assign clear_req_valid = sys_reset_n && ready_stretched && state == REQUEST_CLEAR && !stop;
    assign clear_rsp_rejected = sys_reset_n && clear_rsp_valid && !accept_clear;

    // A short drop withdraws the clients even without a DDR edge. Recovery
    // of the raw pins cannot reopen this latch; a new proof is required.
    always @(posedge sys_clk or negedge ready_stretched) begin
        if (!ready_stretched) session_reset_n <= 0;
        else if (stop) session_reset_n <= 0;
        else if (accept_clear) session_reset_n <= 1;
    end

    // On a video-only stop keep the old native command serviceable. A raw
    // PHY loss drops this permit even if the DDR clock is not running.
    always @(posedge sys_clk or negedge ready_stretched) begin
        if (!ready_stretched) transport_ready_sys <= 0;
        else if (accept_clear) transport_ready_sys <= 1;
    end

    always @(posedge sys_clk or negedge sys_reset_n) begin
        if (!sys_reset_n) begin
            state <= HOLD_RESET;
            reset_age <= 0;
            controller_reset_n <= 0;
            clear_req_ticket <= 0;
            last_loss <= 0;
        end else if (state != CLOSED && stop) begin
            state <= COLD_CONTROLLER_ONLY && controller_reset_n ? CLOSED : HOLD_RESET;
            reset_age <= 0;
            if (!COLD_CONTROLLER_ONLY) controller_reset_n <= 0;
            if (controller_reset_n)
                last_loss <= restart_sys ? RESTART : lost_phy ? PHY_LOST :
                    clock_expired ? CLOCK_STOPPED : fault_sys ? CLIENT_FAULT : SOURCE_LOST;
        end else begin
            case (state)
                HOLD_RESET: if (LEGAL) begin
                    if (reset_age != HOLD_LIMIT)
                        reset_age <= reset_age + 1'b1;
                    else if (!init_sys && !fault_sys && !(&clear_req_ticket)) begin
                        // A low init flag is a boot prerequisite, not reset proof.
                        clear_req_ticket <= clear_req_ticket + 1'b1;
                        controller_reset_n <= 1;
                        state <= WAIT_PHY;
                    end
                end
                WAIT_PHY: if (ready_sys && clock_seen) state <= REQUEST_CLEAR;
                REQUEST_CLEAR: if (clear_req_valid && clear_req_ready) state <= WAIT_CLEAR;
                WAIT_CLEAR: if (accept_clear) state <= ACTIVE;
                ACTIVE, CLOSED: ;
                default: begin
                    controller_reset_n <= 0;
                    reset_age <= 0;
                    state <= HOLD_RESET;
                end
            endcase
        end
    end
endmodule
