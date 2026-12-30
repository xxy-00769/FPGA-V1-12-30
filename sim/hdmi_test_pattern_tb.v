`timescale 1ns/1ps

module hdmi_test_pattern_tb;
    reg pix_clk = 0;
    reg async_reset_n = 0;
    reg full_frame_checked = 0;
    wire [23:0] rgb;
    wire de, hsync, vsync;
    integer x, y, active_count, hs_count, vs_count;

    always #3.367 pix_clk = ~pix_clk;

    hdmi_test_pattern dut (
        .pix_clk(pix_clk), .async_reset_n(async_reset_n), .rgb(rgb),
        .de(de), .hsync(hsync), .vsync(vsync)
    );

    function [23:0] expected_color;
        input integer col, row;
        begin
            if (col >= 1920 || row >= 1080)
                expected_color = 0;
            else if (col == 0 || row == 0 || col == 1919 || row == 1079)
                expected_color = 24'h808080;
            else begin
                case (col / 240)
                    0: expected_color = 24'hffffff;
                    1: expected_color = 24'hffff00;
                    2: expected_color = 24'h00ffff;
                    3: expected_color = 24'h00ff00;
                    4: expected_color = 24'hff00ff;
                    5: expected_color = 24'hff0000;
                    6: expected_color = 24'h0000ff;
                    7: expected_color = 24'h000000;
                    default: expected_color = 24'hxxxxxx;
                endcase
            end
        end
    endfunction

    task check_blank;
        begin
            if ({rgb, de, hsync, vsync} !== 27'b0)
                $fatal(1, "Outputs are not quiet during reset: %h %b%b%b", rgb, de, hsync, vsync);
        end
    endtask

    task release_reset;
        begin
            @(negedge pix_clk);
            async_reset_n = 1;
            repeat (3) begin
                @(posedge pix_clk);
                #1;
                check_blank();
            end
        end
    endtask

    task check_pixel;
        input integer col, row;
        reg active, hs, vs;
        reg [23:0] expected;
        begin
            @(posedge pix_clk);
            #1;
            active = col < 1920 && row < 1080;
            hs = col >= 2008 && col < 2052;
            vs = row >= 1084 && row < 1089;
            expected = expected_color(col, row);
            if ({rgb, de, hsync, vsync} !== {expected, active, hs, vs})
                $fatal(1, "HDMI raster mismatch at %0d,%0d: %h %b%b%b, expected %h %b%b%b",
                       col, row, rgb, de, hsync, vsync, expected, active, hs, vs);
        end
    endtask

    initial begin
        repeat (4) @(posedge pix_clk);
        #1;
        check_blank();
        release_reset();
        active_count = 0;
        hs_count = 0;
        vs_count = 0;
        for (y = 0; y < 1125; y = y + 1)
            for (x = 0; x < 2200; x = x + 1) begin
                check_pixel(x, y);
                active_count = active_count + de;
                hs_count = hs_count + hsync;
                vs_count = vs_count + vsync;
            end
        if (active_count != 2073600 || hs_count != 49500 || vs_count != 11000)
            $fatal(1, "HDMI count mismatch %0d %0d %0d", active_count, hs_count, vs_count);
        full_frame_checked = 1;
        $display("PASS hdmi_pattern_full_raster");

        for (x = 0; x < 2200; x = x + 1)
            check_pixel(x, 0);
        for (x = 0; x < 243; x = x + 1)
            check_pixel(x, 1);
        $display("PASS hdmi_pattern_frame_wrap");

        #1 async_reset_n = 0;
        #1 check_blank();
        repeat (3) @(posedge pix_clk);
        #1 check_blank();
        release_reset();
        for (x = 0; x < 2200; x = x + 1)
            check_pixel(x, 0);
        check_pixel(0, 1);
        check_pixel(1, 1);
        $display("PASS hdmi_pattern_reset_recovery");
        $display("PASS hdmi_test_pattern_tb");
        $finish;
    end

    initial begin
        #20000000;
        $fatal(1, "HDMI test pattern timeout");
    end
endmodule
