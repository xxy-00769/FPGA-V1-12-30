`timescale 1ns/1ps
// Aligned 16-bit pixels through the demo writer, line RAM and command path.
// The DDR user-port responses below are synthetic, not a PHY or memory model.
module iq_write_frame_tb;
    localparam integer WIDTH = 1280, HEIGHT = 720;
    localparam integer BEATS_PER_LINE = 80, BURSTS_PER_LINE = 5;
    localparam integer SHORT_PIXELS = 1270;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    reg core_clk = 0, wr_clk = 0, core_running = 1, wr_running = 1;
    always #5 if (core_running) core_clk = !core_clk;
    always #11.9 if (wr_running) wr_clk = !wr_clk;
    reg ddr_ready = 0, wr_fsync = 0, wr_fsync_pixel = 0, wr_en = 0;
    reg [15:0] wr_data = 0;
    reg no_stall, interrupt_test, short_test, busy_test, short_repro_test, core_stop_test;
    reg allow_write = 0, inhibit_irq = 0;
    reg [27:0] page_base;
    integer expected_lines;
    integer commands = 0, completions = 0, bursts = 0, beats = 0;
    integer core_edges = 0, ram_words = 0, unfed_pixels = 0;
    reg [15:0] unfed_first, unfed_last;
    wire frame_wirq, axi_arvalid, axi_awvalid, axi_wvalid;
    wire [27:0] axi_awaddr;
    wire [3:0] axi_awid, axi_awlen;
    wire [255:0] axi_wdata;
    wire [31:0] axi_wstrb;

    // HMIC_S requests each write beat with WREADY and supplies LAST itself.
    // Accept one command at a time. Pause before the last beat of each burst.
    reg writing = 0, release_busy = 0;
    reg [3:0] beat = 0;
    integer aw_delay = 0, w_delay = 0;
    wire axi_awready = ddr_ready && !writing && (no_stall || aw_delay == 2);
    wire busy_hold = busy_test && !release_busy && beats == 8;
    wire axi_wready = ddr_ready && writing && w_delay == 0 && !busy_hold;
    wire axi_wlast = axi_wready && beat == 15;
    fram_buf fram_buf (
        .vin_clk(wr_clk), .wr_fsync(wr_fsync), .wr_en(wr_en), .wr_data(wr_data),
`ifdef CHECK_WR_VSYNC
        .wr_fsync_pixel(wr_fsync_pixel),
