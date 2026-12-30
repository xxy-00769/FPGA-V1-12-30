`timescale 1ns/1ps

module ddr_burst_arbiter_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset_n = 0, allow_offer = 1, allow_aw = 1, inject_id = 0;
    reg [1:0] frame_start = 0, frame_abort = 0, beat_valid = 0, beat_last = 0;
    wire [1:0] release_frame;
    reg [27:0] beat_index [0:1];
    reg [255:0] beat_data [0:1];
    wire [1:0] start_ready, beat_ready, frame_result, needs_fence, writer_fault;
    wire [1:0] frame_status [0:1];
    reg service_cmd = 0, service_cancel = 0, service_data_ready = 0, service_result_ready = 0;
    wire [2:0] c_cancel, c_cmd_valid, c_cmd_ready, c_cmd_write, c_wr_valid, c_wr_ready;
    wire [2:0] c_rd_valid, c_result_valid;
    wire [83:0] c_cmd_addr;
    wire [11:0] c_cmd_len, c_cmd_id;
    wire [767:0] c_wr_data;
    wire [95:0] c_wr_strb;
    wire [255:0] c_rd_data;
    wire c_rd_last;
    wire [1:0] c_result_status;
    wire [3:0] c_result_id;
    wire c_result_write;

    wire n_cancel, n_cmd_valid, n_cmd_ready, n_cmd_write, n_wr_valid, n_wr_ready;
    wire [27:0] n_cmd_addr;
    wire [3:0] n_cmd_len, n_cmd_id;
    wire [255:0] n_wr_data, n_rd_data;
    wire [31:0] n_wr_strb;
    wire n_rd_valid, n_rd_ready, n_rd_last, n_result_valid, n_result_ready, n_result_write;
    wire [1:0] n_result_status;
    wire [3:0] n_result_id;
    wire [2:0] n_fault;
    wire fault;

    wire [27:0] awaddr, araddr;
    wire [3:0] awid, awlen, arid, arlen;
    wire awvalid, arvalid;
    wire [255:0] wdata;
    wire [31:0] wstrb;
    reg [3:0] w_id = 0, w_index = 0, r_index = 0;
    reg w_active = 0, r_active = 0;
    integer cycles = 0, command_count = 0;
    integer writes [0:1], write_addrs [0:1];
    reg check_fairness = 0;
    wire awready = allow_aw && !w_active && cycles % 4 == 0;
    wire wready = w_active && cycles % 3 != 0;
    wire arready = !r_active && cycles % 5 == 0;
    wire rvalid = r_active && cycles % 4 != 0;
    wire [255:0] scripted_read = {8{28'h42b597f, r_index}};

    function [27:0] base(input integer ch);
        base = ch == 0 ? 28'h0000380 : 28'h0020400;
    endfunction
    function [255:0] payload(input integer ch, input integer n);
        payload = {8{32'h930ace53 ^ (32'h01000200 * ch) ^ (32'h123451 * n)}};
    endfunction

    genvar i;
    generate for (i = 0; i < 2; i = i + 1) begin : writer
        localparam [3:0] ID = i;
        frame_burst_writer #(.FRAME_BEATS(32), .CLIENT_ID(ID)) client (
            .clk(clk), .reset_n(reset_n), .link_ready(1'b1), .abort(frame_abort[i]),
            .start_valid(frame_start[i]), .start_ready(start_ready[i]), .start_native_base(base(i)),
            .beat_valid(beat_valid[i]), .beat_ready(beat_ready[i]), .beat_data(beat_data[i]),
            .beat_index(beat_index[i]), .beat_last(beat_last[i]),
            .cmd_valid(c_cmd_valid[i]), .cmd_ready(c_cmd_ready[i]),
            .cmd_addr(c_cmd_addr[i*28 +: 28]), .cmd_len(c_cmd_len[i*4 +: 4]), .cmd_id(c_cmd_id[i*4 +: 4]),
            .wr_valid(c_wr_valid[i]), .wr_ready(c_wr_ready[i]),
            .wr_data(c_wr_data[i*256 +: 256]), .wr_strb(c_wr_strb[i*32 +: 32]),
            .txn_cancel(c_cancel[i]), .txn_result_valid(c_result_valid[i]),
            .txn_result_ready(release_frame[i]), .txn_result_status(c_result_status),
            .txn_result_id(c_result_id), .txn_result_write(c_result_write), .txn_fault(fault),
            .frame_result_valid(frame_result[i]), .frame_result_ready(1'b0),
            .frame_result_status(frame_status[i]), .frame_needs_fence(needs_fence[i]), .fault(writer_fault[i])
        );
    end endgenerate
    assign c_cmd_write = 3'b011;
    assign c_cmd_valid[2] = service_cmd;
    assign c_cancel[2] = service_cancel;
    assign c_cmd_addr[83:56] = 28'h0030400;
    assign c_cmd_id[11:8] = 4'd2;
    assign c_cmd_len[11:8] = 4'd3;
    assign c_wr_valid[2] = 1'b0;
    assign c_wr_data[767:512] = 256'd0;
    assign c_wr_strb[95:64] = 32'd0;

    ddr_burst_arbiter arbiter (
        .clk(clk), .reset_n(reset_n), .link_ready(1'b1), .client_cancel(c_cancel),
        .client_cmd_valid(c_cmd_valid), .client_cmd_ready(c_cmd_ready), .client_cmd_write(c_cmd_write),
        .client_cmd_addr(c_cmd_addr), .client_cmd_len(c_cmd_len), .client_cmd_id(c_cmd_id),
        .client_wr_valid(c_wr_valid), .client_wr_ready(c_wr_ready),
        .client_wr_data(c_wr_data), .client_wr_strb(c_wr_strb),
        .client_rd_valid(c_rd_valid), .client_rd_ready({service_data_ready, 2'b00}),
        .client_rd_data(c_rd_data), .client_rd_last(c_rd_last),
        .client_result_valid(c_result_valid), .client_result_ready({service_result_ready, release_frame}),
        .client_result_status(c_result_status), .client_result_id(c_result_id),
        .client_result_write(c_result_write),
        .native_cancel(n_cancel), .native_cmd_valid(n_cmd_valid),
        .native_cmd_ready(n_cmd_ready && allow_offer), .native_cmd_write(n_cmd_write),
        .native_cmd_addr(n_cmd_addr), .native_cmd_len(n_cmd_len), .native_cmd_id(n_cmd_id),
        .native_wr_valid(n_wr_valid), .native_wr_ready(n_wr_ready),
        .native_wr_data(n_wr_data), .native_wr_strb(n_wr_strb),
        .native_rd_valid(n_rd_valid), .native_rd_ready(n_rd_ready),
        .native_rd_data(n_rd_data), .native_rd_last(n_rd_last),
        .native_result_valid(n_result_valid), .native_result_ready(n_result_ready),
        .native_result_status(n_result_status), .native_result_id(n_result_id),
        .native_result_write(n_result_write), .native_fault(|n_fault), .fault(fault)
    );
    ddr_native_burst transport (
        .clk(clk), .reset_n(reset_n), .link_ready(1'b1), .cancel(n_cancel),
        .cmd_valid(n_cmd_valid && allow_offer), .cmd_ready(n_cmd_ready),
        .cmd_write(n_cmd_write), .cmd_addr(n_cmd_addr), .cmd_len(n_cmd_len), .cmd_id(n_cmd_id),
        .wr_valid(n_wr_valid), .wr_ready(n_wr_ready), .wr_data(n_wr_data), .wr_strb(n_wr_strb),
        .rd_valid(n_rd_valid), .rd_ready(n_rd_ready), .rd_data(n_rd_data), .rd_last(n_rd_last),
        .result_valid(n_result_valid), .result_ready(n_result_ready), .result_status(n_result_status),
        .result_id(n_result_id), .result_write(n_result_write), .fault_code(n_fault),
        .axi_awaddr(awaddr), .axi_awlen(awlen), .axi_awuser_id(awid), .axi_awvalid(awvalid), .axi_awready(awready),
        .axi_wdata(wdata), .axi_wstrb(wstrb), .axi_wready(wready),
        .axi_wusero_id(inject_id ? (w_id ^ 4'b0001) : w_id), .axi_wusero_last(&w_index),
        .axi_araddr(araddr), .axi_arlen(arlen), .axi_aruser_id(arid), .axi_arvalid(arvalid), .axi_arready(arready),
        .axi_rdata(scripted_read), .axi_rid(4'd2), .axi_rlast(r_index == 3), .axi_rvalid(rvalid)
    );

    task check(input bit valid, input string message);
        if (!valid) $fatal(1, "%s at %t", message, $time);
    endtask
    task tick;
        @(negedge clk);
    endtask
    task restart;
        reset_n = 0;
        allow_offer = 1;
        allow_aw = 1;
        service_cmd = 0;
        service_data_ready = 0;
        service_result_ready = 0;
        service_cancel = 0;
        inject_id = 0;
        tick;
        reset_n = 1;
        tick;
    endtask
    task start_frames(input [1:0] mask);
        check((start_ready & mask) === mask, "cannot start expected writers");
        frame_start = mask;
        tick;
        frame_start = 0;
    endtask
    task feed(input [1:0] mask, input integer first, input integer last);
        integer n;
        reg [1:0] waiting;
        for (n = first; n <= last; n = n + 1) begin
            beat_index[0] = n;
            beat_index[1] = n;
            beat_data[0] = payload(0, n);
            beat_data[1] = payload(1, n);
            beat_last = {2{n == 31}};
            waiting = mask;
            beat_valid = waiting;
            while (|waiting) begin
                @(posedge clk);
                waiting = waiting & ~beat_ready;
                tick;
                beat_valid = waiting;
            end
        end
    endtask
    task serve_read;
        integer n, old_count;
        @(posedge clk);
        while (!c_cmd_ready[2]) @(posedge clk);
        tick;
        service_cmd = 0;
        while (!c_rd_valid[2]) tick;
        repeat (4) begin
            tick;
            check(c_rd_valid === 3'b100 && c_rd_data === {8{28'h42b597f, 4'd0}} &&
                  !c_rd_last && c_cmd_ready === 0, "read backpressure not held by owner");
        end
        service_data_ready = 1;
        for (n = 0; n < 4; n = n + 1) begin
            @(posedge clk);
            while (!c_rd_valid[2]) @(posedge clk);
            check(c_rd_data === {8{28'h42b597f, n[3:0]}} && c_rd_last === (n == 3),
                  "read data or last routed incorrectly");
            tick;
        end
        service_data_ready = 0;
        while (!c_result_valid[2]) tick;
        old_count = command_count;
        repeat (4) begin
            tick;
            check(c_result_valid === 3'b100 && c_result_id === 2 &&
                  !c_result_write && c_result_status === 0 && command_count == old_count,
                  "read result not locked until handshake");
        end
        service_result_ready = 1;
        tick;
        service_result_ready = 0;
    endtask

    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (!reset_n) begin
            command_count <= 0;
            writes[0] <= 0;
            writes[1] <= 0;
            write_addrs[0] <= 0;
            write_addrs[1] <= 0;
            w_active <= 0;
            r_active <= 0;
            w_id <= 0;
            w_index <= 0;
            r_index <= 0;
        end else if (!fault) begin
            check(c_rd_valid[1:0] === 0 && !c_wr_ready[2] &&
                  ((c_result_valid & (c_result_valid - 1'b1)) == 0), "output reached multiple or wrong clients");
            if (n_cmd_valid && n_cmd_ready && allow_offer) begin
                if (check_fairness && command_count < 3)
                    check(n_cmd_id == command_count, "round robin across three ready clients");
                check(c_cmd_ready === (3'b001 << n_cmd_id), "command accept not one-hot");
                command_count <= command_count + 1;
            end
            if (awvalid && awready) begin
                check(awid < 2 && awlen === 15 &&
                      awaddr == base(awid) + 128 * write_addrs[awid], "write address crossed clients");
                w_id <= awid;
                w_active <= 1;
                w_index <= 0;
                write_addrs[awid] <= write_addrs[awid] + 1;
            end
            if (wready) begin
                check(wdata === payload(w_id, writes[w_id]) && wstrb === 32'hffffffff,
                      "write data crossed clients");
                writes[w_id] <= writes[w_id] + 1;
                w_index <= w_index + 1'b1;
                if (&w_index) w_active <= 0;
            end
            if (arvalid && arready) begin
                check(arid === 2 && arlen === 3 && araddr === 28'h0030400 && !w_active,
                      "read address crossed clients");
                r_active <= 1;
                r_index <= 0;
            end
            if (rvalid) begin
                r_index <= r_index + 1'b1;
                if (r_index == 3) r_active <= 0;
            end
        end
    end

    initial begin
        restart;
        check_fairness = 1;
        start_frames(2'b11);
        feed(2'b11, 0, 15);
        service_cmd = 1;
        fork
            feed(2'b11, 16, 31);
            serve_read;
        join
        while (frame_result !== 2'b11) tick;
        check(frame_status[0] === 0 && frame_status[1] === 0 && needs_fence === 2'b11 &&
              writes[0] == 32 && writes[1] == 32 && command_count == 5, "dual-frame transfer count");
        $display("PASS arbiter_dual_write_and_read");

        check_fairness = 0;
        restart;
        allow_offer = 0;
        service_cmd = 1;
        while (!n_cmd_valid) tick;
        start_frames(2'b10);
        feed(2'b10, 0, 15);
        check(n_cmd_valid && n_cmd_id === 2 && command_count == 0, "pending offer was replaced");
        service_cancel = 1;
        tick;
        check(command_count == 0 && !n_cancel, "unaccepted cancel reached native port");
        service_cmd = 0;
        service_cancel = 0;
        allow_offer = 1;
        feed(2'b10, 16, 31);
        while (!frame_result[1]) tick;
        check(frame_status[1] === 0 && writes[1] == 32 && command_count == 2, "canceled offer blocked successor");
        $display("PASS arbiter_unaccepted_cancel");

        restart;
        allow_aw = 0;
        start_frames(2'b11);
        feed(2'b11, 0, 15);
        while (!awvalid) tick;
        check(awid === 0, "unexpected first writer");
        frame_abort = 2'b01;
        tick;
        frame_abort = 0;
        repeat (5) begin
            tick;
            check(awvalid && awid === 0 && n_cancel && command_count == 1 &&
                  c_cmd_ready === 0 && frame_result === 0, "other writer bypassed canceled native transaction");
        end
        allow_aw = 1;
        feed(2'b10, 16, 31);
        while (frame_result !== 2'b11) tick;
        check(frame_status[0] === 1 && frame_status[1] === 0 && needs_fence === 2'b11 &&
              writes[0] == 16 && writes[1] == 32 && command_count == 3, "canceled drain reached wrong client");
        $display("PASS arbiter_cancel_drain_isolation");

        restart;
        inject_id = 1;
        start_frames(2'b11);
        feed(2'b11, 0, 15);
        while (!fault) tick;
        repeat (3) tick;
        check(writer_fault === 2'b11 && command_count == 1 && frame_result === 0 &&
              c_cmd_ready === 0 && c_result_valid === 0, "fault reassigned the shared port");
        restart;
        check(!fault && start_ready === 2'b11, "coordinated reset did not recover the port");
        $display("PASS arbiter_fault_quarantine");
        $display("PASS ddr_burst_arbiter_tb");
        $finish;
    end
    initial begin
        #100000;
        $fatal(1, "shared DDR arbiter timeout");
    end
endmodule
