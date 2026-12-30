`timescale 1ns/1ps

module cam0_ddr_capture_tb;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    localparam integer W = 16, H = 3;
    reg session_reset_n = 1, pclk = 0, ddr_clk = 0;
    reg pclk_run = 0, ddr_run = 0;
    reg capture_grant = 1, dvp_vsync = 0, dvp_href = 0;
    reg [7:0] dvp_d = 0;
    reg event_ready = 1, expect_fault = 0;
    wire stream_ready, stream_fault, event_valid, pclk_reset_n;
    wire [123:0] event_data;
    wire [31:0] good_frames, bad_frames;
    always #7 if (pclk_run) pclk = !pclk;
    always #5 if (ddr_run) ddr_clk = !ddr_clk;

    cam0_ddr_capture #(.FRAME_WIDTH(W), .FRAME_HEIGHT(H)) dut (
        .session_reset_n(session_reset_n), .pclk(pclk), .ddr_clk(ddr_clk),
        .capture_grant(capture_grant), .dvp_vsync(dvp_vsync), .dvp_href(dvp_href),
        .dvp_d(dvp_d), .event_ready(event_ready),
        .stream_ready(stream_ready), .stream_fault(stream_fault),
        .event_valid(event_valid), .event_data(event_data),
        .pclk_reset_n(pclk_reset_n), .frame_done(), .frame_good(),
        .good_frames(good_frames), .bad_frames(bad_frames)
    );

    reg [123:0] wanted [0:255], mask [0:255];
    integer head = 0, tail = 0, combined = 0;
    reg stalled = 0;
    reg [123:0] stalled_data;
    always @(posedge ddr_clk or negedge session_reset_n) begin
        if (!session_reset_n) begin
            head = 0;
            combined = 0;
            stalled = 0;
        end else begin
            if (stream_fault && !expect_fault) $fatal(1, "unexpected capture fault");
            if (stalled && !stream_fault &&
                (!event_valid || event_data !== stalled_data))
                $fatal(1, "event changed during backpressure");
            stalled = event_valid && !event_ready;
            stalled_data = event_data;
            if (event_valid && event_ready) begin
                if (head >= tail || (event_data & mask[head]) !== wanted[head])
                    $fatal(1, "event %0d/%0d mismatch: got %031x want %031x mask %031x",
                        head, tail, event_data, wanted[head], mask[head]);
                if (event_data[123:122] == 2'b11) combined = combined + 1;
                head = head + 1;
            end
        end
    end

    task automatic expect_event(input [123:0] value, bits);
        if (tail >= 256) $fatal(1, "scoreboard capacity");
        else begin
            wanted[tail] = value & bits;
            mask[tail] = bits;
            tail = tail + 1;
        end
    endtask

    task automatic drive(input blank, valid, input [7:0] value);
        @(negedge pclk);
        dvp_vsync = blank;
        dvp_href = valid;
        dvp_d = value;
        @(posedge pclk);
        #1;
    endtask

    task automatic pulse_vsync;
        drive(1, 0, 0);
        drive(0, 0, 0);
    endtask

    task automatic open_frame(input [31:0] id);
        expect_event({4'b1000, 40'd0, id, 48'd0},
            {4'b1101, 40'd0, 32'hffffffff, 48'd0});
        pulse_vsync;
    endtask

    task automatic close_open(input [31:0] id, input [7:0] errors);
        expect_event({2'b11, (errors == 0), 1'b0, errors, id, id + 32'd1, 48'd0},
            {4'b1111, 72'hffffffffffffffffff, 48'd0});
        pulse_vsync;
    endtask

    function automatic [15:0] canonical_pixel(input [15:0] seed, x, y);
        canonical_pixel = seed ^ (x * 16'h09b5) ^ (y * 16'h38a7);
    endfunction

    task automatic row(input [31:0] id, input [15:0] y, input integer length,
        input track_pixels, input [15:0] seed);
        reg [15:0] x, rgb, raw_word;
        for (x = 0; x < length; x = x + 1'b1) begin
            rgb = canonical_pixel(seed, x, y);
            if (track_pixels)
                expect_event({4'b0001, 40'd0, id, y, x, rgb},
                    {4'b1101, 40'd0, 80'hffffffffffffffffffff});
            raw_word = {rgb[4:0], rgb[10:5], rgb[15:11]};
            drive(0, 1, raw_word[15:8]);
            drive(0, 1, raw_word[7:0]);
        end
        drive(0, 0, 0);
    endtask

    task automatic full_frame(input [31:0] id, input track_pixels, input [15:0] seed);
        reg [15:0] y;
        for (y = 0; y < H; y = y + 1'b1) row(id, y, W, track_pixels, seed);
    endtask

    task automatic drain;
        wait (head == tail && !event_valid);
        repeat (8) @(negedge ddr_clk);
    endtask

    integer f;
    initial begin
        #1 session_reset_n = 0;
        #30 session_reset_n = 1;
        // DDR local reset releases, but the stopped PCLK cannot acknowledge it.
        ddr_run = 1;
        repeat (3) @(posedge ddr_clk);
        @(negedge ddr_clk) ddr_run = 0;
        pclk_run = 1;
        repeat (9) drive(0, 0, 0);
        if ({dut.source_ready, stream_ready} !== 2'b10)
            $fatal(1, "test did not isolate the source-ready/sink-not-ready window");
        pulse_vsync;
        full_frame(0, 0, 16'h001f);
        drive(1, 0, 0);
        if ({good_frames, bad_frames} !== 64'd0)
            $fatal(1, "capture began before sink link was ready");
        // Both ends may be ready before permission is granted.
        capture_grant = 0;
        ddr_run = 1;
        repeat (10) drive(1, 0, 0);
        drive(0, 0, 0);
        pulse_vsync;
        full_frame(0, 0, 16'h8421);
        drive(1, 0, 0);
        if (stream_ready !== 1'b1 || {good_frames, bad_frames} !== 64'd0)
            $fatal(1, "link readiness started capture without grant");
        // Hold VSYNC high through grant. An already high blanking level and
        // remaining pixels of that frame are not a SOF.
        @(negedge ddr_clk) capture_grant = 1;
        repeat (16) drive(1, 0, 0);
        if ({stream_ready, stream_fault, event_valid} !== 3'b100)
            $fatal(1, "startup emitted an event without a fresh VSYNC");
        drive(0, 0, 0);
        full_frame(0, 0, 16'h07e0);
        drain;
        if ({good_frames, bad_frames} !== 64'd0)
            $fatal(1, "startup counted a partial frame");
        $display("PASS cam0_ddr_capture_startup");

        // RGB first/last fields differ. Compare every pixel after the sole swap.
        @(negedge ddr_clk) event_ready = 0;
        open_frame(0);
        row(0, 0, W, 1, 16'hf800);
        if (!event_valid) $fatal(1, "no stalled event reached the DDR domain");
        @(negedge ddr_clk) event_ready = 1;
        row(0, 1, W, 1, 16'hf800);
        row(0, 2, W, 1, 16'hf800);
        close_open(0, 0);
        row(1, 0, W - 1, 1, 16'h001f);
        row(1, 1, W, 0, 16'h001f);
        row(1, 2, W, 0, 16'h001f);
        close_open(1, 8'h02);  // short line
        row(2, 0, W, 1, 16'h07e0);
        close_open(2, 8'h04);  // short frame
        full_frame(3, 1, 16'hac39);
        close_open(3, 0);
        drain;
        if (good_frames !== 32'd2 || bad_frames !== 32'd2 || combined != 4)
            $fatal(1, "DVP verdicts or same-cycle EOF/SOF were not preserved");
        $display("PASS cam0_ddr_capture_frames");

        // Reset with an open frame and queued data, even if PCLK has stopped.
        @(negedge ddr_clk) event_ready = 0;
        row(4, 0, W, 1, 16'habcd);
        wait (event_valid);
        @(negedge pclk) pclk_run = 0;
        @(negedge ddr_clk) session_reset_n = 0;
        #1;
        if ({pclk_reset_n, stream_ready, stream_fault, event_valid} !== 4'd0 ||
            {good_frames, bad_frames} !== 64'd0)
            $fatal(1, "session reset did not invalidate both ends");
        tail = 0;
        event_ready = 1;
        repeat (8) @(negedge ddr_clk);
        session_reset_n = 1;
        repeat (12) @(negedge ddr_clk);
        if ({pclk_reset_n, stream_ready, stream_fault, event_valid} !== 4'd0)
            $fatal(1, "PCLK-stopped session advertised readiness");
        pclk_run = 1;
        repeat (12) drive(0, 1, 8'had);
        drive(0, 0, 0);
        if (!stream_ready) $fatal(1, "readiness did not recover");
        open_frame(0);
        full_frame(0, 1, 16'h1234);
        close_open(0, 0);
        drain;
        if (good_frames !== 32'd1 || bad_frames !== 32'd0 || combined != 1)
            $fatal(1, "reset recovery did not accept only the new complete frame");
        $display("PASS cam0_ddr_capture_reset_recovery");

        // The sensor is not backpressurable: an event that arrives when the
        // real vendor FIFO is full must poison the link, not vanish silently.
        @(negedge ddr_clk);
        expect_fault = 1;
        event_ready = 0;
        for (f = 0; f < 16 && !stream_fault; f = f + 1) begin
            full_frame(f + 1, 0, 16'hb75e);
            pulse_vsync;
        end
        if ({dut.events.source_overflow, stream_fault, stream_ready, event_valid} !== 4'b1100)
            $fatal(1, "overflow did not propagate and poison the stream");
        @(negedge ddr_clk) event_ready = 1;
        repeat (12) @(negedge ddr_clk);
        if ({stream_fault, stream_ready, event_valid} !== 3'b100)
            $fatal(1, "DDR readiness alone revived a poisoned stream");

        session_reset_n = 0;
        tail = 0;
        expect_fault = 0;
        repeat (8) @(negedge ddr_clk);
        session_reset_n = 1;
        repeat (14) drive(0, 0, 0);
        if ({stream_ready, stream_fault, event_valid} !== 3'b100)
            $fatal(1, "shared reset did not clear overflow without stale events");
        open_frame(0);
        full_frame(0, 1, 16'h65ab);
        close_open(0, 0);
        drain;
        if (good_frames !== 32'd1 || bad_frames !== 32'd0 || combined != 1)
            $fatal(1, "overflow reset did not restart with a new frame");
        $display("PASS cam0_ddr_capture_overflow");
        $display("PASS cam0_ddr_capture_tb");
        $finish;
    end

    initial begin #100000; $fatal(1, "cam0_ddr_capture_tb timeout"); end
endmodule
