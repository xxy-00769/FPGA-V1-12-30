`timescale 1ns/10fs
// Full preview_top with the original PLL, RAM and sensor startup intervals.
// DVP and the sensor's register responses are synthetic. The TX bus has only
// a pull-up: this checks outgoing video pins, not MS7210 ACK or HDMI lock.
module preview_top_tb;
    `include "preview_settings.vh"
    // Archived preview snapshots predate SENSOR_COLOR_BAR in the settings file.
    `ifdef PREVIEW_SENSOR_COLOR_BAR
        localparam integer EXPECT_SENSOR_COLOR_BAR = 1;
    `else
        localparam integer EXPECT_SENSOR_COLOR_BAR = 0;
    `endif
    localparam integer WRITES = 257 + (OFFICE_WB ? 10 : 0) + EXPECT_SENSOR_COLOR_BAR;
    localparam integer READS = 43 + (OFFICE_WB ? 7 : 0) + (LIMIT_GAIN ? 2 : 0) + EXPECT_SENSOR_COLOR_BAR;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    reg sys_clk = 0, pclk = 0, run_pclk = 0;
    always #10 sys_clk = !sys_clk;
    initial begin
        wait (run_pclk);
        while (run_pclk) begin
            #5.952 pclk = 1;
            #5.952 pclk = 0;
        end
    end
    reg camera_vs = 0, href = 0;
    reg [7:0] data = 0;
    tri1 scl, sda, tx_sda;
    wire camera_reset_n, tx_reset_n, tx_scl, pix_clk, vs, hs, de;
    wire [23:0] rgb;
    wire [31:0] reads, writes;
    preview_top dut (
        .sys_clk(sys_clk), .cmos1_pclk(pclk), .cmos1_vsync(camera_vs),
        .cmos1_href(href), .cmos1_data(data), .cmos1_scl(scl), .cmos1_sda(sda),
        .cmos1_reset(camera_reset_n), .rstn_out(tx_reset_n),
        .iic_tx_scl(tx_scl), .iic_tx_sda(tx_sda),
        .pix_clk(pix_clk), .vs_out(vs), .hs_out(hs), .de_out(de),
        .r_out(rgb[23:16]), .g_out(rgb[15:8]), .b_out(rgb[7:0])
    );
    ov5640_sccb_model #(
        .OFFICE_WB(OFFICE_WB), .LIMIT_GAIN(LIMIT_GAIN), .SENSOR_COLOR_BAR(EXPECT_SENSOR_COLOR_BAR)
    ) sensor (
        .reset_n(camera_reset_n), .scl(scl), .sda(sda),
        .read_count(reads), .write_count(writes)
    );

    function automatic [15:0] pixel(input integer col, row);
        // A lit green bit makes every camera pixel distinct from blanking.
        pixel = ((col * 16'h012d + row * 16'h09b7) ^ 16'ha63d) | 16'h0020;
    endfunction
    function automatic [23:0] expected_rgb(input integer col, row);
        reg [15:0] raw;
        raw = pixel(col - col%4, row - row%4);
        expected_rgb = {raw[4:0],3'b0,raw[10:5],2'b0,raw[15:11],3'b0};
    endfunction

    task automatic boundary(input bit closing);
        @(negedge pclk);
        camera_vs = 1;
        // Input register, then camera_dvp_rx.
        repeat (2) @(negedge pclk);
        if (dut.frame_start !== 1'b1 || dut.frame_done !== closing ||
            (closing && dut.frame_good !== 1'b1))
            $fatal(1, "DVP boundary closing=%b start=%b done=%b good=%b",
                   closing,dut.frame_start,dut.frame_done,dut.frame_good);
        repeat (6) @(negedge pclk);
        camera_vs = 0;
        repeat (8) @(negedge pclk);
    endtask
    task automatic camera_frame;
        reg [15:0] value;
        boundary(0);
        for (integer row = 0; row < 720; row++) begin
            for (integer col = 0; col < 1280; col++) begin
                value = pixel(col,row);
                @(negedge pclk);
                href = 1;
                data = value[15:8];
                @(negedge pclk);
                data = value[7:0];
            end
            @(negedge pclk);
            href = 0;
            data = 0;
            repeat (3) @(negedge pclk);
        end
        boundary(1);
        @(posedge pclk);
        run_pclk = 0;
        @(negedge pclk);
    endtask

    task automatic scan(input bit lit);
        integer active;
        reg visible;
        reg [23:0] expected;
        realtime origin;
        active = 0;
        for (integer v = 0; v < 750; v++) begin
            for (integer h = 0; h < 1650; h++) begin
                @(posedge pix_clk);
                if (v == 0 && h == 0) origin = $realtime;
                visible = h >= 260 && h < 1540 && v >= 25 && v < 745;
                expected = 0;
                if (visible) begin
                    active++;
                    if (lit) expected = expected_rgb(h-260,v-25);
                end
                if ({hs,vs,de,rgb} !== {h < 40,v < 5,visible,expected})
                    $fatal(1, "Raster lit=%b h=%0d v=%0d sync=%b expected=%h actual=%h",
                           lit,h,v,{hs,vs,de},expected,rgb);
            end
        end
        if (active != 921600 || $realtime-origin < 33330000 || $realtime-origin > 33345000)
            $fatal(1, "Scan size or PLL period: active=%0d elapsed=%f",active,$realtime-origin);
        if (lit) $display("PASS preview_top raster active=921600");
        else $display("PASS preview_top black while capturing");
    endtask

    time warm_at, sensor_at;
    initial begin
        wait (dut.warm_por === 1'b1);
        warm_at = $time;
        if (warm_at < 999990 || camera_reset_n !== 0)
            $fatal(1, "Warm delay or initial sensor reset");
        wait (camera_reset_n === 1'b1);
        sensor_at = $time;
        if (sensor_at-warm_at < 6000000) $fatal(1, "Early sensor release");
        @(negedge sda);
        if (scl !== 1'b1 || $time-sensor_at < 20000000) $fatal(1, "Early SCCB START");
        wait (dut.configured === 1'b1 || dut.failed === 1'b1);
        @(negedge sys_clk);
        if ({dut.configured,dut.failed,tx_reset_n,camera_reset_n} !== 4'b1011 ||
            reads !== READS || writes !== WRITES || $time-sensor_at < 220000000)
            $fatal(1, "Camera startup failed: configured=%b failed=%b reads=%0d writes=%0d",
                   dut.configured,dut.failed,reads,writes);
        if ({pclk,dut.pclk_reset_n,dut.capture_enable} !== 3'b000)
            $fatal(1, "PCLK permission while clock stopped");
        $display("PASS preview_top SCCB reads=%0d writes=%0d",reads,writes);
        run_pclk = 1;
        repeat (8) @(negedge pclk);
        if ({dut.pclk_reset_n,dut.capture_enable} !== 2'b11)
            $fatal(1, "Missing synchronized capture permission");

        // TX launches at the falling edge. A complete camera frame takes
        // about 22 ms, comfortably inside this first 33 ms black scan.
        @(posedge vs);
        fork
            camera_frame();
            begin
                scan(0);
                scan(1);
            end
        join
        @(posedge pix_clk);
        if ({hs,vs,de,rgb} !== {3'b110,24'b0} || pclk !== 0 || dut.configured !== 1)
            $fatal(1, "Missing wrap, stopped clock or configuration");
        @(posedge de);
        @(posedge pix_clk);
        if (rgb !== expected_rgb(0,0)) $fatal(1, "Published page not held");

        // Inject only the status loss; the model continues clocking the pins.
        #1 force dut.locked = 1'b0;
        #2;
        if ({dut.ctrl_reset_n,dut.pix_reset_n,dut.pclk_reset_n,dut.capture_enable,
             dut.configured,camera_reset_n,tx_reset_n} !== 7'b0)
            $fatal(1, "Lock loss failed to reset with PCLK stopped");
        repeat (5) @(posedge pix_clk);
        if ({hs,vs,de,rgb} !== 27'b0) $fatal(1, "Output not blank on lock loss");
        release dut.locked;
        wait (dut.ctrl_reset_n === 1 && dut.pix_reset_n === 1);
        repeat (16) @(posedge sys_clk);
        if ({dut.pclk_reset_n,dut.capture_enable,dut.configured,dut.failed,
             camera_reset_n,tx_reset_n,rgb} !== 30'd0)
            $fatal(1, "Stale frame or premature restart");
        $display("PASS preview_top_tb");
        $finish;
    end
    initial #1200000000 $fatal(1, "Preview top timeout reads=%0d writes=%0d",reads,writes);
endmodule
