`timescale 1ns/1ps

module iq_read_line_owner_tb;
    localparam int LIVE = 0, QUEUE = 1, BAD_ID = 2, BAD_LAST = 3;
    localparam int INSTANCES = 4, BURSTS = 5, BEATS = 16;
    localparam logic [27:0] PAGE_0 = 28'h0000000, PAGE_1 = 28'h0400000;

    logic clk = 0;
    always #5 clk = !clk;

    logic read_enable [INSTANCES], frame_start [INSTANCES], line_request [INSTANCES];
    logic arready [INSTANCES], rvalid [INSTANCES], rlast [INSTANCES];
    logic [3:0] rid [INSTANCES];
    wire arvalid [INSTANCES], ram_wr_en [INSTANCES], line_accept [INSTANCES];
    wire line_done [INSTANCES], protocol_fault [INSTANCES], queue_overrun [INSTANCES];
    wire [27:0] araddr [INSTANCES], line_addr [INSTANCES];
    wire [8:0] ram_wr_addr [INSTANCES];

    integer lines [INSTANCES], bursts [INSTANCES], writes [INSTANCES], done [INSTANCES];
    logic [27:0] last_line_addr [INSTANCES];

    for (genvar i = 0; i < INSTANCES; i++) begin : g_owner
        iq_read_line_owner dut (
            .clk(clk), .read_enable(read_enable[i]), .frame_start(frame_start[i]),
            .line_request(line_request[i]),
            .axi_arready(arready[i]), .axi_arvalid(arvalid[i]), .axi_araddr(araddr[i]),
            .axi_rvalid(rvalid[i]), .axi_rlast(rlast[i]), .axi_rid(rid[i]),
            .ram_wr_addr(ram_wr_addr[i]), .ram_wr_en(ram_wr_en[i]),
            .line_accept(line_accept[i]), .line_addr(line_addr[i]), .line_done(line_done[i]),
            .protocol_fault(protocol_fault[i]), .queue_overrun(queue_overrun[i])
        );
    end

    always @(posedge clk) begin
        for (int i = 0; i < INSTANCES; i++) begin
            if (line_accept[i]) begin
                lines[i]++;
                last_line_addr[i] = line_addr[i];
            end
            if (arvalid[i] && arready[i]) bursts[i]++;
            if (line_done[i]) done[i]++;
            if (ram_wr_en[i]) begin
                if (!rvalid[i]) $fatal(1, "instance %0d wrote RAM without RVALID", i);
                writes[i]++;
            end
        end
    end

    task automatic new_frame(input int i);
        @(negedge clk);
        read_enable[i] = 1;
        frame_start[i] = 1;
        @(posedge clk); #1;
        frame_start[i] = 0;
    endtask

    task automatic request_line(input int i);
        @(negedge clk);
        line_request[i] = 1;
        @(posedge clk); #1;
        line_request[i] = 0;
    endtask

    task automatic wait_line(input int i, count, input logic [27:0] addr);
        for (int cycle = 0; cycle < 32 && lines[i] < count; cycle++) begin
            @(posedge clk); #1;
        end
        if (lines[i] != count || last_line_addr[i] !== addr)
            $fatal(1, "instance %0d line accept: count=%0d/%0d addr=%h/%h",
                   i, lines[i], count, last_line_addr[i], addr);
    endtask

    task automatic check_ar(input int i, input logic [27:0] addr);
        if (arvalid[i] !== 1'b1 || araddr[i] !== addr)
            $fatal(1, "instance %0d AR valid=%b addr=%h expected=%h",
                   i, arvalid[i], araddr[i], addr);
    endtask

    task automatic wait_ar(input int i, input logic [27:0] addr);
        for (int cycle = 0; cycle < 32; cycle++) begin
            @(negedge clk);
            if (arvalid[i] === 1'b1) break;
        end
        check_ar(i, addr);
    endtask

    task automatic accept_ar(input int i, input logic [27:0] addr, input int stall = 0);
        wait_ar(i, addr);
        repeat (stall) begin
            @(posedge clk);
            check_ar(i, addr);
            @(negedge clk);
        end
        arready[i] = 1;
        @(posedge clk);
        check_ar(i, addr);
        #1 arready[i] = 0;
    endtask

    // Sample the actual RAM port before the clocked pointers advance.
    task automatic return_beat(input int i, input bit last, input bit expect_write,
                               input int ram_addr, input bit expect_done = 0,
                               input bit vs = 0, input bit request = 0,
                               input logic [3:0] id = 0);
        @(negedge clk);
        rvalid[i] = 1;
        rlast[i] = last;
        rid[i] = id;
        frame_start[i] = vs;
        line_request[i] = request;
        @(posedge clk);
        if (ram_wr_en[i] !== expect_write ||
            (expect_write && ram_wr_addr[i] !== ram_addr[8:0]))
            $fatal(1, "instance %0d return: write=%b/%b addr=%0d/%0d last=%b id=%0d",
                   i, ram_wr_en[i], expect_write, ram_wr_addr[i], ram_addr[8:0], last, id);
        #1;
        if (line_done[i] !== expect_done)
            $fatal(1, "instance %0d unexpected line_done=%b expected=%b", i, line_done[i], expect_done);
        rvalid[i] = 0;
        rlast[i] = 0;
        rid[i] = 0;
        frame_start[i] = 0;
        line_request[i] = 0;
    endtask

    task automatic good_line(input int i, input logic [27:0] addr, input int row,
                             input bit request_on_tail = 0);
        for (int b = 0; b < BURSTS; b++) begin
            accept_ar(i, addr + b * 128);
            for (int p = 0; p < BEATS; p++)
                return_beat(i, p == 15, 1, row * 80 + b * BEATS + p,
                            b == 4 && p == 15, 0, request_on_tail && b == 4 && p == 15);
        end
    endtask

    task automatic test_live;
        new_frame(LIVE);
        request_line(LIVE);
        wait_line(LIVE, 1, PAGE_1);
        for (int b = 0; b < BURSTS; b++) begin
            accept_ar(LIVE, PAGE_1 + b * 128, b == 0 ? 4 : 0);
            for (int p = 0; p < BEATS - (b == 4); p++)
                return_beat(LIVE, p == 15, 1, b * BEATS + p);
        end
        $display("PASS read line owner AR backpressure");

        request_line(LIVE);
        repeat (6) begin
            @(negedge clk);
            if (lines[LIVE] != 1 || arvalid[LIVE] !== 0 ||
                writes[LIVE] != 79 || line_done[LIVE] !== 0)
                $fatal(1, "next request displaced the outstanding 80th beat");
        end
        return_beat(LIVE, 1, 1, 79, 1);
        wait_line(LIVE, 2, PAGE_1 + 640);
        good_line(LIVE, PAGE_1 + 640, 1, 1);
        wait_line(LIVE, 3, PAGE_1 + 1280);
        good_line(LIVE, PAGE_1 + 1280, 2);
        for (int row = 3; row <= 6; row++) begin
            request_line(LIVE);
            wait_line(LIVE, row + 1, PAGE_1 + row * 640);
            good_line(LIVE, PAGE_1 + row * 640, row);
        end
        $display("PASS read line owner late beat 80, simultaneous request, and RAM wrap");

        request_line(LIVE);
        wait_line(LIVE, 8, PAGE_1 + 7 * 640);
        accept_ar(LIVE, PAGE_1 + 7 * 640);
        return_beat(LIVE, 0, 1, 7 * 80);
        return_beat(LIVE, 0, 1, 7 * 80 + 1);
        return_beat(LIVE, 0, 0, 0, 0, 1);
        return_beat(LIVE, 0, 0, 0, 0, 0, 1);
        for (int p = 4; p < BEATS - 1; p++) return_beat(LIVE, 0, 0, 0);
        if (lines[LIVE] != 8 || arvalid[LIVE] !== 0)
            $fatal(1, "new frame issued before the invalidated burst drained");
        return_beat(LIVE, 1, 0, 0);
        wait_line(LIVE, 9, PAGE_0);
        good_line(LIVE, PAGE_0, 0);
        $display("PASS read line owner VS invalidates old return and restarts at row zero");

        request_line(LIVE);
        wait_line(LIVE, 10, PAGE_0 + 640);
        wait_ar(LIVE, PAGE_0 + 640);
        read_enable[LIVE] = 0;
        repeat (3) begin
            @(posedge clk); #1;
            check_ar(LIVE, PAGE_0 + 640);
        end
        accept_ar(LIVE, PAGE_0 + 640);
        for (int p = 0; p < 4; p++) return_beat(LIVE, 0, 0, 0);
        new_frame(LIVE);
        request_line(LIVE);
        for (int p = 4; p < BEATS - 1; p++) return_beat(LIVE, 0, 0, 0);
        if (lines[LIVE] != 10 || arvalid[LIVE] !== 0)
            $fatal(1, "STOP/START reused an undrained owner");
        return_beat(LIVE, 1, 0, 0);
        wait_line(LIVE, 11, PAGE_1);
        good_line(LIVE, PAGE_1, 0);
        repeat (2) @(negedge clk);
        if (done[LIVE] != 9 || writes[LIVE] != 722 || bursts[LIVE] != 47 ||
            protocol_fault[LIVE] !== 0 || queue_overrun[LIVE] !== 0)
            $fatal(1, "live totals: done=%0d writes=%0d bursts=%0d fault=%b overflow=%b",
                   done[LIVE], writes[LIVE], bursts[LIVE], protocol_fault[LIVE], queue_overrun[LIVE]);
        $display("PASS read line owner STOP preserves advertised AR and drains old return");
    endtask

    task automatic test_queue;
        new_frame(QUEUE);
        request_line(QUEUE);
        wait_line(QUEUE, 1, PAGE_1);
        wait_ar(QUEUE, PAGE_1);
        request_line(QUEUE);
        if (queue_overrun[QUEUE] !== 0) $fatal(1, "first waiting line should fit");
        request_line(QUEUE);
        if (queue_overrun[QUEUE] !== 1 || lines[QUEUE] != 1)
            $fatal(1, "a second waiting line did not report queue overrun");
        good_line(QUEUE, PAGE_1, 0);
        wait_line(QUEUE, 2, PAGE_1 + 640);
        request_line(QUEUE);
        good_line(QUEUE, PAGE_1 + 640, 1);
        wait_line(QUEUE, 3, PAGE_1 + 1920);
        good_line(QUEUE, PAGE_1 + 1920, 3);
        repeat (2) @(negedge clk);
        if (writes[QUEUE] != 240 || done[QUEUE] != 3 || bursts[QUEUE] != 15 ||
            protocol_fault[QUEUE] !== 0)
            $fatal(1, "queue overrun shifted, fabricated or damaged a line");
        $display("PASS read line owner one-entry queue overrun");
    endtask

    task automatic test_bad_response(input int i, input bit last, input logic [3:0] id);
        new_frame(i);
        request_line(i);
        wait_line(i, 1, PAGE_1);
        accept_ar(i, PAGE_1);
        return_beat(i, last, 0, 0, 0, 0, 0, id);
        if (protocol_fault[i] !== 1)
            $fatal(1, "instance %0d did not flag bad RID or unexpected RLAST", i);
        new_frame(i);
        request_line(i);
        repeat (4) @(negedge clk);
        if (protocol_fault[i] !== 1 || arvalid[i] !== 0 || lines[i] != 1 ||
            writes[i] != 0 || done[i] != 0)
            $fatal(1, "instance %0d reused the poisoned owner", i);
        $display("PASS read line owner sticky protocol fault: bad RID=%0d early RLAST=%b", id, last);
    endtask

    initial begin
        for (int i = 0; i < INSTANCES; i++) begin
            read_enable[i] = 0;
            frame_start[i] = 0;
            line_request[i] = 0;
            arready[i] = 0;
            rvalid[i] = 0;
            rlast[i] = 0;
            rid[i] = 0;
            lines[i] = 0;
            bursts[i] = 0;
            writes[i] = 0;
            done[i] = 0;
            last_line_addr[i] = 0;
        end
        test_live();
        test_queue();
        test_bad_response(BAD_ID, 0, 4'd3);
        test_bad_response(BAD_LAST, 1, 4'd0);
        $display("PASS iq_read_line_owner_tb");
        $finish;
    end

    initial #50000 $fatal(1, "iq_read_line_owner_tb timeout");
endmodule
