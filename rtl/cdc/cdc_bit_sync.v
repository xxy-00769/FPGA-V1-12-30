`timescale 1ns/1ps
// For a persistent one-bit level, not a pulse, bus, counter, or frame descriptor.
module cdc_bit_sync (
    input wire clk,
    input wire reset_n,
    input wire async_level,
    output wire level
);
    reg [1:0] sync_pipe /* synthesis PAP_ASYNC_REG = 1 */;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            sync_pipe <= 2'b00;
        else
            sync_pipe <= {sync_pipe[0], async_level};
    end
    assign level = sync_pipe[1];
endmodule
