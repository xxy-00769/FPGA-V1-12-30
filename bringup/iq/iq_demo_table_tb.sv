`timescale 1ns/1ps
// Exhaust the adapter against the *imported* demo, not the shared ROM.
module iq_demo_table_tb;
    reg [8:0] idx;
    wire [23:0] original, candidate [0:3];
    wire [3:0] done;
    wire [23:0] trial_word;
    wire trial_done;
    reg [23:0] expected;
    integer trial;
    reg [23:0] office [0:9];
    iq_snapshot_oracle reference (.reg_index(idx), .reg_data(original));
    for (genvar m = 0; m < 4; m = m + 1) begin : choices
        iq_demo_table #(.OFFICE_WB(m & 1), .LIMIT_GAIN(m >> 1)) table_dut (
            .reg_index(idx), .reg_data(candidate[m]), .table_done(done[m])
        );
    end
    iq_snapshot_choice selected (
        .reg_index(idx), .reg_data(trial_word), .table_done(trial_done)
    );
    initial begin
        if (!$value$plusargs("TRIAL=%d", trial) || trial < 0 || trial > 3)
            $fatal(1, "Expected a build trial ID");
        office[0]=24'h321203; office[1]=24'h340601;
        office[2]=24'h340005; office[3]=24'h340148;
        office[4]=24'h340204; office[5]=24'h340300;
        office[6]=24'h340407; office[7]=24'h3405cf;
        office[8]=24'h321213; office[9]=24'h3212a3;
        for (integer i = 0; i < 512; i = i + 1) begin
            idx = i;
            #1;
            if (i == 132 && original !== 24'h3a19f8) $fatal(1, "Unexpected AGC base");
            if ((i >= 2 && i < 102) && original !== 24'hffffff)
                $fatal(1, "Unexpected demo placeholder");
            for (integer m = 0; m < 4; m = m + 1) begin
                expected = original;
                if (m >= 2 && i == 132) expected = 24'h3a197c;
                if ((m & 1) && i >= 357 && i < 367) expected = office[i-357];
                if (done[m] !== (i >= ((m & 1) ? 367 : 357)) ||
                    candidate[m] !== expected || candidate[m] === 24'hffff64)
                    $fatal(1, "IQ table mode=%d index=%d expected=%h actual=%h done=%b",
                           m, i, expected, candidate[m], done[m]);
            end
            if ({trial_done,trial_word} !== {done[trial],candidate[trial]})
                $fatal(1, "IQ snapshot mismatch index=%d", i);
        end
        $display("PASS iq_demo_table_tb modes=4 indices=512 trial=%0d", trial);
        $finish;
    end
endmodule
