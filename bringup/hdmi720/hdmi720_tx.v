`timescale 1ns/1ps

// TX half of the demo wrapper. Keep its controller, wire order and pin drive.
module hdmi720_tx (
    input wire clk, rst_n,
    output wire scl, init_over_tx,
    inout wire sda
);
    wire reset_n, start, write, busy, byte_done;
    wire sda_enable, sda_out, sda_sync;
    wire [7:0] device, wr_data, rd_data;
    wire [15:0] index;

    reset_sync tx_release (.clk(clk), .async_reset_n(rst_n), .reset_n(reset_n));
    // Each bit lasts 25 cfg clocks. The read shifter samples at low-to-high SCL;
    // allow two cfg ticks for synchronization within the preceding low phase.
    cdc_bit_sync sda_return (
        .clk(clk), .reset_n(reset_n), .async_level(sda), .level(sda_sync)
    );
    assign sda = sda_enable ? sda_out : 1'bz;
    ms7210_ctl controller (
        .clk(clk), .rstn(reset_n), .init_over(init_over_tx), .device_id(device),
        .iic_trig(start), .w_r(write), .addr(index), .data_in(wr_data),
        .busy(busy), .data_out(rd_data), .byte_over(byte_done)
    );
    iic_dri #(
        .CLK_FRE(27'd10000000), .IIC_FREQ(20'd400000), .T_WR(10'd1),
        .ADDR_BYTE(2'd2), .LEN_WIDTH(8'd3), .DATA_BYTE(2'd1)
    ) bus (
        .clk(clk), .rstn(reset_n), .device_id(device), .pluse(start),
        .w_r(write), .byte_len(4'd1), .addr(index), .data_in(wr_data),
        .busy(busy), .byte_over(byte_done), .data_out(rd_data),
        .scl(scl), .sda_in(sda_sync), .sda_out(sda_out), .sda_out_en(sda_enable)
    );
endmodule
