`timescale 1ns/1ps
module camera_stats_case #(
    parameter integer CAMERA = 0,
    parameter integer PCLK_HALF = 7
) (
    input wire ctrl_clk,
    output reg finished = 0
);
    reg pclk = 0, running = 1, reset_n = 0;
    initial begin
        #(CAMERA * 2 + 1);
        forever begin
            #(PCLK_HALF);
            if (running || pclk) pclk = !pclk;
        end
    end

    reg capture_enable = 0, vsync = 0, href = 0;
    reg [7:0] data = 0;
    wire ctrl_reset_n, pclk_reset_n;
    wire [31:0] good, bad;
    reset_sync local_reset (.clk(pclk), .async_reset_n(reset_n), .reset_n(pclk_reset_n));
    reset_sync command_reset (.clk(ctrl_clk), .async_reset_n(reset_n), .reset_n(ctrl_reset_n));
    camera_dvp_rx #(.FRAME_WIDTH(1), .FRAME_HEIGHT(1)) rx (
        .pclk(pclk), .reset_n(pclk_reset_n), .capture_enable(capture_enable),
        .vsync(vsync), .href(href), .data(data),
        .pixel_valid(), .pixel_data(), .pixel_x(), .pixel_y(),
        .frame_start(), .frame_id(), .frame_done(), .frame_good(),
        .result_frame_id(), .result_errors(), .good_frames(good), .bad_frames(bad)
    );

    reg request_valid = 0, response_ready = 0;
    reg use_raw = 0;
    reg [63:0] raw = 0;
    wire request_ready, response_valid;
    wire [31:0] got_good, got_bad;
    wire [16:0] got_first_pixel;
    wire [63:0] request_tick, return_tick;
    time request_observed_at, sample_written_at;
    reg [127:0] held_ticks;
    camera_stats_snapshot dut (
        .ctrl_clk(ctrl_clk), .pclk(pclk),
        .ctrl_reset_n(ctrl_reset_n), .pclk_reset_n(pclk_reset_n),
        .good_frames(use_raw ? raw[63:32] : good), .bad_frames(use_raw ? raw[31:0] : bad),
        .first_pixel_sample(17'h1ffff), .snapshot_first_pixel(got_first_pixel),
        .request_valid(request_valid), .request_ready(request_ready),
        .response_valid(response_valid), .response_ready(response_ready),
        .snapshot_good(got_good), .snapshot_bad(got_bad),
        .snapshot_request_tick(request_tick), .snapshot_return_tick(return_tick)
    );
    always @(posedge pclk) if (dut.write_sample) sample_written_at = $time;

    task dvp(input v, input h, input [7:0] d);
        begin
            @(negedge pclk);
            vsync = v; href = h; data = d;
        end
    endtask

    task request;
        begin
            @(negedge ctrl_clk);
            while (!request_ready) @(negedge ctrl_clk);
            request_valid = 1;
            @(negedge ctrl_clk);
            request_valid = 0;
            request_observed_at = $time;
            if (request_ready) $fatal(1, "cam %0d did not accept request", CAMERA);
        end
    endtask

    task check_response(input [31:0] expected_good, input [31:0] expected_bad);
        begin
            if (!response_valid || request_ready || got_good !== expected_good ||
                got_bad !== expected_bad || got_first_pixel !== 17'd0)
                $fatal(1, "cam %0d response got %h/%h expected %h/%h",
                    CAMERA, got_good, got_bad, expected_good, expected_bad);
            if ({request_tick, return_tick} !== held_ticks)
                $fatal(1, "cam %0d response ticks moved under backpressure", CAMERA);
        end
    endtask

    task consume;
        begin
            response_ready = 1;
            @(negedge ctrl_clk);
            response_ready = 0;
            if (response_valid || !request_ready)
                $fatal(1, "cam %0d response not retired exactly once", CAMERA);
        end
    endtask

    task wait_response;
        begin
            while (!response_valid) @(negedge ctrl_clk);
            // Both observations are on the falling edge after the corresponding action.
            if (return_tick <= request_tick ||
                (return_tick - request_tick) * 10 !== ($time - request_observed_at) ||
                sample_written_at < request_observed_at - 5 || sample_written_at > $time - 5)
                $fatal(1, "cam %0d timestamps did not bound the PCLK snapshot", CAMERA);
            held_ticks = {request_tick, return_tick};
        end
    endtask

    initial begin
        repeat (3 + CAMERA) @(negedge ctrl_clk);
        reset_n = 1;
        request;
        wait_response;
        check_response(0, 0);
        consume;

        wait (pclk_reset_n);
        @(negedge pclk);
        capture_enable = 1;
        dvp(1, 0, 0);
        dvp(0, 1, 8'hA5);
        dvp(0, 1, 8'h3C);
        dvp(0, 0, 0);
        dvp(1, 0, 0);
        dvp(0, 0, 0);
        if (CAMERA == 1) begin
            dvp(0, 1, 8'h81);
            dvp(0, 1, 8'h19);
            dvp(0, 0, 0);
            dvp(1, 0, 0);
            dvp(0, 0, 0);
        end
        dvp(1, 0, 0);
        dvp(0, 0, 0);
        request;
        wait_response;
        check_response(CAMERA + 1, 1);
        @(negedge pclk);
        capture_enable = 0; // Abort the last frame while the prior response is stalled.
        repeat (4) @(negedge ctrl_clk);
        check_response(CAMERA + 1, 1);
        consume;
        request;
        wait_response;
        check_response(CAMERA + 1, 2);
        consume;
        $display("PASS camera_stats_frames_%0d", CAMERA);

        @(negedge pclk);
        running = 0;
        use_raw = 1;
        raw = CAMERA ? 64'h0963_AF50_82DB_74EC : 64'hF69C_50AF_7D24_8B13;
        request;
        repeat (16) begin
            @(negedge ctrl_clk);
            if (request_ready || response_valid) $fatal(1, "cam %0d sampled without PCLK", CAMERA);
        end
        running = 1;
        wait_response;
        if (return_tick - request_tick <= 16)
            $fatal(1, "cam %0d stopped-clock snapshot hid its wider interval", CAMERA);
        check_response(raw[63:32], raw[31:0]);
        raw = ~raw;
        repeat (4) @(negedge ctrl_clk);
        check_response(~raw[63:32], ~raw[31:0]);
        consume;
        request;
        wait_response;
        check_response(raw[63:32], raw[31:0]);
        consume;
        $display("PASS camera_stats_clock_%0d", CAMERA);

        @(negedge pclk);
        running = 0;
        request;
        reset_n = 0;
        repeat (3) @(negedge ctrl_clk);
        if (response_valid || request_ready ||
            {got_good, got_bad, request_tick, return_tick} !== 192'd0)
            $fatal(1, "cam %0d reset did not clear the session", CAMERA);
        reset_n = 1;
        use_raw = 0;
        repeat (10) begin
            @(negedge ctrl_clk);
            if (response_valid) $fatal(1, "cam %0d got stale reply after reset", CAMERA);
        end
        request;
        repeat (8) begin
            @(negedge ctrl_clk);
            if (response_valid || request_ready || pclk_reset_n !== 1'b0)
                $fatal(1, "cam %0d acted on new request while PCLK was reset", CAMERA);
        end
        running = 1;
        wait_response;
        check_response(0, 0);
        consume;
        $display("PASS camera_stats_reset_%0d", CAMERA);
        finished = 1;
    end
endmodule

module camera_stats_snapshot_tb;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    reg ctrl_clk = 0;
    always #5 ctrl_clk = !ctrl_clk;
    wire front_done, rear_done;
    camera_stats_case front (.ctrl_clk(ctrl_clk), .finished(front_done));
    camera_stats_case #(.CAMERA(1), .PCLK_HALF(3)) rear (.ctrl_clk(ctrl_clk), .finished(rear_done));
    initial begin
        wait (front_done && rear_done);
        $display("PASS camera_stats_snapshot_tb");
        $finish;
    end
    initial #20000 $fatal(1, "camera statistics snapshot timeout");
endmodule
