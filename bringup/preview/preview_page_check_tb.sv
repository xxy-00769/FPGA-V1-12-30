`timescale 1ns/1ps

module preview_page_check_tb;
    localparam integer SAMPLES = 11;
    localparam [127:0] TWO_LANES = (128'd1 << (8 * 10)) | (128'd1 << (8 * 6));
    localparam [127:0] ALL_LANES = {16{8'd1}};

    GTP_GRS GRS_INST (.GRS_N(1'b1));
    reg wr_clk = 0, rd_clk = 0;
    always #5 wr_clk = !wr_clk;
    always #7 rd_clk = !rd_clk;

    reg wr_reset_n = 0, rd_reset_n = 0;
    reg wr_sample = 0, wr_start = 0, wr_done = 0, wr_good = 0, wr_aborted = 0;
    reg wr_bars = 0, wr_publish = 0, wr_page = 0;
    reg [15:0] wr_word = 0;
    reg rd_sample = 0, rd_boundary = 0, rd_select = 0, rd_page = 0, rd_held = 0;
    reg [15:0] rd_word = 0;
    wire stats_valid, bars, held, checked, scan_invalid, crc_fault;
    wire [6:0] good_frames, bad_frames;
    wire [127:0] lane_counts;

    preview_page_check #(.SAMPLES(SAMPLES)) dut (
        .wr_clk(wr_clk), .wr_reset_n(wr_reset_n), .wr_sample(wr_sample),
        .wr_start(wr_start), .wr_done(wr_done), .wr_good(wr_good), .wr_aborted(wr_aborted),
        .wr_bars(wr_bars), .wr_publish(wr_publish), .wr_page(wr_page), .wr_word(wr_word),
        .rd_clk(rd_clk), .rd_reset_n(rd_reset_n), .rd_sample(rd_sample),
        .rd_boundary(rd_boundary), .rd_select(rd_select), .rd_page(rd_page),
        .rd_held(rd_held), .rd_word(rd_word), .stats_valid(stats_valid), .bars(bars),
        .held(held), .checked(checked), .scan_invalid(scan_invalid), .crc_fault(crc_fault),
        .good_frames(good_frames), .bad_frames(bad_frames), .lane_counts(lane_counts)
    );

    // Swap the two bytes and every lane differs exactly once, at index 2.
    // The other page differs in all lanes at the final word only.
    function automatic [15:0] data_at(input integer index, input bit other_page);
        reg [7:0] lo;
        begin
            lo = 8'h39 + index * 8'h3d;
            if (index == 0) lo = 8'h00;
            if (index == 1) lo = 8'hff;
            if (other_page && index == SAMPLES - 1) lo = ~lo;
            data_at = {index == 2 ? ~lo : lo, lo};
        end
    endfunction

    task automatic write_frame(
        input bit page, input bit mode, input bit other_page,
        input bit good, input bit aborted, input bit publish, input integer count
    );
        @(negedge wr_clk);
        wr_page = page;
        wr_bars = mode;
        wr_start = 1;
        @(negedge wr_clk);
        wr_start = 0;
        for (integer i = 0; i < count; i++) begin
            wr_sample = 1;
            wr_word = data_at(i, other_page);
            @(negedge wr_clk);
        end
        wr_sample = 0;
        wr_done = 1;
        wr_good = good;
        wr_aborted = aborted;
        wr_publish = publish;
        @(negedge wr_clk);
        wr_done = 0;
        wr_good = 0;
        wr_aborted = 0;
        wr_publish = 0;
    endtask

    task automatic read_scan(
        input bit other_page, input integer count, input bit swap_bytes,
        input [15:0] first_flip, input [15:0] last_flip
    );
        reg [15:0] word;
        @(negedge rd_clk);
        for (integer i = 0; i < count; i++) begin
            word = data_at(i, other_page);
            if (swap_bytes) word = {word[7:0], word[15:8]};
            if (i == 0) word = word ^ first_flip;
            if (i == count - 1) word = word ^ last_flip;
            rd_sample = 1;
            rd_word = word;
            @(negedge rd_clk);
        end
        rd_sample = 0;
    endtask

    task automatic scan_boundary(input bit select_page, input bit page, input bit hold_page);
        @(negedge rd_clk);
        rd_select = select_page;
        rd_page = page;
        rd_held = hold_page;
        rd_boundary = 1;
        @(negedge rd_clk);
        rd_select = 0;
        rd_boundary = 0;
        repeat (2) @(negedge rd_clk);
    endtask

    task automatic expect_stats(
        input string context_name, input bit mode, input bit frozen, input bit invalid,
        input [6:0] good, input [6:0] bad, input [127:0] lanes
    );
        if ({stats_valid, bars, held, scan_invalid, good_frames, bad_frames, lane_counts} !==
            {1'b1, mode, frozen, invalid, good, bad, lanes})
            $fatal(1, "%s: valid=%b mode=%b held=%b invalid=%b G=%0d X=%0d lanes=%032h",
                   context_name, stats_valid, bars, held, scan_invalid,
                   good_frames, bad_frames, lane_counts);
        if (crc_fault !== (|lanes)) $fatal(1, "%s: incorrect CRC fault summary", context_name);
    endtask

    initial begin
        repeat (3) @(negedge wr_clk);
        wr_reset_n = 1;
        @(negedge rd_clk);
        rd_reset_n = 1;
        repeat (2) @(negedge rd_clk);
        if (stats_valid !== 1'b0 || checked !== 1'b0)
            $fatal(1, "Reset exposed statistics for a page that was never published");

        write_frame(1, 0, 0, 1, 0, 1, SAMPLES);
        repeat (3) @(negedge rd_clk);
        scan_boundary(1, 1, 0);
        read_scan(0, SAMPLES, 0, 16'd0, 16'd0);
        scan_boundary(0, 1, 0);
        expect_stats("clean scan", 0, 0, 0, 7'd1, 7'd0, 128'd0);
        if (checked !== 1'b1) $fatal(1, "A complete comparison was not reported");

        // Raw first-byte D2 (T11) is word bit 10; use a different second-byte lane.
        read_scan(0, SAMPLES, 0, 16'h0040, 16'h0400);
        expect_stats("fault scan before boundary", 0, 0, 0, 7'd1, 7'd0, 128'd0);
        scan_boundary(0, 1, 0);
        expect_stats("two distinct DVP lanes", 0, 0, 0, 7'd1, 7'd0, TWO_LANES);

        read_scan(0, SAMPLES - 1, 0, 16'h0001, 16'h0000);
        scan_boundary(0, 1, 0);
        expect_stats("short scan quarantined", 0, 0, 1, 7'd1, 7'd0, TWO_LANES);
        read_scan(0, SAMPLES + 1, 0, 16'h0001, 16'h0000);
        scan_boundary(0, 1, 0);
        expect_stats("long scan quarantined", 0, 0, 1, 7'd1, 7'd0, TWO_LANES);
        $display("PASS preview_page_check full-scan gating and lane order");

        fork
            begin
                write_frame(0, 0, 1, 0, 1, 0, 2);
                write_frame(0, 0, 1, 0, 0, 0, 3);
                write_frame(0, 0, 1, 1, 0, 1, SAMPLES);
            end
            begin
                read_scan(0, SAMPLES, 1, 16'd0, 16'd0);
                scan_boundary(0, 1, 1);
                expect_stats("held old page, all lanes swapped", 0, 1, 1, 7'd1, 7'd0,
                             TWO_LANES + ALL_LANES);
            end
        join

        read_scan(0, SAMPLES, 0, 16'd0, 16'd0);
        scan_boundary(1, 0, 0);
        read_scan(1, SAMPLES, 0, 16'd0, 16'd0);
        scan_boundary(0, 0, 0);
        expect_stats("ownership handoff", 0, 0, 1, 7'd2, 7'd1, TWO_LANES + ALL_LANES);
        $display("PASS preview_page_check independent pages, freeze and frame verdicts");

        write_frame(1, 1, 0, 1, 0, 1, SAMPLES);
        read_scan(1, SAMPLES, 0, 16'd0, 16'd0);
        scan_boundary(1, 1, 0);
        read_scan(0, SAMPLES, 0, 16'd0, 16'd0);
        scan_boundary(0, 1, 0);
        expect_stats("new mode", 1, 0, 0, 7'd1, 7'd0, 128'd0);

        repeat (257) begin
            read_scan(0, SAMPLES, 0, 16'd0, 16'h0400);
            scan_boundary(0, 1, 0);
        end
        expect_stats("lane count saturates", 1, 0, 0, 7'd1, 7'd0, 128'd255 << (8 * 10));
        $display("PASS preview_page_check mode reset and lane count saturation");
        $display("PASS preview_page_check_tb");
        $finish;
    end

    initial #1000000 $fatal(1, "Preview page check timeout");
endmodule
