`timescale 1ns/1ps

module dual_dvp_service_tb;
    wire near_done, offset_done;
    dual_dvp_service_case near_phase (.finished(near_done));
    dual_dvp_service_case #(.REAR_START_OFFSET(137)) offset_phase (.finished(offset_done));
    initial begin
        wait (near_done && offset_done);
        $display("PASS dual_dvp_service_tb");
        $finish;
    end
    initial begin #2000000; $fatal(1, "dual DVP service timeout"); end
endmodule

module dual_dvp_service_case #(
    parameter integer REAR_START_OFFSET = 0
) (output reg finished = 0);
    localparam integer W = 256, H = 8, HA = 400, VA = 12, FRAMES = 6, HOLD = 660;
    localparam integer BEATS = W*H/16, SPAN = BEATS*8;
    localparam [27:0] F0 = 28'h10000, F1 = F0+SPAN, R0 = F1+SPAN, R1 = R0+SPAN;
    localparam [63:0] EPOCHS = {32'd29, 32'd17};
    localparam [FRAMES-1:0] ALL_FRAMES = '1;
    reg clk = 0, pix = 0, reset_n = 1, ddr_ready = 0, cfg_valid = 0;
    always #5 clk = !clk;
    initial begin #1.25; forever #9 pix = !pix; end
    GTP_GRS GRS_INST (.GRS_N(1'b1));

    wire cfg_ready, configured, cfg_rejected;
    wire [1:0] stream_ready, stream_fault, ev_valid, ev_ready;
    wire [247:0] ev_data;
    wire [1:0] req_valid, req_slot, req_complete, req_ready, rsp_ready, rsp_rejected;
    wire [63:0] req_epoch, req_id;
    wire [55:0] req_base;
    reg [1:0] rsp_valid = 0, rsp_slot = 0;
    reg [63:0] rsp_epoch = 0, rsp_id = 0;
    wire [1:0] shown, updated, dropped, bad, lane_fault, missing;
    wire [63:0] shown_id, presented_count, distinct_count, incomplete_count;
    wire [3:0] published;
    wire shared_fault, scan_fault, video_valid;
    wire [23:0] video_rgb;

    wire [27:0] awaddr, araddr;
    wire [3:0] awlen, arlen, awid, arid;
    wire awvalid, arvalid;
    wire [255:0] wdata;
    wire [31:0] wstrb;
    reg [255:0] memory [0:4*BEATS-1];
    reg w_active = 0, r_active = 0, pause_started = 0, pause_active = 0;
    reg [3:0] widx = 0, ridx = 0, wid = 0;
    integer wbeat = 0, rbeat = 0, read_wait = 0, cycle = 0;
    integer pause_ticks = 0;
    reg [1:0] blocked_writers = 0;
    reg [31:0] paused_frame;
    time row_ready_at = 0, row_due_at = 0;
    wire awready = !w_active && !r_active && cycle%4 != 0;
    wire arready = !w_active && !r_active && cycle%5 != 0;
    wire wready = w_active && cycle%3 != 0;
    wire rvalid = r_active && read_wait == 0 && cycle%7 != 0;

    dual_camera_video_core #(
        .FRAME_WIDTH(W), .FRAME_HEIGHT(H), .H_ACTIVE(HA), .H_FRONT(16), .H_SYNC(4),
        .H_BACK(12), .V_ACTIVE(VA), .V_FRONT(1), .V_SYNC(1), .V_BACK(2)
    ) dut (
        .ddr_clk(clk), .pixel_clk(pix), .reset_n(reset_n), .ddr_ready(ddr_ready),
        .transport_reset_n(1'b0), .transport_link_ready(1'b0), .transport_admit(1'b0),
        .config_valid(cfg_valid), .config_ready(cfg_ready), .config_bases({R1,R0,F1,F0}),
        .config_rejected(cfg_rejected), .storage_configured(configured), .stream_ready(stream_ready),
        .invalidate(2'b00), .active_epoch(EPOCHS), .stream_epoch(EPOCHS), .event_valid(ev_valid),
        .event_ready(ev_ready), .event_data(ev_data), .frame_start_ready(),
        .fence_req_valid(req_valid), .fence_req_slot(req_slot), .fence_req_complete(req_complete),
        .fence_req_ready(req_ready), .fence_req_epoch(req_epoch), .fence_req_frame_id(req_id),
        .fence_req_base(req_base), .fence_rsp_valid(rsp_valid), .fence_rsp_slot(rsp_slot),
        .fence_rsp_quiescent(rsp_valid), .fence_rsp_visible(rsp_valid),
        .fence_rsp_ready(rsp_ready), .fence_rsp_rejected(rsp_rejected),
        .fence_rsp_epoch(rsp_epoch), .fence_rsp_frame_id(rsp_id), .display_valid(shown),
        .display_updated(updated), .display_frame_id(shown_id), .published(published),
        .start_dropped(dropped), .bad_frame_end(bad), .lane_fault(lane_fault),
        .shared_fault(shared_fault), .scan_fault(scan_fault), .video_de(), .video_hsync(),
        .video_vsync(), .video_camera_valid(video_valid), .video_rgb888(video_rgb),
        .missing_line(missing), .presented(), .distinct_presented(), .incomplete(),
        .presented_count(presented_count), .distinct_count(distinct_count),
        .incomplete_count(incomplete_count), .axi_awaddr(awaddr), .axi_awlen(awlen),
        .axi_awuser_id(awid), .axi_awvalid(awvalid), .axi_awready(awready), .axi_wdata(wdata),
        .axi_wstrb(wstrb), .axi_wready(wready), .axi_wusero_id(wid), .axi_wusero_last(&widx),
        .axi_araddr(araddr), .axi_arlen(arlen), .axi_aruser_id(arid), .axi_arvalid(arvalid),
        .axi_arready(arready), .axi_rdata(memory[rbeat+ridx]), .axi_rid(4'd2),
        .axi_rlast(&ridx), .axi_rvalid(rvalid)
    );

    function automatic [15:0] pattern(input integer cam, frame, x, y);
        pattern = 16'(16'h7529 ^ (cam*16'hd719) ^ (frame*16'h165d) ^ (x*16'h29eb) ^ (y*16'h0789));
    endfunction
    function automatic [23:0] expand(input [15:0] rgb);
        expand = {rgb[15:11],rgb[15:13],rgb[10:5],rgb[10:9],rgb[4:0],rgb[4:2]};
    endfunction
    task automatic check(input logic ok, input string reason);
        if (ok !== 1'b1) $fatal(1, "rear_phase=%0d: %s at %t", REAR_START_OFFSET, reason, $time);
    endtask

    wire [31:0] good [0:1], sensor_bad [0:1];
    reg [3:0] writable = 0, visible = 0;
    integer slot_frame [0:3], writes [0:3];
    integer sent [0:1], taken [0:1], peak [0:1], pause_events [0:1];
    reg [FRAMES-1:0] admitted [0:1], rejected [0:1], published_ids [0:1];
    integer pub_count [0:1], display_updates [0:1];

    generate for (genvar c = 0; c < 2; c = c+1) begin : camera
        // Equal 84 us frame period at two different PCLKs, with fixed blanking.
        localparam integer HALF = c ? 7 : 6, PERIOD = c ? 6000 : 7000;
        localparam integer LEAD_BLANK = 1200, LINE_BLANK = 8;
        reg pclk = 0, vsync = 0, href = 0;
        reg [7:0] data = 0;
        initial begin #(0.375 + c*0.25); forever #(HALF) pclk = !pclk; end
        cam0_ddr_capture #(.FRAME_WIDTH(W), .FRAME_HEIGHT(H)) capture (
            .session_reset_n(reset_n), .pclk(pclk), .ddr_clk(clk), .capture_grant(ddr_ready),
            .dvp_vsync(vsync), .dvp_href(href), .dvp_d(data), .event_ready(ev_ready[c]),
            .stream_ready(stream_ready[c]), .stream_fault(stream_fault[c]), .event_valid(ev_valid[c]),
            .event_data(ev_data[124*c+:124]), .pclk_reset_n(), .frame_done(), .frame_good(),
            .good_frames(good[c]), .bad_frames(sensor_bad[c])
        );
        task automatic byte_at_edge(input bit v, h, input [7:0] d);
            @(negedge pclk);
            {vsync,href,data} = {v,h,d};
        endtask
        initial begin
            reg [15:0] rgb;
            wait (capture.capture_started);
            repeat (c ? REAR_START_OFFSET : 0) byte_at_edge(0,0,0);
            for (integer id = 0; id < FRAMES; id = id+1) begin
                byte_at_edge(1,0,0);
                repeat (LEAD_BLANK) byte_at_edge(0,0,0);
                for (integer y = 0; y < H; y = y+1) begin
                    for (integer x = 0; x < W; x = x+1) begin
                        rgb = pattern(c,id,x,y);
                        byte_at_edge(0,1,{rgb[4:0],rgb[10:8]});
                        byte_at_edge(0,1,{rgb[7:5],rgb[15:11]});
                    end
                    repeat (LINE_BLANK) byte_at_edge(0,0,0);
                end
                repeat (PERIOD-1-LEAD_BLANK-H*(2*W+LINE_BLANK)) byte_at_edge(0,0,0);
            end
            byte_at_edge(1,0,0);  // Close the last driven frame, with no further active pixels.
            byte_at_edge(0,0,0);
        end

        wire [123:0] e = ev_data[124*c+:124];
        wire [31:0] frame = dut.store.lane[c].ingress.pending_id;
        wire slot_bit = dut.store.lane[c].ingress.granted_slot;
        integer slot, fence_wait = 0, last_sof = -1, eof_count = 0, last_shown = -1;
        integer pause_sent = 0;
        reg prior_boundary = 0;
        assign req_ready[c] = fence_wait == 0 && !rsp_valid[c];
        initial begin
            sent[c] = 0; taken[c] = 0; peak[c] = 0; pause_events[c] = 0;
            admitted[c] = 0; rejected[c] = 0; published_ids[c] = 0;
            pub_count[c] = 0; display_updates[c] = 0;
        end
        // Accepted but not consumed includes the sink output register.
        always @(posedge pclk) if (capture.events.write_enable) sent[c] <= sent[c]+1;
        always @(sent[c] or taken[c]) if (sent[c]-taken[c] > peak[c]) peak[c] = sent[c]-taken[c];
        always @(posedge clk) if (ddr_ready) begin
            if (ev_valid[c] && ev_ready[c]) begin
                taken[c] <= taken[c]+1;
                if (e[123]) begin
                    check(e[79:48] == last_sof+1, "sensor SOF out of order");
                    last_sof <= e[79:48];
                end
                if (e[122]) begin
                    check(e[123] && e[121] && e[111:80] == eof_count &&
                          e[79:48] == eof_count+1, "wrong combined EOF/SOF");
                    eof_count <= eof_count+1;
                end
            end
            if (dut.store.lane[c].ingress.start_granted) begin
                slot = 2*c+int'(slot_bit);
                check(frame == last_sof && frame <= FRAMES && !writable[slot] &&
                      (!shown[c] || dut.display_base[28*c+:28] != F0+slot*SPAN),
                      "wrong grant or grant of a held page");
                if (frame < FRAMES) begin
                    check(!admitted[c][frame] && !rejected[c][frame], "duplicate frame admission");
                    admitted[c][frame] <= 1;
                end
                slot_frame[slot] <= frame;
                writes[slot] <= 0;
                visible[slot] <= 0;
                writable[slot] <= 1;
            end
            if (dropped[c] && frame < FRAMES) begin
                check(frame == last_sof && !admitted[c][frame] && !rejected[c][frame] &&
                      ev_valid[c] && !ev_ready[c], "dropped frame was consumed or admitted");
                rejected[c][frame] <= 1;
            end
            if (req_valid[c] && req_ready[c]) begin
                slot = 2*c+int'(req_slot[c]);
                check(writable[slot] && writes[slot] == BEATS && req_complete[c] &&
                      req_base[28*c+:28] == F0+slot*SPAN && req_epoch[32*c+:32] == EPOCHS[32*c+:32] &&
                      req_id[32*c+:32] == slot_frame[slot] && req_id[32*c+:32] < good[c],
                      "incomplete page or wrong frame sent to fence");
                rsp_slot[c] <= req_slot[c];
                rsp_epoch[32*c+:32] <= req_epoch[32*c+:32];
                rsp_id[32*c+:32] <= req_id[32*c+:32];
                fence_wait <= 5;
            end else if (fence_wait != 0) begin
                fence_wait <= fence_wait-1;
                if (fence_wait == 1) rsp_valid[c] <= 1;
            end else if (rsp_valid[c] && rsp_ready[c]) begin
                slot = 2*c+int'(rsp_slot[c]);
                writable[slot] <= 0;
                visible[slot] <= 1;
                rsp_valid[c] <= 0;
            end
            if (|published[2*c+:2]) begin
                slot = 2*c+int'(published[2*c+1]);
                check(published[2*c+:2] != 3 && visible[slot] &&
                      admitted[c][slot_frame[slot]] && !published_ids[c][slot_frame[slot]],
                      "published before fence, or published a duplicate/bad frame");
                published_ids[c][slot_frame[slot]] <= 1;
                pub_count[c] <= pub_count[c]+1;
            end
            if (updated[c]) begin
                check(prior_boundary && dut.scan_y >= VA && shown[c] &&
                      published_ids[c][shown_id[32*c+:32]] && int'(shown_id[32*c+:32]) > last_shown,
                      "display changed outside vblank or used an unordered/unpublished frame");
                display_updates[c] <= display_updates[c]+1;
                last_shown <= shown_id[32*c+:32];
            end
            prior_boundary <= dut.display_boundary[c];
            if (pause_active && read_wait == HOLD) pause_sent <= sent[c];
            if (pause_active && read_wait == 1) pause_events[c] <= sent[c]-pause_sent;
        end
    end endgenerate

    integer sw, sr, xw, yw;
    always @(posedge clk) if (ddr_ready) begin
        cycle <= cycle+1;
        check({stream_fault,lane_fault,shared_fault,scan_fault,bad,cfg_rejected,rsp_rejected} == 0,
              "unexpected FIFO, native, raster, frame, or fence fault");
        check(!(awvalid && awready && arvalid && arready), "two simultaneous native transactions");
        if (awvalid && awready) begin
            sw = (awaddr-F0)/SPAN;
            check(awaddr >= F0 && sw < 4 && awlen == 15 && awid == sw/2 &&
                  writable[sw] && awaddr == F0+sw*SPAN+writes[sw]*8 &&
                  (!shown[sw/2] || awaddr < dut.display_base[28*(sw/2)+:28] ||
                   awaddr >= dut.display_base[28*(sw/2)+:28]+SPAN),
                  "out-of-order native write or overwrite of display lease");
            wbeat <= (awaddr-F0)/8;
            widx <= 0;
            wid <= awid;
            w_active <= 1;
        end
        if (wready) begin
            sw = wbeat/BEATS;
            xw = 16*(writes[sw]%(W/16));
            yw = writes[sw]/(W/16);
            check(wstrb == '1 && yw < H, "bad native write extent or strobes");
            for (integer k = 0; k < 16; k = k+1)
                check(wdata[16*k+:16] === pattern(sw/2,slot_frame[sw],xw+k,yw),
                      "wrong pixel in native writer");
            memory[wbeat+widx] <= wdata;
            writes[sw] <= writes[sw]+1;
            widx <= widx+1'b1;
            if (&widx) w_active <= 0;
        end
        if (arvalid && arready) begin
            sr = (araddr-F0)/SPAN;
            check(araddr >= F0 && sr < 4 && arlen == 15 && arid == 2 && visible[sr] &&
                  shown[sr/2] && araddr >= dut.display_base[28*(sr/2)+:28] &&
                  araddr < dut.display_base[28*(sr/2)+:28]+SPAN && araddr%128 == 0 &&
                  (sr < 2 || ((araddr-F0-sr*SPAN)/(W/2))%2 == 0),
                  "read outside a ready lease or wrong rear row");
            rbeat <= (araddr-F0)/8;
            ridx <= 0;
            r_active <= 1;
            read_wait <= 4+cycle%4;
            if (!pause_started && shown == 3 && araddr == dut.display_base[27:0]+2*(W/2)) begin
                read_wait <= HOLD;
                pause_started <= 1;
                pause_active <= 1;
                paused_frame <= shown_id[31:0];
            end
        end
        if (read_wait != 0) read_wait <= read_wait-1;
        if (pause_active) begin
            pause_ticks <= pause_ticks+1;
            blocked_writers <= blocked_writers | dut.store.c_cmd_valid[1:0];
            if (read_wait == 1) pause_active <= 0;
        end
        if (rvalid) begin
            ridx <= ridx+1'b1;
            if (&ridx) r_active <= 0;
        end
    end

    // Compare every pixel against the owned frame, not against returned read data.
    always @(posedge pix) if (dut.raster_reset_n) begin
        integer x, y, c, source_x, source_y;
        x = dut.scan_x;
        y = dut.scan_y;
        c = x < W ? 0 : 1;
        source_x = c ? 2*(x-W) : x;
        source_y = c ? 2*y : y;
        if (pause_started && row_ready_at == 0)
            for (integer b = 0; b < 2; b = b+1)
                if (dut.scanout.line_valid[b] && dut.scanout.line_desc[b][47:0] == {paused_frame,16'd2})
                    row_ready_at = $time;
        if (pause_started && row_due_at == 0 && x == 0 && y == 2 && shown_id[31:0] == paused_frame)
            row_due_at = $time;
        #1;
        check(missing == 0, "line deadline missed");
        if (shown[c] && source_x < W && source_y < H)
            check(video_valid && video_rgb === expand(pattern(c,shown_id[32*c+:32],source_x,source_y)),
                  "active display pixel missing, mixed, torn, or incorrect");
        else
            check(!video_valid && video_rgb === 0, "pixel leaked outside a ready display window");
    end

    initial begin
        #1 reset_n = 0;
        repeat (8) @(negedge clk);
        reset_n = 1;
        while (!cfg_ready) @(negedge clk);
        cfg_valid = 1;
        @(negedge clk);
        cfg_valid = 0;
        ddr_ready = 1;
        wait (good[0] == FRAMES && good[1] == FRAMES);
        repeat (4) begin
            do @(negedge pix); while (dut.scan_x != 0 || dut.scan_y != VA);
        end
        check(configured && pause_ticks == HOLD && blocked_writers == 3 &&
              row_ready_at != 0 && row_due_at > row_ready_at && incomplete_count == 0,
              "pause did not contend with both writers or did not meet the row deadline");
        for (integer c = 0; c < 2; c = c+1) begin
            check(sensor_bad[c] == 0 && sent[c] == taken[c] && peak[c] > 0 && pause_events[c] > 64 &&
                  (admitted[c] | rejected[c]) == ALL_FRAMES && admitted[c] == published_ids[c] &&
                  pub_count[c] >= 3 && pub_count[c] == display_updates[c] &&
                  distinct_count[32*c+:32] == pub_count[c] &&
                  presented_count[32*c+:32] >= distinct_count[32*c+:32],
                  "wrong acceptance, publication, display counts, or unexercised FIFO service");
            $display("DVP_SERVICE rear_offset=%0d lane=%0d input_good=%0d admitted=%0d published=%0d drop=%0d shown=%0d distinct=%0d peak_pending=%0d events_during_pause=%0d",
                     REAR_START_OFFSET,c,good[c],$countones(admitted[c]),pub_count[c],$countones(rejected[c]),
                     presented_count[32*c+:32],distinct_count[32*c+:32],peak[c],pause_events[c]);
        end
        $display("DVP_PAUSE rear_offset=%0d hold_cycles=%0d writer_mask=%b row2_margin_ns=%0d missed_lines=0",
                 REAR_START_OFFSET,pause_ticks,blocked_writers,row_due_at-row_ready_at);
        finished = 1;
    end
endmodule
