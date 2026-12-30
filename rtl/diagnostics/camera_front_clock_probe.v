`timescale 1ns/1ps

// Offline T12-only probe; the counter keeps the clock load in the design.
module camera_front_clock_probe (
    input wire cmos1_pclk,
    output wire probe_led
);
    wire front_clk;
    reg [7:0] count;
    GTP_CLKBUFG front_buf (.CLKIN(cmos1_pclk), .CLKOUT(front_clk));
    always @(posedge front_clk)
        count <= count + 1'b1;
    assign probe_led = count[7];
endmodule
