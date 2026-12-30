`timescale 1ns/1ps
// Real receiver and preview RAM; synthetic camera and compressed raster blanking.
module preview_tb;
    localparam integer WIDTH = 1280, HEIGHT = 720;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    reg pclk = 0, pix_clk = 0, pclk_reset_n = 0, pix_reset_n = 0;
    always #5.952 pclk = !pclk;
    always #13.468 pix_clk = !pix_clk;

    reg cam_vs = 0, href = 0;
    reg [7:0] data = 0;
    wire frame_start, frame_done, frame_good, pixel_valid;
    wire [15:0] pixel_x, pixel_y, pixel_data;
    wire [31:0] good_frames, bad_frames;
    camera_dvp_rx #(.FRAME_WIDTH(WIDTH), .FRAME_HEIGHT(HEIGHT),
        .VSYNC_ACTIVE_HIGH(1), .HREF_ACTIVE_HIGH(1)) receiver (
        .pclk(pclk), .reset_n(pclk_reset_n), .capture_enable(1'b1),
        .vsync(cam_vs), .href(href), .data(data),
        .pixel_valid(pixel_valid), .pixel_data(pixel_data), .pixel_x(pixel_x), .pixel_y(pixel_y),
        .frame_start(frame_start), .frame_done(frame_done), .frame_good(frame_good),
        .frame_id(), .result_frame_id(), .result_errors(),
        .good_frames(good_frames), .bad_frames(bad_frames)
    );

    reg hs = 0, vs = 0, de = 0;
    reg [11:0] x = 0, y = 0;
    wire hs_out, vs_out, de_out;
    wire [15:0] rgb565;
    preview_buffer dut (
        .pclk(pclk), .pclk_reset_n(pclk_reset_n), .pixel_valid(pixel_valid),
        .pixel_data(pixel_data), .pixel_x(pixel_x), .pixel_y(pixel_y),
        .frame_start(frame_start), .frame_done(frame_done), .frame_good(frame_good),
        .pix_clk(pix_clk), .pix_reset_n(pix_reset_n), .hs(hs), .vs(vs), .de(de),
        .x(x), .y(y), .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out), .rgb565(rgb565)
    );

    function automatic [15:0] source_pixel(input integer tag, col, row);
        source_pixel = (16'h2a71 * tag + 16'h0739 * row + 16'h0025 * col) ^ 16'hbc53;
    endfunction
    function automatic [15:0] displayed(input integer tag, col, row);
        reg [15:0] raw;
        raw = source_pixel(tag, col - col%4, row - row%4);
        displayed = tag == 0 ? 16'd0 : {raw[4:0],raw[10:5],raw[15:11]};
    endfunction

    task automatic boundary(input bit done, good);
        @(negedge pclk);
        cam_vs = 1;
        @(negedge pclk);
        if (frame_start !== 1'b1 || frame_done !== done || (done && frame_good !== good))
            $fatal(1, "Receiver boundary start=%b done=%b good=%b expected done=%b good=%b",
                   frame_start,frame_done,frame_good,done,good);
        repeat (3) @(negedge pclk);
        cam_vs = 0;
        repeat (4) @(negedge pclk);
    endtask
    task automatic camera_line(input integer tag, row, width);
        reg [15:0] value;
        for (integer col = 0; col < width; col++) begin
            value = source_pixel(tag,col,row);
            @(negedge pclk);
            href = 1;
            data = value[15:8];
            @(negedge pclk);
            data = value[7:0];
        end
        @(negedge pclk);
        href = 0;
        data = 0;
    endtask
    task automatic camera_frame(input integer tag);
        for (integer row = 0; row < HEIGHT; row++)
            camera_line(tag,row,WIDTH);
        boundary(1,1);
    endtask

    // A receiver samples the falling-edge transmitter on rising edge n+2.
    integer visible_tag = 0, scan_pixels = 0;
    reg full_scan = 0, overlap = 0;
    reg [1:0] valid_pipe = 0, count_pipe = 0;
    reg [18:0] expect0, expect1;
    reg [23:0] coord0, coord1;
    always @(posedge pix_clk) begin
        if (!pix_reset_n) begin
            valid_pipe <= 0;
            count_pipe <= 0;
        end else begin
            if (valid_pipe[1] && {hs_out,vs_out,de_out,rgb565} !== expect1)
                $fatal(1, "Display x=%0d y=%0d expected=%h actual=%h",
                       coord1[23:12],coord1[11:0],expect1,{hs_out,vs_out,de_out,rgb565});
            if (count_pipe[1]) scan_pixels <= scan_pixels + 1;
            valid_pipe <= {valid_pipe[0],1'b1};
            count_pipe <= {count_pipe[0],full_scan && de};
            coord0 <= {x,y};
            coord1 <= coord0;
            expect0 <= {hs,vs,de,de ? displayed(visible_tag,x,y) : 16'd0};
            expect1 <= expect0;
        end
    end

    task automatic sample(input bit h, v, active, input integer col, row);
        @(negedge pix_clk); #1;
        hs = h;
        vs = v;
        de = active;
        x = col;
        y = row;
    endtask
    task automatic display_boundary;
        repeat (3) sample(0,1,0,0,0);
        repeat (12) sample(0,0,0,0,0);
    endtask
    task automatic probes(input integer tag);
        visible_tag = tag;
        sample(0,0,1,0,0);
        sample(0,0,1,3,3);
        sample(0,0,1,4,4);
        sample(0,0,1,640,360);
        sample(0,0,1,WIDTH-1,HEIGHT-1);
        repeat (4) sample(0,0,0,0,0);
    endtask
    task automatic scan_frame;
        full_scan = 1;
        for (integer row = 0; row < HEIGHT; row++) begin
            sample(1,0,0,0,row);
            sample(0,0,0,0,row);
            for (integer col = 0; col < WIDTH; col++)
                sample(0,0,1,col,row);
        end
        repeat (4) sample(0,0,0,0,0);
        full_scan = 0;
        if (scan_pixels != WIDTH*HEIGHT || !overlap)
            $fatal(1, "Scan pixels=%0d concurrent submission=%b",scan_pixels,overlap);
    endtask
    task automatic release_reset;
        repeat (8) @(negedge pclk);
        pclk_reset_n = 1;
        repeat (8) @(negedge pix_clk);
        pix_reset_n = 1;
        repeat (12) @(negedge pix_clk);
    endtask

    initial begin
        release_reset();
        probes(0);
        // Keep VS high across the first submission. A level is not a fresh edge.
        sample(0,1,0,0,0);
        boundary(0,0);
        camera_frame(1);
        camera_line(3,0,32);
        probes(0);
        display_boundary();
        probes(1);

        // The frame opened on the submission cycle was busy. Only this next
        // boundary, after the display ACK, may start a new bank of samples.
        boundary(1,0);
        fork
            scan_frame();
            begin
                camera_frame(2);
                overlap = full_scan && de;
                // Immediately write distinct pixels in a skipped frame. A
                // premature bank reuse would corrupt the displayed top left.
                camera_line(4,0,32);
            end
        join
        probes(1);
        display_boundary();
        probes(2);
        boundary(1,0);
        // This short frame is accepted for capture but must never be shown.
        camera_line(5,0,19);
        boundary(1,0);
        probes(2);
        display_boundary();
        probes(2);
        if (good_frames !== 2 || bad_frames !== 3)
            $fatal(1, "Receiver totals good=%0d bad=%0d",good_frames,bad_frames);

        @(negedge pix_clk); #1;
        pclk_reset_n = 0;
        pix_reset_n = 0;
        release_reset();
        probes(0);
        display_boundary();
        probes(0);
        $display("PASS preview_tb lines=720 pixels=921600");
        $finish;
    end
    initial #60000000 $fatal(1, "Preview timeout");
endmodule
