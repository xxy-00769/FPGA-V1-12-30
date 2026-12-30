`timescale 1ns/1ps

module frame_slot_owner_tb;
    reg clk = 0;
    always #5 clk = ~clk;

    reg [1:0] reset_n = 0, invalidate = 0, start = 0, ended = 0, retired = 0;
    reg [1:0] end_slot = 0, end_good = 0, retired_slot = 0;
    reg [1:0] retired_complete = 0, retired_visible = 0, boundary = 0, idle = 0;
    reg [31:0] epoch [0:1], start_id [0:1], end_epoch [0:1], end_id [0:1];
    reg [31:0] retired_epoch [0:1], retired_id [0:1];
    wire [1:0] grant, write_slot, dropped, slot_available, owned, visible, show_slot, updated;
    wire [1:0] discard [0:1], published [0:1];
    wire [31:0] show_epoch [0:1], show_id [0:1];

    genvar ch;
    generate for (ch = 0; ch < 2; ch = ch + 1) begin : cam
        frame_slot_owner dut (
            .clk(clk), .reset_n(reset_n[ch]), .active_epoch(epoch[ch]),
            .invalidate(invalidate[ch]), .frame_start(start[ch]), .start_frame_id(start_id[ch]),
            .start_granted(grant[ch]), .start_slot(write_slot[ch]), .start_dropped(dropped[ch]),
            .slot_available(slot_available[ch]),
            .frame_end(ended[ch]), .end_slot(end_slot[ch]), .end_epoch(end_epoch[ch]),
            .end_frame_id(end_id[ch]), .end_good(end_good[ch]),
            .write_retired(retired[ch]), .retired_slot(retired_slot[ch]),
            .retired_epoch(retired_epoch[ch]), .retired_frame_id(retired_id[ch]),
            .retired_complete(retired_complete[ch]), .retired_visible(retired_visible[ch]),
            .write_discard(discard[ch]), .published(published[ch]),
            .display_boundary(boundary[ch]), .display_idle(idle[ch]), .display_owned(owned[ch]),
            .display_valid(visible[ch]), .display_slot(show_slot[ch]), .display_epoch(show_epoch[ch]),
            .display_frame_id(show_id[ch]), .display_updated(updated[ch])
        );
    end endgenerate

    task check(input bit valid, input string why);
        if (!valid) $fatal(1, "%s at %t", why, $time);
    endtask

    task tick;
        @(posedge clk);
        #1;
        @(negedge clk);
        start = 0;
        ended = 0;
        retired = 0;
        boundary = 0;
        idle = 0;
    endtask

    task offer(input integer c, input [31:0] id, input bit accept, input bit s);
        start[c] = 1;
        start_id[c] = id;
        #1;
        check(grant[c] === accept && dropped[c] === !accept, "frame admission");
        if (accept) begin
            check(slot_available[c], "grant without a free slot");
            check(write_slot[c] === s, "wrong write slot");
            check(!(owned[c] && show_slot[c] == s), "displayed slot reallocated");
        end
    endtask

    task verdict(input integer c, input bit s, input [31:0] e,
                 input [31:0] id, input bit good);
        ended[c] = 1;
        end_slot[c] = s;
        end_epoch[c] = e;
        end_id[c] = id;
        end_good[c] = good;
    endtask

    task retire(input integer c, input bit s, input [31:0] e,
                input [31:0] id, input bit complete, input bit readable);
        retired[c] = 1;
        retired_slot[c] = s;
        retired_epoch[c] = e;
        retired_id[c] = id;
        retired_complete[c] = complete;
        retired_visible[c] = readable;
    endtask

    task advance(input integer c, input bit at_boundary, input bit reads_idle);
        boundary[c] = at_boundary;
        idle[c] = reads_idle;
    endtask

    task show(input integer c, input bit s, input [31:0] e, input [31:0] id,
              input bit just_changed);
        check(owned[c] === 1'b1 && visible[c] === 1'b1 && show_slot[c] === s &&
              show_epoch[c] === e && show_id[c] === id && updated[c] === just_changed,
              "unexpected display ownership, descriptor or update pulse");
    endtask

    initial begin
        epoch[0] = 1;
        epoch[1] = 19;
        tick;
        check(slot_available === 2'b11, "reset did not clear slot occupancy");
        reset_n = 2'b11;
        offer(0, 100, 1, 0);
        offer(1, 100, 1, 0);
        tick;
        verdict(0, 0, 1, 100, 1);
        offer(0, 101, 1, 1);
        verdict(1, 0, 19, 100, 1);
        retire(1, 0, 19, 100, 1, 1);
        tick;
        check(published[0] === 0 && published[1] === 1, "good verdict alone published");
        verdict(0, 1, 1, 101, 1);
        retire(0, 1, 1, 101, 1, 1);
        advance(0, 1, 1);
        advance(1, 1, 1);
        tick;
        check(published[0] === 2 && owned[0] === 0, "young frame bypassed older writer");
        show(1, 0, 19, 100, 1);
        advance(0, 1, 1);
        tick;
        check(owned[0] === 0, "young pending frame bypassed older writer");
        retire(0, 0, 1, 100, 1, 1);
        advance(0, 1, 1);
        tick;
        check(published[0] === 1 && owned[0] === 0, "same-edge publish incorrectly selected");
        advance(0, 1, 1);
        tick;
        show(0, 0, 1, 100, 1);
        advance(0, 1, 0);
        offer(0, 102, 0, 0);
        tick;
        show(0, 0, 1, 100, 0);
        advance(0, 0, 1);
        tick;
        show(0, 0, 1, 100, 0);
        advance(0, 1, 1);
        offer(0, 102, 0, 0);
        tick;
        show(0, 1, 1, 101, 1);
        $display("PASS owner_order_and_drain");

        offer(0, 102, 1, 0);
        tick;
        verdict(0, 0, 1, 102, 1);
        retire(0, 0, 1, 102, 1, 0);
        tick;
        check(published[0] === 0, "transferred-only frame published");
        offer(0, 103, 1, 0);
        tick;
        verdict(0, 0, 1, 103, 1);
        retire(0, 0, 1, 103, 0, 1);
        tick;
        check(published[0] === 0, "incomplete frame published");
        offer(0, 104, 1, 0);
        tick;
        verdict(0, 0, 1, 104, 0);
        #1;
        check(discard[0] === 1, "bad verdict did not request writer discard");
        tick;
        offer(0, 105, 0, 0);
        retire(0, 0, 1, 104, 1, 1);
        tick;
        check(published[0] === 0, "bad frame published on retirement");
        offer(0, 106, 1, 0);
        tick;
        retire(0, 0, 1, 106, 1, 1);
        tick;
        check(published[0] === 0, "retirement alone published");
        verdict(0, 0, 1, 104, 1);
        tick;
        check(published[0] === 0, "old verdict selected a new writer");
        verdict(0, 0, 1, 106, 1);
        tick;
        check(published[0] === 1, "matching verdict did not publish retired frame");
        show(0, 1, 1, 101, 0);
        $display("PASS owner_publish_gates");

        invalidate[0] = 1;
        advance(0, 1, 0);
        offer(0, 107, 0, 0);
        tick;
        invalidate[0] = 0;
        advance(0, 0, 1);
        tick;
        check(owned[0] === 1 && visible[0] === 0, "invalidated display resurrected or freed mid-frame");
        epoch[0] = 2;
        offer(0, 106, 1, 0);
        tick;
        verdict(0, 0, 2, 106, 1);
        retire(0, 0, 1, 106, 1, 1);
        tick;
        check(published[0] === 0, "same frame ID from prior epoch published");
        epoch[0] = 3;
        retire(0, 0, 2, 105, 1, 1);
        offer(0, 108, 0, 0);
        tick;
        check(discard[0] === 1, "epoch loss did not quarantine in-flight writer");
        offer(0, 109, 0, 0);
        retire(0, 0, 2, 106, 1, 1);
        tick;
        check(published[0] === 0, "cancel collided with stale retirement");
        offer(0, 106, 1, 0);
        advance(0, 1, 1);
        tick;
        check(owned[0] === 0 && updated[0] === 0, "revoked slot not released at boundary");
        offer(0, 106, 0, 0);
        retire(0, 0, 2, 106, 0, 0);
        verdict(0, 0, 3, 106, 1);
        tick;
        check(discard[0] === 0 && published[0] === 0, "late retirement affected current writer");
        retire(0, 0, 3, 106, 1, 1);
        tick;
        advance(0, 1, 1);
        tick;
        show(0, 0, 3, 106, 1);
        $display("PASS owner_epoch_and_stale");

        show(1, 0, 19, 100, 0);
        offer(1, 101, 1, 1);
        tick;
        retire(1, 1, 19, 101, 1, 1);
        verdict(1, 1, 19, 101, 1);
        invalidate[0] = 1;
        tick;
        invalidate[0] = 0;
        check(published[1] === 2 && published[0] === 0, "front revoke disturbed rear publish");
        advance(1, 1, 1);
        tick;
        show(1, 1, 19, 101, 1);
        check(owned[0] === 1 && visible[0] === 0, "rear boundary released front reader");
        $display("PASS owner_dual_isolation");

        offer(0, 107, 1, 1);
        tick;
        reset_n[0] = 0;
        tick;
        check(owned[0] === 0 && published[0] === 0 && discard[0] === 0, "coordinated reset state");
        show(1, 1, 19, 101, 0);
        reset_n[0] = 1;
        epoch[0] = 4;
        offer(0, 1, 1, 0);
        tick;
        offer(0, 2, 1, 1);
        retire(0, 0, 4, 1, 1, 1);
        tick;
        verdict(0, 1, 4, 2, 1);
        tick;
        verdict(0, 0, 4, 1, 1);
        retire(0, 1, 4, 2, 1, 1);
        tick;
        check(published[0] === 3, "simultaneous slot publications were lost");
        advance(0, 1, 1);
        tick;
        show(0, 0, 4, 1, 1);
        $display("PASS owner_coordinated_reset");
        $display("PASS frame_slot_owner_tb");
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "frame owner timeout");
    end
endmodule
