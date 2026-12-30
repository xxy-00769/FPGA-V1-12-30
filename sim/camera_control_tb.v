`timescale 1ns/1ps
module camera_control_case #(
    parameter integer CAMERA_ID = 0,
    parameter integer HALF_PERIOD = 7,
    parameter integer START_DELAY = 0,
    parameter POLARITY = 1
) (
    input wire ctrl_clk,
    output reg finished = 0
);
    localparam integer WIDTH=4, HEIGHT=3;
    reg pclk = 0, clock_running = 0;
    reg reset_n = 0, configured = 0, capture_request = 1;
    reg vsync = !POLARITY, href = 0;
    reg [7:0] data = 0;
    wire pclk_reset_n, capture_enable, capture_stopped;
    wire pixel_valid, frame_start, frame_done, frame_good;
    wire [15:0] pixel_data, pixel_x, pixel_y;
    wire [31:0] frame_id, result_frame_id, good_frames, bad_frames;
    wire [7:0] result_errors;
    integer starts=0, results=0, goods=0, bads=0, aborts=0, pixels=0;
    integer current_id=0, next_id=0, disable_edges=0;
    integer old_results, old_aborts, old_goods, old_starts, i, which;
    reg sampled_enable;
    always #HALF_PERIOD if (clock_running) pclk = !pclk;

    camera_capture_ctrl control (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n), .configured(configured),
        .capture_request(capture_request), .pclk(pclk),
        .pclk_reset_n(pclk_reset_n), .capture_enable(capture_enable),
        .capture_stopped(capture_stopped)
    );
    camera_dvp_rx #(.FRAME_WIDTH(WIDTH), .FRAME_HEIGHT(HEIGHT),
        .VSYNC_ACTIVE_HIGH(POLARITY)) receiver (
        .pclk(pclk), .reset_n(pclk_reset_n), .capture_enable(capture_enable),
        .vsync(vsync), .href(href), .data(data),
        .pixel_valid(pixel_valid), .pixel_data(pixel_data),
        .pixel_x(pixel_x), .pixel_y(pixel_y),
        .frame_start(frame_start), .frame_id(frame_id), .frame_done(frame_done),
        .frame_good(frame_good), .result_frame_id(result_frame_id),
        .result_errors(result_errors), .good_frames(good_frames), .bad_frames(bad_frames)
    );

    function [15:0] sample_pixel;
        input integer row, column;
        reg [7:0] tag, value;
        begin
            tag = 8'h80 + CAMERA_ID;
            value = row * 17 + column;
            sample_pixel = {tag, value};
        end
    endfunction

    always @(posedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) begin
            starts=0; results=0; goods=0; bads=0; aborts=0; pixels=0;
            current_id=0; next_id=0; disable_edges=0;
        end else begin
            sampled_enable = capture_enable;
            #1;
            if (!sampled_enable) begin
                disable_edges = disable_edges + 1;
                if (pixel_valid || frame_start || (frame_done && frame_good))
                    $fatal(1, "cam%0d accepted disabled pixel/frame", CAMERA_ID);
            end
            if (pixel_valid) begin
                if (pixel_x !== pixels % WIDTH || pixel_y !== pixels / WIDTH ||
                    pixel_data !== sample_pixel(pixel_y, pixel_x) ||
                    frame_id !== current_id || frame_done || frame_start)
                    $fatal(1, "cam%0d pixel/data/ID mismatch", CAMERA_ID);
                pixels = pixels + 1;
            end
            if (frame_done) begin
                if (result_frame_id !== current_id ||
                    frame_good !== (result_errors == 0))
                    $fatal(1, "cam%0d result ID/status mismatch", CAMERA_ID);
                results = results + 1;
                if (frame_good) begin
                    if (pixels != WIDTH * HEIGHT)
                        $fatal(1, "cam%0d incomplete good frame", CAMERA_ID);
                    goods = goods + 1;
                end else bads = bads + 1;
                if (result_errors[4]) begin
                    if (frame_good || frame_start || sampled_enable)
                        $fatal(1, "cam%0d invalid abort", CAMERA_ID);
                    aborts = aborts + 1;
                end
            end
            if (frame_start) begin
                if (frame_id !== next_id)
                    $fatal(1, "cam%0d frame sequence skipped", CAMERA_ID);
                starts = starts + 1;
                current_id = next_id;
                next_id = next_id + 1;
                pixels = 0;
            end
            if (good_frames !== goods || bad_frames !== bads)
                $fatal(1, "cam%0d counters lost or duplicated", CAMERA_ID);
        end
    end

    task drive;
        input blank, active;
        input [7:0] value;
        begin
            @(negedge pclk);
            vsync = POLARITY ? blank : !blank;
            href = active;
            data = value;
            @(posedge pclk); #2;
        end
    endtask
    task line;
        input integer row;
        integer x;
        reg [15:0] value;
        begin
            for (x=0; x<WIDTH; x=x+1) begin
                value = sample_pixel(row, x);
                drive(0, 1, value[15:8]);
                drive(0, 1, value[7:0]);
            end
            drive(0, 0, 0);
        end
    endtask
    task body;
        integer y;
        begin
            for (y=0; y<HEIGHT; y=y+1) line(y);
        end
    endtask
    task open_frame;
        integer before_starts;
        begin
            before_starts = starts;
            drive(0, 0, 0);
            drive(1, 0, 0);
            if (!frame_start || starts != before_starts + 1)
                $fatal(1, "cam%0d missed fresh boundary", CAMERA_ID);
            drive(1, 0, 0);
            if (frame_start || frame_done)
                $fatal(1, "cam%0d repeated boundary", CAMERA_ID);
            drive(0, 0, 0);
        end
    endtask
    task good_body;
        integer before_goods;
        begin
            before_goods = goods;
            body;
            drive(1, 0, 0);
            if (!frame_done || !frame_good || goods != before_goods + 1)
                $fatal(1, "cam%0d good frame not preserved", CAMERA_ID);
            drive(0, 0, 0);
        end
    endtask
    task ignore_tail;
        integer before_starts, before_pixels, before_results;
        begin
            before_starts = starts;
            before_pixels = pixels;
            before_results = results;
            line(0);
            if (pixel_valid || starts != before_starts || pixels != before_pixels ||
                results != before_results)
                $fatal(1, "cam%0d accepted re-enable tail", CAMERA_ID);
        end
    endtask
    task check_abort;
        begin
            #2;
            if (results != old_results + 1 || aborts != old_aborts + 1 ||
                goods != old_goods || capture_enable || !pclk_reset_n)
                $fatal(1, "cam%0d stop lost/duplicated abort or reset counters", CAMERA_ID);
        end
    endtask
    task remember;
        begin
            old_results = results;
            old_aborts = aborts;
            old_goods = goods;
            old_starts = starts;
        end
    endtask
    task release_with_stopped_clock;
        integer edge_number;
        begin
            @(negedge ctrl_clk); reset_n = 1;
            repeat (8) @(negedge ctrl_clk);
            if (pclk_reset_n || capture_enable || capture_stopped)
                $fatal(1, "cam%0d released reset without PCLK observation", CAMERA_ID);
            clock_running = 1;
            for (edge_number=1; edge_number<=3; edge_number=edge_number+1) begin
                @(posedge pclk); #2;
                if (pclk_reset_n !== (edge_number == 3))
                    $fatal(1, "cam%0d reset not released on third edge", CAMERA_ID);
            end
        end
    endtask

    initial begin
        #START_DELAY;
        repeat (4) @(negedge ctrl_clk);
        release_with_stopped_clock;
        wait (capture_stopped);
        repeat (8) @(negedge ctrl_clk);
        if (capture_enable || starts || results)
            $fatal(1, "cam%0d ran while configuration unavailable", CAMERA_ID);
        @(negedge ctrl_clk); configured = 1;
        wait (capture_enable);
        ignore_tail;
        open_frame;
        good_body;

        // Both user disable and configuration loss keep DVP alive for ERR_ABORT.
        for (which=0; which<=1; which=which+1) begin
            line(0);
            remember;
            @(negedge ctrl_clk);
            if (which == 0) capture_request = 0;
            else configured = 0;
            if (which == 0) begin
                wait (!capture_enable);
                drive(1, 0, 0);
            end
            wait (capture_stopped);
            check_abort;
            repeat (8) @(negedge ctrl_clk);
            if (results != old_results + 1 || starts != old_starts)
                $fatal(1, "cam%0d repeated stopped event", CAMERA_ID);
            drive(1, 0, 0);
            drive(0, 0, 0);
            @(negedge ctrl_clk); configured = 1; capture_request = 1;
            wait (capture_enable);
            ignore_tail;
            open_frame;
            good_body;
        end

        // A one-ctrl-cycle revoke/rearm while PCLK is stopped must not be lost.
        for (which=0; which<=1; which=which+1) begin
            line(0);
            remember;
            @(negedge pclk); clock_running = 0;
            @(negedge ctrl_clk);
            if (which == 0) capture_request = 0;
            else configured = 0;
            @(negedge ctrl_clk); configured = 1; capture_request = 1;
            repeat (40) @(negedge ctrl_clk);
            if (capture_stopped || results != old_results || starts != old_starts)
                $fatal(1, "cam%0d claimed stop without PCLK", CAMERA_ID);
            clock_running = 1;
            wait (capture_stopped);
            check_abort;
            wait (capture_enable);
            ignore_tail;
            open_frame;
            good_body;
        end

        // Hard reset is distinct: cancellation clears state even without PCLK.
        drive(0, 1, 8'hbb);
        @(negedge pclk); clock_running = 0;
        @(negedge ctrl_clk); #1; reset_n = 0;
        #2;
        if (pclk_reset_n || capture_enable || frame_done || pixel_valid ||
            good_frames || bad_frames)
            $fatal(1, "cam%0d hard reset did not cancel stopped-clock frame", CAMERA_ID);
        repeat (4) @(negedge ctrl_clk);
        release_with_stopped_clock;
        wait (capture_enable);
        drive(0, 0, 0);
        ignore_tail;
        open_frame;
        good_body;
        if (goods != 1 || bads != 0 || aborts != 0 || disable_edges == 0)
            $fatal(1, "cam%0d reset recovery diagnostics", CAMERA_ID);
        $display("PASS camera_control_case_%0d", CAMERA_ID);
        finished = 1;
    end
endmodule

module camera_control_tb;
    reg ctrl_clk = 0;
    always #5 ctrl_clk = !ctrl_clk;
    wire [2:0] finished;
    camera_control_case front (.ctrl_clk(ctrl_clk), .finished(finished[0]));
    camera_control_case #(
        .CAMERA_ID(1), .HALF_PERIOD(11), .START_DELAY(137), .POLARITY(0)
    ) rear (.ctrl_clk(ctrl_clk), .finished(finished[1]));
    camera_control_case #(
        .CAMERA_ID(2), .HALF_PERIOD(3), .START_DELAY(53)
    ) faster_pclk (.ctrl_clk(ctrl_clk), .finished(finished[2]));
    initial begin
        wait (&finished);
        $display("PASS camera_control_tb");
        $finish;
    end
    initial begin
        #2000000;
        $fatal(1, "Capture control simulation timeout");
    end
endmodule
