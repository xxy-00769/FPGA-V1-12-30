`timescale 1ns/1ps
// Stimulus at the already registered DVP pins of the demo byte assembler.
// The imported module is an independent control, not a camera/ISP model.
module iq_dvp_tb;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
`ifdef CHECK_DDR_POR
    reg sys_clk = 0, por_checked = 0;
    wire ddr_ref_reset_n;
    always #10 sys_clk = !sys_clk;
    power_on_reset ddr_ref_start (.clk(sys_clk), .reset_n(ddr_ref_reset_n));
    initial begin
        for (integer n = 1; n <= 50004; n++) begin
            @(posedge sys_clk); #1;
            if (ddr_ref_reset_n !== (n >= 50000)) $fatal(1, "DDR POR mismatch at cycle %0d", n);
        end
        $display("PASS independent DDR POR cycles=50000");
        por_checked = 1;
    end
`endif
    reg pclk = 0, running = 1, ready = 0, de = 0, vs = 0;
    reg [7:0] data = 0;
    always #6 if (running) pclk = !pclk;
    wire ref_clk, ref_de;
    wire [15:0] ref_data;
    cmos_8_16bit reference (
        .pclk(pclk), .rst_n(ready), .de_i(de), .pdata_i(data), .vs_i(vs),
        .pixel_clk(ref_clk), .de_o(ref_de), .pdata_o(ref_data)
    );

    reg checking = 0;
    integer ref_count, ref_errors, test_id;
    function automatic [15:0] pixel(input integer x);
        case (x % 4)
            0: pixel = 16'hf800;
            1: pixel = 16'h07e0;
            2: pixel = 16'h001f;
            3: pixel = 16'hffff;
        endcase
        pixel = pixel ^ (x / 4);
    endfunction
`ifdef CHECK_ALIGNED
    wire trial_clk, trial_de;
    wire [15:0] trial_data;
    integer trial_count;
    reg locked = 0;
    iq_dvp_aligned candidate (
        .pclk(pclk), .pll_locked(locked), .config_done(ready),
        .de_i(de), .pdata_i(data), .vs_i(vs),
        .pixel_clk(trial_clk), .de_o(trial_de), .pdata_o(trial_data)
    );
    always @(posedge trial_clk) begin
        if (trial_de !== 1'b0) begin
            if (!checking || trial_de !== 1'b1 || trial_data !== pixel(trial_count))
                $fatal(1, "test=%0d word=%0d expected=%h actual=%h de=%b",
                       test_id, trial_count, pixel(trial_count), trial_data, trial_de);
            trial_count = trial_count + 1;
        end
    end
    // Observe real demo write-RAM pins. The DDR request interface is idle.
    reg memory_ready = 0, core_clk = 0, check_words = 0;
    integer words;
    always #5 core_clk = !core_clk;
    wr_buf #(
        .ADDR_WIDTH(28), .H_NUM(1280), .V_NUM(720), .DQ_WIDTH(32),
        .LEN_WIDTH(32), .PIX_WIDTH(16), .LINE_ADDR_WIDTH(22), .FRAME_CNT_WIDTH(6)
    ) writer (
        .ddr_clk(core_clk), .ddr_rstn(memory_ready), .wr_clk(trial_clk),
        .wr_fsync(vs), .wr_en(trial_de),
        .wr_data({trial_data[4:0],trial_data[10:5],trial_data[15:11]}),
        .rd_bac(1'b0), .ddr_wreq(), .ddr_waddr(), .ddr_wr_len(),
        .ddr_wrdy(1'b0), .ddr_wdone(1'b0), .ddr_wdata(), .ddr_wdata_req(1'b0),
        .frame_wcnt(), .frame_wirq()
    );
    function automatic [15:0] stored(input integer index);
        reg [15:0] raw;
        raw = pixel(index);
        stored = {raw[4:0],raw[10:5],raw[15:11]};
    endfunction
    always @(posedge trial_clk) begin
        if (check_words && writer.wr_fram_buf.wr_en !== 1'b0) begin
            if (writer.wr_fram_buf.wr_en !== 1'b1 || writer.wr_fram_buf.wr_rst !== 0 ||
                writer.wr_fram_buf.wr_addr !== words[11:0] ||
                writer.wr_fram_buf.wr_data !== {stored(words*2+1), stored(words*2)})
                $fatal(1, "Bad packed word at index %0d", words);
            words = words + 1;
        end
    end
`endif
    always @(posedge ref_clk) begin
        if (checking && ref_de === 1'b1) begin
            if (ref_data !== pixel(ref_count)) begin
                if (ref_errors == 0)
                    $display("CONTROL test=%0d word=%0d expected=%h actual=%h",
                             test_id, ref_count, pixel(ref_count), ref_data);
                ref_errors = ref_errors + 1;
            end
            ref_count = ref_count + 1;
        end
    end
    task automatic drive(input bit blank, active, input [7:0] value);
        @(negedge pclk); #1;
        vs = blank; de = active; data = value;
    endtask
    task automatic line(input integer width, offset);
        reg [15:0] value;
        for (integer x = 0; x < width; x++) begin
            value = pixel(x + offset);
            drive(vs,1,value[15:8]); drive(vs,1,value[7:0]);
        end
    endtask
    task automatic exercise(input integer id, remaining, gap, width, input bit odd_tail);
        ready = 0;
        repeat (8) drive(0,0,0);
        // Configuration completes mid-line with this many active bytes left.
        repeat (4-remaining) drive(0,1,8'h88);
        @(posedge pclk); #2;
        if (id == 7) begin
            running = 0; #37; ready = 1; #71; running = 1;
        end else ready = 1;
        repeat (remaining) drive(0,1,8'hee);
        repeat (10) drive(0,0,0);
        repeat (6) drive(1,0,0);
        repeat (14+gap) drive(0,0,0);
        ref_count = 0; ref_errors = 0; test_id = id; checking = 1;
`ifdef CHECK_ALIGNED
        trial_count = 0;
`endif
        line(width, 0);
        if (odd_tail) drive(0,1,8'hca);
        repeat (20) drive(0,0,0);
`ifdef CHECK_ALIGNED
        if (trial_count != width) $fatal(1, "First line length %0d", trial_count);
`endif
        line(width, width);
        repeat (20) drive(0,0,0);
        checking = 0;
`ifdef CHECK_ALIGNED
        if (trial_count != width * 2) $fatal(1, "Combined line length %0d", trial_count);
        $display("ALIGNED test=%0d words=%0d mismatches=0", id, trial_count);
`endif
        $display("CONTROL test=%0d tail=%0d gap=%0d odd=%0d words=%0d mismatches=%0d",
            id, remaining, gap, odd_tail, ref_count, ref_errors);
        if (remaining[0] || odd_tail || gap[0]) begin
            if (ref_errors == 0 || ref_count < width * 2)
                $fatal(1, "Missing legacy byte phase reproduction");
        end else if (ref_errors != 0 || ref_count != width * 2)
            $fatal(1, "Imported aligned control failed");
    endtask
    initial begin
`ifdef CHECK_ALIGNED
        repeat (4) drive(0,0,0);
        locked = 1;
`endif
        exercise(0, 0, 0, 8, 0);
        exercise(1, 2, 0, 8, 0);
        exercise(2, 3, 0, 8, 0);
        exercise(3, 1, 0, 8, 0);
        exercise(4, 0, 0, 8, 1);
        exercise(5, 0, 1, 8, 0);
        exercise(6, 1, 0, 1280, 0);
        exercise(7, 0, 1, 1280, 0);
        $display("REPRODUCED demo RGB565 phase loss");
`ifdef CHECK_ALIGNED
        $display("PASS aligned RGB565 cases=8");
        trial_count = 0; checking = 1;
        line(4,0);
        @(negedge pclk); #1; running = 0;
        if (trial_de !== 1) $fatal(1, "No outstanding valid word before lock loss");
        locked = 0; #3;
        if (trial_de !== 0) $fatal(1, "Valid word survived lock loss");
        checking = 0; #31; locked = 1; #37; running = 1;
        repeat (12) drive(0,0,0);
        line(8,0);
        repeat (10) drive(0,0,0);
        repeat (6) drive(1,0,0);
        repeat (14) drive(0,0,0);
        trial_count = 0; checking = 1;
        line(8,0);
        repeat (20) drive(0,0,0);
        if (trial_count != 8) $fatal(1, "Post-recovery width %0d", trial_count);
        $display("PASS stopped PCLK lock loss and rearm");
        checking = 0; memory_ready = 1;
        repeat (24) drive(0,0,0);
        // Same rising frame event, but HREF may occur on either VSYNC level.
        for (integer level = 0; level < 2; level++) begin
`ifdef CHECK_COMPLETE_LINE
            // This RAM-only test has no DDR consumer. Explicitly stop the
            // pending write before testing the second independent window.
            if (level != 0) begin
                memory_ready = 0;
                repeat (48) drive(0,0,0);
                memory_ready = 1;
                repeat (48) drive(0,0,0);
            end
`endif
            repeat (8) drive(1,0,0);
            repeat (16) drive(level[0],0,0);
            test_id = 8 + level; words = 0; trial_count = 0;
            checking = 1; check_words = 1;
            for (integer y = 0; y < 2; y++) begin
                line(1280, y*1280);
                repeat (19+level) drive(level[0],0,0);
                if (trial_count != 1280*(y+1) || words != 640*(y+1))
                    $fatal(1, "VSYNC=%0d line=%0d pixels=%0d words=%0d", level,y,trial_count,words);
            end
            $display("PACKED vsync=%0d pixels=%0d words=%0d", level,trial_count,words);
            checking = 0; check_words = 0;
            repeat (12) drive(0,0,0);
        end
        $display("PASS demo write packing windows=2 lines=4 words_per_line=640");
`endif
`ifdef CHECK_DDR_POR
        wait (por_checked);
`endif
        $finish;
    end
    initial #1100000 $fatal(1, "DVP phase test timeout");
endmodule
