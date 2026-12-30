`timescale 1ns/1ps

// Offline clock topology only: no claim that a divider samples or preserves
// the full-rate DVP bytes. A future I/O capture design would need both clocks.
module camera_clock_io_probe (
    input wire cmos1_pclk,
    input wire cmos2_pclk,
    output wire [1:0] probe_led
);
    wire front_clk, rear_io_clk, rear_div_clk, rear_clk;
    reg [7:0] front_count, rear_count;
    GTP_CLKBUFG front_buf (.CLKIN(cmos1_pclk), .CLKOUT(front_clk));
    GTP_IOCLKBUF rear_io_buf (.CLKIN(cmos2_pclk), .DI(1'b1), .CLKOUT(rear_io_clk));
    GTP_IOCLKDIV #(.GRS_EN("TRUE"), .DIV_FACTOR("2")) rear_io_div (
        .CLKIN(rear_io_clk), .RST_N(1'b1), .CLKDIVOUT(rear_div_clk)
    );
    GTP_CLKBUFG rear_buf (.CLKIN(rear_div_clk), .CLKOUT(rear_clk));

    always @(posedge front_clk)
        front_count <= front_count + 1'b1;
    always @(posedge rear_clk)
        rear_count <= rear_count + 1'b1;
    assign probe_led = {rear_count[7], front_count[7]};
endmodule
