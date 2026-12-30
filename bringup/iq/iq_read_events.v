`timescale 1ns/1ps
// sync_vg holds VS for five lines and DE_RE for 1280 pixel clocks.
// These are levels, not one-cycle pulses. The STOP handshake drains both
// before read_enable can be released again in the DDR clock domain.
module iq_read_events #(
    parameter [11:0] HEIGHT = 12'd720
) (
    input  wire core_clk,
    input  wire read_enable,
    input  wire vs_pix,
    input  wire de_re_pix,
    output wire frame_start,
    output reg  line_request
);
    wire vs_core, line_core;
    reg vs_d, line_d;
    reg [11:0] requested;

    cdc_bit_sync frame_sync (
        .clk(core_clk), .reset_n(read_enable), .async_level(vs_pix), .level(vs_core)
    );
    cdc_bit_sync line_sync (
        .clk(core_clk), .reset_n(read_enable), .async_level(de_re_pix), .level(line_core)
    );
    assign frame_start = vs_core && !vs_d;
    wire next_line = line_core && !line_d && requested != 0 && requested < HEIGHT;

    always @(posedge core_clk or negedge read_enable) begin
        if (!read_enable) begin
            vs_d <= 0;
            line_d <= 0;
            requested <= 0;
            line_request <= 0;
        end else begin
            vs_d <= vs_core;
            line_d <= line_core;
            // VS requests line zero. DE_RE for row n requests row n+1.
            // Delay the request one edge so the frame address is ready.
            line_request <= frame_start || next_line;
            if (frame_start)
                requested <= 12'd1;
            else if (next_line)
                requested <= requested + 1'b1;
        end
    end
endmodule
