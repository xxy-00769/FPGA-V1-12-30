`timescale 1ns/1ps
// S1 build baseline only: no capture, display timing, or user DDR transactions.
module dual_camera_top (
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
    wire sys_reset_n, ddr_clk, ddr_init_done, ddr_pll_lock, ddr_reset_n;
    wire init_sys, lock_sys, ddr_heartbeat_sys;
    reg [25:0] sys_ticks;
    reg [26:0] ddr_ticks;

    power_on_reset startup (.clk(sys_clk), .reset_n(sys_reset_n));
    reset_sync ddr_reset (
        .clk(ddr_clk),
        .async_reset_n(sys_reset_n && ddr_pll_lock && ddr_init_done),
        .reset_n(ddr_reset_n)
    );
    cdc_bit_sync init_status (
        .clk(sys_clk), .reset_n(sys_reset_n),
        .async_level(ddr_init_done), .level(init_sys)
    );
    cdc_bit_sync lock_status (
        .clk(sys_clk), .reset_n(sys_reset_n),
        .async_level(ddr_pll_lock), .level(lock_sys)
    );
    cdc_bit_sync heartbeat_status (
        .clk(sys_clk), .reset_n(sys_reset_n),
        .async_level(ddr_ticks[26]), .level(ddr_heartbeat_sys)
    );
    always @(posedge sys_clk or negedge sys_reset_n) begin
        if (!sys_reset_n) sys_ticks <= 0;
        else sys_ticks <= sys_ticks + 1'b1;
    end
    always @(posedge ddr_clk or negedge ddr_reset_n) begin
        if (!ddr_reset_n) ddr_ticks <= 0;
        else ddr_ticks <= ddr_ticks + 1'b1;
    end
    assign status_led = {ddr_heartbeat_sys, init_sys, lock_sys, sys_ticks[25]};
    assign cmos1_reset = 1'b0; // CAM0 / FRONT remains inactive in S1.
    assign cmos2_reset = 1'b0; // CAM1 / REAR remains inactive in S1.
    assign rstn_out = 1'b0;

    // HMIC_S native interface: WREADY/WLAST originate at the controller.
    DDR3_50H u_DDR3_50H (
        .ref_clk(sys_clk), .resetn(sys_reset_n),
        .ddr_init_done(ddr_init_done), .ddrphy_clkin(ddr_clk),
        .pll_lock(ddr_pll_lock),
        .axi_awaddr(28'd0), .axi_awuser_ap(1'b0), .axi_awuser_id(4'd0),
        .axi_awlen(4'd0), .axi_awready(), .axi_awvalid(1'b0),
        .axi_wdata(256'd0), .axi_wstrb(32'd0), .axi_wready(),
        .axi_wusero_id(), .axi_wusero_last(),
        .axi_araddr(28'd0), .axi_aruser_ap(1'b0), .axi_aruser_id(4'd0),
        .axi_arlen(4'd0), .axi_arready(), .axi_arvalid(1'b0),
        .axi_rdata(), .axi_rid(), .axi_rlast(), .axi_rvalid(),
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
        .mem_a(mem_a), .mem_ba(mem_ba), .mem_dqs(mem_dqs),
        .mem_dqs_n(mem_dqs_n), .mem_dq(mem_dq), .mem_dm(mem_dm)
    );
endmodule
