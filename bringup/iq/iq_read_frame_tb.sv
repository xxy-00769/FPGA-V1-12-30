`timescale 1ns/1ps
// Exercise the actual demo read path and line RAM. Only the frame-start
// request and memory responses are synthetic; this is not a DDR PHY test.
module iq_read_frame_tb;
    localparam integer WIDTH = 1280, HEIGHT = 720;
    localparam integer BEATS_PER_LINE = 80, BURSTS_PER_LINE = 5;
    // The demo cold-start read page is 1. Addresses count 32-bit words.
    localparam [27:0] PAGE_BASE = 28'h0400000;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    reg core_clk = 0, pix_clk = 0, vin_clk = 0;
    reg run_core = 1;
    always #5 if (run_core) core_clk = !core_clk;
    always #13.47 pix_clk = !pix_clk;
    always #11.9 vin_clk = !vin_clk;
`ifdef CHECK_DDR_POR
    reg ref_clk = 0;
    wire ddr_ref_reset_n;
    always #10 ref_clk = !ref_clk;
    power_on_reset ddr_ref_start (.clk(ref_clk), .reset_n(ddr_ref_reset_n));
    initial begin
        for (integer cycle = 1; cycle <= 50004; cycle++) begin
            @(posedge ref_clk); #1;
            if (ddr_ref_reset_n !== (cycle >= 50000))
                $fatal(1, "DDR reference POR cycle=%0d release=%b", cycle, ddr_ref_reset_n);
        end
        $display("PASS DDR reference POR cycles=50000");
    end
`endif
    reg pll_locked = 0, ddr_ready = 0, irq = 0;
    wire scan_enable, read_enable, pixel_ram_ready;
    wire vs_o, hs_o, de_re, de_o, raster_de;
    wire [15:0] o_rgb565;
    wire [27:0] axi_araddr;
    wire [3:0] axi_arlen, axi_arid;
    wire axi_arvalid, axi_rready, axi_awvalid, axi_wvalid;
    reg responding = 0;
    reg [27:0] burst_base = 0;
    reg [3:0] beat = 0;
    integer stall_left = 0;
    integer commands = 0, bursts = 0, beats = 0, completions = 0, stall_cycles = 0;
    reg core_stall_case = 0, late_read_case = 0, release_last = 0;
    reg owner_late_case = 0;
    wire hold_last = (late_read_case || owner_late_case) && !release_last && beats == BEATS_PER_LINE - 1;
`ifdef CHECK_READ_OWNER
    // The slave may accept another address even with a response outstanding.
    wire axi_arready = ddr_ready;
    wire line_complete_now = fram_buf.rd_cmd_done;
