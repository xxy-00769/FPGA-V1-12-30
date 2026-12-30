`timescale 1ns/1ps
module iq_cam0_dvp_eof_tb;
    localparam integer WIDTH = 1280, HEIGHT = 720, PIXELS = WIDTH * HEIGHT;
    GTP_GRS GRS_INST (.GRS_N(1'b1));

    reg pclk = 0, run_pclk = 1, core_clk = 0;
    reg locked = 0, ddr_ready = 0, cold_reset_n = 0;
    reg href = 0, vs = 0;
    reg [7:0] data = 0;
    reg href_q, vs_q;
    reg [7:0] data_q;
    always #5.950 if (run_pclk) pclk = !pclk;
    always #5.0 core_clk = !core_clk;
    always @(posedge pclk) begin
        href_q <= href;
        vs_q <= vs;
        data_q <= data;
    end

    wire wr_clk, wr_vs, de;
    wire [15:0] rgb565;
`ifndef OLD_FRAME_EOF
    wire frame_byte_error;
`endif
    iq_dvp_aligned capture (
        .pclk(pclk), .pll_locked(locked), .config_done(locked),
        .de_i(href_q), .pdata_i(data_q), .vs_i(vs_q),
        .pixel_clk(wr_clk), .de_o(de), .pdata_o(rgb565)
`ifndef OLD_FRAME_EOF
        , .frame_byte_error_o(frame_byte_error)
`endif
    );
    iq_wr_vsync vsync_align (.pclk(pclk), .vs_pclk(vs_q), .vs_wr(wr_vs));

    wire frame_allowed, frame_wr, armed_wr, live_wr, live_core;
    iq_write_session session (
        .ddr_clk(core_clk), .ddr_ready(ddr_ready), .wr_clk(wr_clk), .vs_wr(wr_vs),
        .frame_allowed(frame_allowed), .live_core(live_core), .frame_core(),
        .live_wr(live_wr), .frame_wr(frame_wr), .armed_wr(armed_wr)
    );
    wire row_offer, row_first, row_done, write_take, eof, eof_good, packed_en;
    wire [11:0] packed_addr;
    wire [31:0] packed_data;
    iq_write_lines #(.TAG_FIRST_ROW(1), .TRACK_FRAME_END(1)) writer (
        .wr_clk(wr_clk), .live_wr(live_wr), .frame_wr(frame_wr), .armed_wr(armed_wr),
        .wr_en(de), .wr_data(rgb565), .frame_allowed(frame_allowed),
        .wr_addr(packed_addr), .write_data(packed_data), .write_en(packed_en),
        .ddr_clk(core_clk), .live_core(live_core), .ddr_wdone(row_done),
        .rd_trig(row_offer), .rd_first(row_first), .vs_aligned(wr_vs), .rd_skip(!write_take),
        .rd_end(eof), .rd_good(eof_good)
`ifndef OLD_FRAME_EOF
        , .frame_byte_error(frame_byte_error)
