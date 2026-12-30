`timescale 1ns/10fs

module tx_transcript_tb;
    // The nominal camera example configuration clock is 50 MHz * 49 / 246.
    bit clk, reset_n, pull_low;
    wire scl, initialized;
    tri1 sda;
    assign sda = pull_low ? 1'b0 : 1'bz;
    always #50.20408 clk = !clk;
    hdmi720_tx dut (.clk(clk), .rst_n(reset_n), .scl(scl), .sda(sda), .init_over_tx(initialized));

    // Expected wire transactions from the supplied reference controller.
    // The first SETING write repeats the last pre-WAIT write (index 19).
    localparam logic [23:0] WRITES [0:49] = '{
        24'h128104, 24'h001604, 24'h000901, 24'h000709, 24'h0008f0,
        24'h000af0, 24'h000611, 24'h053184, 24'h090020, 24'h090147,
        24'h090409, 24'h092307, 24'h092444, 24'h092544, 24'h090f80,
        24'h091f07, 24'h09201e, 24'h001820, 24'h05c0fe, 24'h000b00,
        24'h000b00,
        24'h050706, 24'h090604, 24'h09205e, 24'h0926dd, 24'h09270d,
        24'h092888, 24'h092908, 24'h091001, 24'h000b11, 24'h050e00,
        24'h050a82, 24'h050902, 24'h050b0d, 24'h050d06, 24'h050d11,
        24'h050d58, 24'h050d00, 24'h050d00, 24'h050d00, 24'h050d00,
        24'h050d00, 24'h050d00, 24'h050d00, 24'h050d00, 24'h050d00,
        24'h050d00, 24'h050d00, 24'h050e40, 24'h050700
    };
    realtime write_start, write_stop;

    task automatic start_condition;
        do @(negedge sda); while (scl !== 1'b1);
    endtask

    task automatic stop_condition;
        do @(posedge sda); while (scl !== 1'b1);
    endtask

    task automatic capture_octet(output logic [7:0] observed);
        for (int i = 7; i >= 0; i--) begin
            @(posedge scl);
            observed[i] = sda;
        end
        @(negedge scl);
        #250 pull_low = 1;
        @(posedge scl);
        if (sda !== 0) $fatal(1, "I2C ACK contention");
        @(negedge scl);
        #100 pull_low = 0;
    endtask

    task automatic receive(input logic [7:0] expected);
        logic [7:0] observed;
        capture_octet(observed);
        if (observed !== expected)
            $fatal(1, "I2C octet t=%t expected=%02h observed=%02h", $time, expected, observed);
    endtask

    task automatic check_write(input logic [23:0] entry);
        logic [23:0] observed;
        capture_write(observed);
        if (observed !== entry)
            $fatal(1, "Probe write expected=%06h observed=%06h", entry, observed);
    endtask

    task automatic capture_write(output logic [23:0] entry);
        start_condition();
        write_start = $realtime;
        receive(8'hb2);
        capture_octet(entry[15:8]);
        capture_octet(entry[23:16]);
        capture_octet(entry[7:0]);
        stop_condition();
        write_stop = $realtime;
    endtask

    task automatic check_read(input logic [15:0] index, input logic [7:0] reply);
        start_condition();
        receive(8'hb2);
        receive(index[7:0]);
        receive(index[15:8]);
        start_condition();
        receive(8'hb3);
        for (int i = 7; i >= 0; i--) begin
            #250 pull_low = !reply[i];
            @(posedge scl);
            if (sda !== reply[i]) $fatal(1, "I2C data contention");
            @(negedge scl);
        end
        #250 pull_low = 0;
        @(posedge scl);
        if (sda !== 1) $fatal(1, "Final read did not NACK");
        stop_condition();
    endtask

    realtime prev_stop, gap_ns;
    int mismatch_count;
    logic [23:0] observed_write;
    initial begin
        repeat (8) @(negedge clk);
        reset_n = 1;
        check_write(24'h00035a);
        check_read(16'h0003, 8'ha5);
        if (initialized !== 0) $fatal(1, "Initialized without matching probe");
        check_write(24'h00035a);
        check_read(16'h0003, 8'h5a);
        $display("PASS TX negative probe retried");
        for (int i = 0; i < 50; i++) begin
            if (initialized !== 0) $fatal(1, "Initialized before write %0d", i);
            capture_write(observed_write);
            if (observed_write !== WRITES[i]) begin
                $display("TX write mismatch index=%0d expected=%06h observed=%06h", i, WRITES[i], observed_write);
                mismatch_count++;
            end
            if (i == 20) begin
                gap_ns = write_start-prev_stop;
                if (gap_ns < 321000000 || gap_ns > 323000000)
                    $fatal(1, "Unexpected inter-batch interval at write %0d", i);
            end else if (i != 0 && write_start-prev_stop > 10000) begin
                $fatal(1, "Unexpected extra interval at write %0d", i);
            end
            prev_stop = write_stop;
        end
        if (mismatch_count != 0) $fatal(1, "Wire sequence differed at %0d entries", mismatch_count);
        wait (initialized === 1);
        // The demo keeps polling HPD and does not gate init_over on the reply.
        check_read(16'h0502, 8'h00);
        if (initialized !== 1) $fatal(1, "HPD low changed init_over");
        check_read(16'h0502, 8'h01);
        if (initialized !== 1) $fatal(1, "HPD high changed init_over");
        @(negedge clk);
        reset_n = 0;
        fork : quiet
            begin
                start_condition();
                $fatal(1, "Unexpected I2C transaction in reset");
            end
            repeat (30000) @(negedge clk);
        join_any
        disable quiet;
        if ({scl,sda,initialized} !== 3'b110) $fatal(1, "Unexpected reset bus idle");
        $display("PASS TX transcript writes=50 wait_ns=%0.3f", gap_ns);
        $display("PASS TX HPD polling and reset");
        $display("PASS tx_transcript_tb");
        $finish;
    end

    initial #450000000 $fatal(1, "TX transcript timeout");
endmodule
