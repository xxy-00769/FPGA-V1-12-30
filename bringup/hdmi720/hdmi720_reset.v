`timescale 1ns/1ps

// Warm JTAG test only: board rails must already be stable. PLL lock is not PGOOD.
// At 9.95935 MHz, 100000 cfg ticks exceed the MS7210 B/0 reset interval (>10 ms).
module hdmi720_reset (
    input wire cfg_clk, locked,
    output wire cfg_reset_n,
    output reg rstn_out
);
    reg [16:0] reset_count;
    reset_sync cfg_release (.clk(cfg_clk), .async_reset_n(locked), .reset_n(cfg_reset_n));
    always @(posedge cfg_clk or negedge cfg_reset_n) begin
        if (!cfg_reset_n) begin
            reset_count <= 0;
            rstn_out <= 0;
        end else if (!rstn_out) begin
            if (reset_count == 17'd99999)
                rstn_out <= 1;
            else
                reset_count <= reset_count + 1'b1;
        end
    end
endmodule
