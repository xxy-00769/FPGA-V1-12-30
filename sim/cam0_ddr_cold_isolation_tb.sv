`timescale 1ns/1ps

module cam0_ddr_cold_isolation_tb;
    wire [8:0] finished;
    for (genvar i = 0; i < 9; i = i + 1) begin : scenario
        cam0_ddr_cold_case #(.TARGET(i)) test_case (.finished(finished[i]));
    end
    initial begin
        wait (&finished);
        $display("PASS cam0_ddr_cold_isolation_tb");
        $finish;
    end
    initial begin
        #1000000;
        $fatal(1, "cold isolation timed out: finished=%b", finished);
    end
endmodule

module cam0_ddr_cold_case #(parameter integer TARGET = 0) (output bit finished = 0);
    localparam integer PENDING_AW = 0, PARTIAL_W = 1, PENDING_AR = 2, PARTIAL_R = 3, RAW_LOSS = 4;
    localparam integer PRE_AW = 5, PRE_AR = 6, FENCE_OFFER = 7, FENCE_WAIT = 8;
    localparam integer W = 256, H = 4, BEATS = W*H/16, TIMEOUT = 48;
    localparam [2:0] RESTART = 1, PHY_LOST = 2, CLOCK_STOPPED = 3, CLIENT_FAULT = 4;
    localparam [27:0] BASE = 28'h10000, NEXT = BASE+8*BEATS;
    localparam [31:0] FRAME_ID = 32'hb5652461;
    bit sys_clk = 0, mem_clk = 0, px_clk = 0;
    bit run_mem = 1, run_pixel = 1;
    bit sys_n = 1, locked = 0, calibrated = 0, restart_sys = 0;
    bit clear_ready = 0, clear_rsp = 0, config_valid = 0, pattern_start = 0, f_rsp = 0;
    bit f_ready = TARGET != FENCE_OFFER;
    reg [31:0] clear_rsp_ticket = 0;
    wire controller_n, session_n, clear_req, clear_rejected, cfg_ready, configured, pattern_ready;
    wire f_req, f_slot, f_complete, f_rsp_ready, f_rejected;
    wire [2:0] last_loss;
    wire [27:0] f_base, awaddr, araddr;
    wire [31:0] clear_ticket, epoch, f_epoch, f_id, published, displayed, distinct_count;
    wire [3:0] awlen, awid, arlen, arid;
    wire [255:0] wdata;
    wire [31:0] wstrb;
    wire awvalid, arvalid, path_fault, de, hs, vs;
    wire [23:0] rgb;
    bit block_aw = TARGET == PENDING_AW || TARGET == RAW_LOSS, block_ar = 1;
    bit block_w = 0, block_r = 0, active_w = 0, active_r = 0;
    wire awready = controller_n && locked && calibrated && !block_aw && !active_w && !active_r;
    wire arready = controller_n && locked && calibrated && !block_ar && !active_w && !active_r;
    wire wready = active_w && !block_w;
    wire rvalid = active_r && !block_r;
    reg [255:0] memory [0:BEATS-1];
    integer wi = 0, ri = 0, w_offset = 0, r_offset = 0;
    wire [255:0] rdata = active_r ? memory[r_offset+ri] : 256'd0;
    integer aw_count = 0, ar_count = 0, writes = 0, reads = 0, retired = 0, mem_edges = 0;
    integer fence_requests = 0, fence_responses = 0;
    integer edges_at_stop;
    reg [35:0] offered_addr;
    reg [287:0] offered_data;
    bit seen_boot = 0, frame_was_published = 0, expect_no_addr = 0;

    always #10 sys_clk = !sys_clk;
    always #5 if (run_mem) mem_clk = !mem_clk;
    always #13 if (run_pixel) px_clk = !px_clk;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    always @(posedge controller_n) seen_boot = 1;
    always @(negedge controller_n)
        if (sys_n && seen_boot) $fatal(1, "case %0d: runtime physical reset asserted", TARGET);
    always @(negedge mem_clk)
        if (expect_no_addr) check(!awvalid && !arvalid, "a new address was offered after revocation");

    cam0_ddr_video #(.FRAME_WIDTH(W), .FRAME_HEIGHT(H), .H_FRONT(8), .H_SYNC(8), .H_BACK(8),
        .V_FRONT(2), .V_SYNC(2), .V_BACK(3), .RESET_HOLD_CYCLES(8),
        .CLOCK_TIMEOUT_CYCLES(TARGET == PARTIAL_R ? 512 : TIMEOUT),
        .NATIVE_PROGRESS_TIMEOUT_CYCLES(TIMEOUT),
        .TEST_PATTERN(1), .COLD_CONTROLLER_ONLY(1)
    ) dut (
        .sys_clk(sys_clk), .sys_reset_n(sys_n), .ddr_clk(mem_clk), .pixel_clk(px_clk),
        .pll_lock(locked), .init_done(calibrated), .restart_sys(restart_sys),
        .controller_reset_n(controller_n), .session_reset_n(session_n),
        .clear_req_valid(clear_req), .clear_req_ready(clear_ready), .clear_req_ticket(clear_ticket),
        .clear_rsp_valid(clear_rsp), .clear_rsp_cleared(1'b1), .clear_rsp_ticket(clear_rsp_ticket),
        .clear_rsp_rejected(clear_rejected), .last_loss(last_loss),
        .pclk(1'b0), .sensor_configured(1'b0), .dvp_vsync(1'b0), .dvp_href(1'b0), .dvp_d(8'd0),
        .pattern_start_valid(pattern_start), .pattern_frame_id(FRAME_ID), .pattern_start_ready(pattern_ready),
        .config_valid(config_valid), .config_bases({NEXT, BASE}), .config_ready(cfg_ready),
        .config_rejected(), .storage_configured(configured),
        .fence_req_valid(f_req), .fence_req_slot(f_slot), .fence_req_complete(f_complete),
        .fence_req_ready(f_ready), .fence_req_epoch(f_epoch), .fence_req_frame_id(f_id), .fence_req_base(f_base),
        .fence_rsp_valid(f_rsp), .fence_rsp_slot(1'b0), .fence_rsp_quiescent(1'b1), .fence_rsp_visible(1'b1),
        .fence_rsp_epoch(32'd1), .fence_rsp_frame_id(FRAME_ID),
        .fence_rsp_ready(f_rsp_ready), .fence_rsp_rejected(f_rejected),
        .camera_pclk_reset_n(), .camera_good_count(), .camera_bad_count(),
        .session_epoch(epoch), .ddr_published_count(published), .start_dropped(), .bad_frame_end(),
        .pipeline_fault(path_fault), .display_presented(displayed), .display_distinct(distinct_count),
        .display_incomplete(), .hdmi_de(de), .hdmi_hsync(hs), .hdmi_vsync(vs), .hdmi_rgb(rgb),
        .axi_awaddr(awaddr), .axi_awlen(awlen), .axi_awuser_id(awid), .axi_awvalid(awvalid),
        .axi_awready(awready), .axi_wdata(wdata), .axi_wstrb(wstrb), .axi_wready(wready),
        .axi_wusero_id(4'd0), .axi_wusero_last(wi == 15),
        .axi_araddr(araddr), .axi_arlen(arlen), .axi_aruser_id(arid), .axi_arvalid(arvalid),
        .axi_arready(arready), .axi_rdata(rdata), .axi_rid(4'd2), .axi_rlast(ri == 15), .axi_rvalid(rvalid)
    );

    task automatic check(input logic ok, input string message);
        if (ok !== 1'b1) $fatal(1, "case %0d: %s @ %0t", TARGET, message, $time);
    endtask

    function automatic [15:0] expected(input integer index);
        integer x, y, ramp;
        reg [15:0] bars [0:7];
        begin
            x = index % W;
            y = index / W;
            ramp = (x%32)*2048 + (y^(x/32))*64;
            bars[0]=0; bars[1]=16'hffff; bars[2]=16'hf800; bars[3]=16'h07e0;
            bars[4]=16'h001f; bars[5]=16'hffe0; bars[6]=16'h07ff; bars[7]=16'hf81f;
            if (index == 1) expected = FRAME_ID[15:0];
            else if (index == 2) expected = FRAME_ID[31:16];
            else if (index == W*H-2) expected = ~FRAME_ID[31:16];
            else if (index == W*H-1) expected = ~FRAME_ID[15:0];
            else if (x == 0 || x == W-1 || y == 0 || y == H-1) expected = 16'hf81f;
            else if (y < H/2) expected = bars[x/(W/8)];
            else expected = ~16'(ramp);
        end
    endfunction

    always @(posedge mem_clk) begin
        mem_edges <= mem_edges+1;
        if (f_req && f_ready) fence_requests <= fence_requests+1;
        if (f_rsp && f_rsp_ready) fence_responses <= fence_responses+1;
        if (published == 1) frame_was_published <= 1;
        if (awvalid && awready) begin
            check(awaddr == BASE + aw_count*128 && aw_count < BEATS/16 && awlen == 15 && awid == 0,
                  "AW identity/order");
            w_offset <= (awaddr-BASE)/8;
            aw_count <= aw_count+1;
            wi <= 0;
            active_w <= 1;
        end
        if (wready) begin
            check(w_offset+wi == writes && wstrb == 32'hffffffff, "lost/reordered write beat or strobes");
            for (integer p = 0; p < 16; p = p+1)
                check(wdata[16*p+:16] === expected(16*writes+p), "buffered write payload changed");
            memory[writes] <= wdata;
            writes <= writes+1;
            wi <= wi+1;
            if (wi == 15) active_w <= 0;
        end
        if (arvalid && arready) begin
            check(ar_count == 0 && araddr == BASE && arlen == 15 && arid == 2 && writes == BEATS &&
                  frame_was_published, "read issued for the wrong/unpublished frame or issued twice");
            r_offset <= (araddr-BASE)/8;
            ar_count <= ar_count+1;
            ri <= 0;
            active_r <= 1;
        end
        if (rvalid) begin
            reads <= reads+1;
            ri <= ri+1;
            if (ri == 15) active_r <= 0;
        end
        if (dut.core.store.abandon) begin
            check(!dut.core.store.n_rd_valid && !dut.core.store.n_result_valid &&
                  !(dut.core.store.n_cmd_valid && dut.core.store.n_cmd_ready),
                  "old data/result or new work escaped isolation");
            if (dut.core.store.transport_result_valid) begin
                check(dut.core.store.n_result_status == 1, "retiring orphan was not canceled");
                retired <= retired+1;
            end
        end
    end

    task automatic stop_clients;
        @(negedge sys_clk);
        restart_sys = 1;
        @(negedge sys_clk);
        restart_sys = 0;
        check(!session_n && last_loss == RESTART, "business stop not recorded");
    endtask

    task automatic check_old_proofs;
        for (integer i = 1; i <= 2; i = i+1) begin
            @(negedge sys_clk);
            clear_rsp_ticket = i;
            clear_rsp = 1;
            #1;
            check(clear_rejected, "old or unsolicited proof accepted");
            @(negedge sys_clk);
            clear_rsp = 0;
        end
        repeat (TIMEOUT+4) @(negedge sys_clk);
        check(controller_n && !session_n && !clear_req && clear_ticket == 1 &&
              !cfg_ready && !configured && !pattern_ready && !f_req && !f_rsp_ready &&
              !awvalid && !arvalid && !active_r && !active_w &&
              !published && !displayed && !distinct_count &&
              {de,hs,vs,rgb} == 27'd0 && epoch == 1, "closed session restarted or leaked");
    endtask

    initial begin
        #1 sys_n = 0;
        repeat (4) @(negedge sys_clk);
        sys_n = 1;
        wait (controller_n);
        @(negedge sys_clk);
        locked = 1;
        calibrated = 1;
        wait (clear_req);
        @(negedge sys_clk);
        check(clear_ticket == 1 && !session_n && !cfg_ready && !awvalid && !arvalid,
              "initial calibration opened traffic without proof");
        clear_ready = 1;
        @(negedge sys_clk);
        clear_ready = 0;
        clear_rsp_ticket = 1;
        clear_rsp = 1;
        @(negedge sys_clk);
        clear_rsp = 0;
        wait (cfg_ready);
        @(negedge mem_clk);
        config_valid = 1;
        @(negedge mem_clk);
        config_valid = 0;
        wait (pattern_ready);
        @(negedge mem_clk);
        pattern_start = 1;
        @(negedge mem_clk);
        pattern_start = 0;

        case (TARGET)
            PENDING_AW: begin
                wait (awvalid);
                offered_addr = {awaddr,awlen,awid};
                offered_data = {wdata,wstrb};
                stop_clients();
                repeat (8) begin
                    @(negedge mem_clk);
                    check(awvalid && {awaddr,awlen,awid} == offered_addr &&
                          {wdata,wstrb} == offered_data, "pending AW/payload withdrawn on stop");
                end
                block_aw = 0;
                wait (retired == 1);
                check(aw_count == 1 && writes == 16, "offered write did not complete");
                $display("PASS cam0_cold_aw_held");
            end
            PARTIAL_W: begin
                wait (writes == 5);
                @(negedge mem_clk);
                block_w = 1;
                wait (path_fault && !session_n);
                check(last_loss == CLIENT_FAULT && controller_n && active_w && writes == 5,
                      "partial W watchdog changed physical reset/beat ownership");
                repeat (8) @(negedge mem_clk);
                block_w = 0;
                wait (retired == 1);
                check(aw_count == 1 && writes == 16, "partial write tail did not complete");
                $display("PASS cam0_cold_w_completed");
            end
            PENDING_AR, PARTIAL_R, PRE_AR: begin
                wait (f_req);
                @(negedge mem_clk);
                // The next positive edge accepts the request; the proof follows it.
                check(f_req && f_complete && !f_slot && f_base == BASE && f_epoch == 1 &&
                      f_id == FRAME_ID && writes == BEATS && published == 0, "frame fence identity");
                @(negedge mem_clk);
                f_rsp = 1;
                #1;
                check(f_rsp_ready && !f_rejected, "scripted fence not accepted");
                @(negedge mem_clk);
                f_rsp = 0;
                if (TARGET == PRE_AR) begin
                    // Freeze after arbitration but before the command enters the transport.
                    wait (dut.core.store.n_cmd_valid && dut.core.store.n_cmd_ready);
                    @(negedge mem_clk);
                    check(published == 1 && !arvalid && !awvalid && ar_count == 0,
                          "wrong pre-AR freeze point");
                    expect_no_addr = 1;
                    run_mem = 0;
                    stop_clients();
                    block_ar = 0;
                    run_mem = 1;
                    repeat (8) @(negedge mem_clk);
                    check(retired == 0 && ar_count == 0 && reads == 0, "unoffered read escaped revocation");
                    $display("PASS cam0_cold_unoffered_ar_blocked");
                end else begin
                    wait (arvalid);
                    check(published == 1, "offered AR before frame publication");
                end
                if (TARGET == PENDING_AR) begin
                    offered_addr = {araddr,arlen,arid};
                    stop_clients();
                    repeat (8) begin
                        @(negedge mem_clk);
                        check(arvalid && {araddr,arlen,arid} == offered_addr, "pending AR withdrawn on stop");
                    end
                    block_ar = 0;
                end else if (TARGET == PARTIAL_R) begin
                    @(negedge mem_clk);
                    block_ar = 0;
                    wait (reads == 5);
                    @(negedge mem_clk);
                    block_r = 1;
                    run_mem = 0;
                    edges_at_stop = mem_edges;
                    wait (de || hs || vs);
                    @(negedge px_clk);
                    #1;
                    run_pixel = 0;
                    check(de || hs || vs, "pixel output was already blank before stop");
                    wait (!session_n);
                    #1;
                    check(last_loss == CLOCK_STOPPED && controller_n && locked && calibrated &&
                          reads == 5 && mem_edges == edges_at_stop && active_r &&
                          {de,hs,vs,rgb} == 27'd0, "clock stop did not isolate the display/retain the read");
                    run_mem = 1;
                    repeat (8) @(negedge mem_clk);
                    block_r = 0;
                    run_pixel = 1;
                end
                if (TARGET != PRE_AR) begin
                    wait (retired == 1);
                    check(ar_count == 1 && reads == 16 && aw_count == BEATS/16 && writes == BEATS,
                          "offered/in-flight read did not end at its original last beat");
                    if (TARGET == PENDING_AR) $display("PASS cam0_cold_ar_held");
                    else $display("PASS cam0_cold_r_clock_stop");
                end
            end
            RAW_LOSS: begin
                wait (awvalid);
                @(negedge mem_clk);
                run_mem = 0;
                edges_at_stop = mem_edges;
                @(negedge sys_clk);
                #1 locked = 0;
                #1;
                check(!session_n && !awvalid && controller_n && mem_edges == edges_at_stop,
                      "raw PLL loss did not revoke native permit with no DDR edge");
                locked = 1;
                wait (last_loss == PHY_LOST);
                block_aw = 0;
                run_mem = 1;
                repeat (8) @(negedge mem_clk);
                check(!awvalid && aw_count == 0 && writes == 0 && retired == 0,
                      "raw PLL recovery rearmed discarded work");
                $display("PASS cam0_cold_phy_loss_not_rearmed");
            end
            PRE_AW: begin
                // Freeze with the last staged beat available, before any AW.
                wait (dut.core.store.n_wr_valid && dut.core.store.n_wr_ready &&
                      dut.core.store.transport.index == 15);
                @(negedge mem_clk);
                check(aw_count == 0 && writes == 0 && !awvalid && !arvalid, "wrong pre-AW freeze point");
                expect_no_addr = 1;
                run_mem = 0;
                stop_clients();
                run_mem = 1;
                wait (retired == 1);
                check(aw_count == 0 && writes == 0, "unoffered write escaped revocation");
                $display("PASS cam0_cold_unoffered_aw_blocked");
            end
            FENCE_OFFER, FENCE_WAIT: begin
                wait (f_req);
                if (TARGET == FENCE_WAIT) wait (f_rsp_ready);
                @(negedge mem_clk);
                check(f_complete && !f_slot && f_base == BASE && f_epoch == 1 &&
                      f_id == FRAME_ID && writes == BEATS && published == 0,
                      "wrong fence identity before stop");
                check(f_req == (TARGET == FENCE_OFFER) && f_rsp_ready == (TARGET == FENCE_WAIT),
                      "wrong fence phase before stop");
                run_mem = 0;
                edges_at_stop = mem_edges;
                stop_clients();
                f_ready = 1;
                f_rsp = TARGET == FENCE_WAIT;
                #1;
                check(mem_edges == edges_at_stop && dut.ddr_live,
                      "did not isolate across a stopped DDR clock before local reset");
                run_mem = 1;
                repeat (8) @(negedge mem_clk);
                f_rsp = 0;
                check(fence_requests == (TARGET == FENCE_WAIT ? 1 : 0) && fence_responses == 0 &&
                      !frame_was_published && published == 0 && ar_count == 0 && !f_rejected,
                      "revoked fence handshook or published after resume");
                if (TARGET == FENCE_OFFER) $display("PASS cam0_cold_fence_offer_revoked");
                else $display("PASS cam0_cold_fence_response_revoked");
            end
            default: $fatal(1, "invalid isolation case");
        endcase
        check_old_proofs();
        check((TARGET != PENDING_AW && TARGET != PARTIAL_W) || (aw_count == 1 && writes == 16),
              "another write ran after quarantine");
        $display("COLD_ISOLATION case=%0d aw=%0d w=%0d ar=%0d r=%0d retired=%0d cause=%0d",
                 TARGET, aw_count, writes, ar_count, reads, retired, last_loss);
        finished = 1;
    end
endmodule
