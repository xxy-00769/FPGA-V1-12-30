`timescale 1ns/1ps
module iq_wr_vsync (
    input wire pclk,
    input wire vs_pclk,
    output reg vs_wr
);
    // Match the RGB565/DE launch edge ahead of the related /2 write clock.
    // The divider starts after the first sampled frame edge, not before this flop.
    always @(negedge pclk)
        vs_wr <= vs_pclk;
endmodule
