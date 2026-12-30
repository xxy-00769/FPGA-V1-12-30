`timescale 1ns/10fs
module preview_mode_tb;
    `include "preview_settings.vh"
    localparam integer HOLD_CYCLES = 1160000; // One 720p camera frame fits in 23.2 ms.
    localparam integer SETTLE_CYCLES = 64;
    localparam integer FREEZE_CYCLES = 256;
    localparam integer MODEL_CLOCK_HZ = 1600000;
    localparam integer MODEL_TABLE_WAIT_NS = 3200000;
    localparam [15:0] TEST_PIXEL = 16'hcc71;
    localparam [23:0] TEST_RGB = {
        TEST_PIXEL[4:0],3'b0,TEST_PIXEL[10:5],2'b0,TEST_PIXEL[15:11],3'b0
    };

    GTP_GRS GRS_INST (.GRS_N(1'b1));
    reg sys_clk = 0, pclk = 0, run_pclk = 0;
    always #10 sys_clk = !sys_clk;
    initial forever begin
        wait (run_pclk);
        #5.952;
        if (run_pclk) begin
            pclk = 1;
            #5.952 pclk = 0;
        end
    end
    reg vsync = 0, href = 0;
    reg [7:0] data = 0;
    tri1 scl, sda, tx_sda;
    wire sensor_reset_n, pix_clk, de;
    wire [23:0] rgb;
    wire [31:0] reads, writes;
    preview_top #(
        .MODE_HOLD_CYCLES(HOLD_CYCLES), .MODE_SETTLE_CYCLES(SETTLE_CYCLES)
`ifdef PREVIEW_PAGE_CHECK
        , .MODE_FREEZE_CYCLES(FREEZE_CYCLES)
`endif
    ) dut (
        .sys_clk(sys_clk), .cmos1_pclk(pclk), .cmos1_vsync(vsync),
        .cmos1_href(href), .cmos1_data(data), .cmos1_scl(scl), .cmos1_sda(sda),
        .cmos1_reset(sensor_reset_n), .rstn_out(), .iic_tx_scl(), .iic_tx_sda(tx_sda),
        .pix_clk(pix_clk), .vs_out(), .hs_out(), .de_out(de),
        .r_out(rgb[23:16]), .g_out(rgb[15:8]), .b_out(rgb[7:0])
    );
    // Only simulation startup delays and SCCB rate are accelerated; PLL, input
    // sampling, the full frame geometry and the vendor RAM model are unchanged.
    defparam dut.startup.CLOCK_HZ = MODEL_CLOCK_HZ;
    defparam dut.initializer.CLOCK_HZ = MODEL_CLOCK_HZ;
    defparam dut.warm_delay.HOLD_CYCLES = 64;
    ov5640_sccb_model #(
        .RUNTIME_COLOR_BAR(1), .RUNTIME_BAD_READ(3), .TABLE_WAIT_NS(MODEL_TABLE_WAIT_NS)
    ) sensor (
        .reset_n(sensor_reset_n), .scl(scl), .sda(sda), .read_count(reads), .write_count(writes)
    );
    wire capture_grant = dut.mode_diag.controller.capture_grant;
    wire active_sys = dut.mode_diag.controller.active_sys;
    reg initialized = 0;
    always @(negedge sda) begin
        if (initialized && scl === 1'b1 && {dut.capture_enable,active_sys} !== 2'b00)
            $fatal(1, "Runtime SCCB START before the capture pause was acknowledged");
    end

    task automatic boundary(input bit closing, input bit good);
        @(negedge pclk);
        vsync = 1;
        href = 0;
        repeat (2) @(negedge pclk);
        if (dut.frame_start !== 1 || dut.frame_done !== closing ||
            (closing && dut.frame_good !== good))
            $fatal(1, "Frame boundary start=%b done=%b good=%b expected closing=%b good=%b",
                   dut.frame_start,dut.frame_done,dut.frame_good,closing,good);
        repeat (4) @(negedge pclk);
        vsync = 0;
        repeat (4) @(negedge pclk);
    endtask

    task automatic lines(input integer count, input [15:0] value);
        reg [15:0] word_out;
        for (integer row = 0; row < count; row++) begin
            for (integer col = 0; col < 1280; col++) begin
                word_out = value;
`ifdef PREVIEW_PAGE_CHECK
                word_out = value ^ {row[7:0],col[7:0]} ^ {col[5:0],2'b0,row[5:0],2'b0};
`endif
                @(negedge pclk);
                href = 1;
                data = word_out[15:8];
                @(negedge pclk);
                data = word_out[7:0];
            end
            @(negedge pclk);
            href = 0;
            data = 0;
            repeat (3) @(negedge pclk);
        end
    endtask

    task automatic resumed_mode(input bit bars, input integer operation);
