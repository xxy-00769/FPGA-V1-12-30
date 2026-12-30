`timescale 1ns/1ps
module camera_startup_case #(
    parameter integer CASE_ID = 0,
    parameter integer CLOCK_HZ = 50000000,
    parameter integer HALF_PERIOD = 10,
    parameter integer EXPECT_POWER = 250000,
    parameter integer EXPECT_RESET = 50000,
    parameter integer EXPECT_SCCB = 1000000
) (output reg finished = 0);
    reg clk = 0;
    always #HALF_PERIOD clk = !clk;
    reg reset_n = 0, power_ready = 0, xclk_ready = 0;
    wire sensor_reset_n, startup_ready;
    wire [2:0] phase;
    integer edges = 0, stage, which;
    integer power_edge, reset_edge, release_edge;
    time power_at, release_at;
    reg [2:0] previous_phase = 0;
    camera_startup_ctrl #(.CLOCK_HZ(CLOCK_HZ)) dut (
        .clk(clk), .reset_n(reset_n), .power_ready(power_ready),
        .xclk_ready(xclk_ready), .sensor_reset_n(sensor_reset_n),
        .startup_ready(startup_ready), .phase(phase)
    );

    // Observe public ports only; expected cycle counts are independent literals.
    always @(posedge clk) begin
        edges = edges + 1;
        #1;
        if (!reset_n || !power_ready || !xclk_ready) begin
            if (phase !== 0 || sensor_reset_n !== 0 || startup_ready !== 0)
                $fatal(1, "case%0d invalid reset/prerequisite state", CASE_ID);
        end else begin
            if (phase > 4 || startup_ready !== (phase == 4) ||
                sensor_reset_n !== (phase >= 3))
                $fatal(1, "case%0d invalid output/phase", CASE_ID);
            if (phase != previous_phase) begin
                case (phase)
                    1: begin power_edge = edges; power_at = $time; end
                    2: begin
                        if (edges - power_edge != EXPECT_POWER)
                            $fatal(1, "case%0d power settle count", CASE_ID);
                        reset_edge = edges;
                    end
                    3: begin
                        if (edges - reset_edge != EXPECT_RESET ||
                            $time - power_at < 6000000)
                            $fatal(1, "case%0d reset released early", CASE_ID);
                        release_edge = edges;
                        release_at = $time;
                    end
                    4: if (edges - release_edge != EXPECT_SCCB ||
                            $time - release_at < 20000000)
                        $fatal(1, "case%0d SCCB ready early", CASE_ID);
                endcase
            end
        end
        previous_phase = phase;
    end

    task check_inactive;
        begin
            #2;
            if (phase !== 0 || sensor_reset_n !== 0 || startup_ready !== 0)
                $fatal(1, "case%0d inactive outputs not deterministic", CASE_ID);
        end
    endtask
    task supply_conditions;
        begin
            @(negedge clk); power_ready = 1; xclk_ready = 1;
            wait (phase == 1);
        end
    endtask
    task lose_condition;
        input integer which;
        begin
            @(negedge clk);
            if (which == 0) power_ready = 0;
            else xclk_ready = 0;
            @(negedge clk);
            check_inactive;
            repeat (3) @(negedge clk);
            check_inactive;
            supply_conditions;
        end
    endtask

    initial begin
        #(CASE_ID * 37 + 2);
        check_inactive;
        repeat (3) @(negedge clk);
        reset_n = 1;
        // Neither prerequisite alone is sufficient; different instances differ.
        if (CASE_ID % 2 == 0) power_ready = 1;
        else xclk_ready = 1;
        repeat (5) @(negedge clk);
        check_inactive;
        supply_conditions;
        wait (startup_ready);
        repeat (7) @(negedge clk);
        if (phase !== 4 || sensor_reset_n !== 1 || startup_ready !== 1)
            $fatal(1, "case%0d ready not held", CASE_ID);

        // Independently revoke each declaration in every active stage.
        for (stage=1; stage<=4; stage=stage+1) begin
            for (which=0; which<=1; which=which+1) begin
                @(negedge clk); power_ready = 0; xclk_ready = 0;
                @(negedge clk); check_inactive;
                supply_conditions;
                wait (phase == stage);
                case (stage)
                    1: repeat (EXPECT_POWER / 2) @(negedge clk);
                    2: repeat (EXPECT_RESET / 2) @(negedge clk);
                    3: repeat (EXPECT_SCCB / 2) @(negedge clk);
                    4: repeat (5) @(negedge clk);
                endcase
                lose_condition(which);
                wait (startup_ready);
            end
        end

        // Reset between clock edges is immediate; recovery restarts all waits.
        @(negedge clk); #2; reset_n = 0;
        check_inactive;
        repeat (3) @(negedge clk);
        reset_n = 1;
        wait (phase == 3);
        @(negedge clk); #2; reset_n = 0;
        check_inactive;
        repeat (3) @(negedge clk);
        reset_n = 1;
        wait (startup_ready);
        repeat (5) @(negedge clk);
        $display("PASS camera_startup_case_%0d", CASE_ID);
        finished = 1;
    end
endmodule

module camera_startup_tb;
    wire [3:0] finished;
    camera_startup_case front (.finished(finished[0]));
    camera_startup_case #(
        .CASE_ID(1), .CLOCK_HZ(1000000), .HALF_PERIOD(500),
        .EXPECT_POWER(5000), .EXPECT_RESET(1000), .EXPECT_SCCB(20000)
    ) rear (.finished(finished[1]));
    camera_startup_case #(
        .CASE_ID(2), .CLOCK_HZ(999999), .HALF_PERIOD(500),
        .EXPECT_POWER(5000), .EXPECT_RESET(1000), .EXPECT_SCCB(20000)
    ) rounded (.finished(finished[2]));
    camera_startup_case #(
        .CASE_ID(3), .CLOCK_HZ(1000), .HALF_PERIOD(500000),
        .EXPECT_POWER(5), .EXPECT_RESET(1), .EXPECT_SCCB(20)
    ) minimum_count (.finished(finished[3]));
    initial begin
        wait (&finished);
        $display("PASS camera_startup_tb");
        $finish;
    end
    initial begin
        #1000000000;
        $fatal(1, "Startup simulation timeout");
    end
endmodule
