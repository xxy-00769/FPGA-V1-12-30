`timescale 1ns/1ps

module frame_row_reader_tb;
    localparam [27:0] FRONT_BASE = 28'h0010000;
    localparam [27:0] REAR_BASE = 29'h10000000 - 720*640;
    reg clk = 0, reset_n = 0, ddr_ready = 0;
    always #5 clk = ~clk;

    reg [1:0] shown = 3, slot = 2;
    reg [63:0] epoch = {32'd8,32'd3}, frame_id = {32'd103,32'd44};
    reg [55:0] base = {REAR_BASE,FRONT_BASE};
    reg row_valid = 0, camera_id = 0, row_slot = 0, abort = 0;
    reg [31:0] row_epoch = 0, row_frame_id = 0;
    reg [15:0] row_y = 0;
    wire row_ready, fault;
    wire [1:0] claim;
    wire cmd_valid, cmd_ready, cancel, rd_valid, rd_ready, rd_last;
    wire [27:0] cmd_addr;
    wire [3:0] cmd_len;
    wire [255:0] rd_data;
    wire tr_valid, tr_ready;
    wire [1:0] tr_status;
    wire [2:0] tr_fault;
    reg allow_offer = 1, allow_ar = 1, allow_rdata = 1, corrupt_id = 0;
    wire arvalid;
    wire [27:0] araddr;
    wire [3:0] arlen, arid;
    wire beat_valid, row_last, result_valid, result_camera, result_slot;
    reg beat_ready = 0, result_ready = 0;
    wire [255:0] beat_data;
    wire [11:0] beat_index;
    wire [1:0] result_status;
    wire [31:0] result_epoch, result_frame_id;
    wire [15:0] result_y;

    reg r_active = 0;
    reg [27:0] accepted_addr = 0;
    reg [3:0] r_index = 0;
    integer cycle = 0, accepted = 0, delivered = 0;
    integer allowed_bursts, allowed_beats;
    reg [27:0] expected_start, next_addr;
    wire arready = !r_active && allow_ar && cycle % 4 != 0;
    wire rvalid = r_active && allow_rdata && cycle % 3 != 0;

    function automatic [255:0] word_at(input [27:0] addr);
        for (integer k = 0; k < 8; k = k + 1)
            word_at[32*k +: 32] = (32'h6be75371 * (k+1)) ^ {4'b0, addr};
    endfunction

    frame_row_reader dut (
        .clk(clk), .reset_n(reset_n), .ddr_ready(ddr_ready), .shared_fault(|tr_fault),
        .display_valid(shown), .display_slot(slot), .display_epoch(epoch),
        .display_frame_id(frame_id), .display_native_base(base), .row_claim(claim), .fault(fault),
        .row_valid(row_valid), .row_ready(row_ready), .row_camera(camera_id), .row_slot(row_slot),
        .row_epoch(row_epoch), .row_frame_id(row_frame_id), .row_y(row_y), .abort(abort),
        .read_cmd_valid(cmd_valid), .read_cmd_ready(cmd_ready && allow_offer), .read_cmd_addr(cmd_addr),
        .read_cmd_len(cmd_len), .read_cancel(cancel), .read_valid(rd_valid), .read_ready(rd_ready),
        .read_data(rd_data), .read_last(rd_last), .read_result_valid(tr_valid),
        .read_result_ready(tr_ready), .read_result_status(tr_status),
        .beat_valid(beat_valid), .beat_ready(beat_ready), .beat_data(beat_data),
        .beat_index(beat_index), .beat_row_last(row_last), .result_valid(result_valid),
        .result_ready(result_ready), .result_status(result_status), .result_camera(result_camera),
        .result_slot(result_slot), .result_epoch(result_epoch), .result_frame_id(result_frame_id),
        .result_y(result_y)
    );
    ddr_native_burst transport (
        .clk(clk), .reset_n(reset_n), .link_ready(ddr_ready), .cancel(cancel),
        .cmd_valid(cmd_valid && allow_offer), .cmd_ready(cmd_ready), .cmd_write(1'b0),
        .cmd_addr(cmd_addr), .cmd_len(cmd_len), .cmd_id(4'd2),
        .wr_valid(1'b0), .wr_ready(), .wr_data(256'd0), .wr_strb(32'd0),
        .rd_valid(rd_valid), .rd_ready(rd_ready), .rd_data(rd_data), .rd_last(rd_last),
        .result_valid(tr_valid), .result_ready(tr_ready), .result_status(tr_status),
        .result_id(), .result_write(), .fault_code(tr_fault),
        .axi_awaddr(), .axi_awlen(), .axi_awuser_id(), .axi_awvalid(), .axi_awready(1'b0),
        .axi_wdata(), .axi_wstrb(), .axi_wready(1'b0), .axi_wusero_id(4'd0), .axi_wusero_last(1'b0),
        .axi_araddr(araddr), .axi_arlen(arlen), .axi_aruser_id(arid),
        .axi_arvalid(arvalid), .axi_arready(arready),
        .axi_rdata(word_at(accepted_addr + 8*r_index)), .axi_rid(corrupt_id ? 4'd1 : 4'd2),
        .axi_rlast(&r_index), .axi_rvalid(rvalid)
    );

    task automatic check(input logic ok, input string why);
        if (ok !== 1'b1) $fatal(1,"%s at %t",why,$time);
    endtask
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic restart;
        reset_n = 0;
        ddr_ready = 0;
        shown = 3;
        slot = 2;
        epoch = {32'd8,32'd3};
        frame_id = {32'd103,32'd44};
        base = {REAR_BASE,FRONT_BASE};
        allow_offer = 1;
        allow_ar = 1;
        allow_rdata = 1;
        beat_ready = 0;
        result_ready = 0;
        corrupt_id = 0;
        abort = 0;
        row_valid = 0;
        repeat (3) tick;
        reset_n = 1;
        tick;
        check(!row_ready && !fault, "read before DDR came online");
        ddr_ready = 1;
        tick;
        check(row_ready && claim === 0 && !fault, "coordinated reset");
    endtask
    task automatic request(input bit c, s, input [31:0] e, f, input [15:0] y,
                           input [27:0] addr, input integer bursts, beats);
        check(row_ready && !result_valid, "request overlapped active row");
        camera_id = c;
        row_slot = s;
        row_epoch = e;
        row_frame_id = f;
        row_y = y;
        accepted = 0;
        delivered = 0;
        allowed_bursts = bursts;
        allowed_beats = beats;
        expected_start = addr;
        next_addr = addr;
        row_valid = 1;
        tick;
        row_valid = 0;
    endtask
    task automatic expect_result(input [1:0] what, leases);
        while (!result_valid) tick;
        repeat (3) begin
            check(result_valid && result_status === what && claim === leases && !row_ready &&
                  !beat_valid && result_camera === camera_id && result_slot === row_slot &&
                  result_epoch === row_epoch && result_frame_id === row_frame_id &&
                  result_y === row_y, "wrong or unstable row result");
            tick;
        end
        result_ready = 1;
        tick;
        result_ready = 0;
        check(claim === 0 && row_ready, "row claim not retired");
    endtask
    task automatic read_full;
        reg [255:0] held;
        while (!beat_valid) tick;
        held = beat_data;
        repeat (5) begin
            tick;
            check(beat_valid && beat_index == 0 && beat_data === held && accepted == 1 &&
                  !result_valid, "first burst not held under consumer backpressure");
        end
        while (!result_valid) begin
            beat_ready = cycle % 5 != 0;
            tick;
        end
        beat_ready = 0;
        check(delivered == 80 && accepted == 5, "720p row missing beats/commands");
    endtask

    always @(posedge clk) begin
        cycle <= cycle + 1;
        if (!reset_n) begin
            r_active <= 0;
            r_index <= 0;
        end else begin
            if (arvalid && arready) begin
                check(araddr === next_addr && arlen === 15 && arid === 2 &&
                      accepted < allowed_bursts, "AR addresses, tags or count");
                accepted <= accepted + 1;
                next_addr <= next_addr + 128;
                accepted_addr <= araddr;
                r_active <= 1;
                r_index <= 0;
            end
            if (rvalid) begin
                r_index <= r_index + 1'b1;
                if (&r_index) r_active <= 0;
            end
            if (beat_valid && beat_ready) begin
                check(delivered < allowed_beats && beat_index == delivered &&
                      row_last === (delivered == 79) &&
                      beat_data === word_at(expected_start + 8*delivered), "row beat data/index/last");
                delivered <= delivered + 1;
            end
        end
    end

    initial begin
        restart;
        request(0,0,3,44,0,FRONT_BASE,5,80);
        read_full;
        expect_result(0,1);
        request(1,1,8,103,719,REAR_BASE + 719*640,5,80);
        read_full;
        expect_result(0,2);
        $display("PASS row_full");

        request(0,1,3,44,0,0,0,0);
        expect_result(2,0);
        request(1,1,7,103,0,0,0,0);
        expect_result(2,0);
        request(0,0,3,45,0,0,0,0);
        expect_result(2,0);
        request(1,1,8,103,720,0,0,0);
        expect_result(2,0);
        base[27:0] = FRONT_BASE + 1;
        request(0,0,3,44,0,0,0,0);
        expect_result(2,0);
        base[55:28] = REAR_BASE + 128;
        request(1,1,8,103,0,0,0,0);
        expect_result(2,0);
        check(accepted == 0 && delivered == 0, "bad descriptor reached native port");
        base = {REAR_BASE,FRONT_BASE};
        $display("PASS row_reject");

        allow_offer = 0;
        request(0,0,3,44,3,FRONT_BASE + 3*640,0,0);
        check(cmd_valid && claim === 1 && !arvalid, "unaccepted read offer");
        abort = 1;
        tick;
        abort = 0;
        expect_result(1,1);
        check(accepted == 0, "unaccepted cancel started native access");

        allow_offer = 1;
        allow_ar = 0;
        allow_rdata = 0;
        request(1,1,8,103,2,REAR_BASE + 2*640,1,0);
        while (!arvalid) tick;
        epoch[63:32] = 9;
        tick;
        epoch[63:32] = 8;
        repeat (5) begin
            tick;
            check(arvalid && cancel && claim === 2 && !result_valid && !beat_valid,
                  "revoked accepted AR or claim escaped during stall");
        end
        allow_ar = 1;
        while (!r_active) tick;
        repeat (3) begin
            tick;
            check(claim === 2 && !result_valid && !row_ready, "claim retired before R drain");
        end
        allow_rdata = 1;
        expect_result(1,2);
        check(accepted == 1 && delivered == 0, "canceled data escaped");

        request(0,0,3,44,14,FRONT_BASE + 14*640,2,16);
        beat_ready = 1;
        while (delivered != 16) tick;
        while (accepted != 2) tick;
        shown[0] = 0;
        expect_result(1,1);
        check(accepted == 2 && delivered == 16, "partial row treated as complete");
        shown[0] = 1;
        $display("PASS row_desc_cancel");

        request(0,0,3,44,15,FRONT_BASE + 15*640,1,0);
        corrupt_id = 1;
        while (!fault) tick;
        check(tr_fault == 5 && claim === 1 && !result_valid && !beat_valid && !row_ready,
              "native read ID failure did not quarantine the claim");
        restart;
        allow_rdata = 0;
        request(1,1,8,103,0,REAR_BASE,1,0);
        while (!r_active) tick;
        ddr_ready = 0;
        repeat (4) tick;
        ddr_ready = 1;
        repeat (4) tick;
        check(tr_fault == 1 && fault && claim === 2 && !row_ready && !result_valid,
              "DDR loss released an in-flight claim or auto-recovered");
        $display("PASS row_ddr_fault");
        $display("PASS frame_row_reader_tb");
        $finish;
    end
    initial begin #100000; $fatal(1,"row reader timeout"); end
endmodule
