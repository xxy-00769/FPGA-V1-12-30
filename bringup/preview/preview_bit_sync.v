`timescale 1ns/1ps
module preview_bit_sync (
    input wire clk,
    input wire reset_n,
    input wire async_level,
    output wire level
);
    // Separate scalars let PDS resolve the first D pin before synthesis.
    reg stage0 /* synthesis PAP_ASYNC_REG = 1 */;
    reg stage1 /* synthesis PAP_ASYNC_REG = 1 */;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            stage0 <= 1'b0;
            stage1 <= 1'b0;
        end else begin
            stage0 <= async_level;
            stage1 <= stage0;
        end
    end
    assign level = stage1;
endmodule