`endif
    );

    // Supply synthetic ACKs / fences; even a matching visible response must
    // not publish a frame with an incomplete final RGB565 word.
    reg [2:0] ack_delay = 0;
    reg hold_ack = 0;
    integer accepted_rows = 0, fences = 0;
    assign row_done = ack_delay == 1 && !hold_ack;
    reg display_boundary = 0, proof = 0, proof_slot;
    reg [31:0] proof_epoch, proof_frame;
    wire display_valid, display_slot, frozen, response_ready;
    wire fence, fence_slot, fence_complete;
    wire [31:0] fence_epoch, fence_frame;
    reg last_complete;
    always @(posedge core_clk) begin
        if (write_take) begin
            if (ack_delay != 0) $fatal(1, "multiple rows in flight");
            ack_delay <= 5;
            accepted_rows <= accepted_rows + 1;
        end else if (ack_delay > 1 || row_done) ack_delay <= ack_delay - 1'b1;
        if (proof && response_ready) proof <= 0;
        if (fence) begin
            proof <= 1;
            proof_slot <= fence_slot;
            proof_epoch <= fence_epoch;
            proof_frame <= fence_frame;
            last_complete <= fence_complete;
            fences <= fences + 1;
        end
    end
    iq_frame_slots slots (
        .clk(core_clk), .cold_reset_n(cold_reset_n), .ddr_ready(ddr_ready),
        .session_epoch(32'd1), .row_offer(row_offer), .row_first(row_first), .row_done(row_done),
        .frame_end(eof), .frame_good(eof_good), .write_take(write_take), .write_slot(),
        .display_boundary(display_boundary), .display_idle(1'b1), .read_fault(1'b0),
        .display_valid(display_valid), .display_slot(display_slot), .scan_request(), .slots_closed(frozen),
        .fence_req_valid(fence), .fence_req_ready(1'b1), .fence_req_slot(fence_slot),
        .fence_req_epoch(fence_epoch), .fence_req_frame_id(fence_frame), .fence_req_complete(fence_complete),
        .fence_rsp_valid(proof), .fence_rsp_ready(response_ready), .fence_rsp_slot(proof_slot),
        .fence_rsp_epoch(proof_epoch), .fence_rsp_frame_id(proof_frame),
        .fence_rsp_quiescent(1'b1), .fence_rsp_visible(1'b1)
    );

    function automatic [15:0] pixel(input integer id, index);
        reg [31:0] v;
        v = index * 32'h045d9f3b ^ ((id+1) * 32'h85ebca6b);
        pixel = v[31:16] ^ v[15:0];
    endfunction
    reg check_full = 0;
    integer frame_id, captured, packed_words;
    always @(posedge wr_clk) if (check_full) begin
        if (de) begin
            if (captured >= PIXELS || rgb565 !== pixel(frame_id,captured))
                $fatal(1, "frame %0d pixel %0d mismatch", frame_id, captured);
            captured = captured + 1;
        end
        if (packed_en) begin
            if (packed_words >= PIXELS/2 || packed_addr !== packed_words[11:0] ||
                packed_data !== {pixel(frame_id,2*packed_words+1), pixel(frame_id,2*packed_words)})
                $fatal(1, "frame %0d packed word %0d mismatch", frame_id, packed_words);
            packed_words = packed_words + 1;
        end
    end

    task automatic drive(input bit frame_level, valid, input [7:0] sample);
        @(negedge pclk);
        #1;
        vs = frame_level;
        href = valid;
        data = sample;
    endtask
    task automatic blank(input integer cycles);
        repeat (cycles) drive(0,0,0);
    endtask
    task automatic boundary(input bit expect_bad);
        drive(1,0,0);
        @(posedge wr_vs);
        #0.001;
`ifndef OLD_FRAME_EOF
        if (frame_byte_error !== expect_bad)
            $fatal(1, "VSYNC-aligned byte verdict expected %b got %b", expect_bad, frame_byte_error);
`endif
        repeat (11) drive(1,0,0);
`ifndef OLD_FRAME_EOF
        if (frame_byte_error !== expect_bad) $fatal(1, "verdict did not span the /2 sampling window");
