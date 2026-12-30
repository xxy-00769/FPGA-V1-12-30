`timescale 1ns/1ps
// One continuous diagnostic session per common controller/diagnostic reset.
module ddr_diagnostic #(
    parameter [31:0] CAL_CYCLES = 32'd50000000,
    parameter [31:0] CLOCK_CYCLES = 32'd50000,
    parameter [31:0] PROGRESS_CYCLES = 32'd1000000
) (
    input wire sys_clk,
    input wire reset_n,
    input wire ddr_clk,
    input wire pll_lock,
    input wire init_done,
    output wire lock_sys,
    output wire calibrated_sys,
    output wire clock_alive_sys,
    output wire passed_sys,
    output reg [2:0] error_sys,
    // Detailed evidence stays in the DDR domain; do not sample it in sys_clk.
    output wire [31:0] sweeps_passed,
    output wire [4:0] bad_beats,
    output wire [27:0] first_bad_addr,
    output wire [255:0] first_expected,
    output wire [255:0] first_actual,
    output wire [27:0] axi_awaddr,
    output wire [3:0] axi_awlen,
    output wire [3:0] axi_awuser_id,
    output wire axi_awvalid,
    input wire axi_awready,
    output wire [255:0] axi_wdata,
    output wire [31:0] axi_wstrb,
    input wire axi_wready,
    input wire [3:0] axi_wusero_id,
    input wire axi_wusero_last,
    output wire [27:0] axi_araddr,
    output wire [3:0] axi_arlen,
    output wire [3:0] axi_aruser_id,
    output wire axi_arvalid,
    input wire axi_arready,
    input wire [255:0] axi_rdata,
    input wire [3:0] axi_rid,
    input wire axi_rlast,
    input wire axi_rvalid
);
    localparam ERR_CAL=3'd1, ERR_CLOCK=3'd2, ERR_LINK=3'd3,
               ERR_READBACK=3'd4, ERR_TRANSPORT=3'd5, ERR_BUDGET=3'd6;
    localparam BAD_BUDGET = CAL_CYCLES == 0 || CLOCK_CYCLES == 0 ||
                            PROGRESS_CYCLES == 0;
    reg armed, challenge, allow_run;
    reg [31:0] age;
    wire reply_ddr, reply_sys, pass_ddr, pass_sample;
    wire bad_probe, bad_bus, stop_ddr, enable_ddr;
    wire user_reset_n, link_ready;
    wire phy_ready_async = reset_n && pll_lock && init_done;
    wire ready_stretched_sys, ready_sys;
    wire [2:0] error_code, fault_code;
    reg started;
    reg pass_level, probe_failed, transport_failed;
    wire stopped = error_sys != 0;

    cdc_bit_sync lock_sync (.clk(sys_clk), .reset_n(reset_n),
        .async_level(pll_lock), .level(lock_sys));
    cdc_bit_sync cal_sync (.clk(sys_clk), .reset_n(reset_n),
        .async_level(init_done), .level(calibrated_sys));
    // Stretch a captured readiness drop even if the user clock has stopped.
    // The FSM sees only the resynchronized level, not the asynchronous clear.
    reset_sync ready_stretch (.clk(sys_clk), .async_reset_n(phy_ready_async),
        .reset_n(ready_stretched_sys));
    cdc_bit_sync link_sync (.clk(sys_clk), .reset_n(reset_n),
        .async_level(ready_stretched_sys), .level(ready_sys));
    cdc_bit_sync reply_sync (.clk(sys_clk), .reset_n(reset_n),
        .async_level(reply_ddr), .level(reply_sys));
    cdc_bit_sync pass_sync (.clk(sys_clk), .reset_n(reset_n),
        .async_level(pass_level), .level(pass_sample));
    cdc_bit_sync probe_error_sync (.clk(sys_clk), .reset_n(reset_n),
        .async_level(probe_failed), .level(bad_probe));
    cdc_bit_sync bus_error_sync (.clk(sys_clk), .reset_n(reset_n),
        .async_level(transport_failed), .level(bad_bus));

    wire qualified_sys = lock_sys && calibrated_sys && ready_sys;
    assign clock_alive_sys = allow_run && qualified_sys && !stopped;
    assign passed_sys = clock_alive_sys && pass_sample;

    // A request/reply cannot alias a fast clock. Keep observing after a pass
    // and stop issuing requests/commands for this reset epoch on any fault.
    always @(posedge sys_clk or negedge reset_n) begin
        if (!reset_n) begin
            armed <= 0;
            challenge <= 0;
            allow_run <= 0;
            age <= 0;
            error_sys <= 0;
        end else if (!stopped) begin
            if (BAD_BUDGET) begin
                error_sys <= ERR_BUDGET;
            end else if (!armed) begin
                if (qualified_sys) begin
                    armed <= 1;
                    challenge <= 1;
                    age <= 0;
                end else if (age == CAL_CYCLES - 1'b1) begin
                    error_sys <= ERR_CAL;
                end else begin
                    age <= age + 1'b1;
                end
            end else if (!qualified_sys) begin
                error_sys <= ERR_LINK;
            end else if (reply_sys != challenge && age == CLOCK_CYCLES - 1'b1) begin
                error_sys <= ERR_CLOCK;
            end else if (bad_bus) begin
                error_sys <= ERR_TRANSPORT;
            end else if (bad_probe) begin
                error_sys <= ERR_READBACK;
            end else if (reply_sys == challenge) begin
                challenge <= !challenge;
                age <= 0;
                allow_run <= 1;
            end else begin
                age <= age + 1'b1;
            end
        end
    end

    reset_sync user_reset (.clk(ddr_clk), .async_reset_n(reset_n),
        .reset_n(user_reset_n));
    // Loss of PHY readiness invalidates the native port. Do not clear
    // 'started' or rearm a timed-out run until the whole controller resets.
    reset_sync ready_sync (.clk(ddr_clk),
        .async_reset_n(phy_ready_async), .reset_n(link_ready));
    cdc_bit_sync challenge_sync (.clk(ddr_clk), .reset_n(user_reset_n),
        .async_level(challenge), .level(reply_ddr));
    cdc_bit_sync start_sync (.clk(ddr_clk), .reset_n(user_reset_n),
        .async_level(allow_run), .level(enable_ddr));
    cdc_bit_sync stop_sync (.clk(ddr_clk), .reset_n(user_reset_n),
        .async_level(stopped), .level(stop_ddr));
    wire start = enable_ddr && !stop_ddr && !started && link_ready;
    always @(posedge ddr_clk or negedge user_reset_n) begin
        if (!user_reset_n) begin
            started <= 0;
            pass_level <= 0;
            probe_failed <= 0;
            transport_failed <= 0;
        end else begin
            if (start) started <= 1;
            pass_level <= pass_ddr && !stop_ddr;
            probe_failed <= error_code != 0;
            transport_failed <= fault_code != 0;
        end
    end

    wire cmd_valid, cmd_ready, cmd_write, wr_valid, wr_ready;
    wire rd_valid, rd_ready, rd_last, result_valid, result_ready, result_write;
    wire [27:0] cmd_addr;
    wire [3:0] cmd_len, cmd_id, result_id;
    wire [255:0] wr_data, rd_data;
    wire [31:0] wr_strb;
    wire [1:0] result_status;
    wire cancel_probe;

    ddr_readback_probe #(.EXTENDED(1)) probe (
        .clk(ddr_clk), .reset_n(user_reset_n), .start(start),
        .link_ready(link_ready), .progress_budget(PROGRESS_CYCLES),
        .transport_fault(fault_code), .busy(), .passed(pass_ddr),
        .error_code(error_code), .cancel(cancel_probe),
        .sweeps_passed(sweeps_passed), .bad_beats(bad_beats), .first_bad_addr(first_bad_addr),
        .first_expected(first_expected), .first_actual(first_actual),
        .cmd_valid(cmd_valid), .cmd_ready(cmd_ready), .cmd_write(cmd_write),
        .cmd_addr(cmd_addr), .cmd_len(cmd_len), .cmd_id(cmd_id),
        .wr_valid(wr_valid), .wr_ready(wr_ready), .wr_data(wr_data), .wr_strb(wr_strb),
        .rd_valid(rd_valid), .rd_ready(rd_ready), .rd_data(rd_data), .rd_last(rd_last),
        .result_valid(result_valid), .result_ready(result_ready),
        .result_status(result_status), .result_id(result_id), .result_write(result_write)
    );
    ddr_native_burst transport (
        .clk(ddr_clk), .reset_n(user_reset_n), .link_ready(link_ready),
        .cancel(cancel_probe || stop_ddr), .fault_code(fault_code),
        .cmd_valid(cmd_valid), .cmd_ready(cmd_ready), .cmd_write(cmd_write),
        .cmd_addr(cmd_addr), .cmd_len(cmd_len), .cmd_id(cmd_id),
        .wr_valid(wr_valid), .wr_ready(wr_ready), .wr_data(wr_data), .wr_strb(wr_strb),
        .rd_valid(rd_valid), .rd_ready(rd_ready), .rd_data(rd_data), .rd_last(rd_last),
        .result_valid(result_valid), .result_ready(result_ready),
        .result_status(result_status), .result_id(result_id), .result_write(result_write),
        .axi_awaddr(axi_awaddr), .axi_awlen(axi_awlen), .axi_awuser_id(axi_awuser_id),
        .axi_awvalid(axi_awvalid), .axi_awready(axi_awready),
        .axi_wdata(axi_wdata), .axi_wstrb(axi_wstrb), .axi_wready(axi_wready),
        .axi_wusero_id(axi_wusero_id), .axi_wusero_last(axi_wusero_last),
        .axi_araddr(axi_araddr), .axi_arlen(axi_arlen), .axi_aruser_id(axi_aruser_id),
        .axi_arvalid(axi_arvalid), .axi_arready(axi_arready), .axi_rdata(axi_rdata),
        .axi_rid(axi_rid), .axi_rlast(axi_rlast), .axi_rvalid(axi_rvalid)
    );
endmodule
