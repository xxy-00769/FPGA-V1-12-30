`timescale 1ps/1ps

module ddr_native_visibility_phy_tb #(
    parameter integer RESET_ABORT_PROBE = 0,
    parameter integer CROSS_BANK_ORDER = 0
);
    `include "../../example_design/bench/mem/ddr3_parameters.vh"

    localparam [27:0] ROW_LO = 28'h0000380, ROW_HI = 28'h0000400,
                      BANK_LO = 28'h1ffff80, BANK_HI = 28'h2000000;
    localparam integer BEATS = 16;
    localparam [3:0] ABORT_ID = 4'hd;
    localparam [7:0] RECOVERED_DATA = 8'hc7;
    localparam time ABORT_PHASE_PS = 1000;
    reg sys_clk = 0, grs_n = 0;
    reg injected_reset = 0;
    always #10000 sys_clk = !sys_clk;
    initial #5000 grs_n = 1;
    GTP_GRS GRS_INST (.GRS_N(grs_n));

    wire startup_reset_n, ddr_clk, pll_lock, init_done, link_ready;
    wire reset_n = startup_reset_n && !injected_reset;
    wire [27:0] awaddr, araddr;
    wire [3:0] awlen, awid, wid, arlen, arid, rid;
    wire awvalid, awready, wready, wlast, arvalid, arready, rvalid, rlast;
    wire [255:0] wdata, rdata;
    wire [31:0] wstrb;
    wire mem_rst_n, mem_ck, mem_ck_n, mem_cke, mem_cs_n;
    wire mem_ras_n, mem_cas_n, mem_we_n, mem_odt;
    wire [14:0] mem_a;
    wire [2:0] mem_ba;
    wire [3:0] mem_dm;
    tri [3:0] mem_dqs, mem_dqs_n;
    tri [31:0] mem_dq;

    power_on_reset startup (.clk(sys_clk), .reset_n(startup_reset_n));
    reset_sync reset_user (.clk(ddr_clk),
        .async_reset_n(reset_n && pll_lock && init_done), .reset_n(link_ready));

    // Match the R3 model replay's IP bindings and reference memory CK delays.
    DDR3_50H dut (
        .ref_clk(sys_clk), .resetn(reset_n), .ddr_init_done(init_done),
        .ddrphy_clkin(ddr_clk), .pll_lock(pll_lock),
        .axi_awaddr(awaddr), .axi_awuser_ap(1'b0), .axi_awuser_id(awid),
        .axi_awlen(awlen), .axi_awready(awready), .axi_awvalid(awvalid),
        .axi_wdata(wdata), .axi_wstrb(wstrb), .axi_wready(wready),
        .axi_wusero_id(wid), .axi_wusero_last(wlast),
        .axi_araddr(araddr), .axi_aruser_ap(1'b0), .axi_aruser_id(arid),
        .axi_arlen(arlen), .axi_arready(arready), .axi_arvalid(arvalid),
        .axi_rdata(rdata), .axi_rid(rid), .axi_rlast(rlast), .axi_rvalid(rvalid),
        .apb_clk(1'b0), .apb_rst_n(1'b1), .apb_sel(1'b0),
        .apb_enable(1'b0), .apb_addr(8'd0), .apb_write(1'b0),
        .apb_ready(), .apb_wdata(16'd0), .apb_rdata(), .apb_int(),
        .debug_data(), .debug_slice_state(), .debug_calib_ctrl(), .ck_dly_set_bin(),
        .force_ck_dly_en(1'b0), .force_ck_dly_set_bin(8'h05),
        .dll_step(), .dll_lock(), .init_read_clk_ctrl(2'd0),
        .init_slip_step(4'd0), .force_read_clk_ctrl(1'b0),
        .ddrphy_gate_update_en(1'b0), .update_com_val_err_flag(), .rd_fake_stop(1'b0),
        .mem_rst_n(mem_rst_n), .mem_ck(mem_ck), .mem_ck_n(mem_ck_n),
        .mem_cke(mem_cke), .mem_cs_n(mem_cs_n), .mem_ras_n(mem_ras_n),
        .mem_cas_n(mem_cas_n), .mem_we_n(mem_we_n), .mem_odt(mem_odt),
        .mem_a(mem_a), .mem_ba(mem_ba), .mem_dqs(mem_dqs), .mem_dqs_n(mem_dqs_n),
        .mem_dq(mem_dq), .mem_dm(mem_dm)
    );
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

    reg cmd_valid = 0, cmd_write = 0, wr_valid = 0;
    reg [27:0] cmd_addr = 0;
    reg [3:0] cmd_id = 0;
    reg [255:0] wr_data = 0;
    wire cmd_ready, wr_ready, rd_valid, rd_last, result_valid, result_write;
    wire [255:0] rd_data;
    wire [1:0] result_status;
    wire [3:0] result_id;
    wire [2:0] fault_code;
    ddr_native_burst transport (
        .clk(ddr_clk), .reset_n(link_ready), .link_ready(link_ready), .cancel(1'b0),
        .cmd_valid(cmd_valid), .cmd_ready(cmd_ready), .cmd_write(cmd_write),
        .cmd_addr(cmd_addr), .cmd_len(4'd15), .cmd_id(cmd_id),
        .wr_valid(wr_valid), .wr_ready(wr_ready), .wr_data(wr_data), .wr_strb(32'hffffffff),
        .rd_valid(rd_valid), .rd_ready(1'b1), .rd_data(rd_data), .rd_last(rd_last),
        .result_valid(result_valid), .result_ready(1'b1), .result_status(result_status),
        .result_id(result_id), .result_write(result_write), .fault_code(fault_code),
        .axi_awaddr(awaddr), .axi_awlen(awlen), .axi_awuser_id(awid),
        .axi_awvalid(awvalid), .axi_awready(awready), .axi_wdata(wdata), .axi_wstrb(wstrb),
        .axi_wready(wready), .axi_wusero_id(wid), .axi_wusero_last(wlast),
        .axi_araddr(araddr), .axi_arlen(arlen), .axi_aruser_id(arid),
        .axi_arvalid(arvalid), .axi_arready(arready), .axi_rdata(rdata),
        .axi_rid(rid), .axi_rlast(rlast), .axi_rvalid(rvalid)
    );

    function automatic [255:0] pattern(input [27:0] addr, input integer beat, input [7:0] generation);
        reg [27:0] beat_addr;
        begin
            beat_addr = addr + beat * 8;
            for (integer word = 0; word < 8; word = word + 1)
                pattern[32*word+:32] = {beat_addr, word[3:0]} ^ {4{generation}};
        end
    endfunction

    function automatic integer region(input [27:0] addr);
        case (addr[27:7])
            ROW_LO[27:7]: region = 0;
            ROW_HI[27:7]: region = 1;
            BANK_LO[27:7]: region = 2;
            BANK_HI[27:7]: region = 3;
            default: region = -1;
        endcase
    endfunction

    function automatic integer pin_region(input [2:0] bank, input [14:0] row, input [9:0] col);
        // Observed on these same bursts in the full R3 model replay.
        case ({bank, row, col[9:7]})
            {3'd0, 15'h0000, 3'd7}: pin_region = 0;
            {3'd0, 15'h0002, 3'd0}: pin_region = 1;
            {3'd1, 15'h7ffe, 3'd7}: pin_region = 2;
            {3'd2, 15'h0000, 3'd0}: pin_region = 3;
            default: pin_region = -1;
        endcase
    endfunction

    reg observing = 0;
    reg [14:0] active_row [0:7];
    integer index_at_pins;
    integer pin_writes [0:3], pin_reads [0:3];
    integer aw = 0, wd = 0, ar = 0, rd = 0;
    time last_pin_write [0:3], last_write_beat = 0, write_result = 0;
    time last_aw_accept = 0;
    time read_request = 0, ar_offer = 0, ar_accept = 0, last_read_beat = 0;
    time first_pin_read = 0;
    integer pin_writes_at_ar = 0, most_recent_write_region = 0;
    bit bank0_active_seen = 0;
    integer bank0_row_changes = 0;
    always @(posedge ck[1]) begin
        if (mem_rst_n && mem_cke && !mem_cs_n) begin
            // Sample DDR command pins at the first model's CK, not DQ completion.
            case ({mem_ras_n, mem_cas_n, mem_we_n})
                3'b011: begin
                    if (CROSS_BANK_ORDER && observing && mem_ba == 0) begin
                        if (bank0_active_seen && active_row[0] != mem_a)
                            bank0_row_changes = bank0_row_changes + 1;
                        bank0_active_seen = 1;
                    end
                    active_row[mem_ba] = mem_a;
                end
                3'b100, 3'b101: if (observing) begin
                    index_at_pins = pin_region(mem_ba, active_row[mem_ba], mem_a[9:0]);
                    if (index_at_pins < 0)
                        $fatal(1, "Unexpected DDR command: bank=%d row=%h column=%h",
                               mem_ba, active_row[mem_ba], mem_a[9:0]);
                    if (!mem_we_n) begin
                        pin_writes[index_at_pins] = pin_writes[index_at_pins] + 1;
                        last_pin_write[index_at_pins] = $time;
                    end else begin
                        if (pin_reads[index_at_pins] % BEATS == 0) first_pin_read = $time;
                        pin_reads[index_at_pins] = pin_reads[index_at_pins] + 1;
                    end
                end
                default: ;
            endcase
        end
    end
    always @(posedge ddr_clk) if (observing) begin
        if (awvalid && awready) begin
            aw = aw + 1;
            last_aw_accept = $time;
            most_recent_write_region = region(awaddr);
            if (awlen !== 4'd15 || most_recent_write_region < 0) $fatal(1, "Unexpected AW");
        end
        if (wready) begin
            wd = wd + 1;
            if (wlast) last_write_beat = $time;
        end
        if (result_valid && result_write) write_result = $time;
        if (cmd_valid && cmd_ready && !cmd_write) begin
            read_request = $time;
            ar_offer = 0;
        end
        if (arvalid && ar_offer == 0) ar_offer = $time;
        if (arvalid && arready) begin
            ar = ar + 1;
            ar_accept = $time;
            pin_writes_at_ar = pin_writes[most_recent_write_region];
            if (arlen !== 4'd15 || region(araddr) < 0) $fatal(1, "Unexpected AR");
        end
        if (rvalid) begin
            rd = rd + 1;
            if (rlast) last_read_beat = $time;
        end
    end
    always @(negedge ddr_clk) if (observing && (!link_ready || fault_code !== 0))
        $fatal(1, "DDR transport stopped: ready=%b fault=%d", link_ready, fault_code);

    // Call and return on the falling edge; a following request inserts no idle cycle.
    task automatic issue(input bit is_write, input [27:0] addr);
        cmd_addr = addr;
        cmd_write = is_write;
        cmd_id = cmd_id + 1'b1;
        cmd_valid = 1;
        do @(posedge ddr_clk); while (cmd_ready !== 1'b1);
        @(negedge ddr_clk);
        cmd_valid = 0;
    endtask
    task automatic expect_result(input bit is_write);
        do @(posedge ddr_clk); while (result_valid !== 1'b1);
        if (result_status !== 2'd0 || result_id !== cmd_id || result_write !== is_write)
            $fatal(1, "Wrong transport result at native address %h", cmd_addr);
        @(negedge ddr_clk);
    endtask
    task automatic write_block(input [27:0] addr, input [7:0] generation);
        issue(1, addr);
        for (integer beat = 0; beat < BEATS; beat = beat + 1) begin
            wr_valid = 1;
            wr_data = pattern(addr, beat, generation);
            do @(posedge ddr_clk); while (wr_ready !== 1'b1);
            @(negedge ddr_clk);
        end
        wr_valid = 0;
        expect_result(1);
    endtask
    task automatic read_block(input [27:0] addr, input [7:0] generation);
        issue(0, addr);
        for (integer beat = 0; beat < BEATS; beat = beat + 1) begin
            do @(posedge ddr_clk); while (rd_valid !== 1'b1);
            if (rd_last !== (beat == BEATS-1) || rd_data !== pattern(addr, beat, generation))
                $fatal(1, "Read mismatch: addr=%h beat=%0d generation=%h expected=%h actual=%h",
                       addr, beat, generation, pattern(addr, beat, generation), rd_data);
        end
        expect_result(0);
    endtask
    task automatic earliest_read(input [8*12-1:0] label, input [27:0] addr,
                                  input [27:0] tail_addr, input [7:0] generation,
                                  input integer prior_pin_writes);
        time request_at, offer_at, ar_at, pin_read_at, rlast_at;
        integer tail_region, writes_seen;
        read_block(addr, generation);
        tail_region = region(tail_addr);
        if (write_result - last_write_beat != dut.DFI_CLK_PERIOD ||
            read_request - write_result != dut.DFI_CLK_PERIOD ||
            ar_offer - read_request != dut.DFI_CLK_PERIOD || ar_accept < ar_offer ||
            first_pin_read < ar_accept || last_read_beat < first_pin_read ||
            most_recent_write_region != tail_region)
            $fatal(1, "Read request was not issued at the earliest transport opportunity");
        request_at = read_request;
        offer_at = ar_offer;
        ar_at = ar_accept;
        pin_read_at = first_pin_read;
        rlast_at = last_read_beat;
        writes_seen = pin_writes_at_ar - prior_pin_writes;
        // A cross-region read need not drain the final region before it returns.
        if (addr != tail_addr) read_block(tail_addr, generation);
        if (writes_seen < 0 || writes_seen > BEATS ||
            pin_writes[tail_region] != prior_pin_writes + BEATS)
            $fatal(1, "Could not identify the final write command for %0s", label);
        $display("DDR_VIS_CASE %0s addr=%07h tail=%07h wlast=%0d result=%0d request=%0d offer=%0d ar=%0d pin_first_read=%0d rlast=%0d pin_last_write=%0d pin_writes_at_ar=%0d",
                 label, addr, tail_addr, last_write_beat, write_result, request_at, offer_at,
                 ar_at, pin_read_at, rlast_at, last_pin_write[tail_region], writes_seen);
    endtask

    task automatic bank_order_read(input string label, input [27:0] addr,
                                   input [7:0] fresh, previous, initial_value);
        integer fresh_beats, old_beats, other_beats;
        fresh_beats = 0;
        old_beats = 0;
        other_beats = 0;
        issue(0, addr);
        for (integer beat = 0; beat < BEATS; beat = beat + 1) begin
            do @(posedge ddr_clk); while (rd_valid !== 1'b1);
            if (rd_last !== (beat == BEATS-1)) $fatal(1, "Wrong probe burst shape: %s", label);
            if (rd_data === pattern(addr, beat, fresh)) fresh_beats = fresh_beats + 1;
            else if (rd_data === pattern(addr, beat, previous) ||
                     rd_data === pattern(addr, beat, initial_value)) old_beats = old_beats + 1;
            else other_beats = other_beats + 1;
        end
        expect_result(0);
        $display("DDR_BANK_ORDER_READ %s ar=%0d rlast=%0d fresh=%0d old=%0d other=%0d",
                 label, ar_accept, last_read_beat, fresh_beats, old_beats, other_beats);
    endtask

    task automatic bank_order_write_trace(input string label, input [27:0] addr,
                                          input [7:0] generation, input [2:0] bank,
                                          input [14:0] row, input [9:0] column);
        reg [255:0] last_beat;
        last_beat = pattern(addr, BEATS-1, generation);
        $display("DDR_BANK_ORDER_WRITE %s bank=%0d row=%h col=%h low=%h high=%h last_ck=%0d",
                 label, bank, row, column, last_beat[239:224], last_beat[255:240], last_pin_write[region(addr)]);
    endtask

    task automatic cross_bank_order_probe;
        integer initial_row_changes;
        write_block(ROW_LO, 8'h11);
        write_block(ROW_HI, 8'h12);
        write_block(BANK_HI, 8'h13);
        read_block(ROW_LO, 8'h11);
        read_block(ROW_HI, 8'h12);
        read_block(BANK_HI, 8'h13);
        initial_row_changes = bank0_row_changes;

        // Keep transport and AP unchanged. Alternate Bank 0 rows; write and
        // immediately read the last block in the already accessed Bank 2.
        write_block(ROW_LO, 8'ha1);
        write_block(ROW_HI, 8'hb1);
        write_block(ROW_LO, 8'ha2);
        write_block(ROW_HI, 8'hb2);
        write_block(BANK_HI, 8'hc1);
        bank_order_read("tail", BANK_HI, 8'hc1, 8'h13, 8'h13);
        if (ar_offer-last_write_beat != 3*dut.DFI_CLK_PERIOD ||
            ar_accept < ar_offer || last_read_beat <= ar_accept)
            $fatal(1, "Tail AR was not offered immediately after the transport write");
        bank_order_read("row_lo", ROW_LO, 8'ha2, 8'ha1, 8'h11);
        bank_order_read("row_hi", ROW_HI, 8'hb2, 8'hb1, 8'h12);

        if (aw != 8 || wd != 8*BEATS || ar != 6 || rd != 6*BEATS ||
            pin_writes[0] != 3*BEATS || pin_writes[1] != 3*BEATS || pin_writes[2] != 0 ||
            pin_writes[3] != 2*BEATS || pin_reads[0] != 2*BEATS || pin_reads[1] != 2*BEATS ||
            pin_reads[2] != 0 || pin_reads[3] != 2*BEATS)
            $fatal(1, "Cross-bank command counts do not match offered transactions");
        bank_order_write_trace("row_lo", ROW_LO, 8'ha2, 3'd0, 15'h0000, 10'h3ff);
        bank_order_write_trace("row_hi", ROW_HI, 8'hb2, 3'd0, 15'h0002, 10'h07f);
        bank_order_write_trace("tail", BANK_HI, 8'hc1, 3'd2, 15'h0000, 10'h07f);
        $display("DDR_BANK_ORDER_COUNTS aw=%0d wd=%0d ar=%0d rd=%0d bank0_row_changes=%0d",
                 aw, wd, ar, rd, bank0_row_changes-initial_row_changes);
        $display("PASS ddr_hmic_cross_bank_order_trace");
    endtask

    reg watching_abort = 0, fresh_aw = 0, fresh_write_last = 0;
    integer uncal_r = 0, uncal_w = 0, idle_r = 0, idle_w = 0, fresh_beats = 0;
    time fresh_ar = 0, fresh_first_r = 0, fresh_last_r = 0;
    // Inspect the device model's check state without driving it.
    wire [1:0] dqs_check_high = {|memories[1].memory.check_write_dqs_high,
                                 |memories[0].memory.check_write_dqs_high};
    wire [1:0] dqs_check_low = {|memories[1].memory.check_write_dqs_low,
                                |memories[0].memory.check_write_dqs_low};
    always @(posedge mem_rst_n) if (watching_abort)
        $display("DDR_HMIC_RESET_DEVICE_RELEASE ps=%0d dqs_high=%b dqs_low=%b",
                 $time, dqs_check_high, dqs_check_low);

    // Observe the raw native port independently of the reset transport. A
    // matching response ID alone cannot distinguish pre- and post-reset data.
    always @(posedge ddr_clk) if (watching_abort) begin
        if (link_ready !== 1'b1) begin
            if (rvalid === 1'b1) uncal_r = uncal_r + 1;
            if (wready === 1'b1) uncal_w = uncal_w + 1;
        end else begin
            if (awvalid && awready) begin
                if (fresh_aw || awaddr !== BANK_HI || awlen !== 4'd15)
                    $fatal(1, "Unexpected AW following controller reset");
                fresh_aw = 1;
            end
            if (wready === 1'b1) begin
                if (!fresh_aw || fresh_write_last) idle_w = idle_w + 1;
                else if (wlast === 1'b1) fresh_write_last = 1;
            end
            if (arvalid && arready) begin
                if (!fresh_write_last || fresh_ar != 0 || araddr !== BANK_HI ||
                    arid !== ABORT_ID || arlen !== 4'd15)
                    $fatal(1, "Unexpected AR following controller reset");
                fresh_ar = $time;
            end
            if (rvalid === 1'b1) begin
                if (fresh_ar == 0) idle_r = idle_r + 1;
                else begin
                    if (fresh_beats == 0) fresh_first_r = $time;
                    if (fresh_beats >= BEATS || rid !== ABORT_ID ||
                        rlast !== (fresh_beats == BEATS - 1) ||
                        rdata !== pattern(BANK_HI, fresh_beats, RECOVERED_DATA))
                        $fatal(1, "Wrong native data or shape after same-ID AR: beat=%0d id=%h last=%b",
                               fresh_beats, rid, rlast);
                    fresh_beats = fresh_beats + 1;
                    if (rlast) fresh_last_r = $time;
                end
            end
        end
    end

    // Read the unmodified DDR3 device model's backing store at the final BL8.
    // CK may already have sent the last WRITE while its DQS data is in flight.
    task automatic assert_tail_in_model(input [7:0] generation);
        reg [127:0] low, high;
        reg [255:0] expected;
        memories[0].memory.memory_read(3'd0, 15'h0000, 10'h3f8, low);
        memories[1].memory.memory_read(3'd0, 15'h0000, 10'h3f8, high);
        expected = pattern(ROW_LO, BEATS - 1, generation);
        for (integer word = 0; word < 8; word = word + 1)
            if ({high[word*16+:16], low[word*16+:16]} !== expected[word*32+:32])
                $fatal(1, "Unexpected model tail data at generation %h: word=%0d expected=%h actual=%h",
                       generation, word, expected[word*32+:32],
                       {high[word*16+:16], low[word*16+:16]});
    endtask

    task automatic controller_reset_probe;
        integer old_pins, old_read_pins, old_native_rd, pin_commands_at_cut;
        time request_at, cut_at, held_at, release_at, recal_at;
        write_block(ROW_LO, 8'h11);
        read_block(ROW_LO, 8'h11);
        write_block(ROW_LO, 8'h22);
        fork
            earliest_read("no_reset", ROW_LO, ROW_LO, 8'h22, BEATS);
            begin
                do @(posedge ddr_clk); while (!(arvalid === 1'b1 && arready === 1'b1));
                #1;
                assert_tail_in_model(8'h11);
            end
        join
        #1;
        assert_tail_in_model(8'h22);
        $display("DDR_HMIC_RESET_CONTROL tail_before=11 tail_after=22");

        old_pins = pin_writes[0];
        old_read_pins = pin_reads[0];
        old_native_rd = rd;
        write_block(ROW_LO, 8'h33);
        cmd_id = ABORT_ID - 1'b1;
        issue(0, ROW_LO);
        do @(posedge ddr_clk); while (!(arvalid === 1'b1 && arready === 1'b1));
        request_at = $time;
        // Move off the command transition that was truncated by the 1 ps cut.
        // Check that the old read and last BL8 are still pending at this phase.
        #(ABORT_PHASE_PS);
        pin_commands_at_cut = pin_writes[0] - old_pins;
        assert_tail_in_model(8'h22);
        if (ar_accept != request_at || ar != 3 || aw != 3 || wd != 3*BEATS ||
            arid !== ABORT_ID || rvalid !== 1'b0 || rd != old_native_rd ||
            last_aw_accept >= last_write_beat || last_write_beat >= request_at ||
            pin_commands_at_cut != pin_writes_at_ar - old_pins || pin_commands_at_cut < 0 ||
            pin_commands_at_cut > BEATS || pin_reads[0] != old_read_pins)
            $fatal(1, "Cut did not hit an accepted, in-flight read and pending tail write");
        cut_at = $time;
        $display("DDR_HMIC_RESET_CUT id=%h aw=%0d wlast=%0d ar=%0d reset=%0d pin_writes_at_cut=%0d tail_before=22 tail_pending=33 old_r=0",
                 ABORT_ID, last_aw_accept, last_write_beat, request_at, cut_at, pin_commands_at_cut);
        observing = 0;
        watching_abort = 1;
        injected_reset = 1;

        repeat (200) @(negedge sys_clk);
        if ({dut.ddrc_local_rstn, mem_rst_n, init_done, link_ready} !== 4'b0000)
            $fatal(1, "The generated controller, DDR reset pin and logic did not enter reset");
        assert_tail_in_model(8'h22);
        held_at = $time;
        release_at = $time;
        $display("DDR_HMIC_RESET_HELD checked=%0d release=%0d tail=22 dqs_high=%b dqs_low=%b",
                 held_at, release_at, dqs_check_high, dqs_check_low);
        injected_reset = 0;
        wait (link_ready === 1'b1);
        recal_at = $time;
        if (dut.ddrc_local_rstn !== 1'b1 || pll_lock !== 1'b1 || init_done !== 1'b1)
            $fatal(1, "User port opened before recalibration");
        $display("DDR_HMIC_RESET_RECAL ps=%0d uncal_r=%0d uncal_w=%0d", recal_at, uncal_r, uncal_w);

        @(negedge ddr_clk);
        observing = 1;
        repeat (32) @(negedge ddr_clk);
        write_block(BANK_HI, RECOVERED_DATA);
        cmd_id = ABORT_ID - 1'b1;
        read_block(BANK_HI, RECOVERED_DATA);
        repeat (16) @(negedge ddr_clk);
        if (fresh_beats != BEATS || uncal_r != 0 || uncal_w != 0 || idle_r != 0 || idle_w != 0 ||
            pin_writes[3] != BEATS || pin_reads[3] != BEATS ||
            fresh_ar <= recal_at || first_pin_read <= fresh_ar ||
            fresh_first_r <= first_pin_read || fresh_last_r < fresh_first_r)
            $fatal(1, "Native recovery trace mismatch: uncal R/W=%0d/%0d idle R/W=%0d/%0d read beats=%0d",
                   uncal_r, uncal_w, idle_r, idle_w, fresh_beats);
        $display("DDR_HMIC_RESET_RECOVERED id=%h ar=%0d pin_read=%0d first_r=%0d last_r=%0d beats=%0d idle_r=%0d idle_w=%0d",
                 ABORT_ID, fresh_ar, first_pin_read, fresh_first_r, fresh_last_r,
                 fresh_beats, idle_r, idle_w);
        $display("PASS ddr_hmic_reset_abort_probe");
    endtask

    initial begin
        if (RESET_ABORT_PROBE && CROSS_BANK_ORDER)
            $fatal(1, "Select only one visibility experiment");
        if (dut.T200US * dut.DFI_CLK_PERIOD !== ((RESET_ABORT_PROBE || CROSS_BANK_ORDER) ? 2000000 : 200000000) ||
            dut.T500US * dut.DFI_CLK_PERIOD !== ((RESET_ABORT_PROBE || CROSS_BANK_ORDER) ? 5000000 : 500000000))
            $fatal(1, "Unexpected PHY reset waits for the selected probe mode");
        $display("DDR_VIS_RESET_WAIT ticks200=%0d ticks500=%0d dfi_period_ps=%0d",
                 dut.T200US, dut.T500US, dut.DFI_CLK_PERIOD);
        for (integer i = 0; i < 4; i = i + 1) begin
            pin_writes[i] = 0;
            pin_reads[i] = 0;
            last_pin_write[i] = 0;
        end
        wait (link_ready === 1'b1);
        @(negedge ddr_clk);
        observing = 1;
        $display("DDR_VIS_CAL ps=%0d", $time);

        if (RESET_ABORT_PROBE) controller_reset_probe();
        else if (CROSS_BANK_ORDER) cross_bank_order_probe();
        else begin
            write_block(ROW_LO, 8'h11);
            write_block(ROW_HI, 8'h11);
            write_block(BANK_LO, 8'h11);
            write_block(BANK_HI, 8'h11);
            read_block(ROW_LO, 8'h11);
            read_block(ROW_HI, 8'h11);
            read_block(BANK_LO, 8'h11);
            read_block(BANK_HI, 8'h11);

            write_block(ROW_LO, 8'h22);
            earliest_read("same", ROW_LO, ROW_LO, 8'h22, BEATS);
            write_block(ROW_LO, 8'h33);
            write_block(ROW_HI, 8'h33);
            earliest_read("cross_row", ROW_LO, ROW_HI, 8'h33, BEATS);
            write_block(BANK_LO, 8'h44);
            write_block(BANK_HI, 8'h44);
            earliest_read("cross_bank", BANK_LO, BANK_HI, 8'h44, BEATS);

            if (aw != 9 || ar != 9 || wd != 9*BEATS || rd != 9*BEATS)
                $fatal(1, "Unexpected native totals: aw=%0d wd=%0d ar=%0d rd=%0d", aw, wd, ar, rd);
            for (integer i = 0; i < 4; i = i + 1)
                if (pin_writes[i] != (i == 0 ? 3 : 2)*BEATS || pin_reads[i] != pin_writes[i])
                    $fatal(1, "Pin command count mismatch: region=%0d writes=%0d reads=%0d",
                           i, pin_writes[i], pin_reads[i]);
            $display("PASS ddr_native_visibility_phy aw=%0d wd=%0d ar=%0d rd=%0d pin=%0d/%0d",
                     aw, wd, ar, rd, pin_writes[0]+pin_writes[1]+pin_writes[2]+pin_writes[3],
                     pin_reads[0]+pin_reads[1]+pin_reads[2]+pin_reads[3]);
        end
        $finish;
    end
    initial begin
        #(64'd3500000000);
        $fatal(1, "DDR visibility model timeout: ready=%b aw=%0d ar=%0d", link_ready, aw, ar);
    end
endmodule
