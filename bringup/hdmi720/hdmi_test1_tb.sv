`timescale 1ns/10fs

module hdmi_test1_tb;
    bit sys_clk;
    always #10 sys_clk = !sys_clk;
    wire pix_clk, hs, vs, de, rst_n, scl;
    tri1 sda;
    wire [23:0] rgb;
    bit tx_checked;
    hdmi_test1_top dut (
        .sys_clk(sys_clk), .rstn_out(rst_n), .iic_tx_scl(scl), .iic_tx_sda(sda),
        .pix_clk(pix_clk), .hs_out(hs), .vs_out(vs), .de_out(de),
        .r_out(rgb[23:16]), .g_out(rgb[15:8]), .b_out(rgb[7:0])
    );

    realtime last_fall;
    always @(negedge pix_clk) last_fall = $realtime;
    always @(rgb or hs or vs or de)
        if (dut.pix_reset_n === 1'b1 && $realtime != last_fall)
            $fatal(1, "HDMI outputs changed outside falling-edge launch");

    function automatic [23:0] expected_color(input int x, y, marker);
        reg [7:0] green, rb;
        if (y < 240) begin
            case (x / 160)
                0: return 24'hf8fcf8;
                1: return 24'hf8fc00;
                2: return 24'h00fcf8;
                3: return 24'h00fc00;
                4: return 24'hf800f8;
                5: return 24'hf80000;
                6: return 24'h0000f8;
                default: return 24'h000000;
            endcase
        end
        if (y < 400) begin
            if (x < 1024) begin
                green = (x / 16) * 4;
                rb = (x / 32) * 8;
                return {rb,green,rb};
            end
            case ((x - 1024) / 64)
                0: return 24'hf80000;
                1: return 24'h00fc00;
                2: return 24'h0000f8;
                default: return 24'hf8fcf8;
            endcase
        end
        if (y < 560) begin
            case (x / 320)
                0: return 24'h101010;
                1: return 24'h109010;
                2: return ((x / 8) % 2) ? 24'h109010 : 24'h101010;
                default: return (x % 2) ? 24'h109010 : 24'h101010;
            endcase
        end
        if (y >= 600 && y < 680 && x >= marker && x < marker + 64)
            return 24'h109010;
        return 24'h101010;
    endfunction

    task automatic check_frame(input int marker, output realtime origin);
        int active;
        bit visible;
        reg [23:0] expected;
        active = 0;
        for (int row = 0; row < 750; row++) begin
            for (int col = 0; col < 1650; col++) begin
                @(posedge pix_clk);
                if (row == 0 && col == 0) origin = $realtime;
                visible = col >= 260 && col < 1540 && row >= 25 && row < 745;
                expected = 0;
                if (visible) begin
                    active++;
                    expected = expected_color(col - 260, row - 25, marker);
                end
                if ({hs,vs,de,rgb} !== {col < 40,row < 5,visible,expected})
                    $fatal(1, "marker=%0d col=%0d row=%0d expected=%b/%h got=%b/%h",
                           marker,col,row,{col < 40,row < 5,visible},expected,{hs,vs,de},rgb);
            end
        end
        if (active != 921600) $fatal(1, "Wrong active pixel count: %0d", active);
    endtask

    initial begin
        realtime reset_release;
        reg [31:0] first_write;
        wait (dut.cfg_reset_n === 1'b1);
        reset_release = $realtime;
        repeat (100000) begin
            @(negedge dut.cfg_clk);
            if (rst_n !== 0) $fatal(1, "Early MS7210 reset release");
        end
        @(negedge dut.cfg_clk);
        if (rst_n !== 1 || $realtime - reset_release < 10000000)
            $fatal(1, "MS7210 reset duration");
        do @(negedge sda); while (scl !== 1'b1);
        for (int byte_index = 0; byte_index < 4; byte_index++) begin
            repeat (8) begin
                @(posedge scl);
                first_write = {first_write[30:0],sda};
            end
            @(posedge scl);
            if (sda !== 1'b1) $fatal(1, "Unexpected ACK without a TX slave");
        end
        if (first_write !== 32'hb203005a) $fatal(1, "Unexpected TX transaction %h", first_write);
        tx_checked = 1;
        $display("PASS hdmi_test1 TX reset and first write");
    end

    initial begin
        realtime start_0, start_1;
        wait (dut.pix_reset_n === 1'b1);
        repeat (3) @(posedge pix_clk);
        check_frame(16,start_0);
        check_frame(32,start_1);
        if (start_1 - start_0 < 33330000 || start_1 - start_0 > 33345000 || !tx_checked)
            $fatal(1, "Unexpected frame period or missing first TX write");
        $display("PASS hdmi_test1 raster frames=2 active=1843200");
        force dut.locked = 1'b0;
        #2;
        if (rst_n !== 0) $fatal(1, "MS7210 reset did not assert on lock loss");
        repeat (4) @(posedge pix_clk);
        if ({hs,vs,de,rgb} !== 27'b0) $fatal(1, "Video not blanked on lock loss");
        $display("PASS hdmi_test1_tb");
        $finish;
    end

    initial #80000000 $fatal(1, "TEST1 timeout");
endmodule
