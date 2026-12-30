`timescale 1ns/1ps

module iq_frame_slot_lease_tb;
    localparam [11:0] HEIGHT = 12'd3;
    localparam [31:0] EPOCH = 32'h1020_3040;

    reg clk = 0;
    always #5 clk = !clk;

    reg cold_reset_n = 1, ddr_ready = 0;
    reg [31:0] session_epoch = EPOCH;
    reg row_offer = 0, row_first = 0, row_done = 0, frame_end = 0;
    reg display_boundary = 0, display_idle = 1;
    reg fence_rsp_valid = 0, fence_rsp_slot = 0;
    reg [31:0] fence_rsp_epoch = 0, fence_rsp_frame_id = 0;
    wire write_take, write_slot, display_valid, display_slot, scan_request, slots_closed;
    wire fence_req_valid, fence_req_slot, fence_req_complete, fence_rsp_ready;
    wire [31:0] fence_req_epoch, fence_req_frame_id;
    integer bad_slot_samples = 0;

    iq_frame_slots #(.HEIGHT(HEIGHT)) dut (
        .clk(clk), .cold_reset_n(cold_reset_n), .ddr_ready(ddr_ready),
        .session_epoch(session_epoch), .row_offer(row_offer), .row_first(row_first),
        .row_done(row_done), .frame_end(frame_end), .frame_good(1'b1),
        .write_take(write_take), .write_slot(write_slot), .display_boundary(display_boundary),
        .display_idle(display_idle), .read_fault(1'b0), .display_valid(display_valid),
        .display_slot(display_slot), .scan_request(scan_request), .slots_closed(slots_closed),
        .fence_req_valid(fence_req_valid), .fence_req_slot(fence_req_slot),
        .fence_req_complete(fence_req_complete), .fence_req_epoch(fence_req_epoch),
        .fence_req_frame_id(fence_req_frame_id), .fence_req_ready(1'b1),
        .fence_rsp_valid(fence_rsp_valid), .fence_rsp_slot(fence_rsp_slot),
        .fence_rsp_epoch(fence_rsp_epoch), .fence_rsp_frame_id(fence_rsp_frame_id),
        .fence_rsp_quiescent(1'b1), .fence_rsp_visible(1'b1), .fence_rsp_ready(fence_rsp_ready)
    );

    task automatic check_display(input bit valid, input bit slot, input string stage);
        if (display_valid !== valid || (valid && display_slot !== slot))
            $fatal(1, "%s: display valid/slot=%b/%b expected=%b/%b",
                   stage, display_valid, display_slot, valid, slot);
    endtask

    task automatic check_closed(input string stage);
        if ({slots_closed, display_valid, scan_request, write_take,
             fence_req_valid, fence_rsp_ready} !== 6'b100000)
            $fatal(1, "%s: not closed valid/scan/take/request/response=%b/%b/%b/%b/%b closed=%b",
                   stage, display_valid, scan_request, write_take,
                   fence_req_valid, fence_rsp_ready, slots_closed);
    endtask

    task automatic capture_frame(input bit slot, input logic [31:0] frame_id);
        int row;
        for (row = 0; row < HEIGHT; row++) begin
            @(negedge clk);
            row_offer = 1;
            row_first = (row == 0);
            @(posedge clk);
            // Sample the slot on the same edge that accepts the row, before the NBA updates.
            if (write_take !== 1'b1)
                $fatal(1, "frame=%0d row=%0d was not accepted", frame_id, row);
            assert (write_slot === slot)
            else begin
                bad_slot_samples++;
                $display("MISMATCH write grant: frame=%0d row=%0d slot=%b expected=%b",
                         frame_id, row, write_slot, slot);
            end
            @(negedge clk);
            row_offer = 0;
            row_first = 0;
            row_done = 1;
            @(negedge clk);
            row_done = 0;
        end
        @(negedge clk);
        frame_end = 1;
        @(posedge clk);
        #1;
        if ({fence_req_valid, fence_req_complete, fence_req_slot,
             fence_req_epoch, fence_req_frame_id} !== {2'b11, slot, EPOCH, frame_id})
            $fatal(1, "frame=%0d invalid complete-frame request: valid=%b complete=%b slot=%b epoch=%h id=%0d",
                   frame_id, fence_req_valid, fence_req_complete, fence_req_slot,
                   fence_req_epoch, fence_req_frame_id);
        @(negedge clk);
        frame_end = 0;
        @(posedge clk);
        #1;
        if ({fence_req_valid, fence_rsp_ready} !== 2'b01)
            $fatal(1, "frame=%0d did not advance to proof wait", frame_id);
    endtask

    task automatic drive_ticket(input bit slot, input logic [31:0] frame_id);
        fence_rsp_valid = 1;
        fence_rsp_slot = slot;
        fence_rsp_epoch = EPOCH;
        fence_rsp_frame_id = frame_id;
    endtask

    task automatic prove_frame(input bit slot, input logic [31:0] frame_id);
        @(negedge clk);
        drive_ticket(slot, frame_id);
        @(posedge clk);
        if (fence_rsp_ready !== 1'b1)
            $fatal(1, "frame=%0d proof not accepted", frame_id);
        #1;
        if ({fence_req_valid, fence_rsp_ready} !== 2'b00)
            $fatal(1, "frame=%0d proof did not retire the ticket", frame_id);
        @(negedge clk);
        fence_rsp_valid = 0;
    endtask

    task automatic check_boundary(
        input bit boundary, input bit idle, input bit valid, input bit slot, input string stage
    );
        @(negedge clk);
        display_boundary = boundary;
        display_idle = idle;
        @(posedge clk);
        #1;
        check_display(valid, slot, stage);
        @(negedge clk);
        display_boundary = 0;
    endtask

    initial begin
        #1;
        cold_reset_n = 0;
        repeat (2) @(negedge clk);
        cold_reset_n = 1;
        ddr_ready = 1;
        repeat (5) @(posedge clk);
        #1;
        check_display(0, 0, "cold start");

        capture_frame(0, 32'd1);
        prove_frame(0, 32'd1);
        check_display(0, 0, "first frame published before boundary");
        check_boundary(1, 1, 1, 0, "first safe boundary");
        if (scan_request !== 1'b1)
            $fatal(1, "first complete frame did not arm scan");

        capture_frame(1, 32'd2);
        check_boundary(1, 1, 1, 0, "boundary before second frame proof");
        prove_frame(1, 32'd2);
        check_display(1, 0, "late proof must hold the first frame");
        check_boundary(1, 0, 1, 0, "busy boundary must hold the first frame");
        check_boundary(0, 1, 1, 0, "going idle is not a new boundary");
        check_boundary(1, 1, 1, 1, "second safe boundary must acquire the new frame");
        $display("PASS lease boundaries: late proof, busy boundary, idle without boundary, safe switch");

        capture_frame(0, 32'd3);
        check_display(1, 1, "released slot reused while second frame displays");
        @(negedge clk);
        session_epoch = EPOCH + 32'd1;
        @(posedge clk);
        #1;
        check_closed("epoch change sampled");
        @(negedge clk);
        session_epoch = EPOCH;
        drive_ticket(0, 32'd3);
        display_boundary = 1;
        row_offer = 1;
        row_first = 1;
        repeat (3) begin
            @(posedge clk);
            check_closed("old epoch and ticket restored before edge");
            #1;
            check_closed("old epoch and ticket restored after edge");
        end
        @(negedge clk);
        fence_rsp_valid = 0;
        display_boundary = 0;
        row_offer = 0;
        row_first = 0;
        @(posedge clk);
        #1;
        check_closed("stale inputs withdrawn");
        $display("PASS lease epoch: sampled change is sticky and rejects the outstanding old ticket");

        if (bad_slot_samples != 0)
            $fatal(1, "%0d accepted rows carried the wrong write slot", bad_slot_samples);
        $display("PASS iq_frame_slot_lease_tb");
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "lease test timeout");
    end
endmodule
