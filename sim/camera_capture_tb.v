`timescale 1ns/1ps
module camera_source_test #(
    parameter integer CAMERA_ID = 0,
    parameter integer HALF_PERIOD = 5,
    parameter integer START_DELAY = 0,
    parameter integer WIDTH = 4,
    parameter integer HEIGHT = 3,
    parameter POLARITY = 1,
    parameter HREF_ACTIVE_HIGH = 1,
    parameter FULL_CASES = 1
) (output reg done = 0);
    reg pclk = 0, reset_n = 0, capture_enable = 0;
    reg vsync = !POLARITY, href = !HREF_ACTIVE_HIGH;
    reg [7:0] data = 0;
    wire pixel_valid, frame_start, frame_done, frame_good;
    wire [15:0] pixel_data, pixel_x, pixel_y;
    wire [31:0] frame_id, result_frame_id, good_frames, bad_frames;
    wire [7:0] result_errors;
    integer pixels_seen = 0, completed_pixels = 0;
    integer expected_good = 0, expected_bad = 0, expected_id = 0;
    integer y, rows, columns;

    always #(HALF_PERIOD) pclk = !pclk;
    camera_dvp_rx #(.FRAME_WIDTH(WIDTH), .FRAME_HEIGHT(HEIGHT),
        .VSYNC_ACTIVE_HIGH(POLARITY), .HREF_ACTIVE_HIGH(HREF_ACTIVE_HIGH)) dut (
        .pclk(pclk), .reset_n(reset_n), .capture_enable(capture_enable),
        .vsync(vsync), .href(href), .data(data),
        .pixel_valid(pixel_valid), .pixel_data(pixel_data),
        .pixel_x(pixel_x), .pixel_y(pixel_y),
        .frame_start(frame_start), .frame_id(frame_id),
        .frame_done(frame_done), .frame_good(frame_good),
        .result_frame_id(result_frame_id), .result_errors(result_errors),
        .good_frames(good_frames), .bad_frames(bad_frames)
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

    always @(posedge pclk) begin
        #1;
        if (!reset_n) begin
            pixels_seen = 0;
            completed_pixels = 0;
        end else begin
            if (pixel_valid) begin
                if (frame_start || frame_done)
                    $fatal(1, "Camera %0d pixel overlaps boundary", CAMERA_ID);
                if (pixel_x >= WIDTH || pixel_y >= HEIGHT ||
                    pixel_x !== (pixels_seen % WIDTH) ||
                    pixel_y !== (pixels_seen / WIDTH) ||
                    pixel_data !== sample_pixel(pixel_y, pixel_x))
                    $fatal(1, "Camera %0d pixel mismatch x=%0d y=%0d data=%h index=%0d",
                        CAMERA_ID, pixel_x, pixel_y, pixel_data, pixels_seen);
                if (frame_id !== expected_id)
                    $fatal(1, "Camera %0d pixel frame ID mismatch", CAMERA_ID);
                pixels_seen = pixels_seen + 1;
            end
            if (frame_done) completed_pixels = pixels_seen;
            if (frame_start) pixels_seen = 0;
        end
    end

    task drive;
        input blank, active;
        input [7:0] value;
        begin
            @(negedge pclk);
            vsync = POLARITY ? blank : !blank;
            href = HREF_ACTIVE_HIGH ? active : !active;
            data = value;
            @(posedge pclk);
            #2;
        end
    endtask

    task send_line;
        input integer row, count;
        input odd_tail, end_blank;
        integer x;
        reg [15:0] word_value;
        begin
            for (x = 0; x < count; x = x + 1) begin
                word_value = sample_pixel(row, x);
                drive(0, 1, word_value[15:8]);
                drive(0, 1, word_value[7:0]);
            end
            if (odd_tail) drive(0, 1, 8'hee);
            if (end_blank) begin
                drive(0, 0, 0);
                if ((row % 2) == 0) drive(0, 0, 0);
            end
        end
    endtask

    // 0 normal, 1 short, 2 long, 3 odd, 4 missing, 5 extra, 6 coincident EOF.
    task body;
        input integer kind;
        begin
            rows = HEIGHT;
            if (kind == 4) rows = HEIGHT - 1;
            if (kind == 5) rows = HEIGHT + 1;
            for (y = 0; y < rows; y = y + 1) begin
                columns = WIDTH;
                if (y == rows - 1 && kind == 1) columns = WIDTH - 1;
                if (y == rows - 1 && kind == 2) columns = WIDTH + 1;
                send_line(y, columns, y == rows - 1 && kind == 3,
                    !(y == rows - 1 && kind == 6));
            end
        end
    endtask

    task check_result;
        input [7:0] errors;
        begin
            if (!frame_done || frame_good !== (errors == 0) ||
                result_errors !== errors || result_frame_id !== expected_id)
                $fatal(1, "Camera %0d verdict mismatch id=%0d expected=%0d err=%h expected=%h",
                    CAMERA_ID, result_frame_id, expected_id, result_errors, errors);
            if (errors == 0) begin
                expected_good = expected_good + 1;
                if (completed_pixels != WIDTH * HEIGHT)
                    $fatal(1, "Camera %0d incomplete good frame", CAMERA_ID);
            end else expected_bad = expected_bad + 1;
            if (good_frames !== expected_good || bad_frames !== expected_bad)
                $fatal(1, "Camera %0d counter mismatch", CAMERA_ID);
            expected_id = expected_id + 1;
        end
    endtask

    task close_frame;
        input [7:0] errors;
        begin
            drive(1, 0, 0);
            check_result(errors);
            if (!frame_start || frame_id !== expected_id)
                $fatal(1, "Camera %0d next frame ID mismatch", CAMERA_ID);
            drive(1, 0, 0);
            if (frame_done || frame_start)
                $fatal(1, "Camera %0d repeated frame event", CAMERA_ID);
            drive(0, 0, 0);
        end
    endtask

    initial begin
        #(START_DELAY);
        repeat (3) drive(0, 0, 0);
        reset_n = 1;
        drive(0, 1, 8'h77);
        capture_enable = 1;
        drive(0, 1, 8'h88);
        drive(0, 0, 0);
        if (pixel_valid || frame_start || frame_done)
            $fatal(1, "Camera %0d accepted startup partial frame", CAMERA_ID);
        drive(1, 0, 0);
        if (!frame_start || frame_done || frame_id !== 0)
            $fatal(1, "Camera %0d initial boundary mismatch", CAMERA_ID);
        drive(0, 0, 0);
        body(0); close_frame(0);
        if (FULL_CASES) begin
            close_frame(8'h04);
            body(1); close_frame(8'h02);
            body(2); close_frame(8'h02);
            body(3); close_frame(8'h01);
            body(4); close_frame(8'h04);
            body(5); close_frame(8'h04);
            body(6); close_frame(0);
            drive(0, 1, 8'h80 + CAMERA_ID);
            drive(1, 1, 0);
            check_result(8'h0f);
            drive(0, 0, 0);
            body(0); close_frame(8'h08);
            body(0); close_frame(0);

            drive(0, 1, 8'h80 + CAMERA_ID);
            capture_enable = 0;
            drive(0, 0, 0);
            check_result(8'h13);
            if (frame_start) $fatal(1, "Disable incorrectly opened frame");
            repeat (2) drive(0, 0, 0);
            if (frame_done) $fatal(1, "Disable verdict repeated");
            capture_enable = 1;
            drive(0, 1, 8'h33);
            drive(0, 0, 0);
            if (pixel_valid || frame_start) $fatal(1, "Resume accepted tail");
            drive(1, 0, 0);
            if (!frame_start || frame_done || frame_id !== expected_id)
                $fatal(1, "Resume frame ID mismatch");
            drive(0, 0, 0);
            body(0); close_frame(0);

            drive(0, 1, 8'haa);
            reset_n = 0;
            #1;
            if (pixel_valid || frame_done || good_frames || bad_frames)
                $fatal(1, "Asynchronous reset failed");
            repeat (2) drive(0, 0, 0);
            expected_good = 0; expected_bad = 0; expected_id = 0;
            reset_n = 1;
            drive(0, 1, 8'hbb);
            drive(0, 0, 0);
            if (pixel_valid) $fatal(1, "Reset retained byte phase");
            drive(1, 0, 0);
            drive(0, 0, 0);
            body(0); close_frame(0);
        end
        $display("PASS camera_source_%0d", CAMERA_ID);
        done = 1;
    end
endmodule

module camera_capture_tb;
    wire cam0_done, cam1_done, tiny_done, hd0_done, hd1_done;
    camera_source_test #(.CAMERA_ID(0)) cam0 (.done(cam0_done));
    camera_source_test #(.CAMERA_ID(1), .HALF_PERIOD(7),
        .START_DELAY(37), .POLARITY(0), .HREF_ACTIVE_HIGH(0)) cam1 (.done(cam1_done));
    camera_source_test #(.CAMERA_ID(2), .HALF_PERIOD(11), .WIDTH(1),
        .HEIGHT(1), .HREF_ACTIVE_HIGH(0), .FULL_CASES(0)) tiny (.done(tiny_done));
    camera_source_test #(.CAMERA_ID(3), .WIDTH(1280), .HEIGHT(720),
        .FULL_CASES(0)) hd_geometry0 (.done(hd0_done));
    camera_source_test #(.CAMERA_ID(4), .WIDTH(1280), .HEIGHT(720),
        .HALF_PERIOD(7), .START_DELAY(91), .POLARITY(0), .HREF_ACTIVE_HIGH(0),
        .FULL_CASES(0)) hd_geometry1 (.done(hd1_done));
    initial begin
        wait (cam0_done && cam1_done && tiny_done && hd0_done && hd1_done);
        $display("PASS camera_capture_tb");
        $finish;
    end
    initial begin
        #50000000;
        $fatal(1, "Camera capture simulation timeout");
    end
endmodule
