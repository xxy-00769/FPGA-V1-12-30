`timescale 1ns/1ps

module rgb565_beat_pack_tb;
    localparam WIDTH = 1280, HEIGHT = 720, BEATS_PER_ROW = WIDTH / 16;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset_n = 0, start_valid = 0, abort = 0, pixel_valid = 0, manual_ready = 0;
    reg [15:0] pixel_x = 0, pixel_y = 0, pixel_data = 0;
    wire start_ready, pixel_ready, beat_valid, beat_last, packed_frame_done, geometry_error;
    wire [255:0] beat_data;
    wire [27:0] beat_index;
    reg full_check = 0;
    integer cycles = 0, beats = 0, stalls = 0;
    wire beat_ready = full_check ? (cycles % 43 >= 11) : manual_ready;

    rgb565_beat_pack dut (
        .clk(clk), .reset_n(reset_n), .start_valid(start_valid), .start_ready(start_ready),
        .abort(abort), .pixel_valid(pixel_valid), .pixel_ready(pixel_ready),
        .pixel_x(pixel_x), .pixel_y(pixel_y), .pixel_data(pixel_data),
        .beat_valid(beat_valid), .beat_ready(beat_ready), .beat_data(beat_data),
        .beat_index(beat_index), .beat_last(beat_last),
        .packed_frame_done(packed_frame_done), .geometry_error(geometry_error)
    );

    function [15:0] sample(input integer x, input integer y);
        sample = (x * 29) ^ (y * 257) ^ (x << 9) ^ 16'h41E7;
    endfunction

    task check(input bit condition, input string message);
        if (!condition) $fatal(1, "%s at %t", message, $time);
    endtask

    task tick;
        @(negedge clk);
    endtask

    task begin_raster;
        #1;
        check(start_ready === 1, "new raster not ready");
        start_valid = 1;
        tick;
        start_valid = 0;
    endtask

    task send_pixel(input integer x, input integer y);
        pixel_valid = 1;
        pixel_x = x;
        pixel_y = y;
        pixel_data = sample(x, y);
        @(posedge clk);
        while (!pixel_ready)
            @(posedge clk);
        tick;
        pixel_valid = 0;
    endtask

    reg held = 0;
    reg [284:0] held_beat;
    integer lane, group_x, group_y;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (full_check) begin
            if (held)
                check(beat_valid && {beat_data, beat_index, beat_last} === held_beat,
                      "beat changed under backpressure");
            held <= beat_valid && !beat_ready;
            if (beat_valid && !beat_ready) begin
                held_beat <= {beat_data, beat_index, beat_last};
                stalls <= stalls + 1;
            end
            if (beat_valid && beat_ready) begin
                check(beats < HEIGHT * BEATS_PER_ROW, "extra raster beat");
                check(beat_index === beats[27:0], "incorrect beat index");
                check(beat_last === (beats == HEIGHT * BEATS_PER_ROW - 1), "incorrect last");
                group_x = (beats % BEATS_PER_ROW) * 16;
                group_y = beats / BEATS_PER_ROW;
                for (lane = 0; lane < 16; lane = lane + 1)
                    check(beat_data[16*lane +: 16] === sample(group_x + lane, group_y),
                          "wrong RGB565 data or lane");
                beats <= beats + 1;
            end
        end
    end

    integer x, y;
    initial begin
        tick;
        reset_n = 1;
        begin_raster;
        send_pixel(0, 0);
        send_pixel(2, 0);
        check(geometry_error && !beat_valid && !packed_frame_done, "gap did not cancel assembly");
        begin_raster;
        check(!geometry_error, "geometry failure not cleared by new start");
        for (x = 0; x < 16; x = x + 1)
            send_pixel(x, 0);
        manual_ready = 1;
        send_pixel(0, 1);
        check(geometry_error && !beat_valid && !packed_frame_done, "early line transition not detected");
        $display("PASS pack_coordinate_reject");

        manual_ready = 0;
        begin_raster;
        for (x = 0; x < 16; x = x + 1)
            send_pixel(x, 0);
        start_valid = 1;
        repeat (5) begin
            tick;
            check(beat_valid && !beat_last && !pixel_ready && !start_ready &&
                  beat_index == 0 && !packed_frame_done, "pending beat or busy start contract");
            check(beat_data[255:240] === sample(15, 0) && beat_data[15:0] === sample(0, 0),
                  "pending beat data");
        end
        start_valid = 0;
        abort = 1;
        manual_ready = 1;
        #1;
        check(!beat_valid && !start_ready, "abort did not gate interfaces");
        tick;
        abort = 0;
        begin_raster;
        send_pixel(0, 0);
        abort = 1;
        tick;
        abort = 0;
        check(!beat_valid && !packed_frame_done, "abort published partial raster");
        $display("PASS pack_abort_and_hold");

        begin_raster;
        for (x = 0; x < 16; x = x + 1)
            send_pixel(x, 0);
        reset_n = 0;
        tick;
        check(!beat_valid && !packed_frame_done && !pixel_ready, "reset left staging live");
        reset_n = 1;
        full_check = 1;
        begin_raster;
        for (y = 0; y < HEIGHT; y = y + 1)
            for (x = 0; x < WIDTH; x = x + 1)
                send_pixel(x, y);
        check(!pixel_ready && !packed_frame_done, "last buffered beat declared done early");
        while (!packed_frame_done)
            tick;
        check(beats == 57600 && stalls > 0 && !beat_valid && !geometry_error,
              "full 720p raster accounting");
        tick;
        check(!packed_frame_done, "frame completion not pulsed");
        full_check = 0;
        $display("PASS pack_full_720p");
        $display("PASS rgb565_beat_pack_tb");
        $finish;
    end

    initial begin
        #15000000;
        $fatal(1, "RGB565 pack timeout");
    end
endmodule