`endif
        blank(32);
    endtask
    task automatic pause_pclk;
        integer saved_pixels, saved_words;
        saved_pixels = captured;
        saved_words = packed_words;
        run_pclk = 0;
        #531.750;
        if (captured != saved_pixels || packed_words != saved_words)
            $fatal(1, "capture advanced while PCLK stopped");
        run_pclk = 1;
    endtask
    task automatic full_frame(input integer id, input bit odd_tail, expect_complete, pause_bus, defer_ack);
        integer before_rows, before_fences;
        reg [15:0] q;
        before_rows = accepted_rows;
        before_fences = fences;
        frame_id = id;
        captured = 0;
        packed_words = 0;
        check_full = 1;
        for (integer y = 0; y < HEIGHT; y = y + 1) begin
            for (integer x = 0; x < WIDTH; x = x + 1) begin
                q = pixel(id,y*WIDTH+x);
                drive(0,1,q[15:8]);
                if (pause_bus && !odd_tail && y == 301 && x == 239) pause_pclk();
                drive(0,1,q[7:0]);
            end
            if (odd_tail && y == HEIGHT-1) begin
                drive(0,1,8'hf7);
                if (pause_bus) pause_pclk();
            end
            if (defer_ack && y == HEIGHT-1) hold_ack = 1;
            blank(23 + ((id+y)&1));
            if (captured != (y+1)*WIDTH || packed_words != (y+1)*(WIDTH/2))
                $fatal(1, "frame %0d row %0d counts: pixels=%0d words=%0d", id,y,captured,packed_words);
        end
        boundary(odd_tail);
        if (defer_ack) begin
            if (fences != before_fences || ack_delay != 1 || !writer.frame_result.pending)
                $fatal(1, "EOF did not queue behind the last row's pending ACK");
            @(negedge core_clk);
            hold_ack = 0;
            blank(32);
        end
        if (frozen || accepted_rows-before_rows != HEIGHT || fences-before_fences != 1 ||
            last_complete !== expect_complete)
            $fatal(1, "frame %0d rows=%0d fences=%0d complete=%b frozen=%b", id,
                   accepted_rows-before_rows,fences-before_fences,last_complete,frozen);
        check_full = 0;
        $display("frame=%0d pixels=%0d words=%0d rows=%0d extra_byte=%b complete=%b",
                 id,captured,packed_words,accepted_rows-before_rows,odd_tail,last_complete);
        if (defer_ack) begin
            boundary(0); // The closing VS could not also arm a new frame.
            $display("PASS queued EOF retained the bad verdict until the last row ACK");
        end
    endtask
    task automatic vblank;
        @(negedge core_clk);
        display_boundary = 1;
        @(negedge core_clk);
        display_boundary = 0;
    endtask

    initial begin
        blank(12);
        cold_reset_n = 1;
        ddr_ready = 1;
        locked = 1;
        blank(24);
        boundary(1); // Start the dedicated /2 divider, not a complete old frame.
        if (!live_wr || !live_core) $fatal(1, "write session did not start");
        boundary(0);
`ifdef OLD_FRAME_EOF
        full_frame(0,1,1,0,0);
        vblank();
        if (!display_valid) $fatal(1, "baseline did not grant the malformed frame");
        $display("REPRO odd-byte 720p passed old EOF and became display-owned");
`else
        full_frame(0,0,1,1,0);
        if (display_valid) $fatal(1, "new page owned outside vblank");
        vblank();
        if (!display_valid || display_slot !== 0) $fatal(1, "first good page missing");

        full_frame(1,1,0,1,1);
        vblank();
        if (!display_valid || display_slot !== 0) $fatal(1, "bad EOF replaced the old page");

        full_frame(2,0,1,0,0);
        if (!display_valid || display_slot !== 0) $fatal(1, "early page change");
        vblank();
        if (!display_valid || display_slot !== 1) $fatal(1, "good page did not recover");

        // HREF falls with the same registered sample as VS rises, both
        // with an unfinished pair and with a completed pair.
        drive(0,1,8'h5a);
        boundary(1);
        drive(0,1,8'h83);
        drive(0,1,8'h61);
        boundary(0);
        if (accepted_rows != 3*HEIGHT || fences != 3 || display_slot !== 1 || frozen)
            $fatal(1, "short boundary probes affected owned slots");
        $display("PASS odd-byte 720p rejected; good pages and same-edge EOF verified");
`endif
        $finish;
    end
    initial #100000000 $fatal(1, "CAM0 DVP EOF check timed out");
endmodule
