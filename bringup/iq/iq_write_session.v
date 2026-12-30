`timescale 1ns/1ps

// Four-phase writer restart. Only an accepted camera boundary can advance
// the core's page; restarting DDR may occur entirely while wr_clk is stopped.
module iq_write_session (
    input wire ddr_clk, ddr_ready, wr_clk, vs_wr, frame_allowed,
    output wire live_core, frame_core,
    output wire live_wr, frame_wr,
    output reg armed_wr
);
    wire wr_por, core_por, ready_n;
    power_on_reset #(.HOLD_CYCLES(3)) writer_por (.clk(wr_clk), .reset_n(wr_por));
    power_on_reset #(.HOLD_CYCLES(3)) link_por (.clk(ddr_clk), .reset_n(core_por));
    reset_sync ready_release (.clk(ddr_clk), .async_reset_n(ddr_ready), .reset_n(ready_n));

    reg request, confirmed, cancelled;
    reg [2:0] idle_pipe;
    wire idle_core;
    cdc_bit_sync to_writer (
        .clk(wr_clk), .reset_n(wr_por), .async_level(request), .level(live_wr)
    );
    cdc_bit_sync to_core (
        .clk(ddr_clk), .reset_n(core_por), .async_level(idle_pipe[2]), .level(idle_core)
    );
    // Do not withdraw an unacknowledged START. On cancellation the writer
    // must first see START, then STOP, before a new request is allowed.
    always @(posedge ddr_clk or negedge core_por) begin
        if (!core_por) begin
            request <= 0;
            confirmed <= 0;
            cancelled <= 0;
        end else if (!request) begin
            request <= ready_n && idle_core;
            confirmed <= 0;
            cancelled <= 0;
        end else if (idle_core) begin
            if (!ready_n) cancelled <= 1;
        end else if (cancelled || !ready_n) begin
            request <= 0;
            confirmed <= 0;
        end else begin
            confirmed <= 1;
        end
    end
    assign live_core = ready_n && confirmed;

    reg vs_d, frame_token;
    assign frame_wr = live_wr && !vs_d && vs_wr && frame_allowed;
    always @(posedge wr_clk or negedge wr_por) begin
        if (!wr_por) begin
            idle_pipe <= 0;
            armed_wr <= 0;
            vs_d <= 1;
            frame_token <= 0;
        end else if (!live_wr) begin
            idle_pipe <= {idle_pipe[1:0], 1'b1};
            armed_wr <= 0;
            vs_d <= 1;
            frame_token <= 0;
        end else begin
            idle_pipe <= 0;
            vs_d <= vs_wr;
            if (!vs_d && vs_wr) armed_wr <= frame_allowed;
            if (frame_wr) begin
                frame_token <= !frame_token;
            end
        end
    end

    // VS edges are frame intervals apart. Clear the source token before
    // acknowledging STOP; never resample raw VS independently in the core.
    wire token_core;
    reg token_d;
    cdc_bit_sync frame_sync (
        .clk(ddr_clk), .reset_n(core_por), .async_level(frame_token), .level(token_core)
    );
    always @(posedge ddr_clk) token_d <= live_core && token_core;
    assign frame_core = live_core && (token_core != token_d);
endmodule
