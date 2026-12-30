`timescale 1ns/10fs

module hdmi_test6_tb;
    bit sys_clk;
    always #10 sys_clk = !sys_clk;
    wire pix_clk, hs, vs, de, rst_n, scl;
    tri1 sda;
    wire [23:0] rgb;
    int tx_checks;
    hdmi_test6_top dut (
        .sys_clk(sys_clk), .rstn_out(rst_n), .iic_tx_scl(scl), .iic_tx_sda(sda),
        .pix_clk(pix_clk), .hs_out(hs), .vs_out(vs), .de_out(de),
        .r_out(rgb[23:16]), .g_out(rgb[15:8]), .b_out(rgb[7:0])
    );

    realtime last_fall;
    always @(negedge pix_clk) last_fall = $realtime;
    always @(rgb or hs or vs or de)
        if (dut.pix_reset_n === 1'b1 && $realtime != last_fall)
            $fatal(1, "TEST6 outputs changed outside falling-edge launch");

    localparam logic [23:0] COLORS [8] = '{
        24'h000000,24'hffffff,24'hff0000,24'h00ff00,
        24'h0000ff,24'hffff00,24'h00ffff,24'hff00ff
    };
    localparam logic [7:0] SHADOWS [8] = '{0,4,8,12,16,20,24,32};
    localparam logic [7:0] HIGHLIGHTS [8] = '{48,80,112,144,192,235,248,255};

    function automatic [23:0] expected_color(input int x, y);
        logic [7:0] level;
        int code;
        if (y < 160) return COLORS[x / 160];
        if (y < 352) begin
            level = y < 256 ? SHADOWS[x / 160] : HIGHLIGHTS[x / 160];
            return {level,level,level};
        end
        if (y >= 544) return 24'h181818;
        code = (x - 128) >>> 2;
        if (code < 0) code = 0;
        if (code > 255) code = 255;
        return {16'b0,code[7:0]} << (8 * (2 - (y - 352) / 64));
    endfunction

    task automatic check_frame;
        int active;
        bit visible;
        reg [23:0] expected;
        active = 0;
        for (int row = 0; row < 750; row++) begin
            for (int col = 0; col < 1650; col++) begin
                @(posedge pix_clk);
                visible = col >= 260 && col < 1540 && row >= 25 && row < 745;
                expected = visible ? expected_color(col - 260, row - 25) : 24'b0;
                if (visible) active++;
                if ({hs,vs,de,rgb} !== {col < 40,row < 5,visible,expected})
                    $fatal(1, "TEST6 col=%0d row=%0d expected=%b/%h got=%b/%h",
                           col,row,{col < 40,row < 5,visible},expected,{hs,vs,de},rgb);
            end
        end
        if (active != 921600) $fatal(1, "Wrong TEST6 active pixel count: %0d", active);
    endtask

    task automatic check_tx_restart;
        realtime reset_release;
        logic [31:0] first_write;
        wait (dut.cfg_reset_n === 1'b1);
        reset_release = $realtime;
        repeat (100000) begin
            @(negedge dut.cfg_clk);
            if (rst_n !== 0) $fatal(1, "Early TEST6 MS7210 reset release");
        end
        @(negedge dut.cfg_clk);
        if (rst_n !== 1 || $realtime - reset_release < 10000000)
            $fatal(1, "TEST6 MS7210 reset duration");
        do @(negedge sda); while (scl !== 1'b1);
        first_write = 0;
        for (int byte_index = 0; byte_index < 4; byte_index++) begin
            repeat (8) begin
                @(posedge scl);
                first_write = {first_write[30:0],sda};
            end
            @(posedge scl);
            if (sda !== 1'b1) $fatal(1, "Unexpected TEST6 ACK without a TX slave");
        end
        if (first_write !== 32'hb203005a) $fatal(1, "Unexpected TEST6 TX transaction %h", first_write);
        tx_checks++;
    endtask

    initial begin
        check_tx_restart();
        @(negedge dut.cfg_reset_n);
        check_tx_restart();
        $display("PASS hdmi_test6 TX reset/start and restart");
    end

    initial begin
        wait (dut.pix_reset_n === 1'b1);
        repeat (3) @(posedge pix_clk);
        check_frame();
        @(negedge pix_clk);
        #1 force dut.locked = 1'b0;
        #2;
        if (rst_n !== 0) $fatal(1, "TEST6 MS7210 reset did not assert on lock loss");
        repeat (4) @(posedge pix_clk);
        if ({hs,vs,de,rgb} !== 27'b0) $fatal(1, "TEST6 video not blanked on lock loss");
        @(negedge pix_clk);
        #1 release dut.locked;
        wait (dut.pix_reset_n === 1'b1);
        repeat (3) @(posedge pix_clk);
        check_frame();
        if (tx_checks != 2) $fatal(1, "Missing TEST6 TX restart evidence");
        $display("PASS hdmi_test6 RGB888 raster frames=2 active=1843200");
        $display("PASS hdmi_test6_tb");
        $finish;
    end

    initial #80000000 $fatal(1, "TEST6 timeout");
endmodule
