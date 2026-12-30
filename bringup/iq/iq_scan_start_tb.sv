`timescale 1ns/1ps
module iq_scan_start_tb;
    reg core = 0, pix = 0, run_core = 1, run_pix = 1;
    reg locked = 0, ready = 0, irq = 1;
    wire enable, vs, hs, de, re;
    wire read_enable;
`ifdef CHECK_READ_RAM
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    wire pixel_ram_ready, line_req, ram_de;
    wire [15:0] ram_pixel;
    wire [31:0] line_len;
    reg [255:0] words = 0;
    reg valid = 0, line_done = 0;
`ifdef CHECK_READ_OWNER
    reg [8:0] ram_wr_addr = 0;
`endif
    rd_buf #(
        .ADDR_WIDTH(28), .H_NUM(1280), .V_NUM(720), .DQ_WIDTH(32),
        .LEN_WIDTH(32), .PIX_WIDTH(16), .LINE_ADDR_WIDTH(22), .FRAME_CNT_WIDTH(6)
    ) reader (
        .ddr_clk(core), .ddr_rstn(ready), .vout_clk(pix),
        .rd_fsync(vs), .rd_en(re), .vout_de(ram_de), .vout_data(ram_pixel),
`ifdef CHECK_ROW_DEADLINE
        .read_session(read_enable), .scan_active(enable), .line_done(line_done), .read_admit(),
`elsif CHECK_READ_EVENTS
        .read_session(read_enable),
`endif
        .pixel_ram_ready(pixel_ram_ready), .ddr_rreq(line_req), .ddr_rd_len(line_len),
`ifdef CHECK_READ_OWNER
        .frame_start(), .ram_wr_addr(ram_wr_addr),
`else
        .ddr_raddr(), .ddr_rrdy(1'b1), .ddr_rdone(line_done),
`endif
        .ddr_rdata(words), .ddr_rdata_en(valid)
    );
