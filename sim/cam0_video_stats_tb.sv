`timescale 1ns/1ps

module cam0_video_stats_tb;
    localparam integer CTRL_PERIOD = 10;
    localparam [2:0] DDR = 3'b010, OTHER = 3'b101, ALL = 3'b111;
    GTP_GRS GRS_INST (.GRS_N(1'b1));

    bit ctrl_clk = 0, pclk = 0, ddr_clk = 0, pixel_clk = 0;
    bit ddr_running = 1, session_reset_n = 0;
    always #(CTRL_PERIOD/2) ctrl_clk = ~ctrl_clk;
    always #7 pclk = ~pclk;
    always #11 if (ddr_running || ddr_clk) ddr_clk = ~ddr_clk;
    always #13 pixel_clk = ~pixel_clk;

    wire ctrl_reset_n, pclk_reset_n, ddr_reset_n, pixel_reset_n;
    reset_sync ctrl_release (.clk(ctrl_clk), .async_reset_n(session_reset_n), .reset_n(ctrl_reset_n));
    reset_sync capture_release (.clk(pclk), .async_reset_n(session_reset_n), .reset_n(pclk_reset_n));
    reset_sync ddr_release (.clk(ddr_clk), .async_reset_n(session_reset_n), .reset_n(ddr_reset_n));
    reset_sync display_release (.clk(pixel_clk), .async_reset_n(session_reset_n), .reset_n(pixel_reset_n));

    reg [31:0] good_count, bad_count, published_count, distinct_count;
    always @(posedge pclk or negedge pclk_reset_n)
        if (!pclk_reset_n) {good_count, bad_count} <= 0;
        else begin
            good_count <= good_count + 32'd1;
            bad_count <= bad_count + 32'd3;
        end
    always @(posedge ddr_clk or negedge ddr_reset_n)
        if (!ddr_reset_n) published_count <= 0;
        else published_count <= published_count + 32'd7;
    always @(posedge pixel_clk or negedge pixel_reset_n)
        if (!pixel_reset_n) distinct_count <= 0;
        else distinct_count <= distinct_count + 32'd13;

    reg [2:0] request_valid = 0, response_ready = 0;
    wire [2:0] request_ready, response_valid;
    wire [31:0] got_good, got_bad, got_published, got_distinct;
    wire [191:0] a, b;
    cam0_video_stats dut (
        .ctrl_clk(ctrl_clk), .ctrl_reset_n(ctrl_reset_n), .pclk(pclk), .pclk_reset_n(pclk_reset_n),
        .ddr_clk(ddr_clk), .ddr_reset_n(ddr_reset_n),
        .pixel_clk(pixel_clk), .pixel_reset_n(pixel_reset_n),
        .camera_good_count(good_count), .camera_bad_count(bad_count),
        .ddr_published_count(published_count), .display_distinct_count(distinct_count),
        .request_valid(request_valid), .request_ready(request_ready),
        .response_valid(response_valid), .response_ready(response_ready),
        .snapshot_camera_good(got_good), .snapshot_camera_bad(got_bad),
        .snapshot_ddr_published(got_published), .snapshot_display_distinct(got_distinct),
        .snapshot_request_ticks(a), .snapshot_return_ticks(b)
    );

    time accepted_at [0:2], sampled_at [0:2], delivered_at [0:2];
    reg [63:0] expected [0:2];
    integer writes [0:2];
    // Observe the actual RAM write edges, without driving any internal DUT state.
    always @(posedge pclk) if (dut.capture.write_sample) begin
        expected[0] <= {good_count, bad_count};
        sampled_at[0] <= $time;
        writes[0] <= writes[0] + 1;
    end
    always @(posedge ddr_clk) if (dut.publish.write_sample) begin
        expected[1] <= {published_count, 32'd0};
        sampled_at[1] <= $time;
        writes[1] <= writes[1] + 1;
    end
    always @(posedge pixel_clk) if (dut.display_stats.write_sample) begin
        expected[2] <= {distinct_count, 32'd0};
        sampled_at[2] <= $time;
        writes[2] <= writes[2] + 1;
    end
    for (genvar lane = 0; lane < 3; lane = lane + 1) begin : edges
        always @(posedge ctrl_clk)
            if (request_ready[lane] && request_valid[lane]) accepted_at[lane] <= $time;
        always @(posedge response_valid[lane]) delivered_at[lane] = $time;
    end

    function automatic [63:0] snapshot(input integer lane);
        case (lane)
            0: snapshot = {got_good, got_bad};
            1: snapshot = {got_published, 32'd0};
            2: snapshot = {got_distinct, 32'd0};
            default: snapshot = 64'd0;
        endcase
    endfunction

    task automatic request(input [2:0] lanes);
        @(negedge ctrl_clk);
        if ((request_ready & lanes) !== lanes) $fatal(1, "requested busy lanes %b", lanes);
        request_valid = lanes;
        @(negedge ctrl_clk);
        request_valid = 0;
        if ((request_ready & lanes) !== 3'd0) $fatal(1, "request not accepted %b", lanes);
    endtask

    task automatic check_snapshot(input [2:0] lanes);
        for (integer lane = 0; lane < 3; lane = lane + 1)
            if (lanes[lane] && ({response_valid[lane], request_ready[lane]} !== 2'b10 ||
                snapshot(lane) !== expected[lane] || b[64*lane +: 64] <= a[64*lane +: 64] ||
                (b[64*lane +: 64] - a[64*lane +: 64]) * CTRL_PERIOD !==
                    delivered_at[lane] - accepted_at[lane] ||
                sampled_at[lane] <= accepted_at[lane] || sampled_at[lane] >= delivered_at[lane]))
                $fatal(1, "lane %0d payload or sample window mismatch", lane);
    endtask

    task automatic await_response(input [2:0] lanes);
        while ((response_valid & lanes) !== lanes) @(negedge ctrl_clk);
        check_snapshot(lanes);
    endtask

    task automatic consume(input [2:0] lanes);
        response_ready = lanes;
        @(negedge ctrl_clk);
        response_ready = 0;
        if ((response_valid & lanes) !== 3'd0 || (request_ready & lanes) !== lanes)
            $fatal(1, "response not retired %b", lanes);
    endtask

    integer prior_ddr_writes;
    reg [63:0] normal_ddr_width, prior_capture_tick;
    reg [127:0] held_ddr_ticks;
    initial begin
        for (integer lane = 0; lane < 3; lane = lane + 1) writes[lane] = 0;
        repeat (3) @(negedge ctrl_clk);
        session_reset_n = 1;
        wait (ctrl_reset_n);
        request(ALL);
        await_response(ALL);
        normal_ddr_width = b[64 +: 64] - a[64 +: 64];
        held_ddr_ticks = {a[64 +: 64], b[64 +: 64]};
        prior_ddr_writes = writes[1];
        consume(OTHER);
        request(OTHER);
        await_response(OTHER);
        repeat (5) @(negedge ctrl_clk);
        check_snapshot(ALL);
        if ({a[64 +: 64], b[64 +: 64]} !== held_ddr_ticks ||
            writes[0] != 2 || writes[1] != prior_ddr_writes || writes[2] != 2)
            $fatal(1, "stalled DDR response was overwritten or blocked the other lanes");
        consume(ALL);
        $display("PASS cam0_video_stats_coherent_stall");

        @(negedge ddr_clk);
        ddr_running = 0;
        request(ALL);
        await_response(OTHER);
        repeat (12) begin
            @(negedge ctrl_clk);
            if ({response_valid[1], request_ready[1]} !== 2'b00 || writes[1] != prior_ddr_writes)
                $fatal(1, "DDR sampled while stopped");
            check_snapshot(OTHER);
        end
        ddr_running = 1;
        await_response(DDR);
        if (b[64 +: 64] - a[64 +: 64] <= normal_ddr_width + 8)
            $fatal(1, "stopped DDR clock did not widen the timestamp interval");
        $display("STATS_TICKS ddr_running=%0d ddr_clock_paused=%0d",
                 normal_ddr_width, b[64 +: 64] - a[64 +: 64]);
        consume(ALL);
        $display("PASS cam0_video_stats_stopped_domain");

        @(negedge ddr_clk);
        ddr_running = 0;
        request(ALL);
        await_response(OTHER);
        prior_capture_tick = a[0 +: 64];
        prior_ddr_writes = writes[1];
        #1 session_reset_n = 0;
        #1 if ({request_ready, response_valid, got_good, got_bad, got_published, got_distinct, a, b} !== 518'd0)
            $fatal(1, "reset did not scrub the pending and held responses");
        repeat (3) @(negedge ctrl_clk);
        session_reset_n = 1;
        wait (ctrl_reset_n);
        request(OTHER);
        await_response(OTHER);
        if (a[0 +: 64] >= prior_capture_tick || response_valid[1] || !request_ready[1] || ddr_reset_n)
            $fatal(1, "new session inherited old ticks, readiness or a stopped source");
        consume(OTHER);
        ddr_running = 1;
        repeat (12) begin
            @(negedge ctrl_clk);
            if (response_valid !== 3'd0 || writes[1] != prior_ddr_writes)
                $fatal(1, "old DDR request survived the joint reset");
        end
        request(DDR);
        await_response(DDR);
        if (writes[1] != prior_ddr_writes + 1) $fatal(1, "new session reused an old DDR sample");
        consume(DDR);
        $display("PASS cam0_video_stats_session_reset");
        $display("PASS cam0_video_stats_tb");
        $finish;
    end

    initial #10000 $fatal(1, "CAM0 statistics test timeout");
endmodule
