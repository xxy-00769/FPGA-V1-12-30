`timescale 1ns/1ps

module camera_capture_diagnostic_tb;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    reg ctrl_clk = 0, pclk = 0, running = 1, reset_n = 0;
    always #500 ctrl_clk = !ctrl_clk;
    always #3503 if (running || pclk) pclk = !pclk;

    reg power_ready = 0, xclk_ready = 0, init_start = 0;
    reg capture_request = 0, monitor_request = 0, vsync = 0, href = 1;
    reg [7:0] data = 0;
    tri1 scl, sda;
    wire sensor_reset_n, start_ready, configured, failed, stopped;
    wire pclk_timeout, frame_timeout, budget_error, healthy;
    wire [3:0] diagnostic_status;
    reg [31:0] pclk_budget = 128;
    reg sensor_connected = 1;
    wire [7:0] init_error;
    wire [15:0] last_register;
    wire [31:0] model_reads, model_writes;
    reg valid_request = 0, ready_response = 0;
    wire ready_request, valid_response;
    wire [31:0] snapshot_good, snapshot_bad;
    wire first_pixel_valid;
    wire [15:0] first_pixel;
    wire [63:0] request_tick, return_tick;
    reg [127:0] held_ticks;
    reg sampled_at_frame_done = 0;
    integer stop_wait;

    camera_capture_diagnostic #(
        .CLOCK_HZ(1000000), .SCCB_HZ(62500), .WAIT_TICKS(40),
        .FRAME_WIDTH(2), .FRAME_HEIGHT(1), .HREF_ACTIVE_HIGH(0)
    ) dut (
        .ctrl_clk(ctrl_clk), .async_reset_n(reset_n),
        .power_ready(power_ready), .xclk_ready(xclk_ready), .init_start(init_start),
        .capture_request(capture_request), .monitor_request(monitor_request),
        .pclk_timeout_cycles(pclk_budget), .frame_timeout_cycles(32'd3000),
        .pclk(pclk), .vsync(vsync), .href(href), .data(data), .scl(scl), .sda(sda),
        .sensor_reset_n(sensor_reset_n), .start_ready(start_ready), .configured(configured),
        .failed(failed), .init_error(init_error), .last_register(last_register),
        .capture_stopped(stopped), .budget_error(budget_error),
        .pclk_timeout(pclk_timeout), .frame_timeout(frame_timeout), .stream_healthy(healthy),
        .diagnostic_status(diagnostic_status),
        .snapshot_request_valid(valid_request), .snapshot_request_ready(ready_request),
        .snapshot_response_valid(valid_response), .snapshot_response_ready(ready_response),
        .snapshot_good(snapshot_good), .snapshot_bad(snapshot_bad),
        .snapshot_first_pixel_valid(first_pixel_valid), .snapshot_first_pixel(first_pixel),
        .snapshot_request_tick(request_tick), .snapshot_return_tick(return_tick)
    );
    always @(posedge pclk)
        if (dut.counters.write_sample && dut.frame_done && dut.frame_good)
            sampled_at_frame_done <= 1;
    ov5640_sccb_model sensor (
        .reset_n(sensor_reset_n && sensor_connected), .scl(scl), .sda(sda),
        .read_count(model_reads), .write_count(model_writes)
    );

    task drive(input v, input h, input [7:0] value);
        begin
            @(negedge pclk);
            vsync = v; href = !h; data = value;
        end
    endtask

    task boundary;
        begin
            drive(1, 0, 0);
            drive(0, 0, 0);
        end
    endtask

    task full_line(input [15:0] first);
        begin
            drive(0, 1, first[15:8]); drive(0, 1, first[7:0]);
            drive(0, 1, 8'h35); drive(0, 1, 8'h0f);
            drive(0, 0, 0);
        end
    endtask

    task request;
        begin
            @(negedge ctrl_clk);
            while (!ready_request) @(negedge ctrl_clk);
            valid_request = 1;
            @(negedge ctrl_clk);
            valid_request = 0;
            if (ready_request) $fatal(1, "snapshot request was not accepted");
        end
    endtask

    task check_snapshot(input [31:0] expected_good, expected_bad,
                        input [16:0] expected_pixel);
        begin
            if (valid_response !== 1 || ready_request !== 0 || !(return_tick > request_tick) ||
                {snapshot_good, snapshot_bad} !== {expected_good, expected_bad})
                $fatal(1, "CAM0 snapshot %b: %0d/%0d, expected %0d/%0d", valid_response,
                       snapshot_good, snapshot_bad, expected_good, expected_bad);
            if ({first_pixel_valid, first_pixel} !== expected_pixel)
                $fatal(1, "CAM0 first-pixel sample %h, expected %h",
                       {first_pixel_valid, first_pixel}, expected_pixel);
        end
    endtask

    task consume;
        begin
            @(negedge ctrl_clk);
            ready_response = 1;
            @(negedge ctrl_clk);
            ready_response = 0;
            if (valid_response || !ready_request) $fatal(1, "snapshot response did not retire");
        end
    endtask

    task check_status(input [3:0] expected);
        begin
            repeat (2) @(negedge ctrl_clk);
            if (diagnostic_status !== expected)
                $fatal(1, "CAM0 status %h, expected %h", diagnostic_status, expected);
        end
    endtask

    initial begin
        repeat (4) @(negedge ctrl_clk);
        reset_n = 1;
        request();
        wait (valid_response);
        check_snapshot(0, 0, 17'd0);
        consume();
        if (configured || sensor_reset_n || healthy || model_writes != 0)
            $fatal(1, "CAM0 acted before prerequisites");
        check_status(4'h0);

        @(negedge ctrl_clk);
        power_ready = 1; xclk_ready = 1;
        wait (start_ready);
        check_status(4'h1);
        @(negedge ctrl_clk);
        init_start = 1;
        @(negedge ctrl_clk);
        init_start = 0;
        check_status(4'h2);
        wait (configured || failed);
        if (!configured || failed || init_error != 0 || last_register != 16'h3008 ||
            model_reads != 43 || model_writes != 257)
            $fatal(1, "CAM0 initialization did not complete the full sequence");
        check_status(4'h3);
        $display("PASS cam0_diag_init");

        @(negedge ctrl_clk);
        pclk_budget = 0;
        capture_request = 1; monitor_request = 1;
        check_status(4'hb);
        if (!budget_error) $fatal(1, "CAM0 accepted zero monitoring budget");
        monitor_request = 0;
        check_status(4'h3);
        pclk_budget = 128;
        monitor_request = 1;
        check_status(4'h4);
        repeat (8) @(negedge pclk);
        boundary();
        wait (frame_timeout);
        check_status(4'ha);
        if (pclk_timeout || healthy) $fatal(1, "CAM0 confused absent frames with absent PCLK");
        full_line(16'h8114);
        request();
        wait (valid_response);
        check_snapshot(0, 0, 17'd0);
        consume();
        boundary();
        request();
        wait (valid_response);
        check_snapshot(1, 0, 17'h18114);
        consume();

        // With this clock ratio, the mailbox write sees the second verdict
        // one PCLK after VSYNC rises, when the count has just changed.
        full_line(16'h5ec3);
        request();
        boundary();
        wait (valid_response);
        if (!sampled_at_frame_done) $fatal(1, "Coincident good verdict and RAM write not exercised");
        check_snapshot(2, 0, 17'h15ec3);
        repeat (64) @(negedge ctrl_clk);
        if (!healthy) $fatal(1, "CAM0 did not confirm a frame with active-low HREF");
        check_status(4'h5);
        held_ticks = {request_tick, return_tick};
        drive(0, 1, 8'h7f); drive(0, 1, 8'h91);
        drive(0, 1, 8'hf1); // An orphan byte invalidates even the observed first pixel.
        drive(0, 0, 0);
        boundary();
        check_snapshot(2, 0, 17'h15ec3);
        if ({request_tick, return_tick} !== held_ticks)
            $fatal(1, "CAM0 changed snapshot ticks while holding a response");
        consume();
        request();
        wait (valid_response);
        check_snapshot(2, 1, 17'h15ec3);
        consume();
        $display("PASS cam0_diag_first_pixel");
        $display("PASS cam0_diag_counts");

        @(negedge pclk);
        running = 0;
        request();
        repeat (180) begin
            @(negedge ctrl_clk);
            if (valid_response || ready_request) $fatal(1, "Snapshot completed during PCLK stop");
        end
        if (!pclk_timeout || frame_timeout || healthy || budget_error)
            $fatal(1, "Control clock did not independently diagnose stopped PCLK");
        check_status(4'h9);
        wait (frame_timeout);
        check_status(4'h9);
        running = 1;
        wait (valid_response);
        check_snapshot(2, 1, 17'h15ec3);
        if (return_tick - request_tick <= 180)
            $fatal(1, "CAM0 did not preserve stopped-clock sampling uncertainty");
        if (healthy) $fatal(1, "Resumed PCLK and counter reply are not a new good frame");
        consume();
        $display("PASS cam0_diag_clock_stop");

        // Open a partial line, then lose a startup prerequisite with PCLK stopped.
        drive(0, 1, 8'h66); drive(0, 1, 8'hd2);
        @(negedge pclk);
        running = 0;
        @(negedge ctrl_clk);
        xclk_ready = 0;
        wait (failed);
        check_status(4'h8);
        if (!failed || configured || sensor_reset_n || healthy || stopped ||
            init_error !== 8'd5)
            $fatal(1, "CAM0 did not report startup loss independently of PCLK");

        running = 1;
        wait (stopped);
        drive(0, 0, 0);
        request();
        wait (valid_response);
        check_snapshot(2, 2, 17'h15ec3);
        consume();

        @(negedge ctrl_clk);
        xclk_ready = 1;
        repeat (27000) @(negedge ctrl_clk);
        init_start = 1;
        @(negedge ctrl_clk);
        init_start = 0;
        check_status(4'h8);
        if (!failed || !stopped || !sensor_reset_n || configured || start_ready || healthy ||
            init_error !== 8'd5 || model_reads != 0 || model_writes != 0)
            $fatal(1, "Restoring CAM0 startup prerequisites bypassed the reset requirement");
        request();
        wait (valid_response);
        check_snapshot(2, 2, 17'h15ec3);
        consume();
        $display("PASS cam0_diag_startup_loss");

        @(negedge pclk);
        running = 0;
        request();
        reset_n = 0;
        power_ready = 0; xclk_ready = 0; capture_request = 0; monitor_request = 0;
        repeat (4) @(negedge ctrl_clk);
        if (valid_response || ready_request || configured || sensor_reset_n ||
            {snapshot_good, snapshot_bad, first_pixel_valid, first_pixel,
             request_tick, return_tick} !== 209'b0)
            $fatal(1, "CAM0 diagnostic state persisted through common reset");
        reset_n = 1;
        repeat (12) begin
            @(negedge ctrl_clk);
            if (valid_response) $fatal(1, "An old pending snapshot replied after reset");
        end
        request();
        repeat (12) begin
            @(negedge ctrl_clk);
            if (valid_response || ready_request || dut.pclk_reset_n !== 1'b0)
                $fatal(1, "New session replied with PCLK still in reset");
        end
        running = 1;
        wait (valid_response);
        check_snapshot(0, 0, 17'd0);
        consume();
        // STOP completes a separate round trip after PCLK resumes.
        for (stop_wait = 0; stop_wait < 128 && stopped !== 1'b1; stop_wait = stop_wait + 1) begin
            if ({dut.frontend.capture_enable, healthy, configured} !== 3'b000)
                $fatal(1, "CAM0 restarted while waiting for STOP");
            @(negedge ctrl_clk);
        end
        if (stopped !== 1'b1) $fatal(1, "CAM0 STOP did not complete after PCLK resumed");
        if ({dut.frontend.capture_enable, healthy, configured} !== 3'b000)
            $fatal(1, "CAM0 unexpectedly restarted");
        check_status(4'h0);
        $display("PASS cam0_diag_reset");

        sensor_connected = 0;
        power_ready = 1; xclk_ready = 1;
        wait (start_ready);
        check_status(4'h1);
        init_start = 1;
        @(negedge ctrl_clk);
        init_start = 0;
        wait (configured || failed);
        if (!failed || configured || init_error !== 8'd1 || last_register !== 16'h300a)
            $fatal(1, "CAM0 did not report a missing sensor as an ID transfer NACK");
        check_status(4'h8);
        $display("PASS camera_capture_diagnostic_tb");
        $finish;
    end

    initial #600000000 $fatal(1,
        "CAM0 diagnostic timeout: ready=%b configured=%b failed=%b reads=%0d writes=%0d snapshot_ready=%b response=%b",
        start_ready, configured, failed, model_reads, model_writes, ready_request, valid_response);
endmodule
