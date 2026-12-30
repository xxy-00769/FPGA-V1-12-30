`timescale 1ns/1ps

// Offline probe: keep the front global-clock topology as a control.
module camera_clock_region_probe (
    input wire cmos1_pclk,
    input wire cmos2_pclk,
    output wire [1:0] probe_led
);
    wire front_clk, rear_clk;
    reg [7:0] front_count, rear_count;
    GTP_CLKBUFG front_buf (.CLKIN(cmos1_pclk), .CLKOUT(front_clk));
    GTP_CLKBUFR rear_buf (.CLKIN(cmos2_pclk), .CLKOUT(rear_clk));

    always @(posedge front_clk)
        front_count <= front_count + 1'b1;
    always @(posedge rear_clk)
        rear_count <= rear_count + 1'b1;
    assign probe_led = {rear_count[7], front_count[7]};
endmodule
