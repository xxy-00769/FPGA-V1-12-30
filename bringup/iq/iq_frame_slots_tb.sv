`timescale 1ns/1ps

// Exercise the snapshot writer and reader together. The memory and the
// visibility/quiescence proof provider are synthetic, not a DDR PHY model.
module iq_frame_slots_tb;
    localparam integer W = 1280, H = 720, ROW_BEATS = 80, ROW_BURSTS = 5;
    localparam integer FRAME_BEATS = H * ROW_BEATS;
    localparam [27:0] PAGE0 = 28'h0000000, PAGE1 = 28'h0400000;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    reg core_clk = 0, wr_clk = 0, pix_clk = 0, pix_running = 1;
    always #5 core_clk = !core_clk;
    always #11.9 wr_clk = !wr_clk;
    always #13.47 if (pix_running) pix_clk = !pix_clk;

    reg pll_locked = 0, ddr_ready = 0;
    reg wr_fsync_pixel = 0, wr_en = 0, rd_fsync = 0, rd_en = 0;
    reg [15:0] wr_data = 0;
    wire frame_irq, read_enable, pixel_ram_ready, scan_enable, vout_de;
    wire [15:0] vout_data;
    wire axi_awvalid, axi_wvalid, axi_arvalid, axi_rready;
    wire [27:0] axi_awaddr, axi_araddr;
    wire [3:0] axi_awid, axi_awlen, axi_arid, axi_arlen;
    wire [255:0] axi_wdata;
    wire [31:0] axi_wstrb;

    reg hold_aw = 0, hold_ar = 0, hold_r_tail = 0, writing = 0, reading = 0;
    reg [3:0] wbeat = 0, rbeat = 0;
    integer write_word = 0, read_word = 0, write_x = 0, write_y = 0;
    reg [255:0] memory [0:2*FRAME_BEATS-1];
    wire axi_awready = ddr_ready && !hold_aw && !writing;
    wire axi_wready = ddr_ready && writing;
    wire axi_wlast = axi_wready && wbeat == 15;
    wire axi_arready = ddr_ready && !hold_ar && !reading;
    wire axi_rvalid = reading && !(hold_r_tail && rbeat == 15);
    wire axi_rlast = axi_rvalid && rbeat == 15;
    wire [255:0] axi_rdata = axi_rvalid ? memory[read_word + int'(rbeat)] : 256'bx;

`ifdef CHECK_OWNED_SLOTS
    typedef struct packed {
        logic slot;
        logic [31:0] epoch;
        logic [31:0] id;
    } ticket_t;
    reg cold_reset_n = 0;
    reg [31:0] session_epoch = 32'h51;
    wire frame_visible, slots_closed;
    wire fence_req_valid, fence_req_slot, fence_req_complete, fence_rsp_ready;
    wire [31:0] fence_req_epoch, fence_req_frame_id;
    reg fence_req_ready = 0, fence_rsp_valid = 0;
    reg fence_rsp_quiescent = 0, fence_rsp_visible = 0;
    reg late_read = 0;
    ticket_t response_ticket = '0;
    iq_slots_scan_start scan_start (
`else
    iq_scan_start scan_start (
`endif
        .ddr_clk(core_clk), .pix_clk(pix_clk), .pll_locked(pll_locked),
        .ddr_ready(ddr_ready), .frame_wirq(frame_irq), .read_enable(read_enable),
        .pixel_ram_ready(pixel_ram_ready), .scan_enable(scan_enable)
    );
