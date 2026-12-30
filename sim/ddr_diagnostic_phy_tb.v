`timescale 1ps/1ps

module ddr_diagnostic_phy_tb;
    `include "../../example_design/bench/mem/ddr3_parameters.vh"

    reg sys_clk = 0, grs_n = 0;
    always #10000 sys_clk = !sys_clk;
    initial #5000 grs_n = 1;
    GTP_GRS GRS_INST (.GRS_N(grs_n));

    wire [3:0] status_led, mem_dm;
    wire cam0_reset, cam1_reset, hdmi_reset;
    wire mem_rst_n, mem_ck, mem_ck_n, mem_cke, mem_cs_n;
    wire mem_ras_n, mem_cas_n, mem_we_n, mem_odt;
    wire [14:0] mem_a;
    wire [2:0] mem_ba;
    tri [3:0] mem_dqs, mem_dqs_n;
    tri [31:0] mem_dq;

    ddr_diagnostic_top dut (
        .sys_clk(sys_clk), .status_led(status_led), .cmos1_reset(cam0_reset),
        .cmos2_reset(cam1_reset), .rstn_out(hdmi_reset), .mem_rst_n(mem_rst_n),
        .mem_ck(mem_ck), .mem_ck_n(mem_ck_n), .mem_cke(mem_cke), .mem_cs_n(mem_cs_n),
        .mem_ras_n(mem_ras_n), .mem_cas_n(mem_cas_n), .mem_we_n(mem_we_n),
        .mem_odt(mem_odt), .mem_a(mem_a), .mem_ba(mem_ba), .mem_dqs(mem_dqs),
        .mem_dqs_n(mem_dqs_n), .mem_dq(mem_dq), .mem_dm(mem_dm)
    );

    // Preserve the reference bench's synthetic 50 ps CK step per device.
    wire [ADDR_BITS-1:0] mem_addr = {{(ADDR_BITS-15){1'b0}}, mem_a};
    wire [2:0] ck, ck_n;
    assign ck[0] = mem_ck;
    assign ck_n[0] = mem_ck_n;
    for (genvar lane = 0; lane < 2; lane = lane + 1) begin : memories
        assign #50 ck[lane+1] = ck[lane];
        assign #50 ck_n[lane+1] = ck_n[lane];
        ddr3 memory (
            .rst_n(mem_rst_n), .ck(ck[lane+1]), .ck_n(ck_n[lane+1]), .cke(mem_cke),
            .cs_n(mem_cs_n), .ras_n(mem_ras_n), .cas_n(mem_cas_n), .we_n(mem_we_n),
            .ba(mem_ba), .addr(mem_addr), .odt(mem_odt), .tdqs_n(),
            .dm_tdqs(mem_dm[2*lane+:2]), .dq(mem_dq[16*lane+:16]),
            .dqs(mem_dqs[2*lane+:2]), .dqs_n(mem_dqs_n[2*lane+:2])
        );
    end

    // Observe the wrapper nets named in post-route STA, not the protected internals.
    wire phy_dqs_reset = dut.u_DDR3_50H.ddrphy_dqs_rst;
    wire phy_train_reset_n = dut.u_DDR3_50H.u_ddrphy_top.ddrphy_dqs_training_rstn;
    wire phy_io_gate = dut.u_DDR3_50H.ddrphy_ioclk_gate;
    wire phy_clk = dut.u_DDR3_50H.ddrphy_clkin;
    wire [2:0] phy_io_clk = dut.u_DDR3_50H.ioclk;
    time last_sys_edge = 0, last_phy_edge = 0;
    time last_io0_edge = 0, last_io1_edge = 0, last_io2_edge = 0;
    integer dqs_releases = 0, training_releases = 0;
    reg previous_dqs_reset = 1'bx, previous_train_reset_n = 1'bx;

    always @(posedge sys_clk) last_sys_edge = $time;
    always @(posedge phy_clk) if (phy_clk === 1'b1) last_phy_edge = $time;
    always @(posedge phy_io_clk[0]) if (phy_io_clk[0] === 1'b1) last_io0_edge = $time;
    always @(posedge phy_io_clk[1]) if (phy_io_clk[1] === 1'b1) last_io1_edge = $time;
    always @(posedge phy_io_clk[2]) if (phy_io_clk[2] === 1'b1) last_io2_edge = $time;

    // Strobe samples after any coincident clock edge, avoiding delta-cycle ordering.
    always @(phy_dqs_reset) begin
        if (previous_dqs_reset === 1'b1 && phy_dqs_reset === 1'b0) begin
            dqs_releases = dqs_releases + 1;
            $strobe("DDR_DIAG_PHY_RELEASE dqs ps=%0t gate=%b sys=%0t phy=%0t io=%0t/%0t/%0t",
                    $time, phy_io_gate, last_sys_edge, last_phy_edge,
                    last_io0_edge, last_io1_edge, last_io2_edge);
        end
        previous_dqs_reset = phy_dqs_reset;
    end
    always @(phy_train_reset_n) begin
        if (previous_train_reset_n === 1'b0 && phy_train_reset_n === 1'b1) begin
            training_releases = training_releases + 1;
            $strobe("DDR_DIAG_PHY_RELEASE train ps=%0t gate=%b sys=%0t phy=%0t io=%0t/%0t/%0t",
                    $time, phy_io_gate, last_sys_edge, last_phy_edge,
                    last_io0_edge, last_io1_edge, last_io2_edge);
        end
        previous_train_reset_n = phy_train_reset_n;
    end
    always @(phy_io_gate)
        $strobe("DDR_DIAG_PHY_IO_GATE ps=%0t value=%b", $time, phy_io_gate);

    integer aw = 0, wd = 0, masked = 0, ar = 0, rd = 0;
    integer pin_writes = 0, pin_reads = 0;
    always @(posedge dut.ddr_clk) begin
        if (dut.axi_awvalid && dut.axi_awready) aw <= aw + 1;
        if (dut.axi_awvalid && dut.axi_awready && dut.axi_awlen !== 4'hf)
            $fatal(1, "Unexpected AWLEN");
        if (dut.axi_wready && dut.axi_wstrb != 0) begin
            wd <= wd + 1;
            if (dut.axi_wstrb != 32'hffffffff) masked <= masked + 1;
        end
        if (dut.axi_arvalid && dut.axi_arready) ar <= ar + 1;
        if (dut.axi_rvalid) begin
            if ((^{dut.axi_rdata, dut.axi_rid, dut.axi_rlast}) === 1'bx)
                $fatal(1, "Native read returned unknown bits");
            rd <= rd + 1;
        end
    end
    always @(posedge ck[1]) begin
        if (dut.calibrated_sys && mem_cke && !mem_cs_n) begin
            case ({mem_ras_n, mem_cas_n, mem_we_n})
                3'b100: pin_writes <= pin_writes + 1;
                3'b101: pin_reads <= pin_reads + 1;
            endcase
        end
    end
    always @(negedge sys_clk) begin
        if ({cam0_reset, cam1_reset, hdmi_reset} !== 3'b000)
            $fatal(1, "Unrelated board reset changed");
        if (status_led[3] === 1'b1)
            $fatal(1, "DDR diagnostic fault: system=%d probe=%d transport=%d",
                   status_led[2:0], dut.diagnostic.error_code, dut.diagnostic.fault_code);
    end

    initial begin
        $display("DDR_DIAG_PHY_RESET_WAIT ticks200=%0d ticks500=%0d dfi_period_ps=%0d",
                 dut.u_DDR3_50H.T200US, dut.u_DDR3_50H.T500US, dut.u_DDR3_50H.DFI_CLK_PERIOD);
`ifdef DDR_DIAG_FULL_RESET_WAITS
        if (dut.u_DDR3_50H.T200US * dut.u_DDR3_50H.DFI_CLK_PERIOD !== 200000000 ||
            dut.u_DDR3_50H.T500US * dut.u_DDR3_50H.DFI_CLK_PERIOD !== 500000000)
            $fatal(1, "Full PHY reset wait parameters were not selected");
`endif
        wait (dut.lock_sys === 1'b1);
        $display("DDR_DIAG_PHY_LOCK ps=%0t", $time);
        wait (dut.calibrated_sys === 1'b1);
        $display("DDR_DIAG_PHY_CAL ps=%0t", $time);
        wait (status_led === 4'b0111);
        wait (dut.diagnostic.sweeps_passed === 32'd2);
        @(negedge dut.ddr_clk);
        if (status_led !== 4'b0111 || aw != 160 || wd != 2560 || masked != 1280 ||
            ar != 160 || rd != 2560 || pin_writes < 2560 || pin_reads < 2560 ||
            dut.diagnostic.bad_beats !== 5'd0)
            $fatal(1, "Readback/count mismatch: led=%h aw=%d wd=%d mask=%d ar=%d rd=%d pin=%d/%d",
                   status_led, aw, wd, masked, ar, rd, pin_writes, pin_reads);
        if (dqs_releases == 0 || training_releases == 0)
            $fatal(1, "PHY reset observation incomplete: dqs=%d training=%d",
                   dqs_releases, training_releases);
        $display("PASS ddr_diagnostic_phy aw=%0d wd=%0d mask=%0d ar=%0d rd=%0d pin=%0d/%0d",
                 aw, wd, masked, ar, rd, pin_writes, pin_reads);
        $finish;
    end
    initial begin
        #(64'd5000000000);
        $fatal(1, "DDR behavioral timeout: led=%h aw=%d wd=%d mask=%d ar=%d rd=%d",
               status_led, aw, wd, masked, ar, rd);
    end
endmodule
