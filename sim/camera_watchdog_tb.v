`timescale 1ns/1ps
// Timer oracle uses public observation pulses, never DUT counters/state.
module watchdog_timer_check (
    input wire ctrl_clk, reset_n, monitor_enable,
    input wire [31:0] pclk_budget, frame_budget,
    input wire budget_error, pclk_progress, frame_progress,
    input wire pclk_seen, frame_seen, pclk_timeout, frame_timeout, healthy,
    input wire [31:0] pclk_count, frame_count
);
    reg [32:0] p_age=0, f_age=0;
    reg p_fault=0, f_fault=0, p_seen=0, f_seen=0;
    reg [31:0] p_count=0, f_count=0;
    reg was_p_fault, was_f_fault;
    always @(posedge ctrl_clk or negedge reset_n) begin
        if (!reset_n) begin
            p_age=0; f_age=0; p_fault=0; f_fault=0;
            p_seen=0; f_seen=0; p_count=0; f_count=0;
        end else begin
            #1;
            if (budget_error !== (monitor_enable &&
                (pclk_budget == 0 || frame_budget == 0)))
                $fatal(1, "watchdog budget error mismatch");
            was_p_fault = p_fault;
            was_f_fault = f_fault;
            if (!monitor_enable || pclk_budget == 0 || frame_budget == 0) begin
                p_age=0; f_age=0; p_fault=0; f_fault=0;
                p_seen=0; f_seen=0;
                if (pclk_progress || frame_progress)
                    $fatal(1, "watchdog progress while disarmed");
            end else begin
                if (pclk_progress) begin p_age=0; p_seen=1; end
                else p_age=p_age+1'b1;
                if (frame_progress) begin f_age=0; f_seen=1; end
                else f_age=f_age+1'b1;
                p_fault = p_age >= {1'b0,pclk_budget};
                f_fault = f_age >= {1'b0,frame_budget};
                if (p_fault && !was_p_fault && p_count != 32'hffffffff)
                    p_count=p_count+1'b1;
                if (f_fault && !was_f_fault && f_count != 32'hffffffff)
                    f_count=f_count+1'b1;
                if ((p_fault && !was_p_fault) || (f_fault && !was_f_fault)) begin
                    p_seen=0;
                    f_seen=0;
                end
            end
            if (pclk_timeout !== p_fault || frame_timeout !== f_fault ||
                pclk_seen !== p_seen || frame_seen !== f_seen ||
                pclk_count !== p_count || frame_count !== f_count ||
                healthy !== (monitor_enable && !budget_error &&
                    p_seen && f_seen && !p_fault && !f_fault))
                $fatal(1, "watchdog cycle-exact timer/state/count mismatch");
        end
    end
endmodule

module camera_watchdog_case #(
    parameter integer CAMERA_ID=0,
    parameter integer HALF_PERIOD=7,
    parameter integer START_DELAY=0,
    parameter integer EXTRA_GOOD_FRAMES=0
) (
    input wire ctrl_clk,
    output reg finished=0,
    output wire healthy,
    output wire clock_fault
);
    localparam [31:0] PCLK_BUDGET=40, FRAME_BUDGET=240;
    reg pclk=0, clock_running=0, reset_n=0;
    reg configured=0, capture_request=1, monitor_enable=0;
    reg vsync=0, href=0;
    reg [7:0] data=0;
    wire pclk_reset_n, capture_enable, capture_stopped;
    wire frame_done, frame_good, budget_error, pclk_progress, frame_progress;
    wire pclk_seen, frame_seen, frame_timeout;
    wire [31:0] pclk_count, frame_count;
    integer old_p_count, old_f_count, observed_frames=0, bads=0, old_observed;
    always #HALF_PERIOD if (clock_running) pclk=!pclk;

    camera_capture_ctrl control (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n), .configured(configured),
        .capture_request(capture_request), .pclk(pclk),
        .pclk_reset_n(pclk_reset_n), .capture_enable(capture_enable),
        .capture_stopped(capture_stopped)
    );
    camera_dvp_rx #(.FRAME_WIDTH(4), .FRAME_HEIGHT(3)) receiver (
        .pclk(pclk), .reset_n(pclk_reset_n), .capture_enable(capture_enable),
        .vsync(vsync), .href(href), .data(data),
        .frame_done(frame_done), .frame_good(frame_good),
        .pixel_valid(), .pixel_data(), .pixel_x(), .pixel_y(),
        .frame_start(), .frame_id(), .result_frame_id(), .result_errors(),
        .good_frames(), .bad_frames()
    );
    camera_stream_watchdog watchdog (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n), .monitor_enable(monitor_enable),
        .pclk_timeout_cycles(PCLK_BUDGET), .frame_timeout_cycles(FRAME_BUDGET),
        .pclk(pclk), .frame_done(frame_done), .frame_good(frame_good),
        .budget_error(budget_error), .pclk_progress(pclk_progress),
        .frame_progress(frame_progress), .pclk_seen(pclk_seen), .frame_seen(frame_seen),
        .pclk_timeout(clock_fault), .frame_timeout(frame_timeout),
        .stream_healthy(healthy),
        .pclk_timeout_count(pclk_count), .frame_timeout_count(frame_count)
    );
    watchdog_timer_check timer_check (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n), .monitor_enable(monitor_enable),
        .pclk_budget(PCLK_BUDGET), .frame_budget(FRAME_BUDGET),
        .budget_error(budget_error), .pclk_progress(pclk_progress),
        .frame_progress(frame_progress), .pclk_seen(pclk_seen), .frame_seen(frame_seen),
        .pclk_timeout(clock_fault), .frame_timeout(frame_timeout), .healthy(healthy),
        .pclk_count(pclk_count), .frame_count(frame_count)
    );
    always @(posedge ctrl_clk) begin
        #2;
        if (reset_n && frame_progress) observed_frames=observed_frames+1;
    end
    always @(posedge pclk) begin
        #2;
        if (pclk_reset_n && frame_done && !frame_good) bads=bads+1;
    end
    task ctrl_wait;
        input integer cycles;
        begin repeat (cycles) @(negedge ctrl_clk); end
    endtask
    task drive;
        input blank, active;
        input [7:0] value;
        begin
            @(negedge pclk); vsync=blank; href=active; data=value;
            @(posedge pclk); #2;
        end
    endtask
    task boundary;
        begin drive(0,0,0); drive(1,0,0); drive(0,0,0); end
    endtask
    task line;
        integer x;
        begin
            for (x=0;x<4;x=x+1) begin
                drive(0,1,8'h80+CAMERA_ID);
                drive(0,1,x);
            end
            drive(0,0,0);
        end
    endtask
    task good_frame;
        begin repeat (3) line; boundary; end
    endtask
    task expect_healthy;
        begin
            ctrl_wait(15);
            if (!healthy || clock_fault || frame_timeout || budget_error)
                $fatal(1, "cam%0d did not recover on real DVP good frames", CAMERA_ID);
        end
    endtask

    initial begin
        #START_DELAY;
        ctrl_wait(4);
        reset_n=1; configured=1; monitor_enable=1;
        ctrl_wait(300);
        if (!clock_fault || !frame_timeout || healthy || pclk_seen || frame_seen ||
            pclk_count != 1 || frame_count != 1 || pclk_reset_n)
            $fatal(1, "cam%0d no-clock startup not detected", CAMERA_ID);
        clock_running=1;
        wait (capture_enable);
        ctrl_wait(100);
        if (!pclk_seen || clock_fault || !frame_timeout || healthy || frame_seen)
            $fatal(1, "cam%0d clock alone mistaken for valid stream", CAMERA_ID);
        boundary;
        repeat (4) good_frame;
        expect_healthy;
        repeat (EXTRA_GOOD_FRAMES) good_frame;
        ctrl_wait(30);
        old_observed=observed_frames;
        old_f_count=frame_count;
        repeat (16) begin line; boundary; end
        ctrl_wait(30);
        if (healthy || clock_fault || !frame_timeout || bads == 0 ||
            observed_frames != old_observed || frame_count != old_f_count+1)
            $fatal(1, "cam%0d malformed frames hid outage or repeated count", CAMERA_ID);
        repeat (4) good_frame;
        expect_healthy;

        // A stopped camera must not stop the system-domain timeout.
        line;
        @(negedge pclk); clock_running=0;
        old_p_count=pclk_count; old_f_count=frame_count;
        ctrl_wait(350);
        if (!clock_fault || !frame_timeout || healthy ||
            pclk_count != old_p_count+1 || frame_count != old_f_count+1)
            $fatal(1, "cam%0d stopped PCLK not diagnosed once", CAMERA_ID);
        ctrl_wait(300);
        if (pclk_count != old_p_count+1 || frame_count != old_f_count+1)
            $fatal(1, "cam%0d repeated outage count", CAMERA_ID);

        // Disarm clears current status but not cumulative diagnostics.
        monitor_enable=0; capture_request=0;
        ctrl_wait(5);
        capture_request=1;
        if (healthy || clock_fault || frame_timeout || pclk_seen || frame_seen ||
            pclk_count != old_p_count+1 || frame_count != old_f_count+1)
            $fatal(1, "cam%0d disarm state/count mismatch", CAMERA_ID);
        monitor_enable=1;
        ctrl_wait(300);
        if (healthy || pclk_seen || frame_seen || !clock_fault || !frame_timeout ||
            pclk_count != old_p_count+2 || frame_count != old_f_count+2)
            $fatal(1, "cam%0d rearm accepted stale evidence", CAMERA_ID);
        clock_running=1;
        wait (capture_stopped);
        wait (capture_enable);
        ctrl_wait(100);
        if (healthy || clock_fault || !frame_timeout || frame_seen)
            $fatal(1, "cam%0d restart without new frame marked healthy", CAMERA_ID);
        boundary;
        repeat (4) good_frame;
        expect_healthy;

        // Hard reset cancels diagnostics asynchronously even with no PCLK.
        @(negedge pclk); clock_running=0;
        @(negedge ctrl_clk); #1; reset_n=0;
        #2;
        if (healthy || clock_fault || frame_timeout || pclk_seen || frame_seen ||
            pclk_count || frame_count || pclk_progress || frame_progress)
            $fatal(1, "cam%0d asynchronous reset failed", CAMERA_ID);
        ctrl_wait(5);
        reset_n=1; clock_running=1;
        wait (capture_enable);
        boundary;
        repeat (4) good_frame;
        expect_healthy;
        $display("PASS camera_watchdog_case_%0d", CAMERA_ID);
        finished=1;
        monitor_enable=0;
    end
endmodule

module camera_watchdog_limits (
    input wire ctrl_clk,
    output reg finished=0
);
    reg reset_n=0, monitor_enable=0, pclk=0, clock_running=1;
    reg frame_done=0, frame_good=0;
    reg [31:0] pclk_budget=0, frame_budget=0;
    wire budget_error, pclk_progress, frame_progress, pclk_seen, frame_seen;
    wire pclk_timeout, frame_timeout, healthy;
    wire [31:0] pclk_count, frame_count;
    integer saved_p_count, saved_f_count, observed_frames=0, saved_observed;
    always #3 if (clock_running) pclk=!pclk;
    always @(posedge ctrl_clk) begin
        #2;
        if (reset_n && frame_progress) observed_frames=observed_frames+1;
    end
    camera_stream_watchdog watchdog (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n), .monitor_enable(monitor_enable),
        .pclk_timeout_cycles(pclk_budget), .frame_timeout_cycles(frame_budget),
        .pclk(pclk), .frame_done(frame_done), .frame_good(frame_good),
        .budget_error(budget_error), .pclk_progress(pclk_progress),
        .frame_progress(frame_progress), .pclk_seen(pclk_seen), .frame_seen(frame_seen),
        .pclk_timeout(pclk_timeout), .frame_timeout(frame_timeout),
        .stream_healthy(healthy),
        .pclk_timeout_count(pclk_count), .frame_timeout_count(frame_count)
    );
    watchdog_timer_check timer_check (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n), .monitor_enable(monitor_enable),
        .pclk_budget(pclk_budget), .frame_budget(frame_budget),
        .budget_error(budget_error), .pclk_progress(pclk_progress),
        .frame_progress(frame_progress), .pclk_seen(pclk_seen), .frame_seen(frame_seen),
        .pclk_timeout(pclk_timeout), .frame_timeout(frame_timeout), .healthy(healthy),
        .pclk_count(pclk_count), .frame_count(frame_count)
    );
    task ctrl_wait;
        input integer cycles;
        begin repeat (cycles) @(negedge ctrl_clk); end
    endtask
    task verdict;
        input good;
        begin
            @(negedge pclk); frame_done=1; frame_good=good;
            @(negedge pclk); frame_done=0; frame_good=0;
        end
    endtask
    initial begin
        ctrl_wait(4); reset_n=1; monitor_enable=1;
        ctrl_wait(20);
        if (!budget_error || healthy || pclk_timeout || frame_timeout ||
            pclk_count || frame_count)
            $fatal(1, "zero budget not rejected");
        monitor_enable=0; pclk_budget=1; frame_budget=1;
        ctrl_wait(4); monitor_enable=1;
        ctrl_wait(1);
        if (!pclk_timeout || !frame_timeout || pclk_count != 1 || frame_count != 1)
            $fatal(1, "one-cycle first deadline mismatch");
        ctrl_wait(20);
        if (frame_count != 1) $fatal(1, "one-cycle fault counted repeatedly");

        monitor_enable=0;
        ctrl_wait(3);
        pclk_budget=80; frame_budget=100;
        ctrl_wait(3); monitor_enable=1;
        // Bad verdicts must never satisfy a frame challenge.
        repeat (20) verdict(0);
        ctrl_wait(20);
        if (!pclk_seen || pclk_timeout || frame_seen || frame_progress || healthy)
            $fatal(1, "fast PCLK or invalid frame evidence mismatch");
        repeat (4) begin verdict(1); ctrl_wait(20); end
        if (!healthy) $fatal(1, "fast-clock handshake did not report activity");

        // A DVP verdict asserted just before clock stop is sampled only on
        // restart. After timeout it must not revive the stream as a fresh frame.
        ctrl_wait(30);
        @(negedge pclk); frame_done=1; frame_good=1; clock_running=0;
        ctrl_wait(150);
        if (!pclk_timeout || !frame_timeout)
            $fatal(1, "held-verdict outage not reached");
        saved_observed=observed_frames;
        clock_running=1;
        @(posedge pclk); #2;
        @(negedge pclk); frame_done=0; frame_good=0;
        ctrl_wait(30);
        if (healthy || !frame_timeout || observed_frames != saved_observed)
            $fatal(1, "held pre-timeout verdict revived stream");
        repeat (4) begin verdict(1); ctrl_wait(20); end
        if (!healthy) $fatal(1, "fresh post-timeout challenges did not recover");

        // Create a frame response while disarmed, then rearm with PCLK stopped.
        monitor_enable=0;
        ctrl_wait(30);
        verdict(1);
        @(negedge pclk); clock_running=0;
        @(negedge ctrl_clk); monitor_enable=1;
        ctrl_wait(110);
        if (healthy || frame_seen || !frame_timeout)
            $fatal(1, "old in-flight frame response accepted after rearm");
        saved_p_count=pclk_count; saved_f_count=frame_count;
        monitor_enable=0;
        ctrl_wait(10);
        if (pclk_count != saved_p_count || frame_count != saved_f_count)
            $fatal(1, "disable cleared cumulative diagnostics");

        // A 70000-cycle deadline crosses 16-bit rollover; no source clocks.
        reset_n=0;
        ctrl_wait(3);
        pclk_budget=70000; frame_budget=70000;
        reset_n=1; monitor_enable=1;
        ctrl_wait(69999);
        if (pclk_timeout || frame_timeout || pclk_count || frame_count)
            $fatal(1, "wide watchdog deadline truncated");
        ctrl_wait(1);
        if (!pclk_timeout || !frame_timeout || pclk_count != 1 || frame_count != 1)
            $fatal(1, "wide watchdog deadline late");
        ctrl_wait(8);
        if (pclk_count != 1 || frame_count != 1)
            $fatal(1, "wide watchdog did not saturate age");
        monitor_enable=0; pclk_budget=80; frame_budget=0;
        ctrl_wait(2); monitor_enable=1;
        ctrl_wait(3);
        if (!budget_error || healthy || pclk_timeout || frame_timeout ||
            pclk_count != 1 || frame_count != 1)
            $fatal(1, "single zero budget did not disarm both timers");
        $display("PASS camera_watchdog_limits");
        finished=1;
    end
endmodule

module camera_watchdog_tb;
    reg ctrl_clk=0;
    always #5 ctrl_clk=!ctrl_clk;
    wire [2:0] finished;
    wire [1:0] healthy, clock_fault;
    reg isolated_fault_seen=0;
    camera_watchdog_case front (
        .ctrl_clk(ctrl_clk), .finished(finished[0]),
        .healthy(healthy[0]), .clock_fault(clock_fault[0])
    );
    camera_watchdog_case #(
        .CAMERA_ID(1), .HALF_PERIOD(11), .START_DELAY(137), .EXTRA_GOOD_FRAMES(20)
    ) rear (
        .ctrl_clk(ctrl_clk), .finished(finished[1]),
        .healthy(healthy[1]), .clock_fault(clock_fault[1])
    );
    camera_watchdog_limits limits (.ctrl_clk(ctrl_clk), .finished(finished[2]));
    always @(negedge ctrl_clk)
        if (clock_fault[0] && healthy[1]) isolated_fault_seen=1;
    initial begin
        wait (&finished);
        if (!isolated_fault_seen) $fatal(1, "dual-camera isolation not exercised");
        $display("PASS camera_watchdog_isolation");
        $display("PASS camera_watchdog_tb");
        $finish;
    end
    initial begin
        #2000000;
        $fatal(1, "Watchdog simulation timeout");
    end
endmodule
