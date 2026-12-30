`timescale 1ns/1ps
// Offline DDR-only candidate. The default board top remains dual_camera_top.
module ddr_diagnostic_top (
    input wire sys_clk,
    output wire [3:0] status_led,
    output wire cmos1_reset,
    output wire cmos2_reset,
    output wire rstn_out,
    output wire mem_rst_n,
    output wire mem_ck,
    output wire mem_ck_n,
    output wire mem_cke,
    output wire mem_cs_n,
    output wire mem_ras_n,
    output wire mem_cas_n,
    output wire mem_we_n,
    output wire mem_odt,
    output wire [14:0] mem_a,
    output wire [2:0] mem_ba,
    inout wire [3:0] mem_dqs,
    inout wire [3:0] mem_dqs_n,
    inout wire [31:0] mem_dq,
    output wire [3:0] mem_dm
);
    wire reset_n, ddr_clk, pll_lock, init_done;
    wire lock_sys, calibrated_sys, clock_alive_sys, passed_sys;
    wire [2:0] error_sys;
    // DDR-domain trace points for an optional PDS debug capture; not LED CDC.
    wire [31:0] sweeps_passed /* synthesis syn_keep = 1 */;
    wire [4:0] bad_beats /* synthesis syn_keep = 1 */;
    wire [27:0] first_bad_addr /* synthesis syn_keep = 1 */;
    wire [255:0] first_expected /* synthesis syn_keep = 1 */;
    wire [255:0] first_actual /* synthesis syn_keep = 1 */;
    wire [27:0] axi_awaddr, axi_araddr;
    wire [3:0] axi_awlen, axi_awuser_id, axi_arlen, axi_aruser_id;
    wire axi_awvalid, axi_awready, axi_wready, axi_wusero_last;
    wire [3:0] axi_wusero_id, axi_rid;
    wire [255:0] axi_wdata, axi_rdata;
    wire [31:0] axi_wstrb;
    wire axi_arvalid, axi_arready, axi_rlast, axi_rvalid;

    power_on_reset startup (.clk(sys_clk), .reset_n(reset_n));
    assign cmos1_reset = 1'b0;
    assign cmos2_reset = 1'b0;
    assign rstn_out = 1'b0;
    assign status_led = error_sys != 0 ? {1'b1, error_sys} :
                        clock_alive_sys && !passed_sys ? 4'b0101 :
                        {1'b0, passed_sys, calibrated_sys, lock_sys};

    ddr_diagnostic diagnostic (
        .sys_clk(sys_clk), .reset_n(reset_n), .ddr_clk(ddr_clk),
        .pll_lock(pll_lock), .init_done(init_done), .lock_sys(lock_sys),
        .calibrated_sys(calibrated_sys), .clock_alive_sys(clock_alive_sys),
        .passed_sys(passed_sys), .error_sys(error_sys),
        .sweeps_passed(sweeps_passed), .bad_beats(bad_beats), .first_bad_addr(first_bad_addr),
        .first_expected(first_expected), .first_actual(first_actual),
        .axi_awaddr(axi_awaddr), .axi_awlen(axi_awlen), .axi_awuser_id(axi_awuser_id),
        .axi_awvalid(axi_awvalid), .axi_awready(axi_awready),
        .axi_wdata(axi_wdata), .axi_wstrb(axi_wstrb), .axi_wready(axi_wready),
        .axi_wusero_id(axi_wusero_id), .axi_wusero_last(axi_wusero_last),
        .axi_araddr(axi_araddr), .axi_arlen(axi_arlen), .axi_aruser_id(axi_aruser_id),
        .axi_arvalid(axi_arvalid), .axi_arready(axi_arready),
        .axi_rdata(axi_rdata), .axi_rid(axi_rid), .axi_rlast(axi_rlast), .axi_rvalid(axi_rvalid)
    );

    // Match the baseline IP and hierarchy. AP=0 matches the example's
    // initial sequential writes; it is not a write-completion handshake.
    DDR3_50H u_DDR3_50H (
        .ref_clk(sys_clk), .resetn(reset_n),
        .ddr_init_done(init_done), .ddrphy_clkin(ddr_clk), .pll_lock(pll_lock),
        .axi_awaddr(axi_awaddr), .axi_awuser_ap(1'b0), .axi_awuser_id(axi_awuser_id),
        .axi_awlen(axi_awlen), .axi_awready(axi_awready), .axi_awvalid(axi_awvalid),
        .axi_wdata(axi_wdata), .axi_wstrb(axi_wstrb), .axi_wready(axi_wready),
        .axi_wusero_id(axi_wusero_id), .axi_wusero_last(axi_wusero_last),
        .axi_araddr(axi_araddr), .axi_aruser_ap(1'b0), .axi_aruser_id(axi_aruser_id),
        .axi_arlen(axi_arlen), .axi_arready(axi_arready), .axi_arvalid(axi_arvalid),
        .axi_rdata(axi_rdata), .axi_rid(axi_rid), .axi_rlast(axi_rlast), .axi_rvalid(axi_rvalid),
        .apb_clk(1'b0), .apb_rst_n(1'b1), .apb_sel(1'b0),
        .apb_enable(1'b0), .apb_addr(8'd0), .apb_write(1'b0),
        .apb_ready(), .apb_wdata(16'd0), .apb_rdata(), .apb_int(),
        .debug_data(), .debug_slice_state(), .debug_calib_ctrl(),
        .ck_dly_set_bin(), .force_ck_dly_en(1'b0),
        .force_ck_dly_set_bin(8'h05), .dll_step(), .dll_lock(),
        .init_read_clk_ctrl(2'd0), .init_slip_step(4'd0),
        .force_read_clk_ctrl(1'b0), .ddrphy_gate_update_en(1'b0),
        .update_com_val_err_flag(), .rd_fake_stop(1'b0),
        .mem_rst_n(mem_rst_n), .mem_ck(mem_ck), .mem_ck_n(mem_ck_n),
        .mem_cke(mem_cke), .mem_cs_n(mem_cs_n), .mem_ras_n(mem_ras_n),
        .mem_cas_n(mem_cas_n), .mem_we_n(mem_we_n), .mem_odt(mem_odt),
        .mem_a(mem_a), .mem_ba(mem_ba), .mem_dqs(mem_dqs), .mem_dqs_n(mem_dqs_n),
        .mem_dq(mem_dq), .mem_dm(mem_dm)
    );
endmodule