`endif
        .ddr_clk(core_clk), .ddr_rstn(ddr_ready), .vout_clk(core_clk),
        .rd_fsync(1'b0), .rd_en(1'b0), .vout_de(), .vout_data(),
        .init_done(), .frame_wirq(frame_wirq), .read_enable(1'b0), .pixel_ram_ready(1'b0),
`ifdef CHECK_ROW_DEADLINE
        .scan_active(1'b0),
`endif
        .axi_awaddr(axi_awaddr), .axi_awid(axi_awid), .axi_awlen(axi_awlen),
        .axi_awsize(), .axi_awburst(), .axi_awready(axi_awready), .axi_awvalid(axi_awvalid),
        .axi_wdata(axi_wdata), .axi_wstrb(axi_wstrb), .axi_wlast(axi_wlast),
        .axi_wvalid(axi_wvalid), .axi_wready(axi_wready), .axi_bid(4'd0),
        .axi_araddr(), .axi_arid(), .axi_arlen(), .axi_arsize(), .axi_arburst(),
        .axi_arvalid(axi_arvalid), .axi_arready(1'b0), .axi_rready(), .axi_rdata(256'd0),
        .axi_rvalid(1'b0), .axi_rlast(1'b0), .axi_rid(4'd0)
    );

    function automatic [15:0] pixel(input integer x, y);
        pixel = (x + 16'h20a5 * y) ^ 16'h5ad7;
    endfunction

    always @(posedge wr_clk)
        if ((short_repro_test || core_stop_test) &&
            fram_buf.wr_buf.wr_fram_buf.wr_rst === 1'b0 &&
            fram_buf.wr_buf.wr_fram_buf.wr_en === 1'b1)
            ram_words <= ram_words + 1;

    integer aw_stalls = 0, w_stalls = 0;
    reg prev_req = 0, expect_done = 0;
    always @(posedge core_clk) begin
        core_edges <= core_edges + 1;
        if (inhibit_irq && frame_wirq !== 1'b0)
            $fatal(1, "Unexpected frame_wirq before post-interrupt VS");
        if (ddr_ready) begin
            if (axi_arvalid !== 1'b0) $fatal(1, "Unexpected read");
            if (!allow_write && {fram_buf.ddr_wreq,axi_awvalid,axi_wvalid} !== 3'b000)
                $fatal(1, "Unexpected write before valid frame: interrupt=%b short=%b req=%b aw=%b w=%b",
                       interrupt_test,short_test,fram_buf.ddr_wreq,axi_awvalid,axi_wvalid);

            // The demo holds the request until the first data beat, not a one-cycle pulse.
            prev_req <= fram_buf.ddr_wreq;
            if (fram_buf.ddr_wreq && !prev_req) begin
                if (commands >= expected_lines || completions != commands ||
                    fram_buf.ddr_wr_len !== BEATS_PER_LINE ||
                    fram_buf.ddr_waddr !== page_base + commands * 640)
                    $fatal(1, "Line %0d addr=%h len=%0d completed=%0d",
                           commands,fram_buf.ddr_waddr,fram_buf.ddr_wr_len,completions);
                commands <= commands + 1;
            end
            if (busy_test && commands == 1 && completions == 0 && fram_buf.ddr_waddr !== page_base)
                $fatal(1, "In-flight line address moved: addr=%h beats=%0d",fram_buf.ddr_waddr,beats);
            if (fram_buf.ddr_wdone !== expect_done)
                $fatal(1, "Line done expected=%b actual=%b beats=%0d",expect_done,fram_buf.ddr_wdone,beats);
            expect_done <= axi_wlast && beats % BEATS_PER_LINE == BEATS_PER_LINE - 1;
            if (expect_done) completions <= completions + 1;

            if (aw_delay != 0 && axi_awvalid !== 1'b1) $fatal(1, "Dropped stalled AW");
            if (axi_awvalid) begin
                if (writing || bursts >= commands * BURSTS_PER_LINE ||
                    axi_awaddr !== page_base + bursts * 128 ||
                    axi_awlen !== 4'd15 || axi_awid !== 4'd0)
                    $fatal(1, "Burst %0d addr=%h len=%0d id=%0d",bursts,axi_awaddr,axi_awlen,axi_awid);
                if (axi_awready) begin
                    aw_delay <= 0;
                    bursts <= bursts + 1;
                    writing <= 1;
                    beat <= 0;
                end else begin
                    aw_delay <= aw_delay + 1;
                    aw_stalls <= aw_stalls + 1;
                end
            end
            if (w_delay != 0) begin
                w_delay <= w_delay - 1;
                w_stalls <= w_stalls + 1;
            end
            if (axi_wready) begin
                if (axi_wvalid !== 1'b1 || axi_wstrb !== 32'hffffffff)
                    $fatal(1, "Bad data enable beat=%0d valid=%b strb=%h",beats,axi_wvalid,axi_wstrb);
                for (integer lane = 0; lane < 16; lane++) begin
                    integer x, y;
                    x = 16*(beats%BEATS_PER_LINE)+lane;
                    y = beats/BEATS_PER_LINE;
                    if (short_repro_test && x >= SHORT_PIXELS) begin
                        unfed_pixels = unfed_pixels + 1;
                        if (x == SHORT_PIXELS) unfed_first <= axi_wdata[16*lane +: 16];
                        if (x == WIDTH-1) unfed_last <= axi_wdata[16*lane +: 16];
                    end else if (axi_wdata[16*lane +: 16] !== pixel(x,y))
                        $fatal(1, "Pixel x=%0d y=%0d expected=%h got=%h",
                               x,y,pixel(x,y),axi_wdata[16*lane +: 16]);
                end
                beats <= beats + 1;
                if (!no_stall && beat == 14) w_delay <= 3;
                if (axi_wlast) writing <= 0;
                else beat <= beat + 1'b1;
            end
        end
    end

    // Offset stimulus slightly from coincident core-clock edges.
    task automatic idle(input integer cycles);
        repeat (cycles) @(negedge wr_clk);
        #0.01;
    endtask
    task automatic start_frame(input bit raw_vs = 1, aligned_vs = 1);
        wr_fsync = raw_vs;
        wr_fsync_pixel = aligned_vs;
        idle(12);
        wr_fsync = 0;
        wr_fsync_pixel = 0;
        idle(24);
    endtask
    task automatic line(input integer y, width);
        wr_en = 1;
        for (integer x = 0; x < width; x++) begin
            wr_data = pixel(x,y);
            @(negedge wr_clk); #0.01;
        end
        wr_en = 0;
        wr_data = 16'hxxxx;
    endtask
    task automatic malformed_frame(input integer width);
        start_frame();
        line(-2,width);
        idle(40);
        // The next full line must not replace the rejected line in this frame.
        line(-1,WIDTH);
        idle(80);
    endtask

    initial begin
        integer stopped_edges;
        no_stall = $test$plusargs("NO_STALL");
        interrupt_test = $test$plusargs("INTERRUPT");
        short_repro_test = $test$plusargs("SHORT_REPRO");
        short_test = !short_repro_test && $test$plusargs("SHORT");
        busy_test = $test$plusargs("BUSY");
        core_stop_test = $test$plusargs("CORE_STOP");
        if ($countones({interrupt_test,short_test,busy_test,short_repro_test,core_stop_test}) > 1)
            $fatal(1, "Choose only one fault per run");
        expected_lines = (busy_test || short_repro_test || core_stop_test) ? 1 : HEIGHT;
`ifdef CHECK_CAM0_WRITE_ROWS
        // The candidate does not allocate a DDR page for a rejected row/frame.
        page_base = 28'h0400000;
`else
        // A VS toggles the legacy demo page even if the frame is rejected.
        page_base = short_test ? 28'd0 : 28'h0400000;
`endif
        repeat (32) @(negedge core_clk);
        ddr_ready = 1;
        idle(40);
        if (interrupt_test) begin
            start_frame();
            wr_en = 1;
            for (integer x = 0; x < 80; x++) begin
                wr_data = pixel(x,-2);
                if (x == 64) begin
                    @(negedge core_clk);
                    ddr_ready = 0;
                    inhibit_irq = 1;
                end
                @(negedge wr_clk); #0.01;
            end
            wr_en = 0;
            @(negedge core_clk);
            ddr_ready = 1;
            idle(40);
            line(-1,WIDTH);
            idle(80);
            inhibit_irq = 0;

            // Lose and regain DDR entirely while the write clock is stopped.
            // A VS already high on resumption is not a new frame boundary.
            start_frame();
            line(-2,64);
            idle(8);
            wr_running = 0;
            @(negedge core_clk);
            ddr_ready = 0;
            inhibit_irq = 1;
            repeat (24) @(negedge core_clk);
            wr_fsync = 1;
            wr_fsync_pixel = 1;
            ddr_ready = 1;
            repeat (24) @(negedge core_clk);
            wr_running = 1;
            idle(48);
            wr_fsync = 0;
            wr_fsync_pixel = 0;
            idle(24);
            line(-1,WIDTH);
            idle(80);
            inhibit_irq = 0;
        end else if (short_test) begin
            // Five rejected frames preserve the demo's expected page parity.
            malformed_frame(1262);
            malformed_frame(1);
            malformed_frame(1279);
            malformed_frame(1281);
            malformed_frame(4096+WIDTH);
        end
        if (short_repro_test) begin
            start_frame();
            allow_write = 1;
            line(0,SHORT_PIXELS);
            idle(96);
        end else if (core_stop_test) begin
            // A raw VS alone cannot arm the aligned writer.
            start_frame(1,0);
            line(-3,WIDTH);
            idle(40);
            if (ram_words != 0) $fatal(1, "Raw VS armed line RAM: words=%0d",ram_words);

            @(negedge core_clk); #0.01;
            core_running = 0;
            stopped_edges = core_edges;
            start_frame(0,1);
            line(0,WIDTH);
            idle(40);
            if (ram_words != WIDTH/2)
                $fatal(1, "First complete row did not reach RAM: words=%0d",ram_words);
            line(-2,SHORT_PIXELS);
            idle(40);
            if (core_edges != stopped_edges || commands != 0 || beats != 0 || ddr_ready !== 1'b1)
                $fatal(1, "Core stop did not preserve ready with no DDR handshakes");
            allow_write = 1;
            core_running = 1;
            idle(96);
            if (completions != 1) $fatal(1, "Held row did not drain after core restart");
            line(-1,WIDTH);
            idle(80);
        end else begin
            start_frame();
            allow_write = 1;
            for (integer y = 0; y < expected_lines; y++) begin
                line(y,WIDTH);
                idle(40);
            end
        end
        if (busy_test) begin
            if (!busy_hold || !writing || bursts != 1 || commands != 1)
                $fatal(1, "First burst did not stall: bursts=%0d beats=%0d",bursts,beats);
            line(1,WIDTH);
            idle(40);
            start_frame();
            // A writer that rewinds the RAM on this VS would overwrite line 0.
            line(-2,WIDTH);
            idle(40);
            if (!busy_hold || !writing || beats != 8)
                $fatal(1, "Stalled transfer was lost across VS");
            @(negedge core_clk);
            release_busy = 1;
            idle(96);
            if (completions != 1) $fatal(1, "Old line did not drain");
            // Even after ACK, ignore the rest of this rejected frame.
            line(-1,WIDTH);
            idle(80);
        end
        repeat (256) @(negedge core_clk);
        if (commands != expected_lines || completions != expected_lines || bursts != expected_lines*BURSTS_PER_LINE ||
            beats != expected_lines*BEATS_PER_LINE || aw_stalls != (no_stall ? 0 : 2*bursts) ||
            w_stalls != (no_stall ? 0 : 3*bursts) || writing || expect_done ||
            {fram_buf.ddr_wreq,axi_awvalid,axi_wvalid} !== 3'b000)
            $fatal(1, "Totals cmds=%0d done=%0d bursts=%0d beats=%0d aw_stalls=%0d w_stalls=%0d",
                   commands,completions,bursts,beats,aw_stalls,w_stalls);
        if (interrupt_test) $display("PASS write interrupt rearm");
        if (short_test) $display("PASS write short line rejected");
        if (busy_test) $display("PASS write busy drain");
        else if (core_stop_test) $display("PASS write core stop held row");
        else if (short_repro_test) begin
            if (ram_words != SHORT_PIXELS/2 || unfed_pixels != WIDTH-SHORT_PIXELS)
                $fatal(1, "Short row proof incomplete: RAM words=%0d unfed pixels=%0d",ram_words,unfed_pixels);
            $display("Short row RAM words=%0d unfed pixels=%0d first=%h last=%h",
                     ram_words,unfed_pixels,unfed_first,unfed_last);
            $display("REPRODUCED short_row pixels_in=%0d bursts=%0d beats=%0d",SHORT_PIXELS,bursts,beats);
        end
        else $display("PASS iq_write_frame_tb lines=720 bursts=3600 pixels=921600");
        $finish;
    end
    initial #30000000 $fatal(1, "Write frame timeout");
endmodule
