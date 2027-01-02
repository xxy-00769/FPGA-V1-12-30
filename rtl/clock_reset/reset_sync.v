`timescale 1ns/1ps
module reset_sync (
    input wire clk,
    input wire async_reset_n,
    output wire reset_n
);
    reg [2:0] release_pipe /* synthesis PAP_ASYNC_REG = 1, syn_preserve = 1 */;
    always @(posedge clk or negedge async_reset_n) begin
        if (!async_reset_n)
            release_pipe <= 3'b000;
        else
            release_pipe <= {release_pipe[1:0], 1'b1};
    end
    assign reset_n = release_pipe[2];
endmodule
