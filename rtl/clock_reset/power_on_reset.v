`timescale 1ns/1ps
module power_on_reset #(
    parameter HOLD_CYCLES = 50000
) (
    input wire clk,
    output reg reset_n = 1'b0
);
    localparam COUNT_WIDTH = HOLD_CYCLES < 2 ? 1 : $clog2(HOLD_CYCLES);
    reg [COUNT_WIDTH-1:0] count = 0;

    always @(posedge clk) begin
        if (!reset_n) begin
            if (count == HOLD_CYCLES - 1)
                reset_n <= 1'b1;
            else
                count <= count + 1'b1;
        end
    end

    // synthesis translate_off
    initial begin
        if (HOLD_CYCLES < 1) $fatal(1, "HOLD_CYCLES must be positive");
    end
    // synthesis translate_on
endmodule
