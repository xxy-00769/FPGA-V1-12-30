`timescale 1ns/1ps

module frame_burst_case #(
    parameter integer FRAME_BEATS = 32,
    parameter [3:0] ID = 0,
    parameter integer FULL_RASTER = 0
) (output reg done = 0);
    reg clk = 0;
    always #5 clk = ~clk;

    reg reset_n = 0, link_ready = 1, abort = 0, start_valid = 0, result_ready = 0;
    reg beat_valid = 0, beat_last = 0, allow_cmd = 1, allow_aw = 1, wrong_id = 0;
    reg [27:0] base = 0, beat_index = 0;
    reg [255:0] beat_data = 0;
    wire start_ready, beat_ready, frame_result, needs_fence, fault;
    wire [1:0] frame_status;
    wire cmd_valid, cmd_ready, wr_valid, wr_ready, tx_cancel, tx_valid, tx_ready, tx_write;
    wire [27:0] cmd_addr, awaddr;
    wire [3:0] cmd_len, cmd_id, tx_id, awid, awlen;
    wire [1:0] tx_status;
    wire [2:0] tx_fault;
    wire awvalid;
    wire [255:0] wr_data, wdata;
    wire [31:0] wr_strb, wstrb;
    integer cycles = 0, staged = 0, issued = 0, written = 0;
    reg held_aw = 0, w_active = 0;
    reg [27:0] held_addr;
    reg [3:0] w_index = 0;
    wire awready = link_ready && allow_aw && !w_active && cycles % 5 < 2;
    wire wready = link_ready && w_active && cycles % 7 < 4;

    frame_burst_writer #(.FRAME_BEATS(FRAME_BEATS), .CLIENT_ID(ID)) writer (
        .clk(clk), .reset_n(reset_n), .link_ready(link_ready), .abort(abort),
        .start_valid(start_valid), .start_ready(start_ready), .start_native_base(base),
        .beat_valid(beat_valid), .beat_ready(beat_ready), .beat_data(beat_data),
        .beat_index(beat_index), .beat_last(beat_last),
        .cmd_valid(cmd_valid), .cmd_ready(cmd_ready && allow_cmd),
        .cmd_addr(cmd_addr), .cmd_len(cmd_len), .cmd_id(cmd_id),
        .wr_valid(wr_valid), .wr_ready(wr_ready), .wr_data(wr_data), .wr_strb(wr_strb),
        .txn_cancel(tx_cancel), .txn_result_valid(tx_valid), .txn_result_ready(tx_ready),
        .txn_result_status(tx_status), .txn_result_id(tx_id), .txn_result_write(tx_write),
        .txn_fault(|tx_fault), .frame_result_valid(frame_result), .frame_result_ready(result_ready),
        .frame_result_status(frame_status), .frame_needs_fence(needs_fence), .fault(fault)
    );
    ddr_native_burst transport (
        .clk(clk), .reset_n(reset_n), .link_ready(link_ready), .cancel(tx_cancel),
        .cmd_valid(cmd_valid && allow_cmd), .cmd_ready(cmd_ready), .cmd_write(1'b1),
        .cmd_addr(cmd_addr), .cmd_len(cmd_len), .cmd_id(cmd_id),
        .wr_valid(wr_valid), .wr_ready(wr_ready), .wr_data(wr_data), .wr_strb(wr_strb),
        .rd_valid(), .rd_ready(1'b0), .rd_data(), .rd_last(),
        .result_valid(tx_valid), .result_ready(tx_ready), .result_status(tx_status),
        .result_id(tx_id), .result_write(tx_write), .fault_code(tx_fault),
        .axi_awaddr(awaddr), .axi_awlen(awlen), .axi_awuser_id(awid),
        .axi_awvalid(awvalid), .axi_awready(awready),
        .axi_wdata(wdata), .axi_wstrb(wstrb), .axi_wready(wready),
        .axi_wusero_id(wrong_id ? (ID ^ 4'b0001) : ID), .axi_wusero_last(&w_index),
        .axi_araddr(), .axi_arlen(), .axi_aruser_id(), .axi_arvalid(), .axi_arready(1'b0),
        .axi_rdata(256'd0), .axi_rid(4'd0), .axi_rlast(1'b0), .axi_rvalid(1'b0)
    );

    function [255:0] pattern(input integer n);
        integer lane;
        begin
            for (lane = 0; lane < 8; lane = lane + 1)
                pattern[lane*32 +: 32] = n * 133 + lane * 11711 + ID * 271;
        end
    endfunction

    task check(input bit correct, input string why);
        if (!correct) $fatal(1, "writer %0d: %s at %t", ID, why, $time);
    endtask

    task tick;
        @(negedge clk);
    endtask

    task start(input [27:0] address);
        base = address;
        start_valid = 1;
        #1;
        check(start_ready, "frame start denied");
        tick;
        start_valid = 0;
    endtask

    task send(input integer n, input [27:0] tag, input bit last);
        beat_data = pattern(n);
        beat_index = tag;
        beat_last = last;
        beat_valid = 1;
        @(posedge clk);
        while (!beat_ready) @(posedge clk);
        tick;
        beat_valid = 0;
    endtask

    task expect_result(input [1:0] status, input bit fence, input integer writes);
        while (!frame_result) tick;
        check(frame_status === status && needs_fence === fence && written == writes,
              "wrong result, write count or fence obligation");
        repeat (3) begin
            tick;
            check(frame_result && !start_ready && frame_status === status &&
                  needs_fence === fence && written == writes, "held report changed");
        end
        result_ready = 1;
        tick;
        result_ready = 0;
        check(!frame_result && start_ready, "result was not consumed");
    endtask

    task restart;
        reset_n = 0;
        abort = 0;
        wrong_id = 0;
        tick;
        link_ready = 1;
        reset_n = 1;
        tick;
    endtask

    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (!reset_n) begin
            staged <= 0;
            issued <= 0;
            written <= 0;
            held_aw <= 0;
            w_active <= 0;
            w_index <= 0;
        end else if (link_ready && !fault) begin
            if (start_valid && start_ready) begin
                staged <= 0;
                issued <= 0;
                written <= 0;
            end
            if (beat_valid && beat_ready) staged <= staged + 1;
            if (cmd_valid) begin
                check(staged >= written + 16, "command offered before staging all beats");
                check(cmd_len === 15 && cmd_id === ID, "command identity or length");
            end
            if (held_aw)
                check(awvalid && awaddr === held_addr, "AW withdrawn or changed before handshake");
            held_aw <= awvalid && !awready;
            held_addr <= awaddr;
            if (awvalid && awready) begin
                check(awaddr == base + 128 * issued && awid === ID && awlen === 15 &&
                      awaddr[6:0] === 0 && awaddr[9:0] <= 10'd896,
                      "native address sequence or constraint");
                issued <= issued + 1;
                w_index <= 0;
                w_active <= 1;
            end
            if (wready) begin
                check(wdata === pattern(written) && wstrb === 32'hffffffff,
                      "native data order or byte enable");
                written <= written + 1;
                w_index <= w_index + 1'b1;
                if (&w_index) w_active <= 0;
            end
        end else
            held_aw <= 0;
    end

    integer n;
    initial begin
        restart;
        if (FULL_RASTER) begin
            start(28'h0080380);
            for (n = 0; n < FRAME_BEATS; n = n + 1) send(n, n, n == FRAME_BEATS-1);
            expect_result(0, 1, FRAME_BEATS);
            check(issued == 3600, "720p burst count");
            $display("PASS writer_full_720p_transfer");
        end else begin
            start(28'h0000381);
            expect_result(3, 0, 0);
            start(28'hfffff80);
            expect_result(3, 0, 0);
            start(28'hfffff00);
            for (n = 0; n < FRAME_BEATS; n = n + 1) send(n, n, n == FRAME_BEATS-1);
            expect_result(0, 1, FRAME_BEATS);
            check(issued == 2, "exact address limit rejected");
            $display("PASS writer_address_and_extent");

            start(28'h0000380);
            send(0, 0, 0);
            abort = 1;
            tick;
            abort = 0;
            expect_result(1, 0, 0);
            allow_cmd = 0;
            start(28'h0000380);
            for (n = 0; n < 16; n = n + 1) send(n, n, 0);
            repeat (3) begin
                tick;
                check(cmd_valid && !awvalid && cmd_addr === 28'h0000380, "blocked command not held");
            end
            abort = 1;
            tick;
            abort = 0;
            allow_cmd = 1;
            expect_result(1, 0, 0);
            $display("PASS writer_local_cancel");

            start(28'h0000380);
            for (n = 0; n < 16; n = n + 1) send(n, n, 0);
            while (!wr_valid) tick;
            tick;
            abort = 1;
            tick;
            abort = 0;
            expect_result(1, 1, 0);
            allow_aw = 0;
            start(28'h0000380);
            for (n = 0; n < 16; n = n + 1) send(n, n, 0);
            while (!awvalid) tick;
            abort = 1;
            tick;
            abort = 0;
            repeat (3) begin
                tick;
                check(awvalid && !frame_result && tx_cancel, "cancel did not wait for accepted write");
            end
            allow_aw = 1;
            expect_result(1, 1, 16);
            check(issued == 1, "cancel emitted an extra burst");
            $display("PASS writer_native_cancel_drain");

            start(28'h0000380);
            send(0, 0, 1);
            expect_result(2, 0, 0);
            start(28'h0000380);
            for (n = 0; n < 16; n = n + 1) send(n, n, 0);
            send(16, 17, 0);
            expect_result(2, 1, 16);
            check(issued == 1, "malformed next burst reached native port");
            $display("PASS writer_bad_beat");

            allow_aw = 0;
            start(28'h0000380);
            for (n = 0; n < 16; n = n + 1) send(n, n, 0);
            while (!awvalid) tick;
            link_ready = 0;
            tick;
            link_ready = 1;
            allow_aw = 1;
            repeat (3) begin
                tick;
                check(fault && !frame_result && !start_ready && needs_fence, "link-loss released ownership");
            end
            restart;
            wrong_id = 1;
            start(28'h0000380);
            for (n = 0; n < 16; n = n + 1) send(n, n, 0);
            while (!fault) tick;
            check(tx_fault === 3 && !frame_result && !start_ready && needs_fence,
                  "transport fault claimed a safe disposition");
            restart;
            check(!fault && start_ready && !frame_result, "coordinated reset did not clear fault");
            $display("PASS writer_fault_quarantine");
        end
        done = 1;
    end
endmodule

module frame_burst_writer_tb;
    wire short_done, full_done;
    frame_burst_case #(.ID(4'd1)) short_test (.done(short_done));
    frame_burst_case #(.ID(4'd0), .FRAME_BEATS(57600), .FULL_RASTER(1)) full_test (.done(full_done));

    initial begin
        wait (short_done && full_done);
        $display("PASS frame_burst_writer_tb");
        $finish;
    end
    initial begin
        #4000000;
        $fatal(1, "frame burst writer timeout");
    end
endmodule