`else
    wire axi_arready = ddr_ready && !responding;
    wire line_complete_now = 1'b0;
`endif
    wire axi_rvalid = responding && stall_left == 0 && !hold_last;
    wire axi_rlast = axi_rvalid && beat == 15;
    wire transfer = axi_rvalid && axi_rready;

    function automatic [27:0] page_for_line(input integer line);
        page_for_line = (line / HEIGHT) % 2 == 0 ? PAGE_BASE : 28'd0;
    endfunction
    function automatic [15:0] pixel(input integer x, y);
        pixel = (x + 16'h20a5 * y) ^ 16'h5ad7;
    endfunction
    function automatic [255:0] response(input integer first);
        for (integer lane = 0; lane < 16; lane++)
            response[16*lane +: 16] = pixel((first + lane) % WIDTH, (first + lane) / WIDTH);
    endfunction
    wire [255:0] axi_rdata = axi_rvalid ?
        response((burst_base & (PAGE_BASE - 1'b1)) * 2 + beat * 16) ^
        (burst_base & PAGE_BASE ? 256'b0 : {16{16'hc3be}}) : 256'bx;

    iq_scan_start scan_start (
        .ddr_clk(core_clk), .pix_clk(pix_clk), .pll_locked(pll_locked),
        .ddr_ready(ddr_ready), .frame_wirq(irq), .read_enable(read_enable),
        .pixel_ram_ready(pixel_ram_ready), .scan_enable(scan_enable)
    );
    sync_vg raster (
        .clk(pix_clk), .rstn(scan_enable), .vs_out(vs_o), .hs_out(hs_o),
        .de_re(de_re), .de_out(raster_de), .x_act(), .y_act()
    );
    fram_buf fram_buf (
`ifdef CHECK_WR_VSYNC
        .wr_fsync_pixel(1'b0),
`endif
        .vin_clk(vin_clk), .wr_fsync(1'b0), .wr_en(1'b0), .wr_data(16'd0),
        .ddr_clk(core_clk), .ddr_rstn(ddr_ready), .vout_clk(pix_clk),
        .rd_fsync(vs_o), .rd_en(de_re), .vout_de(de_o), .vout_data(o_rgb565),
        .init_done(), .frame_wirq(), .read_enable(read_enable), .pixel_ram_ready(pixel_ram_ready),
`ifdef CHECK_ROW_DEADLINE
        .scan_active(scan_enable),
`endif
        .axi_awaddr(), .axi_awid(), .axi_awlen(), .axi_awsize(), .axi_awburst(),
        .axi_awready(1'b0), .axi_awvalid(axi_awvalid), .axi_wdata(), .axi_wstrb(),
        .axi_wlast(1'b0), .axi_wvalid(axi_wvalid), .axi_wready(1'b0), .axi_bid(4'd0),
        .axi_araddr(axi_araddr), .axi_arid(axi_arid), .axi_arlen(axi_arlen),
        .axi_arsize(), .axi_arburst(), .axi_arvalid(axi_arvalid), .axi_arready(axi_arready),
        .axi_rready(axi_rready), .axi_rdata(axi_rdata), .axi_rvalid(axi_rvalid),
        .axi_rlast(axi_rlast), .axi_rid(4'd0)
    );

    integer core_edges = 0, pixel_requests = 0;
    integer outstanding_requests = 0, first_done_at_beat = 0;
    reg [27:0] next_burst_addr;
`ifndef CHECK_READ_OWNER
    wire [15:0] read_count = fram_buf.wr_rd_ctrl_top.wr_cmd_trans.rd_data_cnt;
    wire read_trigger = fram_buf.wr_rd_ctrl_top.wr_cmd_trans.rd_cmd_trig;
`endif
    reg no_stall, expect_done = 0;
    reg next_frame_case = 0;
    always @(posedge de_re) if (core_stall_case) pixel_requests <= pixel_requests + 1;
    always @(posedge core_clk) if (ddr_ready) begin
        if ({axi_awvalid,axi_wvalid} !== 2'b00) $fatal(1, "Unexpected write");
        if (core_stall_case) core_edges <= core_edges + 1;
        if (late_read_case) begin
            if (fram_buf.rd_cmd_done) begin
                if (completions == 0) first_done_at_beat <= beats;
                completions <= completions + 1;
            end
        end else begin
            if (fram_buf.rd_cmd_done !== expect_done)
                $fatal(1, "rd_cmd_done expected=%b actual=%b beats=%0d stalled=%0d",
                       expect_done, fram_buf.rd_cmd_done, beats, stall_left);
            expect_done <= transfer && beats % BEATS_PER_LINE == BEATS_PER_LINE - 1
`ifdef CHECK_ROW_DEADLINE
                           && fram_buf.read_en
`endif
                           ;
            if (expect_done) completions <= completions + 1;
        end
        if (read_enable && fram_buf.rd_cmd_en) begin
            if (commands >= (next_frame_case ? 2 * HEIGHT : HEIGHT) || fram_buf.rd_cmd_len !== BEATS_PER_LINE ||
                ((!late_read_case || commands == 0) &&
                 (completions + int'(line_complete_now) != commands ||
                  fram_buf.rd_cmd_addr !== page_for_line(commands) + (commands % HEIGHT) * 640)))
                $fatal(1, "Line request %0d addr=%h len=%0d completed=%0d",
                       commands, fram_buf.rd_cmd_addr, fram_buf.rd_cmd_len, completions);
            if (late_read_case && responding && hold_last)
                outstanding_requests <= outstanding_requests + 1;
            commands <= commands + 1;
        end
        if (axi_arvalid && axi_arready) begin
            if (responding || !read_enable || bursts >= commands * BURSTS_PER_LINE ||
                ((!late_read_case || bursts < BURSTS_PER_LINE) &&
                 axi_araddr !== page_for_line(bursts / BURSTS_PER_LINE) +
                                (bursts % (HEIGHT * BURSTS_PER_LINE)) * 128) ||
                axi_arlen !== 4'd15 || axi_arid !== 4'd0)
                $fatal(1, "Burst %0d addr=%h len=%0d id=%0d", bursts, axi_araddr, axi_arlen, axi_arid);
            if (late_read_case && bursts == BURSTS_PER_LINE) next_burst_addr <= axi_araddr;
            burst_base <= axi_araddr;
            bursts <= bursts + 1;
            responding <= 1;
            beat <= 0;
        end else if (stall_left != 0) begin
            stall_left <= stall_left - 1;
            stall_cycles <= stall_cycles + 1;
        end else if (transfer) begin
            beats <= beats + 1;
            if (axi_rlast) responding <= 0;
            else beat <= beat + 1'b1;
            // Withhold the final return beat; there is no R-channel backpressure.
            if (!no_stall && !late_read_case && !owner_late_case && beats % BEATS_PER_LINE == BEATS_PER_LINE - 2)
                stall_left <= 3;
        end
    end

`ifdef CHECK_ROW_DEADLINE
    wire deadline_missed = fram_buf.rd_buf.prefetch.deadline_missed;
    task automatic expect_active_row(input integer row, input bit visible, input bit other_page);
        reg [15:0] expected;
        @(posedge de_o);
        for (integer x = 0; x < WIDTH; x++) begin
            #2;
            expected = visible ? pixel(x,row) ^ (other_page ? 16'hc3be : 16'd0) : 16'd0;
            if ({raster_de,de_o} !== 2'b11 || o_rgb565 !== expected)
                $fatal(1, "Guard row=%0d x=%0d expected=%h got=%h", row,x,expected,o_rgb565);
            @(posedge pix_clk);
        end
        #2;
        if ({raster_de,de_o} !== 2'b00) $fatal(1, "Guard row length");
    endtask

    task automatic test_core_stall;
        integer edges_before, requests_before;
        @(negedge de_re);
        repeat (4) @(negedge core_clk);
        if (pixel_requests != 1 || commands != 2 || completions != 2 || responding)
            $fatal(1, "Core-stop guard precondition");
        edges_before = core_edges;
        requests_before = pixel_requests;
        run_core = 0;
        for (integer row = 1; row <= 3; row++) begin
            @(posedge de_re); #1;
            if (core_edges != edges_before || commands != 2 ||
                {pll_locked,ddr_ready,read_enable,pixel_ram_ready,scan_enable} !== 5'b11111)
                $fatal(1, "Core-stop guard stimulus or early recovery");
            if (row == 3) run_core = 1;
            expect_active_row(row, row == 1, 0);
            if (deadline_missed !== (row != 1))
                $fatal(1, "Deadline should latch on the first unfilled row, got row=%0d",row);
        end
        if (pixel_requests != requests_before + 3 || commands != 2 || completions != 2 ||
            fram_buf.read_row_admit !== 0 || responding)
            $fatal(1, "Expired request replayed on resumed core clock");
        @(posedge vs_o);
        repeat (8) @(negedge core_clk);
        if (commands != 2 || !deadline_missed || !scan_enable)
            $fatal(1, "Raster VS improperly rearmed a failed session");
        $display("PASS row deadline core stall prefetched=1 blank_rows=2 replayed=0");
    endtask

    task automatic test_raster_late_read;
        wait (hold_last);
        #1;
        if (commands != 1 || bursts != BURSTS_PER_LINE || completions != 0 ||
            {responding,axi_rvalid,beat} !== {2'b10,4'd15})
            $fatal(1, "Late-read guard precondition");
        @(posedge de_re);
        fork
            expect_active_row(0,0,0);
            begin
                repeat (8) @(negedge core_clk);
                if (!deadline_missed || fram_buf.read_row_admit !== 0)
                    $fatal(1, "Expired row still admitted");
                release_last = 1;
                @(posedge core_clk);
                if ({transfer,axi_rlast,fram_buf.read_en} !== 3'b110 || beats != 79)
                    $fatal(1, "Expired last beat did not drain without RAM write");
                #1;
                if (fram_buf.rd_cmd_done || responding)
                    $fatal(1, "Expired row signaled completion");
            end
        join
        @(posedge de_re);
        expect_active_row(1,0,0);
        if (commands != 1 || bursts != BURSTS_PER_LINE || beats != BEATS_PER_LINE ||
            completions != 0 || !deadline_missed || axi_arvalid)
            $fatal(1, "Old return released a different row");
        $display("PASS row deadline late return drained=1 written=0 blank_rows=2");
    endtask
`else
    task automatic test_core_stall;
        realtime stop_at;
        integer edges_before, requests_before, commands_before, completions_before;
        integer stopped_ps, pixel_during, requests_during, requests_replayed;
        // Finish both prefetches and let the DE low level reach the core.
        @(negedge de_re);
        repeat (4) @(negedge core_clk);
        if (pixel_requests != 1 || commands != 2 || completions != 2 || responding !== 0)
            $fatal(1, "Core-stop precondition: de=%0d commands=%0d done=%0d", pixel_requests,commands,completions);
        edges_before = core_edges;
        requests_before = pixel_requests;
        commands_before = commands;
        completions_before = completions;
        run_core = 0;
        stop_at = $realtime;
        repeat (3) begin
            @(posedge de_re); #1;
            if ({pll_locked,ddr_ready,read_enable,pixel_ram_ready,scan_enable} !== 5'b11111)
                $fatal(1, "Did not keep the scan session active during the isolated core stop");
        end
        stopped_ps = $rtoi(1000.0 * ($realtime - stop_at) + 0.5);
        pixel_during = pixel_requests - requests_before;
        requests_during = commands - commands_before;
        if (core_edges != edges_before || requests_during != 0 || pixel_during != 3 ||
            stopped_ps <= 2 * 1650 * 26940)
            $fatal(1, "Core-stop stimulus: ps=%0d edges=%0d de=%0d requests=%0d",
                   stopped_ps,core_edges-edges_before,pixel_during,requests_during);
        run_core = 1;
        // Drain longer than normal line service but before the next raster line.
        repeat (256) @(negedge core_clk);
        requests_replayed = commands - commands_before;
        if (pixel_requests != requests_before + pixel_during || requests_replayed != 1 ||
            completions != completions_before + 1 || responding !== 0 || scan_enable !== 1)
            $fatal(1, "Core-stop outcome: de=%0d replayed=%0d done=%0d",
                   pixel_requests,requests_replayed,completions);
        $display("REPRODUCED scan_core_stall stopped_ps=%0d pixel_requests=%0d requests_during=%0d replayed=%0d missing=%0d",
                 stopped_ps,pixel_during,requests_during,requests_replayed,pixel_during-requests_replayed);
    endtask

`ifdef CHECK_READ_OWNER
    task automatic test_raster_late_read;
        wait (hold_last);
        #1;
        if (commands != 1 || bursts != BURSTS_PER_LINE || completions != 0 ||
            {responding,axi_rvalid,beat} !== {2'b10,4'd15})
            $fatal(1, "Late-read stimulus did not isolate beat 80");
        // Use the same real raster overlap as R1: row one is requested
        // while the last beat of row zero is still withheld.
        @(posedge core_clk iff fram_buf.read_line_request);
        if (!hold_last || axi_arvalid || fram_buf.rd_cmd_en)
            $fatal(1, "Next raster request escaped while the old line was busy");
        #1;
        if (commands != 1 || completions != 0 || fram_buf.rd_cmd_en)
            $fatal(1, "Old owner was replaced by the next raster request");
        @(negedge core_clk); release_last = 1;
        @(posedge core_clk);
        if ({transfer,axi_rlast,fram_buf.read_en} !== 3'b111 ||
            beats != 79 || fram_buf.read_ram_addr !== 9'd79)
            $fatal(1, "Late beat missed row zero's last RAM word");
        #1;
        if (fram_buf.rd_cmd_done !== 1'b1 || beats != 80)
            $fatal(1, "Row zero did not complete on its own tail");
        @(posedge core_clk iff (axi_arvalid && axi_arready));
        if (axi_araddr !== PAGE_BASE + 28'd640)
            $fatal(1, "Row one address repeated row zero: %h", axi_araddr);
        wait (completions == 2); #1;
        if (commands != 2 || bursts != 10 || beats != 160)
            $fatal(1, "Late-return totals: cmds=%0d bursts=%0d beats=%0d", commands, bursts, beats);
        @(posedge core_clk iff fram_buf.rd_cmd_en);
        if (fram_buf.rd_cmd_addr !== PAGE_BASE + 28'd1280)
            $fatal(1, "Row two was shifted by the late return: %h", fram_buf.rd_cmd_addr);
        $display("PASS raster late read ownership row1_addr=0400280 row2_addr=0400500");
    endtask
`else
    task automatic test_late_read;
        realtime hold_at;
        integer held_ps, count_before, count_after, count_on_old_return;
        reg marked_ready, old_done;
        reg [27:0] overlap_addr, third_addr;
        wait (hold_last);
        hold_at = $realtime;
        #1;
        if (commands != 1 || bursts != BURSTS_PER_LINE || completions != 0 ||
            read_count !== 16'd79 || {responding,axi_rvalid,beat} !== {2'b10,4'd15})
            $fatal(1, "Late-read stimulus did not isolate beat 80");
        // Observe the next actual raster request before allowing the old last beat.
        @(posedge core_clk iff (read_enable && fram_buf.rd_cmd_en));
        if ({hold_last,responding,read_trigger} !== 3'b111 || beats != 79 ||
            completions != 0 || read_count !== 16'd79)
            $fatal(1, "Missing trigger with a return still outstanding");
        marked_ready = fram_buf.rd_cmd_ready;
        overlap_addr = fram_buf.rd_cmd_addr;
        count_before = read_count;
        #1;
        count_after = read_count;
        if (commands != 2 || outstanding_requests != 1 || count_after != 0 || overlap_addr !== PAGE_BASE)
            $fatal(1, "Overlap did not reset the active read count");
        @(negedge core_clk);
        held_ps = $rtoi(1000.0 * ($realtime - hold_at) + 0.5);
        release_last = 1;
        @(posedge core_clk);
        if ({transfer,axi_rlast} !== 2'b11 || beats != 79) $fatal(1, "Missing delayed beat 80");
        #1;
        count_on_old_return = read_count;
        old_done = fram_buf.rd_cmd_done;
        if (count_on_old_return != 1 || old_done !== 0 || beats != BEATS_PER_LINE)
            $fatal(1, "Late return did not get counted in the new command");
        wait (beats == 2 * BEATS_PER_LINE); #1;
        if (commands != 2 || completions != 1 || bursts != 2 * BURSTS_PER_LINE ||
            first_done_at_beat != 2 * BEATS_PER_LINE - 1 || next_burst_addr !== PAGE_BASE)
            $fatal(1, "Late-read downstream totals: cmds=%0d done=%0d first_done=%0d bursts=%0d addr=%h",
                   commands,completions,first_done_at_beat,bursts,next_burst_addr);
        @(posedge core_clk iff (read_enable && fram_buf.rd_cmd_en));
        third_addr = fram_buf.rd_cmd_addr;
        if (third_addr !== PAGE_BASE + 28'd640)
            $fatal(1, "Unexpected third line address %h",third_addr);
        $display("REPRODUCED scan_late_read held_ps=%0d outstanding_requests=%0d marked_ready=%b count_before=%0d count_after=%0d count_on_old_return=%0d old_done=%b requests=%0d bursts=%0d beats=%0d completions=%0d first_done_at_beat=%0d overlap_addr=%07h next_burst_addr=%07h expected_next_burst_addr=%07h third_addr=%07h expected_third_addr=%07h",
                 held_ps,outstanding_requests,marked_ready,count_before,count_after,count_on_old_return,
                 old_done,commands,bursts,beats,completions,first_done_at_beat,overlap_addr,next_burst_addr,
                 PAGE_BASE+28'd640,third_addr,PAGE_BASE+28'd1280);
    endtask
`endif
`endif

`ifdef CHECK_FALLING_TX
    wire tx_vs, tx_hs, tx_de;
    wire [23:0] tx_rgb;
    iq_snapshot_tx tx (
        .pix_clk(pix_clk), .vs_o(vs_o), .hs_o(hs_o), .de_o(de_o), .o_rgb565(o_rgb565),
        .vs_out(tx_vs), .hs_out(tx_hs), .de_out(tx_de),
        .r_out(tx_rgb[23:16]), .g_out(tx_rgb[15:8]), .b_out(tx_rgb[7:0])
    );
    integer samples = 0, active_samples = 0;
    reg [26:0] expected_tx;
    reg [15:0] expected_pixel;
    reg sample_valid = 0;
    // Sample before the next raster update, on the edge used by the MS7210 model.
    always @(posedge pix_clk) if (sample_valid) begin
        if ({tx_vs,tx_hs,tx_de,tx_rgb} !== expected_tx)
            $fatal(1, "TX tick %0d expected=%h got=%h",samples,expected_tx,{tx_vs,tx_hs,tx_de,tx_rgb});
        samples++;
        if (tx_de) active_samples++;
    end
`endif
    integer lines = 0, pixels = 0;
    reg active, prefetch;
    initial begin : stimulus
        string fault;
`ifdef CHECK_READ_OWNER
`ifdef CHECK_ROW_DEADLINE
        owner_late_case = $test$plusargs("ROW_LATE_READ");
`else
        owner_late_case = $test$plusargs("OWNER_LATE_READ");
`endif
`endif
        if ($value$plusargs("SCAN_FAULT=%s",fault)) begin
            core_stall_case = fault == "core_stall";
            late_read_case = fault == "late_read";
            if (!core_stall_case && !late_read_case) $fatal(1, "Unknown scan fault: %s",fault);
        end
        no_stall = $test$plusargs("NO_STALL");
`ifdef CHECK_DDR_POR
        wait (ddr_ref_reset_n);
`endif
        repeat (10) @(negedge pix_clk);
        pll_locked = 1;
        repeat (10) @(negedge core_clk);
        ddr_ready = 1;
        repeat (32) @(negedge pix_clk);
        if ({read_enable,scan_enable,vs_o,hs_o,de_o} !== 5'd0)
            $fatal(1, "Scan started before frame request");
        @(negedge core_clk); irq = 1;
        @(negedge core_clk); irq = 0;
        @(posedge scan_enable);
        if (core_stall_case || late_read_case || owner_late_case) begin
            if (core_stall_case) test_core_stall();
`ifdef CHECK_READ_OWNER
            else if (owner_late_case) test_raster_late_read();
            else $fatal(1, "R1 late-read reproduction does not run with the read owner");
`else
            else test_late_read();
`endif
            $finish;
            disable stimulus;
        end
        for (integer v = 0; v < 750; v++) begin
            for (integer h = 0; h < 1650; h++) begin
                @(posedge pix_clk); #2;
                active = v >= 25 && v < 745 && h >= 260 && h < 1540;
                prefetch = v >= 25 && v < 745 && h >= 258 && h < 1538;
`ifdef CHECK_FALLING_TX
                expected_pixel = active ? pixel(h-260,v-25) : 16'b0;
                expected_tx = {v < 5,h < 40,active,expected_pixel[15:11],3'b0,
                               expected_pixel[10:5],2'b0,expected_pixel[4:0],3'b0};
                sample_valid = 1;
`endif
                if ({scan_enable,vs_o,hs_o,de_re,raster_de,de_o} !==
                    {1'b1,(v < 5),(h < 40),prefetch,active,active})
                    $fatal(1, "Raster v=%0d h=%0d vs=%b hs=%b re=%b de=%b",
                           v,h,vs_o,hs_o,de_re,de_o);
                if (active) begin
`ifdef CHECK_ROW_DEADLINE
                    if (deadline_missed !== 0) $fatal(1, "Spurious read deadline row=%0d",v-25);
`endif
                    if (h == 260 && completions < lines + 1)
                        $fatal(1, "Line %0d not prefetched: commands=%0d done=%0d", lines,commands,completions);
                    if (o_rgb565 !== pixel(h-260,v-25))
                        $fatal(1, "Pixel x=%0d y=%0d expected=%h got=%h",
                               h-260,v-25,pixel(h-260,v-25),o_rgb565);
                    pixels++;
                    if (h == 1539) lines++;
                end
            end
        end
        @(posedge pix_clk); #2;
        if ({vs_o,hs_o,de_o,de_re} !== 4'b1100) $fatal(1, "Next raster origin missing");
`ifdef CHECK_FALLING_TX
        if (samples != 1650*750 || active_samples != WIDTH*HEIGHT) $fatal(1, "TX sample count");
        $display("PASS TX rising sample ticks=%0d active=%0d",samples,active_samples);
`endif
        if (commands != HEIGHT || completions != HEIGHT || bursts != HEIGHT * BURSTS_PER_LINE ||
            beats != HEIGHT * BEATS_PER_LINE || lines != HEIGHT || pixels != WIDTH * HEIGHT ||
            stall_cycles != (no_stall ? 0 : 3 * HEIGHT) || responding || expect_done)
            $fatal(1, "Totals cmds=%0d done=%0d bursts=%0d beats=%0d stalls=%0d lines=%0d pixels=%0d",
                   commands,completions,bursts,beats,stall_cycles,lines,pixels);
        $display("PASS iq_read_frame_tb lines=720 bursts=3600 pixels=921600");
`ifdef CHECK_ROW_DEADLINE
        next_frame_case = 1;
        for (integer row = 0; row < 2; row++) begin
            @(posedge de_re);
            expect_active_row(row,1,1);
            if (deadline_missed) $fatal(1, "Spurious deadline after page flip");
        end
        $display("PASS row deadline next frame rows=2 pixels=2560");
`endif
        $finish;
    end
    initial #40000000 $fatal(1, "Read frame timeout");
endmodule
