`timescale 1ns/10fs

module hdmi720_tb;
    bit sys_clk;
    wire pclk, rst_n, scl, hs, vs, de;
    tri1 sda;
    bit pull_low;
    assign sda = pull_low ? 1'b0 : 1'bz;
    wire [23:0] rgb;
    bit config_checked;
    realtime t0, frame_ns;
    int x, y, active;
    localparam [7:0] RESPONSE = 8'h5a;
    reg [23:0] expected;
    bit visible;
    always #10 sys_clk = ~sys_clk;
`ifdef IQ_TX_SLICE
    iq_tx_slice dut (
        .sys_clk(sys_clk), .rstn_out(rst_n), .iic_tx_scl(scl), .iic_tx_sda(sda)
    );
`else
    hdmi720_top dut (
        .sys_clk(sys_clk), .rstn_out(rst_n), .iic_tx_scl(scl), .iic_tx_sda(sda),
        .pix_clk(pclk), .hs_out(hs), .vs_out(vs), .de_out(de),
        .r_out(rgb[23:16]), .g_out(rgb[15:8]), .b_out(rgb[7:0])
    );
`endif

    task automatic expect_start;
        do @(negedge sda); while (scl !== 1);
    endtask

    task automatic expect_byte(input [7:0] value);
        reg [7:0] octet;
        repeat (8) begin
            @(posedge scl);
            octet = {octet[6:0], sda};
        end
        if (octet !== value) $fatal(1, "Expected %02h, got %02h", value, octet);
        // Deliberately no ACK: the demo driver advances even when SDA stays high.
        @(posedge scl);
        if (sda !== 1) $fatal(1, "Unexpected ACK");
    endtask

    task automatic check_reset;
        realtime start_ns;
        wait (dut.cfg_reset_n === 1);
        start_ns = $realtime;
        repeat (99999) begin
            @(negedge dut.cfg_clk);
            if (rst_n !== 0) $fatal(1, "Early reset release");
        end
        @(negedge dut.cfg_clk);
        if (rst_n !== 0) $fatal(1, "Short reset");
        @(negedge dut.cfg_clk);
        if (rst_n !== 1) $fatal(1, "Missing reset release");
        if ($realtime - start_ns <= 10000000) $fatal(1, "Reset shorter than 10 ms");
        $display("PASS TX reset ticks=100000 ns=%0.2f", $realtime - start_ns);
    endtask

    initial begin
        check_reset();
`ifndef IQ_RESET_ONLY
        expect_start();
        expect_byte('hb2); expect_byte('h03); expect_byte('h00); expect_byte('h5a);
        $display("PASS reset and first TX write b203005a (no slave)");
        expect_start();
        expect_byte('hb2); expect_byte('h03); expect_byte('h00);
        expect_start();
        expect_byte('hb3);
        // Synthetic wire response, not an MS7210 model or an electrical budget.
        for (int i = 7; i >= 0; i--) begin
            @(negedge scl);
            #800;
            pull_low = ~RESPONSE[i];
            @(posedge scl);
            if (sda !== RESPONSE[i]) $fatal(1, "SDA contention");
        end
        @(negedge scl);
        #100;
        pull_low = 0;
        expect_start();
        expect_byte('hb2); expect_byte('h81); expect_byte('h12); expect_byte('h04);
        $display("PASS synthetic SDA 5a led to 1281=04");
        config_checked = 1;
`endif
`ifdef IQ_TX_SLICE
        force dut.locked = 1'b0;
        #2;
        if (rst_n !== 0) $fatal(1, "Reset not asserted on lock loss");
        repeat (5) @(negedge dut.cfg_clk);
        release dut.locked;
        check_reset();
`ifndef IQ_RESET_ONLY
        if (dut.hdmi_int_led !== 0) $fatal(1, "TX marked complete after restart");
        expect_start();
        expect_byte('hb2); expect_byte('h03); expect_byte('h00); expect_byte('h5a);
        $display("PASS TX restarted at b203005a");
`endif
        $display("PASS IQ TX loss and restart");
        $finish;
`endif
    end

`ifndef IQ_TX_SLICE
    initial begin
        wait (dut.pix_reset_n === 1);
        @(posedge pclk); // First active counter tick, followed by falling-edge launch.
        for (y = 0; y < 750; y++) begin
            for (x = 0; x < 1650; x++) begin
                @(posedge pclk);
                if (x == 0 && y == 0) t0 = $realtime;
                visible = x >= 260 && x < 1540 && y >= 25 && y < 745;
                if ({hs, vs, de} !== {x < 40, y < 5, visible})
                    $fatal(1, "Sync mismatch at %0d,%0d", x, y);
                expected = 0;
                if (visible) begin
                    active++;
                    if (x == 260 || x == 1539 || y == 25 || y == 744)
                        expected = 24'h808080;
                    else begin
                        // White, yellow, cyan, green, magenta, red, blue, black.
                        case ((x-260)/160)
                            0: expected = 24'hffffff;
                            1: expected = 24'hffff00;
                            2: expected = 24'h00ffff;
                            3: expected = 24'h00ff00;
                            4: expected = 24'hff00ff;
                            5: expected = 24'hff0000;
                            6: expected = 24'h0000ff;
                            7: expected = 24'h000000;
                        endcase
                    end
                end
                if (rgb !== expected) $fatal(1, "RGB mismatch at %0d,%0d", x, y);
            end
        end
        @(posedge pclk);
        frame_ns = $realtime - t0;
        if (active != 921600 || {hs,vs,de,rgb} !== {3'b110,24'b0})
            $fatal(1, "Frame wrap or active count");
        if (frame_ns < 33330000 || frame_ns > 33345000)
            $fatal(1, "Unexpected PLL frame duration: %f", frame_ns);
        if (!config_checked || dut.tx.init_over_tx !== 0)
            $fatal(1, "Unexpected config sequence or premature completion");
        $display("PASS raster active=%0d frame_ns=%0.3f", active, frame_ns);
        force dut.locked = 1'b0;
        #2;
        if (rst_n !== 0) $fatal(1, "Reset not asserted on lock loss");
        repeat (3) @(posedge pclk);
        if ({hs,vs,de,rgb} !== 27'b0) $fatal(1, "Video not blanked");
        $display("PASS hdmi720_tb");
        $finish;
    end
`endif

    initial begin
        #40000000;
        $fatal(1, "Simulation timeout");
    end
endmodule
