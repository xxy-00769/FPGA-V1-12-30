`timescale 1ns/1ps
module camera_init_case #(
    parameter integer CASE_ID = 0,
    parameter ROTATE_180 = 0,
    parameter integer HALF_PERIOD = 500,
    parameter integer CLOCK_HZ = 1000000
) (output reg finished = 0);
    // Cases 0/1 normal orientations; 2..10 protocol/data faults;
    // 11 startup loss; 12 reset/restart; 13/14 standby/reset mismatch;
    // 15 revoke a completed configuration; 16/17 lose startup mid-transfer;
    // 18..20 PCLK edge/gates; 21..25 DVP mode, PHY and pad enables.
    localparam integer FAULT = (CASE_ID >= 2 && CASE_ID <= 10) ? CASE_ID - 1 :
        ((CASE_ID == 13 || CASE_ID == 14) ? CASE_ID - 3 :
         ((CASE_ID >= 18) ? CASE_ID - 6 : 0));
    reg clk = 0;
    always #HALF_PERIOD clk = !clk;
    reg reset_n = 0, start = 0, startup_ready = 0;
    tri1 scl, sda;
    wire start_ready, busy, identified, configured, failed;
    wire [15:0] sensor_id, confirmation_id, last_register;
    wire [2:0] phase, error_stage;
    wire [7:0] error_code, expected_value, observed_value, compare_mask;
    wire [3:0] last_nacks;
    wire last_timeout;
    wire [31:0] model_reads, model_writes;
    camera_ov5640_init #(
        .CLOCK_HZ(CLOCK_HZ), .SCCB_HZ(62500), .WAIT_TICKS(40),
        .ROTATE_180(ROTATE_180)
    ) dut (
        .clk(clk), .reset_n(reset_n), .start(start), .startup_ready(startup_ready),
        .start_ready(start_ready), .scl(scl), .sda(sda), .busy(busy),
        .identified(identified), .configured(configured), .failed(failed),
        .sensor_id(sensor_id), .confirmation_id(confirmation_id),
        .phase(phase), .error_stage(error_stage), .error_code(error_code),
        .last_register(last_register), .expected_value(expected_value),
        .observed_value(observed_value), .compare_mask(compare_mask),
        .last_nacks(last_nacks), .last_timeout(last_timeout),
        .runtime_request(1'b0), .runtime_bars(1'b0), .runtime_ready(), .runtime_done()
    );
    ov5640_sccb_model #(.FAULT(FAULT), .ROTATE_180(ROTATE_180)) sensor (
        .reset_n(reset_n), .scl(scl), .sda(sda),
        .read_count(model_reads), .write_count(model_writes)
    );
    always @(posedge clk) begin
        #3;
        if (reset_n) begin
            if (configured && (failed || busy || !identified ||
                model_reads != 43 || model_writes != 257 || !startup_ready || CASE_ID >= 21))
                $fatal(1, "case%0d early/invalid configured", CASE_ID);
            if (failed && (configured || busy || start_ready))
                $fatal(1, "case%0d invalid failed state", CASE_ID);
            if ((scl !== 0 && scl !== 1) || (sda !== 0 && sda !== 1))
                $fatal(1, "case%0d pin contention", CASE_ID);
        end
    end
    always @(negedge sda)
        if (CASE_ID >= 21 && reset_n && failed && scl === 1'b1)
            $fatal(1, "case%0d SCCB START after a DVP mismatch", CASE_ID);
    task issue_start;
        begin
            @(negedge clk);
            if (!start_ready) $fatal(1, "case%0d not ready to start", CASE_ID);
            start = 1;
            @(negedge clk); start = 0;
            if (!busy || start_ready) $fatal(1, "case%0d start not accepted", CASE_ID);
        end
    endtask
    task check_success;
        begin
            if (!configured || failed || !identified || busy || phase != 5 ||
                error_code != 0 || error_stage != 0 || sensor_id !== 16'h5640 ||
                confirmation_id !== 16'h5640 || model_reads != 43 || model_writes != 257 ||
                last_register !== 16'h3008 || expected_value !== 8'h02 ||
                observed_value !== 8'h3f || compare_mask !== 8'hc0 ||
                last_nacks !== 0 || last_timeout !== 0)
                $fatal(1, "case%0d success diagnostics wrong", CASE_ID);
        end
    endtask
    reg [7:0] wanted_error;
    reg [2:0] wanted_stage;
    reg [15:0] wanted_register;
    reg [3:0] wanted_nacks;
    reg wanted_timeout;
    reg [7:0] wanted_expected, wanted_observed, wanted_mask, wanted_reads;
    reg [87:0] retained_diagnostics;
    reg [4:0] retained_status;
    initial begin
        #(CASE_ID * 37);
        repeat (4) @(negedge clk);
        reset_n = 1;
        // Start before the external startup prerequisite must do nothing.
        start = 1;
        repeat (8) begin
            @(negedge clk);
            if (busy || identified || configured || failed || start_ready)
                $fatal(1, "case%0d ran before startup ready", CASE_ID);
        end
        start = 0;
        startup_ready = 1;
        repeat (4) @(negedge clk);
        if (busy || configured || failed || !start_ready) $fatal(1, "ran without start");
        issue_start;
        // A second start in-flight must neither restart nor queue another run.
        repeat (9) @(negedge clk);
        start = 1;
        @(negedge clk); start = 0;

        if (CASE_ID == 11 || CASE_ID == 12) begin
            wait (model_writes == 2);
            repeat (80) @(negedge clk);
            if (CASE_ID == 11) startup_ready = 0;
            else begin
                #17; reset_n = 0;
                #3;
                if (busy || identified || configured || failed || sensor_id != 0)
                    $fatal(1, "reset did not clear initializer");
                repeat (5) @(negedge clk);
                reset_n = 1;
                repeat (4) @(negedge clk);
                issue_start;
            end
        end
        if (CASE_ID == 16 || CASE_ID == 17) begin
            if (CASE_ID == 16) wait (model_reads == 4);
            else wait (model_writes == 257);
            // The next falling SCL edge begins the first write/readback.
            @(negedge scl);
            repeat (5) @(negedge clk);
            startup_ready = 0;
        end
        wait (configured || failed);
        #5;
        if (CASE_ID == 0 || CASE_ID == 1 || CASE_ID == 12 || CASE_ID == 15) begin
            check_success;
            if (CASE_ID == 15) begin
                repeat (10) @(negedge clk);
                startup_ready = 0;
                wait (failed); #5;
            end
        end
        if (CASE_ID != 0 && CASE_ID != 1 && CASE_ID != 12) begin
            wanted_nacks = 0;
            wanted_timeout = 0;
            case (CASE_ID)
                2,3: begin wanted_error=3; wanted_stage=1; wanted_register=16'h300b; end
                4: begin
                    wanted_error=1; wanted_stage=1; wanted_register=16'h300a;
                    wanted_nacks=4'hf;
                end
                5: begin
                    wanted_error=1; wanted_stage=2; wanted_register=16'h3103;
                    wanted_nacks=4'h8;
                end
                6: begin
                    wanted_error=1; wanted_stage=4; wanted_register=16'h3808;
                    wanted_nacks=4'h8;
                end
                7: begin wanted_error=4; wanted_stage=4; wanted_register=16'h3808; end
                8: begin
                    wanted_error=2; wanted_stage=1; wanted_register=16'h300a;
                    wanted_nacks=4'hf; wanted_timeout=1;
                end
                9: begin
                    wanted_error=2; wanted_stage=2; wanted_register=16'h3103;
                    wanted_nacks=4'h8; wanted_timeout=1;
                end
                10: begin
                    wanted_error=2; wanted_stage=4; wanted_register=16'h3808;
                    wanted_nacks=4'h8; wanted_timeout=1;
                end
                11: begin wanted_error=5; wanted_stage=3; wanted_register=16'h3008; end
                13,14: begin wanted_error=4; wanted_stage=4; wanted_register=16'h3008; end
                15: begin wanted_error=5; wanted_stage=5; wanted_register=16'h3008; end
                16: begin wanted_error=5; wanted_stage=2; wanted_register=16'h3103; end
                17: begin wanted_error=5; wanted_stage=4; wanted_register=16'h3808; end
                18,19,20: begin wanted_error=4; wanted_stage=4; wanted_register=16'h4740; end
                21,22,23: begin wanted_error=4; wanted_stage=4; wanted_register=16'h300e; end
                24: begin wanted_error=4; wanted_stage=4; wanted_register=16'h3017; end
                25: begin wanted_error=4; wanted_stage=4; wanted_register=16'h3018; end
                default: $fatal(1, "unhandled test case");
            endcase
            if (!failed || configured || busy || error_code !== wanted_error ||
                error_stage !== wanted_stage || last_register !== wanted_register ||
                last_nacks !== wanted_nacks || last_timeout !== wanted_timeout)
                $fatal(1, "case%0d error diagnostics code=%d stage=%d reg=%x nacks=%x timeout=%b",
                    CASE_ID, error_code, error_stage, last_register, last_nacks, last_timeout);
            if (CASE_ID == 2 && (sensor_id !== 16'h5641 || confirmation_id !== 16'h5641))
                $fatal(1, "wrong-ID evidence missing");
            if (CASE_ID == 3 && (sensor_id !== 16'h5640 || confirmation_id !== 16'h5740))
                $fatal(1, "inconsistent-ID evidence missing");
            if ((CASE_ID <= 4 || CASE_ID == 8) && (model_writes != 0 || identified))
                $fatal(1, "wrote configuration after bad/incomplete ID");
            if ((CASE_ID == 11 || (CASE_ID >= 15 && CASE_ID <= 17)) && identified)
                $fatal(1, "startup loss did not revoke identity");
            if (CASE_ID == 7 && (expected_value !== 8'h05 || observed_value !== 8'h04 ||
                compare_mask !== 8'hff)) $fatal(1, "readback mismatch evidence missing");
            if ((CASE_ID == 13 || CASE_ID == 14) && compare_mask !== 8'hc0)
                $fatal(1, "reset/standby mask wrong");
            if (CASE_ID >= 18 && CASE_ID <= 20 && (!identified || expected_value !== 8'h20 ||
                observed_value !== ((CASE_ID == 18) ? 8'h03 : (CASE_ID == 19) ? 8'h2b : 8'h27) ||
                compare_mask !== 8'h2c || model_reads != 39 || model_writes != 257))
                $fatal(1, "PCLK check diagnostics wrong or a write was added");
            if (CASE_ID >= 21) begin
                case (CASE_ID)
                    21: {wanted_expected, wanted_observed, wanted_mask, wanted_reads} =
                        {8'h58, 8'h5f, 8'h1c, 8'd40};
                    22: {wanted_expected, wanted_observed, wanted_mask, wanted_reads} =
                        {8'h58, 8'h4b, 8'h1c, 8'd40};
                    23: {wanted_expected, wanted_observed, wanted_mask, wanted_reads} =
                        {8'h58, 8'h53, 8'h1c, 8'd40};
                    24: {wanted_expected, wanted_observed, wanted_mask, wanted_reads} =
                        {8'hff, 8'h6f, 8'h7f, 8'd41};
                    25: {wanted_expected, wanted_observed, wanted_mask, wanted_reads} =
                        {8'hff, 8'h70, 8'hf0, 8'd42};
                endcase
                if (!identified || expected_value !== wanted_expected ||
                    observed_value !== wanted_observed || compare_mask !== wanted_mask ||
                    model_reads !== {24'b0, wanted_reads} || model_writes != 257)
                    $fatal(1, "case%0d DVP check diagnostics wrong", CASE_ID);
            end
        end
        retained_diagnostics = {error_stage, error_code, last_register, expected_value,
            observed_value, compare_mask, last_nacks, last_timeout, sensor_id, confirmation_id};
        retained_status = {phase, failed, configured};
        // Terminal status is sticky until reset; a new start must be ignored.
        start = 1;
        repeat (40) begin
            @(negedge clk);
            if (busy || start_ready || retained_status !== {phase, failed, configured} ||
                retained_diagnostics !==
                {error_stage, error_code, last_register, expected_value,
                 observed_value, compare_mask, last_nacks, last_timeout, sensor_id, confirmation_id})
                $fatal(1, "case%0d terminal diagnostics changed/restarted", CASE_ID);
            if (CASE_ID >= 21 && (scl !== 1'b1 || sda !== 1'b1 ||
                model_reads !== {24'b0, wanted_reads} || model_writes != 257))
                $fatal(1, "case%0d SCCB not idle after a DVP mismatch", CASE_ID);
        end
        if (dut.transport.scl_low || dut.transport.sda_low)
            $fatal(1, "terminal master pins not released");
        $display("PASS camera_init_case_%0d", CASE_ID);
        finished = 1;
    end
endmodule

module camera_iq_case #(
    parameter OFFICE_WB = 1, LIMIT_GAIN = 1, FAULT = 0,
    parameter SENSOR_COLOR_BAR = 0,
    parameter SIMPLE_AWB = 0,
    parameter EV_TRIM = 0
) (output reg finished = 0);
    localparam WRITES = 257 + (OFFICE_WB ? 10 : 0) + SENSOR_COLOR_BAR;
    localparam READS = 43 + (OFFICE_WB ? 7 : 0) + (LIMIT_GAIN ? 2 : 0) +
                       SENSOR_COLOR_BAR + (SIMPLE_AWB ? 3 : 0) + (EV_TRIM ? 1 : 0);
    reg clk = 0, reset_n = 0, start = 0;
    always #500 clk = !clk;
    tri1 scl, sda;
    wire configured, failed, busy, identified, last_timeout;
    wire [3:0] nacks;
    wire [2:0] stage;
    wire [7:0] code, expected, observed, mask;
    wire [15:0] addr;
    wire [31:0] reads, writes;
    camera_ov5640_init #(
        .CLOCK_HZ(1000000), .SCCB_HZ(62500), .WAIT_TICKS(40),
        .OFFICE_WB(OFFICE_WB), .LIMIT_GAIN(LIMIT_GAIN), .ROTATE_180(LIMIT_GAIN),
        .SENSOR_COLOR_BAR(SENSOR_COLOR_BAR), .SIMPLE_AWB(SIMPLE_AWB), .EV_TRIM(EV_TRIM)
    ) dut (
        .clk(clk), .reset_n(reset_n), .start(start), .startup_ready(1'b1),
        .start_ready(), .busy(busy), .identified(identified), .sensor_id(),
        .confirmation_id(), .phase(), .last_nacks(nacks), .last_timeout(last_timeout),
        .scl(scl), .sda(sda), .configured(configured), .failed(failed),
        .error_stage(stage), .error_code(code), .last_register(addr),
        .expected_value(expected), .observed_value(observed), .compare_mask(mask),
        .runtime_request(1'b0), .runtime_bars(1'b0), .runtime_ready(), .runtime_done()
    );
    ov5640_sccb_model #(
        .OFFICE_WB(OFFICE_WB), .LIMIT_GAIN(LIMIT_GAIN), .ROTATE_180(LIMIT_GAIN), .FAULT(FAULT),
        .SENSOR_COLOR_BAR(SENSOR_COLOR_BAR), .SIMPLE_AWB(SIMPLE_AWB), .EV_TRIM(EV_TRIM)
    ) sensor (
        .reset_n(reset_n), .scl(scl), .sda(sda), .read_count(reads), .write_count(writes)
    );
    initial begin
        repeat (4) @(negedge clk);
        reset_n = 1;
        @(negedge clk); start = 1;
        @(negedge clk); start = 0;
        wait (configured || failed);
        #5;
        if (configured !== (FAULT == 0) || failed !== (FAULT != 0) ||
            busy !== 0 || identified !== 1 || last_timeout !== 0 ||
            nacks !== (FAULT == 23 ? 4'h8 : 4'h0) ||
            writes !== WRITES - (FAULT == 23 ? 1 : 0))
            $fatal(1, "IQ status/write count mismatch fault=%0d", FAULT);
        if (FAULT == 0) begin
            if (reads !== READS || {addr,mask,code} !== 32'h3008c000)
                $fatal(1, "IQ did not finish with standby/reset check");
        end else if (FAULT == 23) begin
            if (reads !== 4 || stage !== 2 || code !== 1 || {addr,expected} !== 24'h3212a3)
                $fatal(1, "IQ group launch NACK not caught");
        end else begin
            if (stage !== 4 || code !== 4) $fatal(1, "IQ read mismatch not caught");
            case (FAULT)
                20: if (reads !== 43 || {addr,expected,observed,mask} !== 40'h340601fe01)
                    $fatal(1, "IQ WB mode check");
                21: if (reads !== 51 || {addr,expected,observed,mask} !== 40'h3a197cf8ff)
                    $fatal(1, "IQ gain ceiling check");
                22: if (reads !== 48 || {addr,expected,observed,mask} !== 40'h340407f60f)
                    $fatal(1, "IQ blue gain check");
                24: if (reads !== READS-1 || {addr,expected,observed,mask} !== 40'h503d8000ff)
                    $fatal(1, "Sensor color bar readback did not block configuration");
                25: if (reads !== READS-2 || {addr,expected,observed,mask} !== 40'h51838003fc)
                    $fatal(1, "Simple AWB readback did not block configuration");
                default: $fatal(1, "unknown IQ fault");
            endcase
        end
        repeat (20) @(negedge clk);
        if (configured !== (FAULT == 0) || failed !== (FAULT != 0) || scl !== 1 || sda !== 1)
            $fatal(1, "IQ failure not sticky or bus not released");
        if (SENSOR_COLOR_BAR)
            $display("PASS camera_color_bar fault=%0d writes=%0d reads=%0d", FAULT, writes, reads);
        else
            $display("PASS camera_iq wb=%0d limit=%0d fault=%0d writes=%0d reads=%0d",
                     OFFICE_WB, LIMIT_GAIN, FAULT, writes, reads);
        finished = 1;
    end
endmodule

module camera_init_tb;
    wire [37:0] done;
    camera_init_case front (.finished(done[0]));
    camera_init_case #(
        .CASE_ID(1), .ROTATE_180(1), .CLOCK_HZ(1250000), .HALF_PERIOD(400)
    ) rear (.finished(done[1]));
    generate
        for (genvar i = 2; i < 26; i = i + 1) begin : fault_cases
            camera_init_case #(.CASE_ID(i)) test_case (.finished(done[i]));
        end
    endgenerate
    camera_iq_case #(.LIMIT_GAIN(0)) office (.finished(done[26]));
    camera_iq_case #(.OFFICE_WB(0)) limited (.finished(done[27]));
    camera_iq_case combined (.finished(done[28]));
    camera_iq_case #(.FAULT(20)) bad_mode (.finished(done[29]));
    camera_iq_case #(.FAULT(21)) bad_cap (.finished(done[30]));
    camera_iq_case #(.FAULT(22)) bad_blue (.finished(done[31]));
    camera_iq_case #(.FAULT(23)) bad_launch (.finished(done[32]));
    camera_iq_case #(
        .OFFICE_WB(0), .LIMIT_GAIN(0), .SENSOR_COLOR_BAR(1)
    ) sensor_bars (.finished(done[33]));
    camera_iq_case #(
        .OFFICE_WB(0), .LIMIT_GAIN(0), .SENSOR_COLOR_BAR(1), .FAULT(24)
    ) bad_sensor_bars (.finished(done[34]));
    camera_iq_case #(
        .OFFICE_WB(0), .LIMIT_GAIN(0), .SIMPLE_AWB(1)
    ) simple_awb_ok (.finished(done[35]));
    camera_iq_case #(
        .OFFICE_WB(0), .LIMIT_GAIN(0), .SIMPLE_AWB(1), .FAULT(25)
    ) simple_awb_bad (.finished(done[36]));
    camera_iq_case #(
        .OFFICE_WB(0), .LIMIT_GAIN(0), .SIMPLE_AWB(1), .EV_TRIM(1)
    ) simple_awb_ev (.finished(done[37]));
    initial begin
        wait (&done);
        $display("PASS camera_init_tb");
        $finish;
    end
    initial begin
        #2000000000;
        $fatal(1, "camera_init_tb watchdog");
    end
endmodule
