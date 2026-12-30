`timescale 1ns/1ps
module iq_native_write_row_tb;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    reg clk = 0, run_clk = 1, cam_clk = 0;
    always #5 if (run_clk) clk = !clk;
    always #8.3 cam_clk = !cam_clk;
    reg cold = 0, phy = 0, video = 0;
    reg start = 0, first = 0, slot = 0;
    wire ready, done, closed;
    reg ram_we = 0, ram_rst = 0;
    reg [11:0] wr_addr;
    reg [31:0] wr_data;
    wire [8:0] rd_addr;
    wire [255:0] ram_data;
    wr_fram_buf line_ram (
        .wr_data(wr_data), .wr_addr(wr_addr), .wr_en(ram_we), .wr_clk(cam_clk), .wr_rst(1'b0),
        .rd_addr(rd_addr), .rd_data(ram_data), .rd_clk(clk), .rd_rst(ram_rst)
    );
    wire awvalid, awready, wready, wlast;
    wire [27:0] awaddr;
    wire [3:0] awid, awlen, wid;
    wire [255:0] wdata;
    wire [31:0] strb;
    reg allow_aw = 1, allow_w = 1, inject_bad_id = 0;
    reg source_burst = 0;
    integer burst_index = 0;
    assign awready = allow_aw && !source_burst;
    assign wready = allow_w && (source_burst || (awvalid && awready));
    assign wlast = wready && burst_index == 15;
    assign wid = inject_bad_id ? 4'd3 : awid;
    iq_native_write_row dut (
        .clk(clk), .cold_reset_n(cold), .phy_permit(phy), .video_permit(video),
        .row_start(start), .row_first(first), .row_slot(slot), .row_ready(ready), .row_done(done), .closed(closed),
        .ram_addr(rd_addr), .ram_data(ram_data), .axi_awaddr(awaddr), .axi_awlen(awlen),
        .axi_awid(awid), .axi_awvalid(awvalid), .axi_awready(awready), .axi_wdata(wdata),
        .axi_wstrb(strb), .axi_wready(wready), .axi_wid(wid), .axi_wlast(wlast)
    );

    function automatic [31:0] sample(input integer id, index);
        sample = (id+1)*32'h85ebca6b ^ index*32'h045d9f3b;
    endfunction
    integer addresses = 0, beats = 0, completions = 0;
    integer row_id = 0;
    reg [27:0] base;
    always @(posedge clk) begin
        if (!cold) begin
            addresses <= 0;
            beats <= 0;
            completions <= 0;
            source_burst <= 0;
            burst_index <= 0;
        end else begin
            if (awvalid && awready) begin
                if (addresses >= 5 || awlen !== 4'd15 || awid !== 4'd0 || awaddr !== (base + 128*addresses))
                    $fatal(1, "row %0d burst %0d bad AW %h (base=%h)",row_id,addresses,awaddr,base);
                addresses <= addresses + 1;
                source_burst <= 1;
            end
            if (wready) begin
                if (beats >= 80 || strb !== 32'hffffffff)
                    $fatal(1, "extra write or masked payload");
                for (integer i=0; i<8; i=i+1)
                    if (wdata[32*i +: 32] !== sample(row_id,8*beats+i))
                        $fatal(1, "row %0d beat %0d lane %0d data %h expected %h",
                               row_id,beats,i,wdata[32*i +: 32],sample(row_id,8*beats+i));
                beats <= beats + 1;
                if (wlast) begin
                    burst_index <= 0;
                    source_burst <= 0;
                end else burst_index <= burst_index + 1;
            end
            if (done) begin
                if (addresses != 5 || beats != 80 || closed)
                    $fatal(1, "row acknowledged before all transfers");
                completions <= completions + 1;
            end
        end
    end

    task automatic boot;
        @(negedge clk);
        cold = 0; phy = 0; video = 0; start = 0; allow_aw = 1; allow_w = 1;
        ram_rst = 0; inject_bad_id = 0;
        repeat (3) @(negedge clk);
        cold = 1; phy = 1; video = 1;
        wait (ready);
    endtask
    task automatic load_row(input integer id, line_index);
        row_id = id;
        for (integer i=0; i<640; i=i+1) begin
            @(negedge cam_clk);
            ram_we = 1;
            wr_addr = (640*line_index+i) & 4095;
            wr_data = sample(id,i);
        end
        @(negedge cam_clk);
        ram_we = 0;
    endtask
    task automatic submit(input bit first_line, page, input integer line_index);
        @(negedge clk);
        if (!ready) $fatal(1, "clean row not eligible");
        addresses = 0; beats = 0; completions = 0;
        base = (page ? 28'h0400000 : 0) + 640*line_index;
        first = first_line; slot = page; start = 1;
        @(negedge clk);
        start = 0;
    endtask
    task automatic check_closed(input integer expected_addresses, expected_beats);
        repeat (12) @(negedge clk);
        if (!closed || ready || done || awvalid || addresses != expected_addresses ||
            beats != expected_beats || completions != 0)
            $fatal(1,"expected quarantine: AW=%0d W=%0d rows=%0d",addresses,beats,completions);
        phy = 1; video = 1; start = 1;
        repeat (6) @(negedge clk);
        if (!closed || ready || awvalid || done || completions != 0)
            $fatal(1,"old session reopened on requalification");
        start = 0;
    endtask

    initial begin
        boot();
        for (integer y=0; y<7; y=y+1) begin
            load_row(y,y);
            submit(y==0,0,y);
            wait (completions == 1);
        end
        load_row(7,0); submit(1,1,0);
        wait (completions == 1);
        $display("PASS eight rows checked (40 AW, 640 W), RAM wrap and both DDR slots");

        boot();
        load_row(8,0); submit(1,0,0);
        wait (rd_addr == 3);
        @(negedge clk);
        video = 0;
        check_closed(0,0);
        $display("PASS revoke during burst fill: partial RAM fetch never advertised AW");

        boot();
        allow_aw = 0;
        load_row(9,0); submit(1,1,0);
        wait (awvalid);
        @(negedge clk);
        run_clk = 0;
        #11; video = 0; ram_rst = 1;
        #37;
        if (ready || !awvalid || awaddr !== 28'h0400000 || awlen !== 15 || awid !== 0 || done)
            $fatal(1,"pending AW lost identity during stop/revoke");
        allow_aw = 1;
        run_clk = 1;
        @(posedge clk);
        if (!awvalid || !awready || !wready) $fatal(1,"first resumed edge lost AW or W");
        wait (beats == 16);
        check_closed(1,16);
        $display("PASS paused pending AW: resumed AW and first W same edge, canceled remainder ignored");

        boot();
        load_row(10,0); submit(1,0,0);
        wait (beats == 3);
        @(negedge clk);
        allow_w = 0; video = 0; ram_rst = 1;
        repeat (7) @(negedge clk);
        if (!closed || done || awvalid || beats != 3) $fatal(1,"partial W changed under backpressure");
        allow_w = 1;
        wait (beats == 16);
        check_closed(1,16);
        $display("PASS accepted partial W drained exactly its 13 buffered tail beats");

        boot();
        load_row(11,0); submit(1,0,0);
        wait (beats == 3);
        @(negedge clk);
        allow_w = 0;
        run_clk = 0;
        #11; phy = 0;
        #13; phy = 1;
        #19;
        if (!closed || ready || awvalid || strb !== 0 || done)
            $fatal(1,"PHY loss while stopped did not revoke the native side");
        run_clk = 1;
        check_closed(1,3);
        $display("PASS real PHY-permit loss quarantines; recalibration is not drain proof");

        boot();
        load_row(12,0); submit(1,0,0);
        wait (beats == 3);
        @(negedge clk);
        inject_bad_id = 1;
        @(negedge clk);
        allow_w = 0;
        check_closed(1,4);
        $display("PASS native write row data, canceled tails and PHY-loss quarantine");
        $finish;
    end
    initial #1000000 $fatal(1,"write row simulation deadline");
endmodule
