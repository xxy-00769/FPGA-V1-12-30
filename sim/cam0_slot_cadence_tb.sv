`timescale 1ns/1ps

// Reproduce the two-slot admission limit with continuous same-edge EOF/SOF,
// not a pausable event generator. The fence and display boundary are scripted.
module cam0_slot_cadence_case #(
    parameter integer DISPLAY_PHASE = 120,
    parameter bit RELEASE_BEFORE_PIXELS = 1
) (output reg finished = 0);
    localparam integer W = 16, H = 16, SENSOR_TICKS = 800, BLANK_AFTER_SOF = 220;
    localparam integer DISPLAY_TICKS = 480;  // One boundary per 1/2 sensor period
    localparam [27:0] SLOT0 = 28'h2000, SLOT1 = 28'h2080;
    localparam [31:0] EPOCH = 17;
    GTP_GRS GRS_INST (.GRS_N(1'b1));

    reg pclk = 0, clk = 0, reset_n = 1, ddr_ready = 0;
    always #6 pclk = !pclk;
    always #5 clk = !clk;
    reg dvp_vsync = 0, dvp_href = 0;
    reg [7:0] dvp_d = 0;
    wire stream_ready, stream_fault, ev_valid;
    wire [123:0] ev_data;
    wire [31:0] good_frames, bad_frames;
    wire [1:0] ev_ready, frame_start_ready;
    bit expect_blank_wait;
    initial expect_blank_wait = $test$plusargs("EXPECT_BLANK_WAIT");
    wire recover_in_blank = expect_blank_wait && RELEASE_BEFORE_PIXELS;
    wire [31:0] expected_frames = recover_in_blank ? 7 : 4;
    wire [31:0] expected_drops = recover_in_blank ? 0 : 3;
    cam0_ddr_capture #(.FRAME_WIDTH(W), .FRAME_HEIGHT(H)) capture (
        .session_reset_n(reset_n), .pclk(pclk), .ddr_clk(clk), .capture_grant(ddr_ready),
        .dvp_vsync(dvp_vsync), .dvp_href(dvp_href), .dvp_d(dvp_d),
        .event_ready(ev_ready[0]), .stream_ready(stream_ready), .stream_fault(stream_fault),
        .event_valid(ev_valid), .event_data(ev_data), .pclk_reset_n(), .frame_done(), .frame_good(),
        .good_frames(good_frames), .bad_frames(bad_frames)
    );

    reg cfg_valid = 0, timing_run = 0;
    integer display_tick = 0;
    wire display_boundary = timing_run && display_tick == DISPLAY_PHASE;
    always @(posedge clk) begin
        if (!timing_run || display_tick == DISPLAY_TICKS-1) display_tick <= 0;
        else display_tick <= display_tick + 1;
    end

    wire cfg_ready, cfg_rejected, configured, shared_fault;
    wire [1:0] req_valid, req_slot, req_complete, rsp_ready, rsp_rejected;
    wire [63:0] req_epoch, req_id;
    wire [55:0] req_base;
    reg rsp_valid = 0, rsp_slot = 0;
    reg [31:0] rsp_id = 0;
    wire [1:0] display_owned, display_valid, display_slot, display_updated;
    wire [63:0] display_id;
    wire [55:0] display_base;
    wire [1:0] dropped, bad, lane_fault;
    wire [3:0] published;
    wire [27:0] awaddr;
    wire [3:0] awlen, awid;
    wire awvalid, arvalid;
    wire [255:0] wdata;
    wire [31:0] wstrb;
    reg w_active = 0, w_slot = 0;
    reg [3:0] beat = 0;
    reg [31:0] w_id = 0;
    reg [255:0] memory [0:31];
    dual_camera_frame_store #(.FRAME_WIDTH(W), .FRAME_HEIGHT(H), .ENABLE_CAM1(0)) store (
        .clk(clk), .reset_n(reset_n), .ddr_ready(ddr_ready), .config_valid(cfg_valid),
        .transport_reset_n(1'b0), .transport_link_ready(1'b0), .transport_admit(1'b0),
        .config_ready(cfg_ready), .config_bases({56'd0,SLOT1,SLOT0}),
        .config_rejected(cfg_rejected), .storage_configured(configured),
        .stream_ready({1'b0,stream_ready}), .invalidate(2'b00), .event_valid({1'b0,ev_valid}),
        .active_epoch({32'd0,EPOCH}), .stream_epoch({32'd0,EPOCH}),
        .event_ready(ev_ready), .frame_start_ready(frame_start_ready), .event_data({124'd0,ev_data}),
        .fence_req_valid(req_valid), .fence_req_slot(req_slot), .fence_req_complete(req_complete),
        .fence_req_ready(2'b01), .fence_req_epoch(req_epoch), .fence_req_frame_id(req_id),
        .fence_req_base(req_base), .fence_rsp_valid({1'b0,rsp_valid}), .fence_rsp_slot({1'b0,rsp_slot}),
        .fence_rsp_quiescent(2'b01), .fence_rsp_visible(2'b01), .fence_rsp_ready(rsp_ready),
        .fence_rsp_rejected(rsp_rejected), .fence_rsp_epoch({32'd0,EPOCH}), .fence_rsp_frame_id({32'd0,rsp_id}),
        .display_boundary({1'b0,display_boundary}), .display_idle(2'b01),
        .display_owned(display_owned), .display_valid(display_valid), .display_slot(display_slot),
        .display_updated(display_updated), .display_epoch(), .display_frame_id(display_id),
        .display_native_base(display_base), .published(published), .start_dropped(dropped),
        .bad_frame_end(bad), .lane_fault(lane_fault), .shared_fault(shared_fault),
        .read_cmd_valid(1'b0), .read_cancel(1'b0), .read_cmd_ready(),
        .read_cmd_addr(28'd0), .read_cmd_len(4'd0), .read_valid(), .read_last(),
        .read_ready(1'b0), .read_data(), .read_result_valid(), .read_result_ready(1'b0), .read_result_status(),
        .axi_awaddr(awaddr), .axi_awlen(awlen), .axi_awuser_id(awid), .axi_awvalid(awvalid),
        .axi_awready(!w_active), .axi_wdata(wdata), .axi_wstrb(wstrb), .axi_wready(w_active),
        .axi_wusero_id(4'd0), .axi_wusero_last(&beat),
        .axi_araddr(), .axi_arlen(), .axi_aruser_id(), .axi_arvalid(arvalid), .axi_arready(1'b0),
        .axi_rdata(256'd0), .axi_rid(4'd0), .axi_rlast(1'b0), .axi_rvalid(1'b0)
    );

    function automatic [31:0] written_id(input integer index);
        if (recover_in_blank) written_id = index;
        else case (index)
                0: written_id = 0;
                1: written_id = 1;
                2: written_id = 3;
                3: written_id = 5;
                default: written_id = 'x;
            endcase
    endfunction
    function automatic [15:0] pattern(input [31:0] id, input integer x, y);
        pattern = 16'h19af ^ (id[15:0] * 16'h21c3) ^ (16'(x) * 16'h0712) ^ (16'(y) * 16'h136b);
    endfunction
    task automatic check(input logic ok, input string why);
        if (ok !== 1'b1) $fatal(1, "phase %0d: %s at %t", DISPLAY_PHASE, why, $time);
    endtask
    task automatic check_held_page;
        check(display_owned[0] && display_valid[0] &&
              display_base[27:0] == (display_slot[0] ? SLOT1 : SLOT0), "no valid displayed lease");
        for (integer y = 0; y < H; y = y + 1)
            for (integer x = 0; x < W; x = x + 1)
                check(memory[16*display_slot[0]+y][16*x+:16] === pattern(display_id[31:0],x,y),
                    "displayed page was overwritten or mismatched");
    endtask

    integer aw_count = 0, completed = 0, fences = 0, pubs = 0, updates = 0;
    integer combined = 0, drops = 0, dropped_first_pixels = 0, slot_already_free = 0;
    integer first_pixels_pending = 0, allocations_in_blank = 0, admitted_first_pixels = 0;
    reg [31:0] last_sof = 0, last_dropped = 0;
    reg prior_boundary = 0;
    wire first_pixel = ev_valid && ev_data[120] && ev_data[47:16] == 0;
    wire first_pixel_pending = first_pixel && store.lane[0].ingress.pending_start;
    always @(posedge clk) if (reset_n && ddr_ready) begin
        check({stream_fault,shared_fault,lane_fault,bad,cfg_rejected,arvalid,rsp_rejected} == 0,
            "unexpected FIFO, protocol, capture, or fence error");
        if (ev_valid && ev_ready[0] && ev_data[123]) begin
            last_sof <= ev_data[79:48];
            if (ev_data[122]) begin
                check(ev_data[121] && ev_data[111:80] == combined &&
                      ev_data[79:48] == combined+1, "unexpected combined frame IDs");
                combined <= combined+1;
            end else check(ev_data[79:48] == 0, "standalone SOF after startup");
        end
        if (dropped[0]) begin
            check(expect_blank_wait ? first_pixel_pending : !ev_valid,
                "drop was not triggered at the selected admission point");
            check(last_sof == 2*(drops+1) && display_id[31:0] == written_id(drops),
                "wrong frame dropped or old lease replaced early");
            check_held_page;
            last_dropped <= last_sof;
            drops <= drops+1;
        end
        if (first_pixel_pending) begin
            check(expect_blank_wait && !RELEASE_BEFORE_PIXELS && !ev_ready[0] &&
                  ev_data[79:48] == last_sof && dropped[0],
                  "first pixel was consumed or silently queued with both pages busy");
            first_pixels_pending <= first_pixels_pending+1;
        end
        if (recover_in_blank && store.lane[0].ingress.start_granted && last_sof >= 2 && last_sof < 7) begin
            check(!ev_valid && store.lane[0].ingress.pending_start,
                "an early release did not acquire the page before pixel zero");
            allocations_in_blank <= allocations_in_blank+1;
        end
        if (first_pixel && ev_ready[0]) begin
            if (last_dropped != 0 && ev_data[79:48] == last_dropped) begin
                check(!store.lane[0].ingress.receiving &&
                      frame_start_ready[0] === RELEASE_BEFORE_PIXELS,
                      "dropped frame was partly accepted or the phase check was not exercised");
                if (frame_start_ready[0]) slot_already_free <= slot_already_free+1;
                dropped_first_pixels <= dropped_first_pixels+1;
            end else begin
                check(store.lane[0].ingress.receiving, "admitted frame did not begin at pixel zero");
                admitted_first_pixels <= admitted_first_pixels+1;
            end
        end
        if (awvalid && !w_active) begin
            check(aw_count < expected_frames && awid == 0 && awlen == 15 &&
                  awaddr == ((aw_count%2) ? SLOT1 : SLOT0) &&
                  (!display_owned[0] || awaddr != display_base[27:0]),
                  "dropped frame caused a write, or address targeted a held page");
            w_active <= 1;
            w_slot <= awaddr == SLOT1;
            w_id <= written_id(aw_count);
            beat <= 0;
            aw_count <= aw_count+1;
        end
        if (w_active) begin
            check(wstrb == '1 && (!display_owned[0] || display_slot[0] != w_slot),
                "write data touched an active display page");
            for (integer x = 0; x < W; x = x + 1)
                check(wdata[16*x+:16] === pattern(w_id,x,int'(beat)), "admitted write contains wrong frame or pixel");
            memory[{w_slot,beat}] <= wdata;
            beat <= beat+1'b1;
            if (&beat) begin
                w_active <= 0;
                completed <= completed+1;
            end
        end
        if (req_valid[0]) begin
            check(!rsp_valid && !w_active && completed == fences+1 && req_complete[0] &&
                  req_epoch[31:0] == EPOCH && req_id[31:0] == written_id(fences) &&
                  req_slot[0] == (fences%2 != 0) && req_base[27:0] == ((fences%2) ? SLOT1 : SLOT0),
                  "wrong fence or fence before the final beat");
            rsp_valid <= 1;
            rsp_slot <= req_slot[0];
            rsp_id <= req_id[31:0];
            fences <= fences+1;
        end else if (rsp_valid && rsp_ready[0]) rsp_valid <= 0;
        if (|published) begin
            check(fences == pubs+1 && !rsp_valid &&
                published == ((pubs%2) ? 4'b0010 : 4'b0001), "publication without matching completed fence");
            pubs <= pubs+1;
        end
        if (display_updated[0]) begin
            check(prior_boundary && pubs == updates+1 && display_id[31:0] == written_id(updates),
                "display changed without a safe boundary or skipped a published lease");
            check_held_page;
            updates <= updates+1;
        end
        prior_boundary <= display_boundary;
    end

    task automatic drive(input bit blank, href, input [7:0] value);
        @(negedge pclk);
        {dvp_vsync,dvp_href,dvp_d} = {blank,href,value};
    endtask
    task automatic vsync_pulse;
        drive(1,0,0);
        drive(0,0,0);
    endtask
    task automatic sensor_frame(input [31:0] id);
        reg [15:0] rgb;
        repeat (BLANK_AFTER_SOF) drive(0,0,0);
        for (integer y = 0; y < H; y = y + 1) begin
            for (integer x = 0; x < W; x = x + 1) begin
                rgb = pattern(id,x,y);
                drive(0,1,{rgb[4:0],rgb[10:8]});
                drive(0,1,{rgb[7:5],rgb[15:11]});
            end
            drive(0,0,0);
        end
        repeat (SENSOR_TICKS-2-BLANK_AFTER_SOF-H*(W*2+1)) drive(0,0,0);
        vsync_pulse;
    endtask

    initial begin
        #1 reset_n = 0;
        repeat (8) @(negedge clk);
        reset_n = 1;
        while (!cfg_ready) @(negedge clk);
        cfg_valid = 1;
        @(negedge clk);
        cfg_valid = 0;
        ddr_ready = 1;
        repeat (12) @(negedge pclk);
        check(configured && stream_ready && frame_start_ready[0], "capture not ready");
        vsync_pulse;
        #1 timing_run = 1;
        for (integer id = 0; id < 7; id = id + 1) sensor_frame(id);
        wait (combined == 7 && updates == expected_frames && dropped_first_pixels == expected_drops);
        repeat (10) @(negedge clk);
        check(good_frames == 7 && bad_frames == 0 && drops == expected_drops &&
              aw_count == expected_frames && completed == expected_frames &&
              fences == expected_frames && pubs == expected_frames && admitted_first_pixels == expected_frames &&
              slot_already_free == (RELEASE_BEFORE_PIXELS ? expected_drops : 0) &&
              first_pixels_pending == (expect_blank_wait && !RELEASE_BEFORE_PIXELS ? 3 : 0) &&
              allocations_in_blank == (recover_in_blank ? 5 : 0),
              "wrong capture, admission, publication, display or phase totals");
        check_held_page;
        $display("CADENCE phase_cycles=%0d capture_good=%0d published=%0d distinct_leases=%0d whole_frame_drops=%0d free_before_dropped_first_pixel=%0d first_pixels_pending=%0d allocations_in_blank=%0d",
            DISPLAY_PHASE, good_frames, pubs, updates, drops, slot_already_free,
            first_pixels_pending, allocations_in_blank);
        finished = 1;
    end
endmodule

module cam0_slot_cadence_tb;
    wire early_done, late_done;
    cam0_slot_cadence_case early (.finished(early_done));
    cam0_slot_cadence_case #(.DISPLAY_PHASE(420), .RELEASE_BEFORE_PIXELS(0)) late (.finished(late_done));
    initial begin
        wait (early_done && late_done);
        $display("PASS cam0_slot_cadence_tb");
        $finish;
    end
    initial begin #110000; $fatal(1, "cam0_slot_cadence_tb timeout"); end
endmodule