`ifdef CHECK_READ_EVENTS
    always @(posedge core) if (locked && !read_enable && line_req !== 0)
        $fatal(1, "Stale line request in STOP");
`endif

    function automatic [15:0] pixel(input integer x, input [15:0] tag);
        pixel = (x * 16'h9e37) ^ tag;
    endfunction
    // Drive the read buffer's return port only, not a DDR or PHY model.
    task automatic first_line(input [15:0] tag, input integer count);
        @(posedge line_req);
        if ({read_enable,pixel_ram_ready,line_len} !== {2'b11,32'd80})
            $fatal(1, "Bad first prefetch");
        repeat (5) @(negedge core);
        for (integer beat = 0; beat < 80; beat++) begin
            @(negedge core);
`ifdef CHECK_READ_OWNER
            ram_wr_addr = beat[8:0];
`endif
            for (integer lane = 0; lane < 16; lane++)
                words[16*lane +: 16] = pixel(16*beat+lane,tag);
            valid = 1;
        end
        @(negedge core); valid = 0; line_done = 1;
        @(negedge core); line_done = 0;
        @(posedge re);
        @(negedge pix);
        repeat (2) begin
            if ({de,ram_de} !== 0) $fatal(1, "Early read data");
            @(negedge pix);
        end
        for (integer x = 0; x < count; x++) begin
            if ({enable,de,ram_de} !== 3'b111 || ram_pixel !== pixel(x,tag))
                $fatal(1, "Read x=%0d de=%b ram_de=%b data=%h expected=%h",x,de,ram_de,ram_pixel,pixel(x,tag));
            @(negedge pix);
        end
        if (count == 1280 && {de,ram_de} !== 0) $fatal(1, "Long RAM line");
    endtask
`endif
    always #5 if (run_core) core = !core;
    always #13.47 if (run_pix) pix = !pix;

    iq_scan_start dut (
        .ddr_clk(core), .pix_clk(pix), .pll_locked(locked),
`ifdef CHECK_SCAN_ACK
        .read_enable(read_enable),
`endif
`ifdef CHECK_READ_RAM
        .pixel_ram_ready(pixel_ram_ready),
`elsif CHECK_SCAN_ACK
        .pixel_ram_ready(),
`endif
        .ddr_ready(ready), .frame_wirq(irq), .scan_enable(enable)
    );
    sync_vg raster (
        .clk(pix), .rstn(enable), .vs_out(vs), .hs_out(hs),
        .de_out(de), .de_re(re), .x_act(), .y_act()
    );

    task automatic check_idle;
        repeat (16) begin
            @(posedge pix); #2;
            if ({enable,vs,hs,de,re} !== 5'b0) $fatal(1, "Unexpected scan during reset or stale IRQ");
`ifdef CHECK_READ_RAM
            if (ram_de !== 0 || reader.rd_fram_buf.rd_rst !== !pixel_ram_ready)
                $fatal(1, "Stale read data or incorrect local RAM reset");
`endif
        end
    endtask
`ifdef CHECK_SCAN_ACK
    task automatic stalled_stop;
        // The core must not miss a readiness outage shorter than pix_clk.
        ready = 0; #2;
        if (read_enable !== 0) $fatal(1, "New reads permitted during DDR loss");
        #12; ready = 1;
        repeat (12) @(negedge core);
        irq = 0; repeat (3) @(negedge core); irq = 1;
        repeat (3) @(negedge core);
        if (read_enable !== 0 || dut.session !== 0) $fatal(1, "Restart without pixel ACK");
        run_pix = 1;
        // A stopped clock cannot sample a synchronous stop. Once it resumes,
        // the two receiving stages must drain before the next raster edge.
        repeat (2) @(posedge pix);
        #2;
        if (enable !== 0) $fatal(1, "Scan not stopped after two active pixel edges");
`ifdef CHECK_READ_RAM
        if (pixel_ram_ready !== 0) $fatal(1, "RAM still enabled after STOP");
`endif
        check_idle();
        if (dut.session !== 1 || dut.stopped_core !== 0 || read_enable !== 0)
            $fatal(1, "Incomplete STOP handshake or stale IRQ accepted");
    endtask
`endif
    task automatic start_scan;
        @(negedge core); irq = 0;
        repeat (5) @(negedge core);
        irq = 1;
        @(negedge core); irq = 0;
        // A single DDR cycle must be held across the slower pixel domain.
        @(posedge enable);
        if (pix !== 1 || vs !== 0) $fatal(1, "Wrong release edge");
        @(posedge pix); #2;
        if ({vs,hs,de,re} !== 4'b1100) $fatal(1, "Scan did not start at raster origin");
    endtask
    initial begin
        repeat (4) @(posedge pix);
        locked = 1;
        check_idle();
        ready = 1;
        check_idle();
        start_scan();
`ifdef CHECK_READ_RAM
        first_line(16'h35ac,1280);
`else
        @(posedge de);
        repeat (1280) begin
            @(negedge pix);
            if ({enable,de} !== 2'b11) $fatal(1, "Short first line");
        end
        @(negedge pix);
        if (de !== 0) $fatal(1, "Long first line");
`endif

        run_pix = 0; irq = 1;
`ifdef CHECK_SCAN_ACK
        #3; stalled_stop();
        // Stop after the core accepts a fresh IRQ but before any pixel edge.
        @(negedge pix); run_pix = 0;
        @(negedge core); irq = 0;
        repeat (3) @(negedge core);
        irq = 1;
        @(negedge core);
        if (read_enable !== 1 || enable !== 0) $fatal(1, "No pending start for cancellation");
        stalled_stop();
        $display("PASS scan STOP handshake and pending start cancellation");
`else
        #3; ready = 0; #2;
        if (enable !== 0) $fatal(1, "DDR loss missed with stopped pixel clock");
        #60; ready = 1; #83; run_pix = 1;
        check_idle();
`endif
        start_scan();
`ifdef CHECK_READ_RAM
        first_line(16'hb125,117);
        if (ram_de !== 1) $fatal(1, "Missing active pixel at interruption");
        run_pix = 0; irq = 1;
        #3; stalled_stop();
        start_scan();
        first_line(16'h8c49,1280);
        $display("PASS read RAM first line, active stop and refill width=1280");
`endif

        @(negedge core); run_core = 0; irq = 1;
        #2; locked = 0;
        check_idle();
        locked = 1;
        check_idle();
        run_core = 1;
        check_idle();
        start_scan();
`ifdef CHECK_ROW_DEADLINE
        // Withhold the whole row, then rearm through real STOP and fresh IRQ.
        @(posedge line_req);
        @(posedge de); #2;
        if (reader.prefetch.deadline_missed !== 1 || ram_pixel !== 16'b0)
            $fatal(1, "Unfilled first row escaped");
        @(negedge pix); run_pix = 0;
        #3; stalled_stop();
        if (reader.prefetch.deadline_missed !== 0)
            $fatal(1, "Deadline still set after coordinated STOP");
        start_scan();
        first_line(16'h163a,1280);
        $display("PASS row deadline STOP and fresh refill");
`endif
        $display("PASS scan start width=1280 restarts=2");
        $finish;
    end
`ifdef CHECK_ROW_DEADLINE
    // This case adds two traversals from VS to the first active line.
    initial #7000000 $fatal(1, "Scan start with row deadline timeout");
`else
    initial #5000000 $fatal(1, "Scan start timeout");
`endif
endmodule
