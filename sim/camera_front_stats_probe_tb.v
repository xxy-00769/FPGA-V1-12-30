`timescale 1ns/1ps

module camera_front_stats_probe_tb;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    reg sys_clk = 0, cmos1_pclk = 0, running = 1;
    wire led;
    integer writes = 0, responses = 0;
    reg [63:0] expected;
    reg expected_led = 0;
    camera_front_stats_probe dut (.sys_clk(sys_clk), .cmos1_pclk(cmos1_pclk), .probe_led(led));
    always #10 sys_clk = !sys_clk;
    always #9 cmos1_pclk = running && !cmos1_pclk;

    always @(posedge cmos1_pclk)
        if (dut.stats.write_sample) begin
            if (writes != responses) $fatal(1, "Sample overwritten before response");
            expected = {dut.synthetic_good, dut.synthetic_bad};
            writes = writes + 1;
        end

    always @(posedge sys_clk)
        if (dut.response_valid) begin
            if (writes != responses + 1 || {dut.snapshot_good, dut.snapshot_bad} !== expected)
                $fatal(1, "Missing or incoherent snapshot");
            if (dut.return_tick <= dut.request_tick)
                $fatal(1, "Response interval not positive");
            responses = responses + 1;
            expected_led = expected_led ^ ^{expected, dut.request_tick, dut.return_tick};
            #1;
            if (led !== expected_led) $fatal(1, "Probe observation differs from consumed sample");
        end

    initial begin
        wait (responses == 5);
        @(negedge cmos1_pclk);
        running = 0;
        repeat (40) @(negedge sys_clk);
        if (responses != 5 || writes != 5 || led !== expected_led)
            $fatal(1, "Control domain produced a sample without PCLK");
        running = 1;
        wait (responses == 12);
        @(negedge sys_clk);
        $display("PASS camera_front_stats_probe_tb");
        $finish;
    end

    initial begin
        #20000;
        $fatal(1, "Front stats probe timed out");
    end
endmodule