`ifdef PREVIEW_PAGE_CHECK
        wait (dut.frozen === 1);
        repeat (FREEZE_CYCLES - 2) begin
            @(negedge sys_clk);
            if (dut.frozen !== 1 || reads !== 42 + operation || writes !== 256 + operation ||
                {dut.capture_enable,active_sys,dut.runtime_request} !== 3'b000)
                $fatal(1, "Frozen observation window changed the sensor, capture or mode early");
        end
        $display("PASS preview_mode freeze before 503D change");
`endif
        wait (reads == 43 + operation);
        if (writes !== 257 + operation || sensor.registers[16'h503d] !== {bars,7'b0})
            $fatal(1, "Unexpected SCCB mode transcript");
        wait (dut.runtime_done === 1 || dut.failed === 1);
        if (dut.failed !== 0 || dut.configured !== 1)
            $fatal(1, "Expected a valid 503D readback");
        repeat (SETTLE_CYCLES - 2) @(negedge sys_clk);
        if ({capture_grant,dut.capture_enable,active_sys} !== 3'b000)
            $fatal(1, "Capture resumed before the mode settling interval");
        wait (dut.capture_enable === 1);
        // Alignment must wait for a new VSYNC, even if HREF is already high.
        @(negedge pclk);
        href = 1;
        data = 8'hff;
        repeat (8) begin
            @(negedge pclk);
            if ({dut.frame_start,dut.valid,dut.receiver.opened} !== 3'b000)
                $fatal(1, "Capture accepted a partial frame during mode re-arm");
        end
        href = 0;
        data = 0;
        $display("PASS preview_mode 503D=%02h readback",{bars,7'b0});
    endtask

    initial begin
        if (PREVIEW_RUNTIME_COLOR_BAR != 1 || OFFICE_WB || LIMIT_GAIN || SENSOR_COLOR_BAR)
            $fatal(1, "Expected B configuration with runtime color-bar mode only");
        wait (dut.configured === 1 || dut.failed === 1);
        @(negedge sys_clk);
        if (dut.failed !== 0 || reads !== 43 || writes !== 257 || dut.preview.publish !== 0)
            $fatal(1, "Initial B transcript/preview state is wrong");
        initialized = 1;
        $display("PASS preview_mode startup reads=43 writes=257");

        run_pclk = 1;
        wait (active_sys === 1);
        boundary(0,0);
        lines(2,16'h0321);
        @(negedge pclk);
        href = 1;
        data = 8'h4a;
        repeat (2) @(negedge pclk);
        if ({dut.receiver.half_byte,dut.preview.taking} !== 2'b11)
            $fatal(1, "Incomplete frame was not in progress");
        run_pclk = 0;
        wait (capture_grant === 0);
        repeat (1000) @(negedge sys_clk);
        if ({dut.capture_enable,active_sys,dut.runtime_request,scl,sda} !== 5'b11011 ||
            reads !== 43 || writes !== 257)
            $fatal(1, "Mode switch did not wait for the stopped PCLK");
        run_pclk = 1;
        wait (dut.frame_done === 1);
        if (dut.frame_good !== 0 || dut.receiver.result_errors[4] !== 1)
            $fatal(1, "In-progress frame did not finish as an abort");
        @(negedge pclk);
        href = 0;
        data = 0;
        repeat (3) @(negedge pclk);
        if ({dut.preview.publish,dut.preview.taking} !== 2'b00)
            $fatal(1, "Aborted frame was published or left active");
        $display("PASS preview_mode stopped PCLK blocked SCCB and aborted frame");

        resumed_mode(1,1);
        boundary(0,0);
        lines(720,TEST_PIXEL);
        if (dut.preview.publish !== 0)
            $fatal(1, "Frame published before full-frame verdict");
        boundary(1,1);
        if (dut.preview.publish !== 1)
            $fatal(1, "Complete post-switch 720p frame was not published");
        fork
            begin
                wait (dut.preview.display_page === 1);
                @(posedge de);
                @(posedge pix_clk);
                if (rgb !== TEST_RGB)
                    $fatal(1, "Published page data was not displayed: %06x != %06x",rgb,TEST_RGB);
                $display("PASS preview_mode full frame published and displayed");
`ifdef PREVIEW_PAGE_CHECK
                wait (dut.preview.check_diag.checked === 1);
                if (dut.preview.check_diag.bars !== 1 || dut.preview.check_diag.good_frames !== 1 ||
                    dut.preview.check_diag.lane_counts !== 0 || dut.preview.check_diag.scan_invalid !== 0 ||
                    dut.preview.check_diag.crc_fault !== 0)
                    $fatal(1,"Full-frame checker did not agree with the published BARS page");
                $display("PASS preview_mode real page path 57600 anchors matched in source byte order");
                @(negedge pix_clk);
                while (dut.x != 0 || dut.y != 640 || dut.de != 1) @(negedge pix_clk);
                repeat (2) @(negedge pix_clk);
                #1;
                if (de !== 1 || rgb !== 24'h080818)
                    $fatal(1,"TEST5 panel first pixel not aligned: de=%b rgb=%06x",de,rgb);
                $display("PASS preview_mode TEST5 panel aligned at the HDMI launch");
`endif
            end
            resumed_mode(0,2);
        join

        wait (dut.failed === 1);
        repeat (128) @(negedge sys_clk);
        if ({dut.configured,capture_grant,dut.capture_enable,active_sys,
             dut.runtime_request,dut.runtime_ready,scl,sda} !== 8'b00000011 ||
            reads !== 46 || writes !== 260 || dut.initializer.error_code !== 8'h04 ||
            dut.preview.publish !== 1 || dut.preview.display_page !== 1)
            $fatal(1, "Readback fault did not fail closed or discarded last valid page");
        $display("PASS preview_mode readback fault held last page");
        $display("PASS preview_mode_tb");
        $finish;
    end
    initial #150000000 $fatal(1, "Runtime mode timeout reads=%0d writes=%0d",reads,writes);
endmodule
