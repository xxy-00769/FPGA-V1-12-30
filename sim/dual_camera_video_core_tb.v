`timescale 1ns/1ps

module dual_camera_video_core_tb;
    wire short_done, pressure_done, cam0_done;
    dual_camera_video_core_case short_case (.finished(short_done));
    dual_camera_video_core_case #(.FULL_LOAD(1)) pressure_case (.finished(pressure_done));
    dual_camera_video_core_case #(.FULL_LOAD(1), .CAM0_ONLY(1)) cam0_case (.finished(cam0_done));
    initial begin
        wait (short_done && pressure_done && cam0_done);
        $display("PASS dual_camera_video_core_tb");
        $finish;
    end
endmodule

module cam0_video_fifo_pressure_tb;
    wire finished;
    dual_camera_video_core_case #(.FULL_LOAD(1), .CAM0_ONLY(1), .FIFO_PRESSURE(1))
        cam0_case (.finished(finished));
    initial begin
        wait (finished);
        $display("PASS cam0_video_fifo_pressure_tb");
        $finish;
    end
endmodule

module cam0_line_service_tb;
    wire finished;
    dual_camera_video_core_case #(.FULL_LOAD(1), .CAM0_ONLY(1), .LINE_SERVICE(1))
        cam0_case (.finished(finished));
    initial begin
        wait (finished);
        $display("PASS cam0_line_service_tb");
        $finish;
    end
endmodule

module ddr_hdmi_pattern_tb;
    wire finished, minimum_finished;
    dual_camera_video_core_case #(.FULL_LOAD(1), .CAM0_ONLY(1), .DDR_PATTERN(1))
        pattern_case (.finished(finished));
    ddr_pattern_minimum_case minimum_case (.finished(minimum_finished));
    initial begin
        wait (finished && minimum_finished);
        $display("PASS ddr_hdmi_pattern_tb");
        $finish;
    end
endmodule

module ddr_pattern_minimum_case(output reg finished=0);
    reg clk=0, reset_n=0, start_valid=0, ready=0;
    reg [31:0] id=0;
    wire start_ready, valid;
    wire [123:0] data;
    always #5 clk=~clk;
    ddr_test_pattern_source #(.FRAME_WIDTH(16), .FRAME_HEIGHT(1)) dut (
        .clk(clk), .reset_n(reset_n), .start_valid(start_valid), .start_ready(start_ready),
        .sink_start_ready(1'b1), .start_frame_id(id),
        .event_valid(valid), .event_ready(ready), .event_data(data)
    );
    task automatic next_event(input [123:0] expected);
        repeat (2) begin
            @(negedge clk);
            if (!valid || data !== expected) $fatal(1,"minimum geometry wrong or unstable event");
        end
        ready=1;
        @(negedge clk);
        ready=0;
    endtask
    task automatic verify_id(input [31:0] frame_id);
        reg [15:0] expected_pixel;
        if (!start_ready || valid) $fatal(1,"minimum geometry not idle");
        id=frame_id;
        start_valid=1;
        @(negedge clk);
        start_valid=0;
        id=~frame_id;
        next_event({4'b1000,8'd0,32'd0,frame_id,48'd0});
        for (integer x=0; x<16; x=x+1) begin
            case (x)
                1: expected_pixel=frame_id[15:0];
                2: expected_pixel=frame_id[31:16];
                14: expected_pixel=~frame_id[31:16];
                15: expected_pixel=~frame_id[15:0];
                default: expected_pixel=frame_id[0] ? 16'hf81f : 16'hffff;
            endcase
            next_event({4'b0001,8'd0,32'd0,frame_id,16'd0,16'(x),expected_pixel});
        end
        next_event({4'b0110,8'd0,frame_id,32'd0,48'd0});
    endtask
    initial begin
        repeat (2) @(negedge clk);
        reset_n=1;
        @(negedge clk);
        verify_id(32'd0);
        for (integer i=0; i<32; i=i+1) verify_id(32'd1 << i);
        $display("PASS ddr_pattern_minimum_full_id");
        finished=1;
    end
endmodule

module dual_camera_video_core_case #(
    parameter bit FULL_LOAD = 0, CAM0_ONLY = 0, FIFO_PRESSURE = 0, LINE_SERVICE = 0, DDR_PATTERN = 0
) (output reg finished = 0);
    localparam integer W = FULL_LOAD && !FIFO_PRESSURE ? 1280 : 256;
    localparam integer H = LINE_SERVICE ? 8 : (FULL_LOAD && !FIFO_PRESSURE ? 720 : 6);
    localparam integer HA = CAM0_ONLY ? W : (FULL_LOAD ? 1920 : 400);
    localparam integer VA = CAM0_ONLY ? H : (FULL_LOAD ? 1080 : 8);
    localparam integer HF = CAM0_ONLY ? 110 : (FULL_LOAD ? 88 : 16);
    localparam integer HS = CAM0_ONLY ? 40 : (FULL_LOAD ? 44 : 4);
    localparam integer HB = CAM0_ONLY ? 220 : (FULL_LOAD ? 148 : 12);
    localparam integer VF = CAM0_ONLY ? 5 : (FULL_LOAD ? 4 : 2);
    localparam integer VS = FULL_LOAD ? 5 : 1, VB = CAM0_ONLY ? 20 : (FULL_LOAD ? 36 : 2);
    localparam real PIXEL_HALF = CAM0_ONLY ? 13.469 : (FULL_LOAD ? 3.367 : 3.5);
    localparam integer HT = HA+HF+HS+HB, VT = VA+VF+VS+VB;
    localparam integer SPAN = W*H/2, BEATS = W*H/16;
    localparam [27:0] F0 = 28'h10000, F1 = F0+SPAN, R0 = F1+SPAN, R1 = R0+SPAN;
    localparam [111:0] BASES = {R1,R0,F1,F0};
    localparam integer DARK = 0, DUAL = 1, REPLACED = 2, LATE = 3, HELD = 4,
                       REVOKED = 5, REAR_ONLY = 6, BOTH_REPLACED = 7;
    reg clk = 0, pix = 0, full_pix = 0, reset_n = 0, ddr_ready = 0, core_running = 1, full_run = 1;
    always #5 if (core_running) clk = ~clk;
    initial begin #1.25; forever #(PIXEL_HALF) if (core_running) pix = ~pix; end
    initial if (!FULL_LOAD) begin #1.25; forever #3.5 if (full_run) full_pix = ~full_pix; end
    GTP_GRS GRS_INST (.GRS_N(1'b1));

    reg cfg_valid = 0;
    reg [111:0] cfg_bases = CAM0_ONLY ? {56'd0,F1,F0} : BASES;
    reg expect_config_reject = 0, expect_ddr_loss = 0, new_session = 0;
    wire cfg_ready, configured, cfg_rejected;
    reg [1:0] ev_valid = 0, invalidate = 0;
    wire [1:0] ev_ready, frame_start_ready;
    reg [247:0] ev_data = 0;
    wire [1:0] input_valid, input_ready;
    wire [247:0] input_data;
    reg pattern_start = 0;
    reg [31:0] pattern_frame_id = 0;
    localparam [31:0] PATTERN_ID0 = 32'h0123_4560, PATTERN_ID1 = 32'hb565_2461,
                      PATTERN_ID2 = PATTERN_ID0 ^ 32'h8000_0000;
    reg [31:0] pattern_write_id = 0, pattern_scan_id = 0;
    reg [255:0] pattern_first_tail;
    wire pattern_ready;
    localparam [63:0] EPOCHS = {32'd29,32'd17};
    wire [63:0] session_epochs = FIFO_PRESSURE && new_session ? {32'd29,32'd18} : EPOCHS;
    wire [1:0] req_valid, req_slot, req_complete, rsp_ready, rsp_rejected;
    wire [63:0] req_epoch, req_id;
    wire [55:0] req_base;
    reg [1:0] req_ready = 0, rsp_valid = 0, rsp_slot = 0, rsp_not_drained = 0;
    reg [63:0] rsp_epoch = 0, rsp_id = 0;
    wire [1:0] shown, updated, dropped, bad, lane_fault, missing;
    wire [63:0] shown_id;
    wire [3:0] published;
    wire [1:0] presented, distinct_presented, incomplete;
    wire [63:0] presented_count, distinct_count, incomplete_count;
    wire shared_fault, scan_fault, video_de, video_hs, video_vs, video_valid;
    wire [23:0] video_rgb;

    wire [27:0] awaddr, araddr;
    wire [3:0] awlen, arlen, awid, arid;
    wire awvalid, arvalid;
    wire [255:0] wdata;
    wire [31:0] wstrb;
    reg w_active = 0, r_active = 0, hold_r = 0, hold_w = 0;
    reg [3:0] w_id = 0, r_id = 0, w_idx = 0, r_idx = 0;
    reg [27:0] r_base = 0, blocked_address = 0;
    integer w_beat = 0, r_beat = 0, cycle = 0, read_delay = 0;
    integer live_write_bursts = 0, total_read_beats = 0, pattern_write_beats = 0;
    reg [255:0] memory [0:(CAM0_ONLY ? 2 : 4)*BEATS-1];
    reg [255:0] pending_tail;
    reg tail_pending = 0, drain_tail = 0, expect_late_row = 0;
    integer miss_pulses = 0;
    reg [3:0] writable = 0, visible = 0;
    integer writes [0:3];
    integer publications [0:1], switches [0:1];
    integer bad_ends = 0, dropped_starts = 0;
    wire awready = !w_active && !r_active && cycle % 4 != 0;
    wire arready = !w_active && !r_active && cycle % 5 != 0;
    wire wready = w_active && !hold_w && cycle % 3 != 0;
    wire rvalid = r_active && read_delay == 0 && cycle % 7 != 0 &&
                  !(hold_r && r_base == blocked_address);
    wire [255:0] rdata = rvalid ? memory[r_beat + r_idx] : 256'd0;
    reg saw_cancel = 0;

    dual_camera_video_core #(
        .FRAME_WIDTH(W), .FRAME_HEIGHT(H), .H_ACTIVE(HA), .H_FRONT(HF), .H_SYNC(HS),
        .H_BACK(HB), .V_ACTIVE(VA), .V_FRONT(VF), .V_SYNC(VS), .V_BACK(VB),
        .ENABLE_CAM1(!CAM0_ONLY)
    ) dut (
        .ddr_clk(clk), .pixel_clk(pix), .reset_n(reset_n), .ddr_ready(ddr_ready),
        .transport_reset_n(1'b0), .transport_link_ready(1'b0), .transport_admit(1'b0),
        .config_valid(cfg_valid), .config_ready(cfg_ready), .config_bases(cfg_bases),
        .config_rejected(cfg_rejected), .storage_configured(configured), .stream_ready(input_ready),
        .invalidate(invalidate), .active_epoch(session_epochs), .stream_epoch(session_epochs),
        .event_valid(input_valid), .event_ready(ev_ready), .event_data(input_data),
        .frame_start_ready(frame_start_ready),
        .fence_req_valid(req_valid), .fence_req_slot(req_slot), .fence_req_complete(req_complete),
        .fence_req_ready(req_ready), .fence_req_epoch(req_epoch), .fence_req_frame_id(req_id),
        .fence_req_base(req_base), .fence_rsp_valid(rsp_valid), .fence_rsp_slot(rsp_slot),
        .fence_rsp_quiescent(rsp_valid & ~rsp_not_drained), .fence_rsp_visible(rsp_valid),
        .fence_rsp_ready(rsp_ready), .fence_rsp_rejected(rsp_rejected),
        .fence_rsp_epoch(rsp_epoch), .fence_rsp_frame_id(rsp_id),
        .display_valid(shown), .display_updated(updated), .display_frame_id(shown_id),
        .published(published), .start_dropped(dropped), .bad_frame_end(bad), .lane_fault(lane_fault),
        .shared_fault(shared_fault), .scan_fault(scan_fault),
        .video_de(video_de), .video_hsync(video_hs), .video_vsync(video_vs),
        .video_camera_valid(video_valid), .video_rgb888(video_rgb), .missing_line(missing),
        .presented(presented), .distinct_presented(distinct_presented), .incomplete(incomplete),
        .presented_count(presented_count), .distinct_count(distinct_count), .incomplete_count(incomplete_count),
        .axi_awaddr(awaddr), .axi_awlen(awlen), .axi_awuser_id(awid), .axi_awvalid(awvalid),
        .axi_awready(awready), .axi_wdata(wdata), .axi_wstrb(wstrb), .axi_wready(wready),
        .axi_wusero_id(w_id), .axi_wusero_last(&w_idx), .axi_araddr(araddr),
        .axi_arlen(arlen), .axi_aruser_id(arid), .axi_arvalid(arvalid), .axi_arready(arready),
        .axi_rdata(rdata), .axi_rid(r_id), .axi_rlast(&r_idx), .axi_rvalid(rvalid)
    );

    function automatic [15:0] pattern(input integer slot, x, y, input [31:0] frame_id=32'd0);
        if (!DDR_PATTERN)
            pattern = {5'(4+slot*7+y+x/64),6'(x*3+y*13+slot),5'(x+y*5+slot*11)} ^
                      (new_session ? 16'hbb63 : 16'd0);
        else if (y == 0 && x == 1)
            pattern = frame_id[15:0];
        else if (y == 0 && x == 2)
            pattern = frame_id[31:16];
        else if (y == H-1 && x == W-2)
            pattern = ~frame_id[31:16];
        else if (y == H-1 && x == W-1)
            pattern = ~frame_id[15:0];
        else if (x == 0 || x == W-1 || y == 0 || y == H-1)
            pattern = frame_id[0] ? 16'hf81f : 16'hffff;
        else if (y < H/2) begin
            case ((8*x)/W)
                0: pattern = 16'h0000;
                1: pattern = 16'hffff;
                2: pattern = 16'hf800;
                3: pattern = 16'h07e0;
                4: pattern = 16'h001f;
                5: pattern = 16'hffe0;
                6: pattern = 16'h07ff;
                7: pattern = 16'hf81f;
                default: pattern = 'x;
            endcase
        end else begin
            pattern = 16'((x%32)*2048 + ((y%32)^((x/32)%32))*64 + ((x/1024)%2)*32 + y/32);
            if (frame_id[0]) pattern = ~pattern;
        end
    endfunction
    function automatic [23:0] expand(input [15:0] rgb);
        expand = {8'((rgb[15:11]*8)+(rgb[15:11]/4)),
                  8'((rgb[10:5]*4)+(rgb[10:5]/16)),
                  8'((rgb[4:0]*8)+(rgb[4:0]/4))};
    endfunction
    task automatic check(input logic ok, input string reason);
        if (ok !== 1'b1) $fatal(1, "%s at %t", reason, $time);
    endtask
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic send_event(input integer c, input [123:0] item);
        ev_data[c*124+:124] = item;
        ev_valid[c] = 1;
        do @(posedge clk); while (!ev_ready[c]);
        tick;
        ev_valid[c] = 0;
    endtask
    task automatic frame(input integer c, slot, input [31:0] id);
        tick;
        writable[slot] = 1;
        if (DDR_PATTERN) begin
            pattern_write_id = id;
            pattern_frame_id = id;
            pattern_start = 1;
            do @(posedge clk); while (!pattern_ready);
            tick;
            pattern_start = 0;
            pattern_frame_id = ~id;
        end else begin
            send_event(c, {4'b1000,8'd0,32'd0,id,48'd0});
            for (integer y = 0; y < H; y = y+1)
                for (integer x = 0; x < W; x = x+1)
                    send_event(c, {4'b0001,8'd0,32'd0,id,y[15:0],x[15:0],pattern(slot,x,y)});
            send_event(c, {4'b0110,8'd0,id,32'd0,48'd0});
        end
        while (!req_valid[c]) tick;
        check(writes[slot] == BEATS && req_complete[c] &&
              req_base[c*28+:28] == F0+slot*SPAN && req_slot[c] == (slot%2) &&
              req_epoch[c*32+:32] == EPOCHS[c*32+:32] && req_id[c*32+:32] == id,
              "fence before all admitted writes or wrong fence identity");
        req_ready[c] = 1;
        tick;
        req_ready[c] = 0;
        repeat (3) tick;
        if (DDR_PATTERN && id == PATTERN_ID2) begin
            check(slot == 0 && !visible[slot] && shown_id[31:0] == PATTERN_ID1 &&
                  publications[0] == 2 && tail_pending &&
                  memory[BEATS-1] === pattern_first_tail && memory[BEATS-1] !== pending_tail,
                  "recycled same-parity page did not retain a distinguishable stale tail");
            drain_tail = 1;
            tick;
            drain_tail = 0;
            check(!tail_pending && memory[BEATS-1] === pending_tail, "recycled pattern tail did not drain");
        end
        writable[slot] = 0;
        visible[slot] = 1;
        rsp_epoch[c*32+:32] = EPOCHS[c*32+:32];
        rsp_id[c*32+:32] = id;
        rsp_slot[c] = slot%2;
        rsp_valid[c] = 1;
        @(posedge clk);
        check(rsp_ready[c] && !rsp_rejected[c], "scripted fence response rejected");
        tick;
        rsp_valid[c] = 0;
    endtask

    // Scripted pin responder with a scoreboard. It assumes write visibility
    // only when the test explicitly returns the synthetic fence.
    integer slot_w, slot_r, row_w, col_w;
    always @(posedge clk) begin
        if (!reset_n) begin
            w_active <= 0;
            r_active <= 0;
            saw_cancel <= 0;
            live_write_bursts <= 0;
            total_read_beats <= 0;
            pattern_write_beats <= 0;
            bad_ends <= 0;
            dropped_starts <= 0;
            for (integer s = 0; s < 4; s = s+1) writes[s] <= 0;
            for (integer c = 0; c < 2; c = c+1) begin
                publications[c] <= 0;
                switches[c] <= 0;
            end
        end else begin
            cycle <= cycle+1;
            check((expect_ddr_loss || {lane_fault,shared_fault,scan_fault} == 0) &&
                  (!cfg_rejected || expect_config_reject) &&
                  (CAM0_ONLY || {dropped,bad} == 0),
                  "unexpected pipeline fault");
            if (dropped[0]) dropped_starts <= dropped_starts+1;
            if (bad[0]) bad_ends <= bad_ends+1;
            if (CAM0_ONLY)
                check({ev_ready[1],req_valid[1],rsp_ready[1],shown[1],updated[1],published[3:2],
                       dut.display_boundary[1],dut.display_idle[1],dropped[1],bad[1]} === 0,
                      "inactive CAM1 participated in CAM0-only pipeline");
            if (awvalid && awready) begin
                slot_w = (awaddr-F0)/SPAN;
                if ((awaddr >= F0 && slot_w < (CAM0_ONLY ? 2 : 4) && awid == slot_w/2 && awlen == 15 &&
                     writable[slot_w] && (!DDR_PATTERN || !visible[slot_w]) &&
                     awaddr == F0+slot_w*SPAN+writes[slot_w]*8) !== 1'b1)
                    $fatal(1, "write address %h, slot %0d, client %0d, len %0d, writable %b at %t",
                           awaddr,slot_w,awid,awlen,writable,$time);
                w_id <= awid;
                w_idx <= 0;
                w_beat <= (awaddr-F0)/8;
                w_active <= 1;
                if (shown == (CAM0_ONLY ? 1 : 3)) live_write_bursts <= live_write_bursts+1;
            end
            if (wready) begin
                slot_w = w_beat/BEATS;
                row_w = writes[slot_w]/(W/16);
                col_w = 16*(writes[slot_w]%(W/16));
                check(wstrb == '1, "partial strobe for full-frame input");
                for (integer l = 0; l < 16; l = l+1)
                    check(wdata[16*l+:16] == pattern(slot_w,col_w+l,row_w,pattern_write_id), "write data mismatch");
                if (DDR_PATTERN) pattern_write_beats <= pattern_write_beats+1;
                // Model acceptance without read visibility, not an HMIC_S timing guarantee.
                if (LINE_SERVICE && w_beat+w_idx == 2*BEATS-1) begin
                    pending_tail <= wdata;
                    tail_pending <= 1;
                    memory[w_beat+w_idx] <= ~wdata;
                end else if (DDR_PATTERN && pattern_write_id == PATTERN_ID2 && w_beat+w_idx == BEATS-1) begin
                    pending_tail <= wdata;
                    tail_pending <= 1;
                end else memory[w_beat+w_idx] <= wdata;
                writes[slot_w] <= writes[slot_w]+1;
                w_idx <= w_idx+1'b1;
                if (&w_idx) w_active <= 0;
            end
            if ((LINE_SERVICE || DDR_PATTERN) && drain_tail) begin
                check(tail_pending && !w_active, "unexpected simulated drain");
                memory[DDR_PATTERN ? BEATS-1 : 2*BEATS-1] <= pending_tail;
                tail_pending <= 0;
            end
            if (arvalid && arready) begin
                slot_r = (araddr-F0)/SPAN;
                check(araddr >= F0 && slot_r < (CAM0_ONLY ? 2 : 4) && arid == 2 && arlen == 15 &&
                      (araddr-F0)%128 == 0 && visible[slot_r] && shown[slot_r/2] &&
                      (slot_r < 2 || ((araddr-F0-slot_r*SPAN)/(W/2))%2 == 0),
                      "read of unpublished/wrong slot or non-sampled rear row");
                check(araddr >= dut.display_base[28*(slot_r/2)+:28] &&
                      araddr < dut.display_base[28*(slot_r/2)+:28]+SPAN, "read outside active lease");
                if (DDR_PATTERN)
                    check(total_read_beats < 3*BEATS &&
                          araddr == (total_read_beats/BEATS == 1 ? F1 : F0) + 8*(total_read_beats % BEATS),
                          "pattern read skipped, repeated or reordered a burst");
                r_id <= arid;
                r_idx <= 0;
                r_beat <= (araddr-F0)/8;
                r_base <= araddr;
                r_active <= 1;
                read_delay <= FULL_LOAD ? 8+(cycle%9) : 0;
            end
            if (read_delay != 0) read_delay <= read_delay-1;
            if (rvalid) begin
                total_read_beats <= total_read_beats+1;
                r_idx <= r_idx+1'b1;
                if (&r_idx) r_active <= 0;
            end
            if (r_active && dut.read_cancel) saw_cancel <= 1;
            if (dut.display_boundary != 0) check(!r_active, "switched before old native read drained");
            for (integer c = 0; c < 2; c = c+1) begin
                if (|published[2*c+:2]) begin
                    check(published[2*c+:2] != 3 &&
                          |(published[2*c+:2] & visible[2*c+:2]), "publication without fence");
                    publications[c] <= publications[c]+1;
                end
                if (updated[c]) begin
                    if (CAM0_ONLY) check(px_y >= VA, "CAM0 display slot changed outside vertical blanking");
                    switches[c] <= switches[c]+1;
                end
            end
        end
    end

    integer px_x = 0, px_y = 0, mode = DARK;
    integer front_pixels = 0, rear_pixels = 0, late_pixels = 0;
    integer source_x, source_y, source_slot;
    reg allow_pixel, require_pixel;
    reg front_at_head, rear_at_head;
    always @(posedge pix) begin
        if (!dut.raster_reset_n) begin
            px_x = 0;
            px_y = 0;
            front_pixels = 0;
            rear_pixels = 0;
            late_pixels = 0;
        end else begin
            #1;
            check(video_de === (px_x < HA && px_y < VA) &&
                  video_hs === (px_x >= HA+HF && px_x < HA+HF+HS) &&
                  video_vs === (px_y >= VA+VF && px_y < VA+VF+VS),
                  "output sync not aligned with the pixel");
            if (CAM0_ONLY)
                check({missing[1],presented[1],distinct_presented[1],incomplete[1],
                       presented_count[63:32],distinct_count[63:32],incomplete_count[63:32]} === 0,
                      "inactive CAM1 produced scan statistics");
            if (|presented || |distinct_presented || |incomplete) begin
                check((distinct_presented & ~presented) == 0 && (incomplete & presented) == 0,
                      "inconsistent display statistics pulses");
                if (presented[0] || incomplete[0])
                    check(px_x == W-1 && px_y == H-1, "front pulse before full window");
                if (presented[1] || incomplete[1])
                    check(px_x == W+W/2-1 && px_y == H/2-1, "rear pulse before full window");
            end
            allow_pixel = 0;
            require_pixel = 0;
            source_x = px_x;
            source_y = px_y;
            source_slot = mode == DUAL ? 0 : 1;
            if (mode != DARK && mode != REAR_ONLY && px_x < W && px_y < H) begin
                allow_pixel = mode != REVOKED || px_y < 1 || (px_y == 1 && px_x < 48);
                require_pixel = allow_pixel && mode != HELD && !(mode == LATE && px_y < 2) &&
                                !(mode == REVOKED && px_y == 1 && px_x >= 30);
                if (px_x == 0) front_at_head = video_valid;
                if (mode == HELD || mode == LATE)
                    check(video_valid === front_at_head, "front line started or stopped after its deadline");
                if (LINE_SERVICE) begin
                    check(missing[0] === (expect_late_row && px_y == 2 && px_x == 0),
                          "missing_line must pulse only at the late row head");
                    if (missing[0]) miss_pulses = miss_pulses+1;
                    if (expect_late_row && px_y == 2) begin
                        allow_pixel = 0;
                        require_pixel = 0;
                    end
                end
            end
            if (!CAM0_ONLY && mode != DARK && px_x >= W && px_x < W+W/2 && px_y < H/2) begin
                source_x = 2*(px_x-W);
                source_y = 2*px_y;
                source_slot = mode == BOTH_REPLACED ? 3 : 2;
                allow_pixel = mode != LATE || px_y != 0;
                require_pixel = allow_pixel && mode != HELD;
                if (px_x == W) rear_at_head = video_valid;
                if (mode == HELD || mode == LATE)
                    check(video_valid === rear_at_head, "rear line started or stopped after its deadline");
                if (mode == LATE && px_y == 0) begin
                    late_pixels = late_pixels+1;
                    check(missing[1] === (px_x == W), "missing line pulse absent or duplicated");
                end
            end
            if (video_valid === 1'b1) begin
                if ((allow_pixel && video_rgb === expand(pattern(source_slot,source_x,source_y,pattern_scan_id))) !== 1'b1)
                    $fatal(1, "unexpected pixel (%0d,%0d), mode %0d at %t",px_x,px_y,mode,$time);
                if (source_slot >= 2) rear_pixels = rear_pixels+1;
                else front_pixels = front_pixels+1;
            end else if ((!require_pixel && video_valid === 1'b0 && video_rgb === 0) !== 1'b1)
                $fatal(1, "missing pixel (%0d,%0d), mode %0d at %t",px_x,px_y,mode,$time);
            if (px_x == HT-1) begin
                px_x = 0;
                px_y = px_y == VT-1 ? 0 : px_y+1;
            end else
                px_x = px_x+1;
        end
    end
    task automatic at_pixel(input integer x, y);
        do @(negedge pix); while (px_x != x || px_y != y);
    endtask

    // Compare both pulse placement and extent for one full default raster.
    wire [15:0] full_x, full_y;
    wire full_de, full_hs, full_vs, full_start, full_prepare;
    reg full_checked = 0;
    video_scan_timing full_raster (
        .clk(full_pix), .reset_n(reset_n), .x(full_x), .y(full_y), .de(full_de),
        .hsync(full_hs), .vsync(full_vs), .frame_start(full_start), .frame_prepare(full_prepare)
    );
    initial if (!FULL_LOAD) begin
        wait (reset_n);
        #0.1;
        for (integer y = 0; y < 1125; y = y+1)
            for (integer x = 0; x < 2200; x = x+1) begin
                check(full_x == x && full_y == y && full_de === (x < 1920 && y < 1080) &&
                      full_hs === (x >= 2008 && x < 2052) && full_vs === (y >= 1084 && y < 1089) &&
                      full_start === (x == 0 && y == 0) && full_prepare === (x == 0 && y == 1080),
                      "default 1080p counter, sync or frame markers");
                @(negedge full_pix);
            end
        check(full_start && full_x == 0 && full_y == 0, "default raster wrap");
        full_checked = 1;
        $display("PASS video_1080p_raster");
    end

    reg probe_window = 0, probe_first = 0, probe_last = 0, probe_used = 0, probe_live = 0;
    reg [63:0] probe_key = 0;
    wire [31:0] probe_full, probe_distinct, probe_incomplete;
    reg probe_checked = 0;
    display_frame_stats stats_probe (
        .clk(pix), .reset_n(reset_n), .in_window(probe_window), .first_pixel(probe_first),
        .last_pixel(probe_last), .line_first(1'b1), .lease_live(probe_live), .pixel_used(probe_used),
        .line_key(probe_key), .presented(), .distinct_presented(), .incomplete(),
        .presented_count(probe_full), .distinct_count(probe_distinct), .incomplete_count(probe_incomplete)
    );
    task automatic probe_window_case(input [63:0] row0, row1, input bit live, used0, used1);
        @(negedge pix);
        probe_window = 1; probe_first = 1; probe_key = row0; probe_used = used0; probe_live = live;
        @(negedge pix);
        probe_first = 0; probe_last = 1; probe_key = row1; probe_used = used1;
        @(negedge pix);
        probe_window = 0; probe_last = 0;
        @(negedge pix);
    endtask
    initial if (!FULL_LOAD) begin
        wait (reset_n);
        probe_window_case({32'd1,32'd7}, {32'd1,32'd7}, 1,1,1);
        probe_window_case({32'd1,32'd7}, {32'd1,32'd7}, 1,1,1);
        probe_window_case({32'd2,32'd7}, {32'd2,32'd7}, 1,1,1);
        probe_window_case({32'd2,32'd8}, {32'd2,32'd9}, 1,1,1);
        probe_window_case({32'd2,32'd8}, {32'd2,32'd8}, 1,1,0);
        probe_window_case(0,0,0,0,0);
        probe_window_case({32'd2,32'd7}, {32'd2,32'd7}, 1,1,1);
        check(probe_full == 4 && probe_distinct == 2 && probe_incomplete == 2,
              "frame repeats, epoch reuse, mixed rows, gaps or invalid window counted incorrectly");
        probe_checked = 1;
        $display("PASS video_presentation_statistics");
    end

    initial if (!FULL_LOAD) begin
        repeat (5) tick;
        // Assert reset release in the middle of a pixel-clock low phase.
        @(negedge pix); #1; reset_n = 1;
        // The full-raster checker samples after reset setup, before the first edge.
        while (!cfg_ready) tick;
        cfg_valid = 1;
        tick;
        cfg_valid = 0;
        ddr_ready = 1;
        check(configured, "synthetic slot configuration failed");
        fork
            frame(0,0,32'd11);
            frame(1,2,32'd31);
        join
        check(px_y < VA-1 && shown == 0, "test must publish both frames before first blank");
        at_pixel(0,VA-1); mode = DUAL;
        at_pixel(32,0);
        check(shown == 3 && shown_id == {32'd31,32'd11}, "dual lease selection");
        frame(0,1,32'd12);
        repeat (2) tick;
        check(px_y < VA-1 && shown_id == {32'd31,32'd11} && switches[0] == 1 &&
              switches[1] == 1, "replacement switched before blanking");
        check(publications[0] == 2 && publications[1] == 1, "replacement publication count");
        at_pixel(0,VA-1);
        check(front_pixels == W*H && rear_pixels == W*H/4, "dual active pixel counts");
        check(presented_count == {32'd1,32'd1} && distinct_count == {32'd1,32'd1} &&
              incomplete_count == 0, "first complete presentation did not count per camera");
        $display("PASS video_dual_pixels");
        mode = REPLACED;
        at_pixel(0,VA-1);
        check(shown_id == {32'd31,32'd12} && switches[0] == 2 && switches[1] == 1,
              "next safe boundary did not switch front only");
        check(presented_count == {32'd2,32'd2} && distinct_count == {32'd1,32'd2},
              "repeated rear scan counted as a different frame");
        $display("PASS video_boundary_replacement");

        mode = LATE; blocked_address = R0; hold_r = 1;
        at_pixel(W+8,0);
        check(r_active && r_base == R0, "test did not delay native row response");
        hold_r = 0;
        at_pixel(0,VA-1);
        check(late_pixels == W/2, "late rear line not monitored in full");
        check(presented_count[63:32] == 2 && incomplete_count[63:32] == 1,
              "late rear line counted as a complete frame or not logged");
        $display("PASS video_late_line");

        mode = HELD; blocked_address = F1; hold_r = 1;
        at_pixel(32,1);
        check(r_active && r_base == F1, "test did not hold the old accepted read");
        at_pixel(0,VA-1); mode = DARK;
        at_pixel(32,0);
        check(r_active && saw_cancel && dut.scanout.batch_ack != dut.scanout.px_batch &&
              switches[0] == 2 && switches[1] == 1, "old read was not canceled and held across blank");
        hold_r = 0;
        at_pixel(0,VA-1);
        check(!r_active && saw_cancel, "old read did not drain");
        $display("PASS video_cancel_drain");

        mode = REPLACED;
        at_pixel(30,1);
        mode = REVOKED;
        tick;
        invalidate[0] = 1;
        at_pixel(0,VA-1);
        check(shown == 2 && shown_id[63:32] == 31 && switches[1] == 1,
              "front revoke affected rear or left front visible");
        mode = REAR_ONLY;
        at_pixel(0,VA-1);
        check(distinct_count == {32'd1,32'd2} && incomplete_count[31:0] != 0,
              "fault, repeated scan or revoked window counted as a different complete frame");
        $display("PASS video_lane_isolation");
        core_running = 0;
        wait (full_checked && probe_checked);
        full_run = 0;
        finished = 1;
    end

    // Native port pressure profile: bounded address and beat stalls, plus
    // 8-16 DDR cycles before each first read beat. Not a PHY/refresh model.
    initial if (FULL_LOAD && !CAM0_ONLY) begin
        repeat (5) tick;
        @(negedge pix); #1; reset_n = 1;
        while (!cfg_ready) tick;
        cfg_valid = 1;
        tick; cfg_valid = 0; ddr_ready = 1;
        fork frame(0,0,32'd1); frame(1,2,32'd10); join
        check(px_y < VA-1 && shown == 0, "both complete initial frames must precede blanking");
        at_pixel(0,VA-1); mode = DUAL;
        at_pixel(32,0);
        check(shown_id == {32'd10,32'd1} && shown == 3, "initial pair of full-size leases");
        fork frame(0,1,32'd2); frame(1,3,32'd11); join
        repeat (2) tick;
        check(px_y < VA-1 && shown_id == {32'd10,32'd1} && live_write_bursts == 2*BEATS/16 &&
              publications[0] == 2 && publications[1] == 2,
              "concurrent 720p writes incomplete or affected displayed leases");
        at_pixel(0,VA-1);
        check(front_pixels == W*H && rear_pixels == W*H/4 && presented_count == {32'd1,32'd1},
              "first full-size scan missing pixels");
        mode = BOTH_REPLACED;
        at_pixel(0,VA-1);
        check(front_pixels == 2*W*H && rear_pixels == 2*W*H/4 &&
              shown_id == {32'd11,32'd2} && presented_count == {32'd2,32'd2} &&
              distinct_count == {32'd2,32'd2} && incomplete_count == 0 &&
              total_read_beats == 3*BEATS,
              "full-size replacement, no-underflow or DDR read count failed");
        $display("PASS video_full_load");
        core_running = 0;
        finished = 1;
    end

    generate if (CAM0_ONLY && !DDR_PATTERN) begin : cam0
        reg pclk = 0, sensor_blank = 0, sensor_href = 0, capture_enable = 0;
        reg expect_fifo_fault = 0;
        reg [7:0] sensor_data = 0;
        reg rx_blank, rx_href;
        reg [7:0] rx_data;
        wire rx_reset_n, pixel_valid, frame_start, frame_done, frame_good;
        wire source_ready, source_overflow, source_fault, sink_fault;
        wire [15:0] raw_pixel, x, y;
        wire [31:0] id, result_id, sensor_good, sensor_bad;
        wire [7:0] errors;
        always #7.757 if (core_running) pclk = ~pclk;
        always @(posedge pclk) begin
            rx_blank <= sensor_blank;
            rx_href <= sensor_href;
            rx_data <= sensor_data;
        end
        reset_sync rx_reset (.clk(pclk), .async_reset_n(reset_n), .reset_n(rx_reset_n));
        camera_dvp_rx #(.FRAME_WIDTH(W), .FRAME_HEIGHT(H)) rx (
            .pclk(pclk), .reset_n(rx_reset_n), .capture_enable(capture_enable),
            .vsync(rx_blank), .href(rx_href), .data(rx_data), .pixel_valid(pixel_valid),
            .pixel_data(raw_pixel), .pixel_x(x), .pixel_y(y), .frame_start(frame_start),
            .frame_id(id), .frame_done(frame_done), .frame_good(frame_good),
            .result_frame_id(result_id), .result_errors(errors), .good_frames(sensor_good),
            .bad_frames(sensor_bad)
        );
        // Like the TEST5 front end, normalize the captured red/blue fields once.
        camera_event_cdc events (
            .reset_n(reset_n), .pclk(pclk), .pixel_valid(pixel_valid),
            .pixel_data({raw_pixel[4:0],raw_pixel[10:5],raw_pixel[15:11]}),
            .pixel_x(x), .pixel_y(y), .frame_start(frame_start), .frame_id(id),
            .frame_done(frame_done), .frame_good(frame_good), .result_frame_id(result_id),
            .result_errors(errors), .source_ready(source_ready), .source_overflow(source_overflow),
            .source_fault(source_fault), .sink_clk(clk), .sink_cancel(expect_ddr_loss),
            .sink_fault(sink_fault), .sink_link_ready(input_ready[0]),
            .event_valid(input_valid[0]), .event_ready(ev_ready[0]), .event_data(input_data[123:0])
        );
        assign input_ready[1] = 1;
        assign input_valid[1] = 1;
        assign input_data[247:124] = {4'b1000, 8'd0, 32'd0, 32'd31, 48'd0};
        always @(posedge clk) if (reset_n && !expect_ddr_loss && !expect_fifo_fault)
            check({source_fault,sink_fault} === 0, "DVP event FIFO failed");

        task automatic drive(input bit blank, href, input [7:0] data);
            @(negedge pclk);
            {sensor_blank,sensor_href,sensor_data} = {blank,href,data};
        endtask
        task automatic border;
            drive(1,0,0);
            drive(0,0,0);
        endtask
        task automatic rgb_pixel(input [15:0] rgb);
            drive(0,1,{rgb[4:0],rgb[10:8]});
            drive(0,1,{rgb[7:5],rgb[15:11]});
        endtask
        task automatic bad_fence(input bit slot, input [31:0] epoch, frame_id, input bit undrained);
            rsp_slot[0] = slot;
            rsp_epoch[31:0] = epoch;
            rsp_id[31:0] = frame_id;
            rsp_not_drained[0] = undrained;
            rsp_valid[0] = 1;
            @(posedge clk);
            check(rsp_ready[0] && rsp_rejected[0] && published == 0, "bad fence was not rejected");
            tick;
            rsp_valid[0] = 0;
            rsp_not_drained[0] = 0;
        endtask
        task automatic capture(input integer slot, input [31:0] frame_id);
            tick;
            writable[slot] = 1;
            for (integer row = 0; row < H; row = row+1) begin
                for (integer col = 0; col < W; col = col+1)
                    rgb_pixel(pattern(slot,col,row));
                drive(0,0,0);
            end
            border;
            while (!req_valid[0]) tick;
            check(writes[slot] == BEATS && req_complete == 1 && req_slot[0] == slot &&
                  req_base == {28'd0, 28'(F0+slot*SPAN)} && req_epoch[31:0] == session_epochs[31:0] &&
                  req_id[31:0] == frame_id, "bad single-window fence request");
            req_ready[0] = 1;
            tick;
            req_ready[0] = 0;
            repeat (5) tick;
            check(publications[0] == slot && published == 0 && rsp_ready[0] &&
                  !visible[slot], "last write beat acted as a visibility fence");
            if (slot == 0 && !new_session) begin
                bad_fence(1,EPOCHS[31:0],frame_id,0);
                bad_fence(0,EPOCHS[31:0]+1,frame_id,0);
                bad_fence(0,EPOCHS[31:0],frame_id+1,0);
                bad_fence(0,EPOCHS[31:0],frame_id,1);
                check(publications[0] == 0 && shown == 0, "unverified CAM0 slot published");
                $display("PASS video_cam0_720p_fence");
            end
            if (FIFO_PRESSURE)
                bad_fence(slot,EPOCHS[31:0],frame_id,0);
            if (LINE_SERVICE && slot == 1) begin
                check(tail_pending && memory[2*BEATS-1] !== pending_tail, "tail already visible");
                bad_fence(1, EPOCHS[31:0], frame_id, 1);
                // Cross a display boundary while the last native beat is still pending.
                at_pixel(0,VA);
                check(presented_count == 1 && distinct_count == 1 && live_write_bursts == BEATS/16,
                      "first scan or concurrent writes incomplete");
                at_pixel(32,0);
                check(shown == 1 && shown_id == 0 && switches[0] == 1 && publications[0] == 1 &&
                      tail_pending && rsp_ready[0], "undrained replacement escaped at blanking");
                tick;
                drain_tail = 1;
                tick;
                drain_tail = 0;
                check(!tail_pending && memory[2*BEATS-1] === pending_tail, "tail did not drain");
                bad_fence(0,EPOCHS[31:0],frame_id,0);
                bad_fence(1,EPOCHS[31:0]+1,frame_id,0);
                bad_fence(1,EPOCHS[31:0],frame_id-1,0);
            end
            writable[slot] = 0;
            visible[slot] = 1;
            rsp_slot[0] = slot;
            rsp_epoch[31:0] = session_epochs[31:0];
            rsp_id[31:0] = frame_id;
            rsp_valid[0] = 1;
            @(posedge clk);
            check(rsp_ready[0] && !rsp_rejected[0], "matching fence not accepted");
            tick;
            rsp_valid[0] = 0;
            repeat (3) tick;
        endtask

        initial if (FIFO_PRESSURE) begin
            repeat (5) tick;
            reset_n = 1;
            while (!cfg_ready) tick;
            cfg_valid = 1;
            tick;
            cfg_valid = 0;
            ddr_ready = 1;
            wait (rx_reset_n && source_ready && input_ready[0]);
            @(negedge pclk); capture_enable = 1;
            hold_w = 1;
            writable[0] = 1;
            border;
            // One burst of packed pixels plus three more lines exceed the event FIFO.
            for (integer row = 0; row < 4; row = row+1) begin
                for (integer col = 0; col < W; col = col+1)
                    rgb_pixel(pattern(0,col,row));
                drive(0,0,0);
                if (row == 0) begin
                    wait (w_active);
                    tick;
                    check(w_id == 0 && w_idx == 0 && writes[0] == 0 &&
                          {source_overflow,source_fault,sink_fault} === 0,
                          "write address must be in flight before FIFO overflow");
                    expect_fifo_fault = 1;
                end
            end
            repeat (8) tick;
            check(source_overflow && source_fault && sink_fault &&
                  !source_ready && !input_ready[0] && !input_valid[0] && !ev_ready[0] &&
                  ddr_ready && !shared_fault && w_active && writes[0] == 0 &&
                  bad_ends == 1 && req_valid == 0 && shown == 0,
                  "native write backpressure did not poison the frame and both FIFO ends");

            hold_w = 0;
            while (!req_valid[0]) tick;
            check(writes[0] == 16 && !w_active && req_complete == 0 && req_slot == 0 &&
                  req_base[27:0] == F0 && req_epoch[31:0] == EPOCHS[31:0] && req_id[31:0] == 0,
                  "aborted page must drain exactly its first burst and request retirement only");
            req_ready[0] = 1;
            tick;
            req_ready[0] = 0;
            writable[0] = 0;
            rsp_epoch[31:0] = EPOCHS[31:0];
            rsp_valid[0] = 1;
            @(posedge clk);
            check(rsp_ready[0] && !rsp_rejected[0], "aborted page retirement response was rejected");
            tick;
            rsp_valid[0] = 0;
            border;
            rgb_pixel(16'hf81f);
            drive(0,0,0);
            at_pixel(0,VA);
            check(source_overflow && source_fault && sink_fault &&
                  !source_ready && !input_ready[0] && !input_valid[0] && !ev_ready[0] &&
                  req_valid == 0 && rsp_ready == 0 && !awvalid && !arvalid && !video_valid &&
                  published == 0 && publications[0] == 0 && shown == 0 && writes[0] == 16,
                  "retired partial page was exposed or the FIFO session resumed");
            $display("PASS video_cam0_fifo_pressure_quarantine");

            // Flush both event endpoints and the transport, retaining stale memory.
            reset_n = 0;
            ddr_ready = 0;
            capture_enable = 0;
            new_session = 1;
            expect_fifo_fault = 0;
            repeat (5) tick;
            reset_n = 1;
            while (!cfg_ready) tick;
            cfg_valid = 1;
            tick;
            cfg_valid = 0;
            ddr_ready = 1;
            wait (rx_reset_n && source_ready && input_ready[0]);
            check({source_overflow,source_fault,sink_fault,shared_fault} === 0 &&
                  shown == 0 && req_valid == 0 && writes[0] == 0,
                  "coordinated reset did not clear the old session");
            @(negedge pclk); capture_enable = 1;
            border;
            capture(0,0);
            check(shown == 0 && publications[0] == 1, "recovered frame switched before blanking");
            at_pixel(0,VA); mode = DUAL;
            at_pixel(32,0);
            check(shown == 1 && dut.display_epoch[31:0] == session_epochs[31:0],
                  "new CAM0 session did not acquire the display");
            at_pixel(0,VA);
            check(front_pixels == W*H && rear_pixels == 0 && sensor_good == 1 &&
                  presented_count == 1 && distinct_count == 1 && incomplete_count == 0 &&
                  total_read_beats == BEATS, "recovered raster was incomplete or used stale pixels");
            $display("PASS video_cam0_fifo_pressure_recovery");
            core_running = 0;
            finished = 1;
        end

        // Stall the first burst of row 2 after the address handshake. Two
        // line buffers allow its refill only after row 0 has been consumed.
        task automatic service_scan(input integer stall, input bit late);
            integer accepted, first_free, completed, deadline, before_pixels, before_misses, at_pixel_side;
            before_pixels = front_pixels;
            before_misses = miss_pulses;
            expect_late_row = late;
            blocked_address = F1 + 2*(W/2);
            hold_r = 1;
            fork
                begin
                    wait (r_active && r_base == blocked_address);
                    tick;
                    accepted = cycle;
                    repeat (stall) tick;
                    hold_r = 0;
                    wait (dut.scanout.row_result_valid && dut.scanout.result_take &&
                          dut.scanout.result_y == 2);
                    @(posedge clk);
                    completed = cycle;
                    // Header and token CDC must finish before scanout chooses the line.
                    do @(negedge pix); while (!((dut.scanout.line_valid[0] &&
                        dut.scanout.line_desc[0][15:0] == 2) || (dut.scanout.line_valid[1] &&
                        dut.scanout.line_desc[1][15:0] == 2)));
                    at_pixel_side = cycle;
                end
                begin
                    at_pixel(W,0);
                    first_free = cycle;
                    at_pixel(0,2);
                    deadline = cycle;
                end
            join
            at_pixel(0,VA);
            check(accepted >= first_free && completed > accepted && at_pixel_side > completed &&
                  (late ? at_pixel_side > deadline : at_pixel_side < deadline), "unexpected service interval");
            check(front_pixels-before_pixels == W*(H-late) && miss_pulses-before_misses == late &&
                  shown_id == 1 && switches[0] == 2, "wrong raster after native read stall");
            $display("SERVICE hold_cycles=%0d release_to_ar=%0d ar_to_result=%0d result_to_pixel=%0d release_to_head=%0d pixel_margin=%0d missing=%0d",
                     stall,accepted-first_free,completed-accepted,at_pixel_side-completed,
                     deadline-first_free,deadline-at_pixel_side,miss_pulses-before_misses);
        endtask

        integer sent = 0, taken = 0, peak = 0;
        if (LINE_SERVICE) begin : backlog
            // Include the output register: count accepted, not yet consumed events.
            always @(posedge pclk) if (events.write_enable) sent <= sent+1;
            always @(posedge clk) if (input_valid[0] && ev_ready[0]) taken <= taken+1;
            always @(negedge clk) if (sent-taken > peak) peak = sent-taken;
        end

        initial if (LINE_SERVICE) begin
            repeat (5) tick;
            reset_n = 1;
            while (!cfg_ready) tick;
            cfg_valid = 1;
            tick;
            cfg_valid = 0;
            ddr_ready = 1;
            wait (rx_reset_n && source_ready && input_ready[0]);
            @(negedge pclk); capture_enable = 1;
            border;
            capture(0,0);
            at_pixel(0,VA);
            mode = DUAL;
            at_pixel(32,0);
            fork
                capture(1,1);
                begin
                    blocked_address = F0 + 2*(W/2);
                    hold_r = 1;
                    wait (r_active && r_base == blocked_address);
                    tick;
                    check(live_write_bursts > 0 && writes[1] < BEATS, "stall missed the live writer");
                    repeat (1200) tick;
                    hold_r = 0;
                end
            join
            check(peak > 0 && sent == taken &&
                  !source_overflow && miss_pulses == 0, "concurrent read stall not drained");
            $display("SERVICE concurrent_hold_cycles=1200 peak_pending=%0d",peak);
            $display("PASS cam0_concurrent_read_stall");
            at_pixel(0,VA);
            check(presented_count == 2 && distinct_count == 1 && incomplete_count == 0 &&
                  front_pixels == 2*W*H && publications[0] == 2 && shown_id == 0,
                  "old page was not repeated intact while waiting for drain");
            $display("PASS cam0_delayed_tail_repeat");
            mode = REPLACED;
            service_scan(0,0);
            service_scan(4900,0);
            service_scan(5600,1);
            service_scan(0,0);
            check(presented_count == 5 && incomplete_count == 1 && distinct_count == 2 &&
                  total_read_beats == 6*BEATS && sensor_good == 2 && miss_pulses == 1,
                  "bad recovery, incomplete count or native beat total");
            $display("PASS cam0_line_deadline_recovery");
            core_running = 0;
            finished = 1;
        end

        initial if (!FIFO_PRESSURE && !LINE_SERVICE) begin
            repeat (5) tick;
            @(negedge pix); #1; reset_n = 1;
            while (!cfg_ready) tick;
            cfg_bases = {56'd0,F0,F0};
            expect_config_reject = 1;
            cfg_valid = 1;
            tick;
            check(cfg_rejected && !configured, "overlapping CAM0 slots accepted");
            cfg_bases = {56'd0,F1,F0};
            tick;
            cfg_valid = 0;
            expect_config_reject = 0;
            ddr_ready = 1;
            check(configured && !cfg_rejected, "single-camera config required inactive slot addresses");
            wait (rx_reset_n && source_ready && input_ready[0]);
            @(negedge pclk); capture_enable = 1;
            border;
            capture(0,0);
            check(px_y < VA-1 && shown == 0 && publications[0] == 1,
                  "first full frame not pending before the vertical blank");
            at_pixel(0,VA); mode = DUAL;
            at_pixel(32,0);
            check(shown == 1 && shown_id == 0 && switches[0] == 1, "CAM0-only lease not selected");
            capture(1,1);
            check(dropped_starts == 0 && shown_id == 0,
                  "CAM0 dropped a pending SOF before its first queued pixel");
            // The real admission deadline is the next queued pixel, not SOF.
            // Both pages are still occupied; this short frame must be dropped.
            rgb_pixel(16'h12ab);
            drive(0,0,0);
            repeat (12) tick;
            check(px_y < VA-1 && shown_id == 0 && switches[0] == 1 &&
                  live_write_bursts == BEATS/16 && publications[0] == 2 && dropped_starts == 1,
                  "replacement changed the old lease or a busy-slot frame was not dropped at its deadline");
            at_pixel(0,VA);
            check(front_pixels == W*H && rear_pixels == 0 && presented_count == 1 &&
                  distinct_count == 1 && incomplete_count == 0,
                  "one full original CAM0 raster did not display");
            mode = REPLACED;
            at_pixel(32,0);
            check(shown == 1 && shown_id == 1 && switches[0] == 2, "CAM0 did not switch at blanking");
            border;
            rgb_pixel(16'hf81f);
            drive(0,0,0);
            border;
            at_pixel(0,VA);
            check(front_pixels == 2*W*H && rear_pixels == 0 && presented_count == 2 &&
                  distinct_count == 2 && incomplete_count == 0 && total_read_beats == 2*BEATS,
                  "second CAM0 raster was missing, resampled, or mixed");
            check(sensor_good == 2 && sensor_bad == 2 && bad_ends == 1 &&
                  req_valid == 0 && publications[0] == 2 && writes[0] == BEATS && writes[1] == BEATS,
                  "short DVP frame wrote a burst, requested a fence or published");
            $display("PASS video_cam0_720p_pixels");
            $display("PASS video_cam0_720p_short_frame");

            // Withdraw DDR readiness with an accepted old read still in flight.
            mode = DARK;
            blocked_address = F1;
            hold_r = 1;
            wait (r_active && r_base == F1);
            tick;
            expect_ddr_loss = 1;
            ddr_ready = 0;
            repeat (10) tick;
            check(shared_fault && sink_fault && shown == 0 && !video_valid &&
                  ev_ready == 0 && req_valid == 0 && !awvalid && !arvalid,
                  "DDR readiness loss left stale transactions or pixels enabled");
            ddr_ready = 1;
            repeat (10) tick;
            check(shared_fault && shown == 0 && !video_valid && !awvalid && !arvalid,
                  "DDR readiness alone re-enabled a failed session");

            // Model a coordinated reset of all endpoints; retain stale memory bits
            // so only a fresh captured and fenced frame can become visible.
            reset_n = 0;
            ddr_ready = 0;
            capture_enable = 0;
            hold_r = 0;
            visible = 0;
            writable = 0;
            expect_ddr_loss = 0;
            new_session = 1;
            repeat (5) tick;
            reset_n = 1;
            while (!cfg_ready) tick;
            cfg_valid = 1;
            tick;
            cfg_valid = 0;
            ddr_ready = 1;
            wait (rx_reset_n && source_ready && input_ready[0]);
            @(negedge pclk); capture_enable = 1;
            drive(1,1,8'h99);
            drive(0,0,0);
            // Abort without opening a new frame on the same edge. Let the
            // invalid frame retire before deliberately reusing the old page.
            @(negedge pclk); capture_enable = 0;
            repeat (20) tick;
            check(!shared_fault && shown == 0 && req_valid == 0 && !video_valid &&
                  sensor_bad == 1 && errors[3] && bad_ends == 1 && publications[0] == 0,
                  "stale frame or malformed VSYNC/HREF passed after DDR reset");
            @(negedge pclk); capture_enable = 1;
            border;
            capture(0,1);
            check(shown == 0 && publications[0] == 1, "new session bypassed the safe boundary");
            at_pixel(0,VA); mode = DUAL;
            at_pixel(32,0);
            check(shown == 1 && shown_id == 1 && sensor_good == 1 && front_pixels == 32,
                  "new complete frame did not restore clean CAM0 video");
            $display("PASS video_cam0_720p_ddr_recovery");
            core_running = 0;
            finished = 1;
        end
    end else if (DDR_PATTERN) begin : pattern_source
        wire [26:0] hdmi;
        reg [26:0] expected_hdmi = 0;
        reg source_blocked = 0, expected_live = 0;
        reg [123:0] held_event = 0;
        integer source_stalls = 0, held_write_stalls = 0, pad_pixels = 0;
        realtime last_launch_edge = 0;
        ddr_test_pattern_source #(.FRAME_WIDTH(W), .FRAME_HEIGHT(H)) source (
            .clk(clk), .reset_n(dut.store_reset_n), .start_valid(pattern_start),
            .start_ready(pattern_ready), .sink_start_ready(frame_start_ready[0]),
            .start_frame_id(pattern_frame_id),
            .event_valid(input_valid[0]), .event_ready(ev_ready[0]), .event_data(input_data[123:0])
        );
        assign input_ready = 2'b01;
        assign input_valid[1] = 1'b0;
        assign input_data[247:124] = 124'd0;
        hdmi_sdr_launch launch (
            .pixel_clk(pix), .pixel_reset_n(dut.raster_reset_n),
            .video_de(video_de), .video_hsync(video_hs), .video_vsync(video_vs), .video_rgb(video_rgb),
            .hdmi_de(hdmi[26]), .hdmi_hsync(hdmi[25]), .hdmi_vsync(hdmi[24]), .hdmi_rgb(hdmi[23:0])
        );
        always @(posedge clk) if (dut.store_reset_n) begin
            if (source_blocked)
                check(input_valid[0] && input_data[123:0] === held_event, "changed a stalled pattern event");
            source_blocked <= input_valid[0] && !ev_ready[0];
            held_event <= input_data[123:0];
            if (input_valid[0] && !ev_ready[0]) begin
                source_stalls <= source_stalls+1;
                if (hold_w) held_write_stalls <= held_write_stalls+1;
            end
        end
        always @(negedge pix) begin
            last_launch_edge = $realtime;
            expected_hdmi <= dut.raster_reset_n ? {video_de,video_hs,video_vs,video_rgb} : 27'd0;
            expected_live <= dut.raster_reset_n && video_valid;
        end
        always @(hdmi) if (reset_n)
            check($realtime == last_launch_edge, "parallel output changed off the falling pixel edge");
        // The modeled receiver samples the bus before the next pixel is launched.
        always @(posedge pix) if (dut.raster_reset_n) begin
            check(hdmi === expected_hdmi, "RGB and synchronization did not arrive together");
            if (expected_live) begin
                check(hdmi[26], "valid DDR pixel arrived outside DE");
                pad_pixels = pad_pixels+1;
            end
        end
        initial begin
            repeat (5) tick;
            check(hdmi === 0, "SDR output not cleared during pixel reset");
            @(negedge pix); #1; reset_n = 1;
            while (!cfg_ready) tick;
            cfg_valid = 1;
            tick;
            cfg_valid = 0;
            pattern_start = 1;
            repeat (8) begin
                tick;
                check(configured && !pattern_ready && !input_valid[0] && !awvalid,
                      "pattern started while DDR was offline");
            end
            pattern_start = 0;
            reset_n = 0;
            repeat (4) tick;
            reset_n = 1;
            while (!cfg_ready) tick;
            ddr_ready = 1;
            fork
                frame(0,0,PATTERN_ID0);
                begin
                    repeat (8) tick;
                    check(!configured && pattern_start && !pattern_ready && !input_valid[0] && !awvalid,
                          "pattern started without a storage map");
                    cfg_valid = 1;
                    tick;
                    cfg_valid = 0;
                end
                begin
                    wait (w_active);
                    tick;
                    hold_w = 1;
                    repeat (400) tick;
                    hold_w = 0;
                end
            join
            // The fence handshake precedes retirement and the publication pulse.
            repeat (3) tick;
            check(shown == 0 && publications[0] == 1, "first pattern was not pending for vertical blank");
            check(held_write_stalls != 0, "write hold did not backpressure the pattern source");
            pattern_first_tail = memory[BEATS-1];
            at_pixel(0,VA); mode = DUAL; pattern_scan_id = PATTERN_ID0;
            at_pixel(32,0);
            check(shown == 1 && shown_id == {32'd0,PATTERN_ID0}, "first pattern page was not selected");
            frame(0,1,PATTERN_ID1);
            repeat (3) tick;
            check(shown_id == {32'd0,PATTERN_ID0} && switches[0] == 1 && publications[0] == 2 &&
                  live_write_bursts == BEATS/16, "new pattern disturbed the active page");
            pattern_start = 1;
            pattern_frame_id = PATTERN_ID2;
            repeat (8) begin
                tick;
                check(frame_start_ready == 0 && !pattern_ready && !input_valid[0],
                      "pattern started with both slots owned");
            end
            pattern_start = 0;
            at_pixel(0,VA); mode = REPLACED; pattern_scan_id = PATTERN_ID1;
            at_pixel(32,0);
            check(shown == 1 && shown_id == {32'd0,PATTERN_ID1} && switches[0] == 2,
                  "replacement pattern missed vertical blank");
            check(frame_start_ready == 2'b01 && pattern_ready,
                  "pattern did not become ready when the old page was released");
            $display("PASS ddr_hdmi_pattern_admission");
            tick;
            visible[0] = 0;
            writes[0] = 0;
            frame(0,0,PATTERN_ID2);
            repeat (3) tick;
            check(shown_id == {32'd0,PATTERN_ID1} && switches[0] == 2 && publications[0] == 3,
                  "recycled page displaced the active read lease");
            at_pixel(0,VA); mode = DUAL; pattern_scan_id = PATTERN_ID2;
            at_pixel(32,0);
            check(shown == 1 && shown_id == {32'd0,PATTERN_ID2} && switches[0] == 3,
                  "recycled pattern missed vertical blank");
            at_pixel(0,VA);
            check(front_pixels == 3*W*H && pad_pixels == 3*W*H && writes[0] == BEATS &&
                  writes[1] == BEATS && pattern_write_beats == 3*BEATS && total_read_beats == 3*BEATS &&
                  presented_count == 3 && distinct_count == 3 && incomplete_count == 0 &&
                  dropped_starts == 0 && bad_ends == 0, "incomplete pattern write, read or HDMI sample");
            $display("DDR_HDMI_PATTERN slots=0,1,0 ids=%08h,%08h,%08h pixels=%0d pad_pixels=%0d write_beats=%0d read_beats=%0d source_stalls=%0d held_write_stalls=%0d",
                     PATTERN_ID0,PATTERN_ID1,PATTERN_ID2,front_pixels,pad_pixels,pattern_write_beats,
                     total_read_beats,source_stalls,held_write_stalls);
            $display("PASS ddr_hdmi_pattern_same_parity_reuse");
            $display("PASS ddr_hdmi_full_pattern");
            core_running = 0;
            finished = 1;
        end
    end else begin : scripted_events
        assign input_ready = 2'b11;
        assign input_valid = ev_valid;
        assign input_data = ev_data;
    end endgenerate

    initial begin
        #(LINE_SERVICE ? 15000000 : (FIFO_PRESSURE ? 2000000 : (CAM0_ONLY ? 145000000 : (FULL_LOAD ? 60000000 : 18000000))));
        if (!finished) $fatal(1, "video core timeout, full load=%b CAM0 only=%b",FULL_LOAD,CAM0_ONLY);
    end
endmodule
