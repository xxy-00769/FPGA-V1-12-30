`timescale 1ps/1ps

// Passive companion top for the preserved DDR-only behavioral testbench.
module ddr_phy_reset_edges;
    wire dqs_rst = ddr_diagnostic_phy_tb.dut.u_DDR3_50H.ddrphy_dqs_rst;
    wire train_rst_n = ddr_diagnostic_phy_tb.dut.u_DDR3_50H.u_ddrphy_top.ddrphy_dqs_training_rstn;
    wire gate_request = ddr_diagnostic_phy_tb.dut.u_DDR3_50H.ddrphy_ioclk_gate;
    wire phy_clk = ddr_diagnostic_phy_tb.dut.u_DDR3_50H.ddrphy_clkin;
    wire [2:0] io_clk = ddr_diagnostic_phy_tb.dut.u_DDR3_50H.ioclk;
    time sys_rise = 0, phy_rise = 0, io0_rise = 0, io1_rise = 0, io2_rise = 0;
    time phy_fall = 0, io0_fall = 0, io1_fall = 0, io2_fall = 0;
    reg last_dqs = 1'bx, last_train = 1'bx;

    always @(posedge ddr_diagnostic_phy_tb.sys_clk) sys_rise = $time;
    always @(posedge phy_clk) if (phy_clk === 1'b1) phy_rise = $time;
    always @(posedge io_clk[0]) if (io_clk[0] === 1'b1) io0_rise = $time;
    always @(posedge io_clk[1]) if (io_clk[1] === 1'b1) io1_rise = $time;
    always @(posedge io_clk[2]) if (io_clk[2] === 1'b1) io2_rise = $time;
    always @(negedge phy_clk) if (phy_clk === 1'b0) phy_fall = $time;
    always @(negedge io_clk[0]) if (io_clk[0] === 1'b0) io0_fall = $time;
    always @(negedge io_clk[1]) if (io_clk[1] === 1'b0) io1_fall = $time;
    always @(negedge io_clk[2]) if (io_clk[2] === 1'b0) io2_fall = $time;

    // Sample after coincident clock updates; only count transitions between known levels.
    always @(dqs_rst) begin
        if (last_dqs !== 1'bx && (dqs_rst === 1'b0 || dqs_rst === 1'b1))
            $strobe("DDR_PHY_EDGE dqs level=%b ps=%0d gate=%b rise=%0d/%0d/%0d/%0d/%0d fall=%0d/%0d/%0d/%0d",
                    dqs_rst, $time, gate_request, sys_rise, phy_rise, io0_rise,
                    io1_rise, io2_rise, phy_fall, io0_fall, io1_fall, io2_fall);
        last_dqs = dqs_rst === 1'b0 || dqs_rst === 1'b1 ? dqs_rst : 1'bx;
    end

    always @(train_rst_n) begin
        if (last_train !== 1'bx && (train_rst_n === 1'b0 || train_rst_n === 1'b1))
            $strobe("DDR_PHY_EDGE train level=%b ps=%0d gate=%b rise=%0d/%0d/%0d/%0d/%0d fall=%0d/%0d/%0d/%0d",
                    train_rst_n, $time, gate_request, sys_rise, phy_rise, io0_rise,
                    io1_rise, io2_rise, phy_fall, io0_fall, io1_fall, io2_fall);
        last_train = train_rst_n === 1'b0 || train_rst_n === 1'b1 ? train_rst_n : 1'bx;
    end
endmodule