`ifdef CHECK_OWNED_SLOTS
    iq_slots_fram_buf buffer (
        .cold_reset_n(cold_reset_n), .session_epoch(session_epoch),
        .frame_visible(frame_visible), .slots_closed(slots_closed),
        .fence_req_valid(fence_req_valid), .fence_req_ready(fence_req_ready),
        .fence_req_slot(fence_req_slot), .fence_req_epoch(fence_req_epoch),
        .fence_req_frame_id(fence_req_frame_id), .fence_req_complete(fence_req_complete),
        .fence_rsp_valid(fence_rsp_valid), .fence_rsp_ready(fence_rsp_ready),
        .fence_rsp_slot(response_ticket.slot), .fence_rsp_epoch(response_ticket.epoch),
        .fence_rsp_frame_id(response_ticket.id), .fence_rsp_quiescent(fence_rsp_quiescent),
        .fence_rsp_visible(fence_rsp_visible),
`else
    fram_buf buffer (
`endif
        .vin_clk(wr_clk), .wr_fsync(wr_fsync_pixel), .wr_fsync_pixel(wr_fsync_pixel),
        .wr_en(wr_en), .wr_data(wr_data), .ddr_clk(core_clk), .ddr_rstn(ddr_ready),
        .vout_clk(pix_clk), .rd_fsync(rd_fsync), .rd_en(rd_en),
        .vout_de(vout_de), .vout_data(vout_data), .init_done(), .frame_wirq(frame_irq),
        .read_enable(read_enable), .pixel_ram_ready(pixel_ram_ready), .scan_active(scan_enable),
        .axi_awaddr(axi_awaddr), .axi_awid(axi_awid), .axi_awlen(axi_awlen),
        .axi_awsize(), .axi_awburst(), .axi_awready(axi_awready), .axi_awvalid(axi_awvalid),
        .axi_wdata(axi_wdata), .axi_wstrb(axi_wstrb), .axi_wlast(axi_wlast),
        .axi_wvalid(axi_wvalid), .axi_wready(axi_wready), .axi_bid(4'd0),
        .axi_araddr(axi_araddr), .axi_arid(axi_arid), .axi_arlen(axi_arlen),
        .axi_arsize(), .axi_arburst(), .axi_arvalid(axi_arvalid), .axi_arready(axi_arready),
        .axi_rready(axi_rready), .axi_rdata(axi_rdata), .axi_rvalid(axi_rvalid),
        .axi_rlast(axi_rlast), .axi_rid(4'd0)
    );

    function automatic [15:0] pixel(input integer x, y, tag);
        pixel = (x + 16'h20a5*y) ^ 16'h5ad7 ^ (tag*16'h9e37);
    endfunction

    function automatic integer word_index(input [27:0] address);
        word_index = (address[22] ? FRAME_BEATS : 0) + int'(address[21:3]);
    endfunction

    integer aw_count = 0, w_count = 0, ar_count = 0, r_count = 0;
    integer aw_start = 0, ar_start = 0, write_tag = 0;
    reg expect_aw = 0, expect_ar = 0;
    reg [27:0] write_base = PAGE0, read_base = PAGE0;
    always @(posedge core_clk) begin
`ifdef CHECK_OWNED_SLOTS
        if (slots_closed && (fence_req_valid || fence_rsp_ready))
            $fatal(1, "Fence interface remained open in the closed session");
        if (late_read && (buffer.read_en || buffer.rd_cmd_done))
            $fatal(1, "Old read tail was written to the pixel RAM or acknowledged as a row");
`endif
        if (axi_awvalid) begin
            if (!expect_aw || axi_awid !== 4'd0 || axi_awlen !== 4'd15 ||
                axi_awaddr !== write_base + (aw_count-aw_start)*28'd128)
                $fatal(1, "Unexpected AW: addr=%07h tag=%0d count=%0d expect=%b",
                       axi_awaddr, write_tag, aw_count-aw_start, expect_aw);
            if (axi_awready) begin
                writing <= 1;
                wbeat <= 0;
                write_word <= word_index(axi_awaddr);
                write_x <= ((aw_count-aw_start) % ROW_BURSTS)*256;
                write_y <= (aw_count-aw_start) / ROW_BURSTS;
                aw_count <= aw_count + 1;
            end
        end
        if (axi_wready) begin
            if (axi_wvalid !== 1'b1 || axi_wstrb !== '1)
                $fatal(1, "Missing write data/strobes: beat=%0d", w_count);
            for (integer p = 0; p < 16; p++)
                if (axi_wdata[16*p +: 16] !== pixel(write_x+16*int'(wbeat)+p, write_y, write_tag))
                    $fatal(1, "Write pixel mismatch: tag=%0d x=%0d y=%0d got=%04h",
                           write_tag, write_x+16*int'(wbeat)+p, write_y, axi_wdata[16*p +: 16]);
            memory[write_word + int'(wbeat)] <= axi_wdata;
            if (axi_wlast) writing <= 0;
            wbeat <= wbeat + 1'b1;
            w_count <= w_count + 1;
        end
        if (axi_arvalid) begin
            if (!expect_ar || axi_arid !== 4'd0 || axi_arlen !== 4'd15 ||
                axi_araddr !== read_base + (ar_count-ar_start)*28'd128)
                $fatal(1, "Unexpected AR: addr=%07h count=%0d expect=%b",
                       axi_araddr, ar_count-ar_start, expect_ar);
            if (axi_arready) begin
                reading <= 1;
                rbeat <= 0;
                read_word <= word_index(axi_araddr);
                ar_count <= ar_count + 1;
            end
        end
        if (axi_rvalid) begin
            if (axi_rready !== 1'b1) $fatal(1, "HMIC read backpressure");
            if (axi_rlast) reading <= 0;
            rbeat <= rbeat + 1'b1;
            r_count <= r_count + 1;
        end
    end

    task automatic write_idle(input integer cycles = 64);
        repeat (cycles) @(negedge wr_clk);
        #0.01;
    endtask

    task automatic camera_boundary;
        write_idle(1);
        wr_fsync_pixel = 1;
        write_idle(12);
        wr_fsync_pixel = 0;
        write_idle(24);
    endtask

    task automatic arm_write_scoreboard(input [27:0] base, input integer tag);
        @(negedge core_clk);
        if (writing || axi_awvalid) $fatal(1, "Previous write has not drained in the test");
        aw_start = aw_count;
        write_base = base;
        write_tag = tag;
        expect_aw = 1;
    endtask

    task automatic camera_row(input integer row, count, tag);
        write_idle(1);
        wr_en = 1;
        for (integer x = 0; x < count; x++) begin
            wr_data = pixel(x,row,tag);
            write_idle(1);
        end
        wr_en = 0;
        wr_data = 'x;
        write_idle();
    endtask

    task automatic display_boundary;
        @(negedge pix_clk);
        rd_fsync = 1;
        repeat (8) @(negedge pix_clk);
        rd_fsync = 0;
    endtask

    task automatic arm_read_scoreboard(input [27:0] base);
        @(negedge core_clk);
        if (reading || axi_arvalid) $fatal(1, "Previous read has not drained in the test");
        ar_start = ar_count;
        read_base = base;
        expect_ar = 1;
    endtask

    task automatic set_ready(input bit level);
        @(negedge core_clk);
        ddr_ready = level;
        // Let both request/STOP handshakes see the stable level before any VS.
        repeat (32) @(negedge pix_clk);
        write_idle();
    endtask

`ifdef CHECK_OWNED_SLOTS
    task automatic no_first_frame;
        if ({frame_irq,read_enable,scan_enable,frame_visible,axi_arvalid} !== 5'b0 || ar_count != 0)
            $fatal(1, "Unconfirmed frame was exposed to the display");
    endtask

    task automatic accept_fence(input bit slot, complete, output ticket_t ticket);
        wait (fence_req_valid === 1'b1);
        @(negedge core_clk);
        ticket = {fence_req_slot,fence_req_epoch,fence_req_frame_id};
        if (ticket.slot !== slot || ticket.epoch !== session_epoch || ticket.id == 0 ||
            fence_req_complete !== complete)
            $fatal(1, "Bad fence request: slot=%b epoch=%08h id=%0d complete=%b",
                   ticket.slot,ticket.epoch,ticket.id,fence_req_complete);
        repeat (3) begin
            @(negedge core_clk);
            if (fence_req_valid !== 1'b1 ||
                {fence_req_slot,fence_req_epoch,fence_req_frame_id,fence_req_complete} !== {ticket,complete})
                $fatal(1, "Fence request changed under backpressure");
        end
        fence_req_ready = 1;
        @(negedge core_clk);
        fence_req_ready = 0;
    endtask

    task automatic reply(input ticket_t ticket, input bit quiescent, visible, must_take);
        @(negedge core_clk);
        response_ticket = ticket;
        fence_rsp_quiescent = quiescent;
        fence_rsp_visible = visible;
        fence_rsp_valid = 1;
        @(posedge core_clk);
        if (must_take && fence_rsp_ready !== 1'b1)
            $fatal(1, "Matching response was not accepted: slot=%b id=%0d", ticket.slot,ticket.id);
        @(negedge core_clk);
        fence_rsp_valid = 0;
        repeat (10) @(negedge core_clk);
    endtask

    task automatic display_row(input integer row, tag);
        // The last R beat becomes a core completion, then crosses to pixel
        // clock. As in the real blanking window, do not start DE at the beat.
        repeat (8) @(negedge pix_clk);
        fork
            begin
                @(negedge pix_clk);
                rd_en = 1;
                repeat (W) @(negedge pix_clk);
                rd_en = 0;
            end
            begin
                @(posedge vout_de);
                for (integer x = 0; x < W; x++) begin
                    #2;
                    if (vout_de !== 1'b1 || vout_data !== pixel(x,row,tag))
                        $fatal(1, "Display pixel mismatch: row=%0d x=%0d tag=%0d got=%04h",
                               row,x,tag,vout_data);
                    @(posedge pix_clk);
                end
                #2;
                if (vout_de !== 1'b0) $fatal(1, "Wrong display row length");
            end
        join
    endtask

    task automatic display_rows(input integer first_row, tag, base_r);
        for (integer row = first_row; row < H; row++) begin
            wait (r_count == base_r+(row+1)*ROW_BEATS);
            display_row(row,tag);
        end
    endtask

    initial begin : owned
        ticket_t first, bad, second, interrupted, wrong;
        integer denied_aw, held_reads, read_beats_before;
        repeat (14) @(negedge core_clk);
        cold_reset_n = 1;
        pll_locked = 1;
        set_ready(1);
        no_first_frame();
        arm_write_scoreboard(PAGE0,1);
        camera_boundary();
        camera_row(0,W,1);
        wrong = {1'b0,session_epoch,32'd1};
        reply(wrong,1,1,0);
        for (integer row = 1; row < H; row++) camera_row(row,W,1);
        if (aw_count != H*ROW_BURSTS || w_count != FRAME_BEATS || writing ||
            fence_req_valid !== 1'b0)
            $fatal(1, "First frame length or provisional fence: AW=%0d W=%0d proof=%b",
                   aw_count,w_count,fence_req_valid);
        no_first_frame();
        camera_boundary();
        wait (fence_req_valid === 1'b1);
        wrong = {fence_req_slot,fence_req_epoch,fence_req_frame_id};
        reply(wrong,1,1,0);
        no_first_frame();
        accept_fence(0,1,first);
        no_first_frame();
        wrong = first;
        wrong.slot = !first.slot;
        reply(wrong,1,1,0);
        no_first_frame();
        wrong = first;
        wrong.epoch = first.epoch + 1;
        reply(wrong,1,1,0);
        no_first_frame();
        wrong = first;
        wrong.id = first.id + 1;
        reply(wrong,1,1,0);
        no_first_frame();
        reply(first,0,1,0);
        no_first_frame();
        reply(first,1,1,1);
        $display("PASS owned frame valid pixels=%0d bursts=%0d; premature and mismatched proof rejected",
                 w_count*16,aw_count);

        wait (scan_enable === 1'b1);
        arm_read_scoreboard(PAGE0);
        display_boundary();
        wait (r_count == ROW_BEATS);
        @(negedge core_clk);
        hold_ar = 1;
        arm_write_scoreboard(PAGE1,2);
        fork
            begin
                display_row(0,1);
                wait (r_count == 2*ROW_BEATS);
                display_row(1,1);
            end
            begin
                camera_row(0,W,2);
                camera_row(1,W-10,2);
            end
            begin
                wait (axi_awvalid && axi_arvalid);
                @(negedge core_clk);
                if (!axi_arvalid || axi_araddr !== PAGE0+28'd640 ||
                    frame_visible !== 1'b1 || axi_awaddr[22] !== 1'b1)
                    $fatal(1, "Bad frame did not write only the unleased slot");
                hold_ar = 0;
            end
        join
        if (aw_count-aw_start != ROW_BURSTS || w_count != FRAME_BEATS+ROW_BEATS ||
            frame_visible !== 1'b1 || r_count != 3*ROW_BEATS)
            $fatal(1, "Short frame escaped rejection or changed the old lease");
        @(negedge core_clk);
        expect_aw = 0;
        camera_boundary();
        accept_fence(1,0,bad);
        if (bad.id <= first.id) $fatal(1, "Frame identity was not advanced");
        reply(first,1,1,0);
        reply(bad,0,1,0);
        denied_aw = aw_count;
        camera_row(0,W,3);
        if (aw_count != denied_aw || frame_visible !== 1'b1 || fence_req_valid !== 1'b0)
            $fatal(1, "Unretired bad write slot was reused or disturbed the old page");
        reply(bad,1,0,1);
        camera_row(1,W,3);
        if (aw_count != denied_aw) $fatal(1, "Released slot admitted the middle of a dropped frame");
        camera_boundary();
        arm_write_scoreboard(PAGE1,4);
        fork
            begin
                for (integer row = 0; row < H; row++) camera_row(row,W,4);
            end
            display_rows(2,1,0);
        join
        if (aw_count != denied_aw+H*ROW_BURSTS || r_count != FRAME_BEATS ||
            frame_visible !== 1'b1)
            $fatal(1, "The good second frame did not overlap complete old-page scanout");
        $display("PASS owned bad frame never published; old slot read while writing other slot");

        @(negedge core_clk);
        expect_aw = 0;
        camera_boundary();
        accept_fence(1,1,second);
        if (second.id <= bad.id) $fatal(1, "Retired frame identity was reused");
        arm_read_scoreboard(PAGE0);
        read_beats_before = r_count;
        display_boundary();
        fork
            display_rows(0,1,read_beats_before);
            begin
                // Publish on the first active line, too late for its VS.
                wait (rd_en === 1'b1);
                reply(second,1,1,1);
                denied_aw = aw_count;
                camera_boundary();
                camera_row(0,W,5);
                if (aw_count != denied_aw || frame_visible !== 1'b1)
                    $fatal(1, "Late proof released the old slot inside an active frame");
            end
        join
        if (r_count-read_beats_before != FRAME_BEATS || ar_count-ar_start != H*ROW_BURSTS)
            $fatal(1, "Display did not repeat the entire old frame");

        arm_read_scoreboard(PAGE1);
        read_beats_before = r_count;
        display_boundary();
        fork
            display_rows(0,4,read_beats_before);
            begin
                // The first new-page AR proves which slot was committed.
                // The old page must now be available to a new camera frame.
                wait (ar_count > ar_start);
                camera_boundary();
                arm_write_scoreboard(PAGE0,6);
                camera_row(0,W,6);
                @(negedge core_clk);
                expect_aw = 0;
            end
        join
        if (aw_count-aw_start != ROW_BURSTS || r_count-read_beats_before != FRAME_BEATS ||
            ar_count-ar_start != H*ROW_BURSTS)
            $fatal(1, "Wrong full-frame scanout or old-page reuse after the boundary");
        $display("PASS owned complete old/new scanout pixels_per_frame=%0d: late proof held old page until next VS",
                 FRAME_BEATS*16);

        camera_boundary();
        accept_fence(0,0,interrupted);
        if (interrupted.id <= second.id) $fatal(1, "Retired frame identity was reused again");
        arm_read_scoreboard(PAGE1);
        held_reads = ar_count;
        read_beats_before = r_count;
        hold_ar = 1;
        hold_r_tail = 1;
        display_boundary();
        wait (axi_arvalid === 1'b1);
        // A real scan miss, not a forced core boundary. Stop the pixel
        // clock just after the missing ACK would have been needed.
        @(negedge pix_clk);
        rd_en = 1;
        @(negedge pix_clk);
        rd_en = 0;
        pix_running = 0;
        late_read = 1;
        repeat (12) @(negedge core_clk);
        if ({slots_closed,frame_visible,read_enable,scan_enable} !== 4'b1001 ||
            axi_arvalid !== 1'b1 || axi_araddr !== PAGE1)
            $fatal(1, "Missed deadline did not revoke the session with the old AR retained");
        hold_ar = 0;
        wait (r_count == read_beats_before+15);
        @(negedge core_clk);
        if (buffer.read_idle !== 1'b0 || ar_count != held_reads+1)
            $fatal(1, "Read transport claimed idle before the retained tail");
        hold_r_tail = 0;
        wait (r_count == read_beats_before+16);
        @(negedge core_clk);
        pix_running = 1;
        repeat (12) @(negedge pix_clk);
        if ({slots_closed,frame_visible,scan_enable,read_enable} !== 4'b1000 ||
            ar_count != held_reads+1)
            $fatal(1, "Old read tail restarted the revoked scan after pixel clock resume");
        $display("PASS owned deadline closed session; old AR retained and delayed tail discarded after clock stop");

        @(negedge core_clk);
        expect_ar = 0;
        held_reads = ar_count;
        denied_aw = aw_count;
        set_ready(0);
        if ({slots_closed,frame_visible,scan_enable,read_enable} !== 4'b1000)
            $fatal(1, "DDR loss did not revoke and close the old session");
        session_epoch = session_epoch + 1;
        set_ready(1);
        reply(interrupted,1,1,0);
        display_boundary();
        camera_boundary();
        camera_row(0,W,5);
        if ({slots_closed,frame_visible,fence_req_valid,scan_enable} !== 4'b1000 ||
            aw_count != denied_aw || ar_count != held_reads)
            $fatal(1, "Restored ready or an old proof reopened a cold-closed session");
        $display("PASS iq_frame_slots_tb owned");
        $finish;
    end
`else
    initial begin : legacy
        repeat (14) @(negedge core_clk);
        pll_locked = 1;
        set_ready(1);
        arm_write_scoreboard(PAGE1,1);
        camera_boundary();
        camera_row(0,W,1);
        arm_write_scoreboard(PAGE0,2);
        camera_boundary();
        camera_row(0,W,2);
        wait (scan_enable === 1'b1);
        arm_read_scoreboard(PAGE1);
        display_boundary();
        wait (r_count == ROW_BEATS);
        set_ready(0);
        if ({scan_enable,read_enable,axi_awvalid,axi_arvalid} !== 4'b0 ||
            aw_count != 2*ROW_BURSTS || ar_count != ROW_BURSTS)
            $fatal(1, "Legacy clean interruption did not reach the expected state");
        set_ready(1);
        arm_write_scoreboard(PAGE1,3);
        camera_boundary();
        camera_row(0,W,3);

        arm_write_scoreboard(PAGE0,4);
        hold_aw = 1;
        hold_ar = 1;
        camera_boundary();
        camera_row(0,W,4);
        wait (scan_enable && axi_awvalid);
        arm_read_scoreboard(PAGE0);
        display_boundary();
        wait (axi_arvalid === 1'b1);
        @(negedge core_clk);
        if (axi_awvalid !== 1'b1 || axi_awaddr !== PAGE0 || axi_araddr !== PAGE0)
            $fatal(1, "Expected overlapping old-style AW and AR at page zero");
        hold_aw = 0;
        hold_ar = 0;
        @(posedge core_clk);
        if ({axi_awvalid,axi_awready,axi_arvalid,axi_arready} !== 4'b1111)
            $fatal(1, "Expected both commands to be accepted on the same edge");
        $display("REPRO iq_frame_slots_tb old AW=%07h AR=%07h", axi_awaddr,axi_araddr);
        $finish;
    end
`endif

    initial #150000000 $fatal(1, "Frame slot test timeout at AW=%0d W=%0d AR=%0d R=%0d",
                             aw_count,w_count,ar_count,r_count);
endmodule
