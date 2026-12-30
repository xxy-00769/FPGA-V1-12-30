`timescale 1ns/1ps

module cam0_ddr_video_tb;
    wire finished;
    cam0_ddr_video_case #(.TEST_PATTERN(0)) scenario (.finished(finished));
    initial begin
        wait (finished);
        $display("PASS cam0_ddr_video_tb");
        $finish;
    end
endmodule

module cam0_ddr_pattern_link_tb;
    wire finished;
    cam0_ddr_video_case #(.TEST_PATTERN(1)) scenario (.finished(finished));
    initial begin
        wait (finished);
        $display("PASS cam0_ddr_pattern_link_tb");
        $finish;
    end
endmodule

module cam0_ddr_full_frame_tb;
    wire finished;
    cam0_ddr_video_case #(.FULL_FRAME(1)) scenario (.finished(finished));
    initial begin
        wait (finished);
        $display("PASS cam0_ddr_full_frame_tb");
        $finish;
    end
endmodule

module cam0_ddr_cold_full_frame_tb;
    wire finished;
    cam0_ddr_video_case #(.FULL_FRAME(1), .COLD_CONTROLLER_ONLY(1)) scenario (.finished(finished));
    initial begin
        wait (finished);
        $display("PASS cam0_ddr_cold_full_frame_tb");
        $finish;
    end
endmodule

module cam0_ddr_slot_reuse_tb;
    wire finished;
    cam0_ddr_video_case #(.FULL_FRAME(1), .VERIFY_SLOT_REUSE(1)) scenario (.finished(finished));
    initial begin
        wait (finished);
        $display("PASS cam0_ddr_slot_reuse_tb");
        $finish;
    end
endmodule

module cam0_ddr_nontail_visibility_tb;
    wire finished;
    cam0_ddr_video_case #(.VERIFY_SLOT_REUSE(1), .VERIFY_NONTAIL_VISIBILITY(1)) scenario (.finished(finished));
    initial begin
        wait (finished);
        $display("PASS cam0_ddr_nontail_visibility_tb");
        $finish;
    end
endmodule

module cam0_ddr_native_watchdog_tb;
    wire [2:0] finished;
    for (genvar target = 1; target <= 3; target = target + 1) begin : fault
        cam0_ddr_video_case #(.TEST_PATTERN(1), .STALL_TARGET(target))
            scenario (.finished(finished[target-1]));
    end
    initial begin
        wait (&finished);
        $display("PASS cam0_ddr_native_watchdog_tb");
        $finish;
    end
endmodule

// End-to-end regression of the integration and session lifecycle.
// Native responses, the controller-clear proof and all fences are scripted.
module cam0_ddr_video_case #(
    parameter bit TEST_PATTERN = 0, FULL_FRAME = 0, VERIFY_SLOT_REUSE = 0,
    parameter bit COLD_CONTROLLER_ONLY = 0, VERIFY_NONTAIL_VISIBILITY = 0,
    parameter integer STALL_TARGET = 0
) (output bit finished = 0);
    localparam integer W=FULL_FRAME ? 1280 : 256, H=FULL_FRAME ? 720 : 4;
    localparam integer HF=110, HS=40, HB=220, VF=5, VS=5, VB=20;
    localparam integer HT=W+HF+HS+HB, VT=H+VF+VS+VB, BEATS=W*H/16;
    localparam integer NATIVE_TIMEOUT = 64, STALL_AW = 1, STALL_W = 2, STALL_AR = 3;
    localparam integer NONTAIL_BEAT = BEATS-32;
    localparam [27:0] F0=28'h10000, F1=F0+8*BEATS;
    localparam real PIXEL_HALF_NS = FULL_FRAME ? 13.469 : 13.0;
    bit sys_clk = 0, mem_clk = 0, px_clk = 0, pclk = 0;
    bit mem_running = 1, px_running = 1, pclk_running = 1, sensor_configured = 1;
    always #10 sys_clk = ~sys_clk;
    always #5 if (mem_running) mem_clk = ~mem_clk;
    always #(PIXEL_HALF_NS) if (px_running) px_clk = ~px_clk;
    always #7 if (pclk_running) pclk = ~pclk;
    GTP_GRS GRS_INST (.GRS_N(1'b1));

    reg sys_reset_n = 0, locked = 0, calibrated = 0;
    wire controller_n, session_n, clear_req, clear_rejected, cfg_ready, configured;
    wire [2:0] last_loss;
    wire [31:0] clear_ticket, epoch;
    bit clear_ready = 0, clear_rsp = 0, cleared = 0, cfg_valid = 0;
    reg [31:0] rsp_ticket = 0;
    bit blank = 0, href = 0, pattern_start = 0;
    reg [7:0] sensor_d = 0;
    reg [31:0] pattern_id = 0;
    wire pattern_ready, f_req, f_slot, f_complete, f_rsp_ready, f_rejected;
    wire [31:0] f_epoch, f_id, pclk_good, pclk_bad, publications, presented, distinct_frames, incomplete;
    wire [27:0] f_base;
    bit f_req_ready = 0, f_rsp = 0, f_quiescent = 0, f_visible = 0, rsp_slot = 0;
    reg [31:0] rsp_epoch = 0, rsp_id = 0;
    wire path_fault, drop, camera_n, de, hs, vs;
    wire [23:0] rgb;
    wire [27:0] awaddr, araddr;
    wire [3:0] awlen, arlen, awid, arid;
    wire awvalid, arvalid;
    wire [255:0] wdata;
    wire [31:0] wstrb;

    bit w_active = 0, r_active = 0, block_read = 0, inject_old = 0, wrong_rid = 0, ignore_scan = 0;
    bit block_aw = 0, block_ar = 0, block_write = 0, immediate_write = 0;
    integer cycle = 0, w_addr = 0, r_addr = 0, w_beat = 0, r_beat = 0;
    integer writes[0:1], reads = 0, scans[0:3], dropped = 0;
    reg [1:0] visible = 0;
    reg [255:0] memory [0:2*BEATS-1];
    bit lease_live = 0, lease_slot = 0, previous_idle_boundary = 0, tail_held = 0;
    integer lease_changes = 0, lease_tag = 0, fence_tag[0:1], write_tag = 1;
    integer boundaries = 0, interleaved_reads = 0;
    integer repeat_mark, phase = 0;
    logic [31:0] fence_id[0:1], fence_epoch[0:1];
    logic [255:0] tail_data;
    bit nontail_wait = 0, probe_request = 0, probe_active = 0;
    reg [27:0] probe_address = 0;
    logic [255:0] nontail_data[0:15];
    integer nontail_beats = 0, probe_bursts = 0;
    wire awready = controller_n && !w_active && !r_active && !block_aw && cycle%3 != 0;
    wire arready = controller_n && !w_active && !r_active && !block_ar && cycle%5 != 0;
    wire wready = controller_n && w_active && !block_write && (immediate_write || cycle%4 != 0);
    wire probe_ready = arready && !awvalid && !arvalid;
    wire model_rvalid = controller_n && r_active && !block_read && cycle%3 != 0;
    wire model_rlast = r_beat == 15;
    wire [255:0] model_rdata = r_active ? memory[r_addr+r_beat] : 256'd0;
    wire rvalid = inject_old || (model_rvalid && !probe_active);

    cam0_ddr_video #(.FRAME_WIDTH(W), .FRAME_HEIGHT(H), .H_FRONT(HF), .H_SYNC(HS), .H_BACK(HB),
        .V_FRONT(VF), .V_SYNC(VS), .V_BACK(VB), .RESET_HOLD_CYCLES(8), .CLOCK_TIMEOUT_CYCLES(32),
        .CAM0_PCLK_TIMEOUT_CYCLES(32), .CAM0_FRAME_TIMEOUT_CYCLES(FULL_FRAME ? 4000000 : 80000),
        .NATIVE_PROGRESS_TIMEOUT_CYCLES(NATIVE_TIMEOUT),
        .TEST_PATTERN(TEST_PATTERN), .COLD_CONTROLLER_ONLY(COLD_CONTROLLER_ONLY)) dut (
        .sys_clk(sys_clk), .sys_reset_n(sys_reset_n), .ddr_clk(mem_clk), .pixel_clk(px_clk),
        .pll_lock(locked), .init_done(calibrated), .restart_sys(1'b0),
        .controller_reset_n(controller_n), .session_reset_n(session_n),
        .clear_req_valid(clear_req), .clear_req_ready(clear_ready), .clear_req_ticket(clear_ticket),
        .clear_rsp_valid(clear_rsp), .clear_rsp_cleared(cleared), .clear_rsp_ticket(rsp_ticket),
        .clear_rsp_rejected(clear_rejected), .last_loss(last_loss),
        .pclk(pclk), .sensor_configured(sensor_configured), .dvp_vsync(blank), .dvp_href(href), .dvp_d(sensor_d),
        .pattern_start_valid(pattern_start), .pattern_frame_id(pattern_id), .pattern_start_ready(pattern_ready),
        .config_valid(cfg_valid), .config_bases({F1,F0}), .config_ready(cfg_ready),
        .config_rejected(), .storage_configured(configured),
        .fence_req_valid(f_req), .fence_req_slot(f_slot), .fence_req_complete(f_complete),
        .fence_req_ready(f_req_ready), .fence_req_epoch(f_epoch), .fence_req_frame_id(f_id),
        .fence_req_base(f_base), .fence_rsp_valid(f_rsp), .fence_rsp_slot(rsp_slot),
        .fence_rsp_quiescent(f_quiescent), .fence_rsp_visible(f_visible), .fence_rsp_epoch(rsp_epoch),
        .fence_rsp_frame_id(rsp_id), .fence_rsp_ready(f_rsp_ready), .fence_rsp_rejected(f_rejected),
        .camera_pclk_reset_n(camera_n), .camera_good_count(pclk_good), .camera_bad_count(pclk_bad),
        .session_epoch(epoch), .ddr_published_count(publications), .start_dropped(drop), .bad_frame_end(),
        .pipeline_fault(path_fault), .display_presented(presented), .display_distinct(distinct_frames),
        .display_incomplete(incomplete), .hdmi_de(de), .hdmi_hsync(hs), .hdmi_vsync(vs), .hdmi_rgb(rgb),
        .axi_awaddr(awaddr), .axi_awlen(awlen), .axi_awuser_id(awid), .axi_awvalid(awvalid),
        .axi_awready(awready), .axi_wdata(wdata), .axi_wstrb(wstrb), .axi_wready(wready),
        .axi_wusero_id(4'd0), .axi_wusero_last(w_beat == 15),
        .axi_araddr(araddr), .axi_arlen(arlen), .axi_aruser_id(arid), .axi_arvalid(arvalid),
        .axi_arready(arready), .axi_rdata(inject_old ? {256{1'b1}} : model_rdata),
        .axi_rid(wrong_rid ? 4'd3 : 4'd2), .axi_rlast(inject_old || model_rlast), .axi_rvalid(rvalid)
    );

    task automatic check(input logic ok, input string why);
        if (ok !== 1'b1) $fatal(1, "%s @ %0t", why, $time);
    endtask
    function automatic [15:0] color(input integer tag, x, y);
        reg [15:0] bars [0:7];
        integer ramp;
        begin
            bars[0]=0; bars[1]=16'hffff; bars[2]=16'hf800; bars[3]=16'h07e0;
            bars[4]=16'h001f; bars[5]=16'hffe0; bars[6]=16'h07ff; bars[7]=16'hf81f;
            ramp = (x%32)*2048 + ((y%32)^((x/32)%32))*64 + ((x/1024)%2)*32 + y/32;
            if (VERIFY_SLOT_REUSE)
                color = {2'(tag), 3'(x+y), 6'(tag*9+x*3+y*5), 5'(tag*3+x+y*2)};
            else if (!TEST_PATTERN)
                color = {5'(tag*6+x+y), 6'(tag*9+x*3+y*5), 5'(tag*3+x+y*2)};
            else if (y == 0 && x == 1)
                color = tag[15:0];
            else if (y == 0 && x == 2)
                color = tag[31:16];
            else if (y == H-1 && x == W-2)
                color = ~tag[31:16];
            else if (y == H-1 && x == W-1)
                color = ~tag[15:0];
            else if (x == 0 || x == W-1 || y == 0 || y == H-1)
                color = (tag%2) ? 16'hf81f : 16'hffff;
            else if (y < H/2)
                color = bars[8*x/W];
            else color = (tag%2) ? ~16'(ramp) : 16'(ramp);
        end
    endfunction
    function automatic [23:0] expand(input [15:0] c);
        expand = {8'(c[15:11]*8+c[15:11]/4),8'(c[10:5]*4+c[10:5]/16),
                  8'(c[4:0]*8+c[4:0]/4)};
    endfunction

    integer write_slot, read_slot;
    always @(posedge mem_clk) begin
        if (!controller_n) begin
            w_active <= 0;
            r_active <= 0;
            probe_active <= 0;
        end else begin
            cycle <= cycle+1;
            if (nontail_wait)
                check(f_rsp_ready && !f_rsp && publications==2 && lease_live && lease_slot &&
                      !visible[0] && !awvalid, "unconfirmed slot published or offered for another write");
            if (VERIFY_SLOT_REUSE) begin
                // Allow a retired physical slot to be recycled only after
                // the scanout releases it at a checked quiescent boundary.
                previous_idle_boundary <= dut.core.display_boundary[0] && dut.core.display_idle[0] &&
                                          !de && !r_active;
                if (previous_idle_boundary) boundaries <= boundaries+1;
                if (dut.core.display_updated[0]) begin
                    check(previous_idle_boundary && !de && dut.core.display_valid[0],
                          "display ownership changed outside idle vertical blank");
                    check(visible[dut.core.display_slot[0]] &&
                          dut.core.display_epoch[31:0]==fence_epoch[dut.core.display_slot[0]] &&
                          dut.core.display_frame_id[31:0]==fence_id[dut.core.display_slot[0]],
                          "selected display lease does not match a confirmed frame");
                    if (lease_live) begin
                        check(dut.core.display_slot[0]!=lease_slot, "display slot changed identity in place");
                        visible[lease_slot] <= 0;
                    end
                    lease_slot <= dut.core.display_slot[0];
                    lease_tag <= fence_tag[dut.core.display_slot[0]];
                    lease_live <= 1;
                    lease_changes <= lease_changes+1;
                end
            end
            if (!session_n)
                check(!awvalid && !arvalid && !f_req, "traffic escaped a closed session");
            if (drop) dropped <= dropped+1;
            if (awvalid && awready) begin
                write_slot = (awaddr-F0)/(8*BEATS);
                check(awaddr >= F0 && awaddr < F1+8*BEATS && (awaddr%128)==0 &&
                      awlen==15 && awid==0 && !visible[write_slot], "write outside unleased slot");
                if (VERIFY_SLOT_REUSE)
                    check(write_slot == (write_tag==2) && !(lease_live && write_slot==lease_slot),
                          "AW did not target the expected non-display slot");
                w_addr <= (awaddr-F0)/8;
                w_beat <= 0;
                w_active <= 1;
            end
            if (wready) begin
                if (VERIFY_SLOT_REUSE) begin : inspect_write
                    integer pixel_index, physical_beat;
                    physical_beat = (w_addr+w_beat)%BEATS;
                    check(physical_beat==writes[(w_addr+w_beat)/BEATS] && wstrb==32'hffffffff,
                          "write beat order or byte strobes wrong");
                    for (integer i=0; i<16; i=i+1) begin
                        pixel_index = 16*physical_beat+i;
                        check(wdata[16*i+:16] === color(write_tag,pixel_index%W,pixel_index/W),
                              "wrong pixel bytes on native DDR write");
                    end
                end
                if (VERIFY_NONTAIL_VISIBILITY && write_tag==3 && w_addr==NONTAIL_BEAT) begin
                    nontail_data[w_beat] <= wdata;
                    nontail_beats <= nontail_beats+1;
                end else if (VERIFY_SLOT_REUSE && !VERIFY_NONTAIL_VISIBILITY &&
                             write_tag==3 && w_addr+w_beat==BEATS-1) begin
                    tail_held <= 1;
                    tail_data <= wdata;
                end else begin
                    for (integer b=0; b<32; b=b+1)
                        if (wstrb[b]) memory[w_addr+w_beat][b*8+:8] <= wdata[b*8+:8];
                end
                writes[(w_addr+w_beat)/BEATS] <= writes[(w_addr+w_beat)/BEATS]+1;
                if (w_beat==15) w_active <= 0;
                else w_beat <= w_beat+1;
            end
            if (arvalid && arready) begin
                read_slot = (araddr-F0)/(8*BEATS);
                check(araddr >= F0 && araddr < F1+8*BEATS && (araddr%128)==0 &&
                      arlen==15 && arid==2 && visible[read_slot], "read before publication");
                if (VERIFY_SLOT_REUSE) begin
                    check(lease_live && read_slot==lease_slot && !w_active, "AR did not target its display lease");
                    if (writes[!read_slot]>0 && writes[!read_slot]<BEATS)
                        interleaved_reads <= interleaved_reads+1;
                end
                r_addr <= (araddr-F0)/8;
                r_beat <= 0;
                r_active <= 1;
                reads <= reads+1;
            end else if (probe_request && probe_ready) begin
                // The test-only provider reads the same model port without
                // exposing the unconfirmed page to the production reader.
                check(VERIFY_NONTAIL_VISIBILITY && nontail_wait && !visible[0] &&
                      probe_address >= F0 && probe_address < F1 && (probe_address%128)==0,
                      "invalid diagnostic read of the unpublished slot");
                r_addr <= (probe_address-F0)/8;
                r_beat <= 0;
                r_active <= 1;
                probe_active <= 1;
            end
            if (model_rvalid && !inject_old) begin
                if (model_rlast) begin
                    r_active <= 0;
                    probe_active <= 0;
                end else r_beat <= r_beat+1;
            end
        end
    end

    integer x = 0, y = 0, tag = 0;
    always @(posedge px_clk) begin
        if (!dut.pixel_reset_n) begin
            x=0;
            y=0;
            tag=0;
        end else begin
            @(negedge px_clk);
            #1;
            if (dut.pixel_reset_n && !ignore_scan) begin
                check(de==(x<W && y<H) && hs==(x>=W+HF && x<W+HF+HS) &&
                      vs==(y>=H+VF && y<H+VF+VS), "SDR launch RGB/sync phase");
                if (x==0 && y==0) begin
                    tag=0;
                    if (VERIFY_SLOT_REUSE) begin
                        tag=lease_live ? lease_tag : 0;
                    end else if (rgb!=0) begin
                        for (integer t=1; t<=(TEST_PATTERN ? 2 : 3); t=t+1)
                            if (rgb==expand(color(t,0,0))) tag=t;
                        check(tag!=0, "unexpected first pixel");
                    end
                end
                if (de) begin
                    check(rgb === (tag ? expand(color(tag,x,y)) : 24'd0), "mixed/short/wrong frame");
                    if (tag && x==W-1 && y==H-1) scans[tag]=scans[tag]+1;
                end
            end
            if (x==HT-1) begin
                x=0;
                y=(y==VT-1) ? 0 : y+1;
            end else x=x+1;
        end
    end

    task automatic mem_tick;
        @(negedge mem_clk);
    endtask
    task automatic ack_clear(input integer ticket, input bit expect_reject);
        @(negedge sys_clk);
        rsp_ticket = ticket;
        cleared = 1;
        clear_rsp = 1;
        #1;
        check(clear_rejected==expect_reject, "clear acceptance not tied to its ticket");
        @(negedge sys_clk);
        clear_rsp = 0;
        cleared = 0;
    endtask
    task automatic boot(input integer ticket);
        wait (controller_n);
        repeat (4) @(negedge sys_clk);
        locked = 1;
        calibrated = 1;
        wait (clear_req);
        @(negedge sys_clk);
        check(clear_ticket==ticket && !session_n && !cfg_ready && !pattern_ready, "unproved access after init");
        clear_ready = 1;
        @(negedge sys_clk);
        clear_ready = 0;
    endtask
    task automatic configure(input integer expected_epoch);
        wait (cfg_ready);
        mem_tick;
        check(epoch==expected_epoch, "wrong local DDR session generation");
        cfg_valid = 1;
        mem_tick;
        cfg_valid = 0;
        check(configured, "address map not accepted");
        repeat (12) @(negedge pclk);
    endtask
    task automatic boundary;
        @(negedge pclk);
        href=0;
        blank=1;
        repeat (4) @(negedge pclk);
        blank=0;
        repeat (3) @(negedge pclk);
    endtask
    task automatic line_data(input integer tag_in, row, pixels, input bit end_line=1);
        reg [15:0] c;
        @(negedge pclk);
        href=1;
        for (integer p=0; p<pixels; p=p+1) begin
            c=color(tag_in,p,row);
            sensor_d={c[4:0],c[10:8]};
            @(negedge pclk);
            sensor_d={c[7:5],c[15:11]};
            @(negedge pclk);
        end
        if (end_line) begin
            href=0;
            repeat (4) @(negedge pclk);
        end
    endtask
    task automatic frame(input integer tag_in, input bit short_line);
        if (TEST_PATTERN) begin
            wait (pattern_ready);
            mem_tick;
            pattern_id=tag_in;
            pattern_start=1;
            mem_tick;
            pattern_start=0;
        end else begin
            for (integer r=0; r<H; r=r+1)
                line_data(tag_in,r,(short_line && r==1) ? W-1 : W);
            boundary;
        end
    endtask
    task automatic take_fence(input integer which_epoch, input bit good);
        wait (f_req);
        mem_tick;
        check(f_complete==good && f_epoch==which_epoch && f_base==(f_slot ? F1 : F0) &&
              !w_active && (good ? writes[f_slot]==BEATS : writes[f_slot]>0), "incorrect fence request");
        rsp_slot=f_slot;
        rsp_id=f_id;
        rsp_epoch=f_epoch;
        f_req_ready=1;
        mem_tick;
        f_req_ready=0;
        check(f_rsp_ready, "fence handshake missing");
    endtask
    task automatic return_fence(input bit quiet, readable, reject);
        mem_tick;
        f_quiescent=quiet;
        f_visible=readable;
        f_rsp=1;
        #1;
        check(f_rejected==reject, "fence rejection disagreed with epoch/drain test");
        if (quiet && !reject) begin
            writes[rsp_slot]=0;
            if (readable) begin
                visible[rsp_slot]=1;
                if (VERIFY_SLOT_REUSE) begin
                    fence_epoch[rsp_slot]=rsp_epoch;
                    fence_id[rsp_slot]=rsp_id;
                    fence_tag[rsp_slot]=write_tag;
                end
            end
        end
        mem_tick;
        f_rsp=0;
    endtask

    task automatic expect_probe_burst(input integer first_beat, expected_tag);
        integer pixel_index;
        mem_tick;
        probe_address = F0+8*first_beat;
        probe_request = 1;
        do @(posedge mem_clk); while (!probe_ready);
        mem_tick;
        probe_request = 0;
        for (integer beat=0; beat<16; beat=beat+1) begin
            do @(posedge mem_clk); while (!probe_active || !model_rvalid);
            check(r_addr==first_beat && r_beat==beat && model_rlast==(beat==15) && !rvalid,
                  "diagnostic response was misrouted or out of order");
            for (integer lane=0; lane<16; lane=lane+1) begin
                pixel_index = 16*(first_beat+beat)+lane;
                check(model_rdata[16*lane+:16] === color(expected_tag,pixel_index%W,pixel_index/W),
                      $sformatf("diagnostic read at beat %0d lane %0d is not frame %0d",
                                first_beat+beat, lane, expected_tag));
            end
        end
        probe_bursts=probe_bursts+1;
    endtask

    task automatic prove_nontail_visibility(input logic [31:0] recycled_frame_id, frame_epoch);
        integer boundary_mark, drop_mark;
        check(!tail_held && nontail_beats==16 && writes[0]==BEATS && !w_active,
              "non-tail burst was not withheld after all native writes were accepted");
        nontail_wait=1;
        boundary_mark=boundaries;
        drop_mark=dropped;
        expect_probe_burst(BEATS-16,3);
        expect_probe_burst(NONTAIL_BEAT,1);
        $display("CAM0_NONTAIL_COUNTEREXAMPLE tail_addr=%h stale_addr=%h accepted_write_beats=%0d readback_beats=32",
                 28'(F0+8*(BEATS-16)), 28'(F0+8*NONTAIL_BEAT), writes[0]);
        $display("PASS cam0_ddr_tail_readback_not_full_visibility");

        frame(1,0);
        check(dropped==drop_mark+1 && writes[0]==BEATS && writes[1]==0 && f_rsp_ready,
              "next camera frame reused one of the held slots");
        wait (boundaries>boundary_mark && y==1 && x==64 && de);
        check(lease_changes==2 && lease_tag==2 && scans[2]==1 && scans[3]==0 && !path_fault,
              "old complete page did not repeat while visibility was withheld");
        $display("PASS cam0_ddr_nontail_pending_old_repeat_and_no_reuse");

        // Release only the injected write backlog. A full model-port readback
        // checks the evidence before the provider returns the matching ticket.
        mem_tick;
        for (integer beat=0; beat<16; beat=beat+1)
            memory[NONTAIL_BEAT+beat] = nontail_data[beat];
        for (integer first=0; first<BEATS; first=first+16)
            expect_probe_burst(first,3);
        mem_tick;
        check(!probe_active && probe_bursts==2+BEATS/16 && !w_active && writes[0]==BEATS &&
              f_rsp_ready && !rsp_slot && rsp_id==recycled_frame_id && rsp_epoch==frame_epoch,
              "matching model visibility proof was not established");
        $display("CAM0_NONTAIL_PROOF slot=%0d epoch=%0d frame_id=%0d whole_slot_readback_beats=%0d synth_probe_bursts=%0d",
                 rsp_slot, rsp_epoch, rsp_id, BEATS, probe_bursts);
        nontail_wait=0;
    endtask

    task automatic test_native_slot_reuse;
        integer boundary_mark;
        reg [31:0] old_frame_id, recycled_frame_id, frame_epoch;
        old_frame_id = rsp_id;
        frame_epoch = rsp_epoch;
        check(!rsp_slot && old_frame_id==0 && frame_epoch==1, "wrong first slot identity");

        phase=11;
        wait (lease_tag==1 && y==1 && x==64 && de);
        write_tag=2;
        frame(2,0);
        take_fence(1,1);
        check(rsp_slot && rsp_id==old_frame_id+1 && lease_tag==1 && publications==1,
              "second capture collided with the first display lease");
        if (!VERIFY_NONTAIL_VISIBILITY)
            wait (x==64 && y>0 && y<H-1 && de);
        return_fence(1,1,0);
        repeat (12) mem_tick;
        check(publications==2 && lease_tag==1 && scans[2]==0,
              "offscreen publication changed an active scan");

        phase=12;
        wait (lease_tag==2 && y==1 && x==64 && de);
        check(scans[1]==1 && lease_changes==2 && lease_slot,
              "second frame did not follow one complete first frame");
        write_tag=3;
        frame(3,0);
        take_fence(1,1);
        recycled_frame_id = rsp_id;
        check(!rsp_slot && rsp_epoch==frame_epoch && recycled_frame_id==old_frame_id+2 &&
              lease_slot && lease_tag==2 && !visible[0], "wrong second use of physical slot 0");
        if (VERIFY_NONTAIL_VISIBILITY)
            prove_nontail_visibility(recycled_frame_id,frame_epoch);
        else begin
            check(tail_held && memory[BEATS-1][255:240] === color(1,W-1,H-1) &&
                  tail_data[255:240] === color(3,W-1,H-1), "slot 0 reuse did not leave a distinct stale tail");

            rsp_id=old_frame_id;
            return_fence(1,1,1);
            rsp_id=recycled_frame_id;
            rsp_slot=1;
            return_fence(1,1,1);
            rsp_slot=0;
            rsp_epoch=frame_epoch-1;
            return_fence(1,1,1);
            rsp_epoch=frame_epoch;
            return_fence(0,1,1);
            boundary_mark=boundaries;
            wait (boundaries>boundary_mark && y==1 && x==64 && de);
            check(f_rsp_ready && publications==2 && lease_changes==2 && lease_tag==2 &&
                  scans[2]==1 && scans[3]==0 && !visible[0] &&
                  memory[BEATS-1][255:240] === color(1,W-1,H-1),
                  "bad/replayed visibility response released the recycled page");
            $display("PASS cam0_ddr_reuse_reject_stale_slot_epoch_and_undrained");

            // Only the synthetic memory provider can commit the withheld beat.
            mem_tick;
            memory[BEATS-1] = tail_data;
        end
        return_fence(1,1,0);
        repeat (12) mem_tick;
        check(publications==3 && lease_tag==2 && scans[3]==0,
              "recycled frame presented before the next blanking boundary");
        wait (scans[3]==1);
        repeat (3) @(negedge px_clk);
        if (!VERIFY_NONTAIL_VISIBILITY)
            check(interleaved_reads>0, "native ownership test did not interleave display reads with writes");
        check(pclk_good==(VERIFY_NONTAIL_VISIBILITY ? 4 : 3) && pclk_bad==0 &&
              publications==3 && lease_changes==3 &&
              presented==4 && distinct_frames==3 && incomplete==0 && !path_fault &&
              !lease_slot && lease_tag==3 && scans[1]==1 && scans[2]==2 &&
              dropped==(VERIFY_NONTAIL_VISIBILITY ? 1 : 0) && reads==4*BEATS/16,
              $sformatf("recycled frame counters: good=%0d bad=%0d publications=%0d leases=%0d presented=%0d distinct=%0d incomplete=%0d fault=%b slot=%b tag=%0d scans=%p dropped=%0d interleaved=%0d reads=%0d",
                        pclk_good, pclk_bad, publications, lease_changes, presented, distinct_frames,
                        incomplete, path_fault, lease_slot, lease_tag, scans, dropped, interleaved_reads, reads));
        $display("CAM0_SLOT_REUSE slots=0,1,0 frame_ids=%0d,%0d,%0d epoch=%0d checked_pixels=%0d write_beats=%0d read_bursts=%0d interleaved_reads=%0d",
                 old_frame_id, old_frame_id+1, recycled_frame_id, frame_epoch,
                 4*W*H, 3*BEATS, reads, interleaved_reads);
        if (VERIFY_NONTAIL_VISIBILITY)
            $display("PASS cam0_ddr_nontail_fenced_full_slot_scan");
        else
            $display("PASS cam0_ddr_reuse_distinct_full_frames_and_old_repeat");
    endtask

    task automatic test_native_watchdog;
        reg [35:0] address_cmd;
        reg [287:0] data_cmd;
        integer beat;
        repeat (2*NATIVE_TIMEOUT) mem_tick;
        check(session_n && !path_fault && !dut.native_stalled, "idle aged the native watchdog");
        block_aw = STALL_TARGET == STALL_AW;
        block_ar = STALL_TARGET == STALL_AR;
        frame(1,0);
        case (STALL_TARGET)
            STALL_AW: begin
                wait (awvalid);
                mem_tick;
                address_cmd = {awaddr,awlen,awid};
            end
            STALL_W: begin
                wait (w_active && w_beat == 5);
                mem_tick;
                block_write=1;
                repeat (NATIVE_TIMEOUT-1) mem_tick;
                check(w_active && w_beat==5 && !path_fault && !dut.native_stalled,
                      "write expired before the limit");
                // A real beat on the limit edge must restart, not expire, the timer.
                immediate_write=1;
                block_write=0;
                mem_tick;
                check(w_beat==6 && !path_fault && !dut.native_stalled, "limit-edge write did not reset age");
                block_write=1;
                immediate_write=0;
                beat=w_beat;
                data_cmd = {wdata,wstrb};
            end
            STALL_AR: begin
                take_fence(1,1);
                return_fence(1,1,0);
                wait (arvalid);
                mem_tick;
                address_cmd = {araddr,arlen,arid};
            end
            default: $fatal(1, "invalid native stall target");
        endcase
        repeat (NATIVE_TIMEOUT-1) begin
            mem_tick;
            check(session_n && !path_fault && !dut.native_stalled, "native stall expired early");
            case (STALL_TARGET)
                STALL_AW: check(awvalid && !awready && {awaddr,awlen,awid}===address_cmd && !w_active,
                                "AW changed under backpressure");
                STALL_W: check(w_active && !wready && w_beat==beat && {wdata,wstrb}===data_cmd,
                               "write beat changed under backpressure");
                STALL_AR: check(arvalid && !arready && {araddr,arlen,arid}===address_cmd && !r_active,
                                "AR changed under backpressure");
            endcase
        end
        mem_tick;
        check(dut.native_stalled && !dut.shared_fault && !dut.scan_fault,
              "limit did not expire the native watchdog");
        repeat (64) mem_tick;
        check(!session_n && !controller_n && last_loss==4 && !awvalid && !arvalid && !f_req &&
              locked && calibrated, "native watchdog did not isolate the session");
        case (STALL_TARGET)
            STALL_AW: $display("PASS cam0_ddr_native_aw_timeout");
            STALL_W: $display("PASS cam0_ddr_native_w_timeout");
            STALL_AR: $display("PASS cam0_ddr_native_ar_timeout");
        endcase
    endtask

    initial begin : run_case
        for (integer i=0; i<2; i=i+1) writes[i]=0;
        for (integer i=0; i<4; i=i+1) scans[i]=0;
        repeat (4) @(negedge sys_clk);
        sys_reset_n=1;
        boot(1);
        ack_clear(1,0);
        configure(1);
        if (STALL_TARGET != 0) begin
            test_native_watchdog();
            finished=1;
            disable run_case;
        end
        if (!TEST_PATTERN) begin
            line_data(3,0,W);
            repeat (15) mem_tick;
            check(writes[0]==0 && writes[1]==0, "midframe pixels crossed new session");
            boundary;
        end
        frame(1,0);
        phase=1;
        take_fence(1,1);
        check(publications==0 && reads==0, "frame published on write acceptance");
        return_fence(0,1,1);
        repeat (10) mem_tick;
        check(publications==0 && reads==0, "not-drained fence released first page");
        return_fence(1,1,0);
        if (VERIFY_SLOT_REUSE) begin
            test_native_slot_reuse();
            finished=1;
            disable run_case;
        end
        wait (scans[1]>=1);
        if (FULL_FRAME) begin
            repeat (3) @(negedge px_clk);
            check(pclk_good==1 && pclk_bad==0 && publications==1 && presented==1 &&
                  distinct_frames==1 && incomplete==0 && reads==BEATS/16 && !path_fault,
                  "native frame incomplete");
            $display("CAM0_NATIVE dimensions=%0dx%0d pixels=%0d checked_bursts=%0d", W,H,W*H,reads);
            $display("PASS cam0_ddr_native_dimensions");
            finished=1;
            disable run_case;
        end
        if (!TEST_PATTERN) begin
            frame(2,1);
            phase=2;
            take_fence(1,0);
            check(dropped==0, "following SOF was dropped before the first pixel");
            line_data(3,0,W);
            check(dropped==1, "next camera frame was not rejected while both slots were held");
            return_fence(1,0,0);
            check(pclk_good==1 && pclk_bad==1 && publications==1, "bad camera frame counted as published");
            // The first row arrived before the prior slot drained. Freeing it
            // now must not admit the remainder of the dropped frame.
            for (integer r=1; r<H; r=r+1) line_data(3,r,W);
            boundary;
            check(pclk_good==2 && publications==1, "dropped camera frame published");
        end
        frame(2,0);
        phase=3;
        take_fence(1,1);
        repeat_mark=scans[1];
        wait (scans[1]>repeat_mark);
        check(scans[2]==0 && publications==1 && distinct_frames==1,
              "without fence, previous full frame did not repeat");
        return_fence(1,1,0);
        wait (scans[2]>=1);
        repeat (3) @(negedge px_clk);
        check(publications==2 && distinct_frames==2 && presented>=3 && incomplete==0 && !path_fault,
              "source/publish/present counters disagree");
        if (TEST_PATTERN) begin
            check(pclk_good==0 && pclk_bad==0, "pattern polluted camera counters");
            $display("PASS cam0_ddr_pattern_fenced_switch");

            phase=9;
            // Freeze a nonzero launched pixel, then revoke the DDR session
            // without another pixel edge.
            do begin @(negedge px_clk); #2; end while (!de || rgb == 0);
            px_running=0;
            @(negedge sys_clk);
            locked=0;
            wait (!session_n && !controller_n);
            #1;
            check(!px_running && !px_clk && !dut.pixel_reset_n && last_loss==2 &&
                  {de,hs,vs,rgb} === 27'd0, "stopped pixel clock kept stale SDR outputs after revocation");
            calibrated=0;
            visible=0;
            writes[0]=0;
            writes[1]=0;
            boot(2);
            ack_clear(2,0);
            configure(2);
            check(!dut.pixel_reset_n && {de,hs,vs,rgb} === 27'd0,
                  "new DDR proof released the stopped pixel interface");
            px_running=1;
            repeat (2) @(negedge px_clk);
            #1;
            check(!dut.pixel_reset_n && {de,hs,vs,rgb} === 27'd0,
                  "SDR interface released before pixel reset synchronization");
            repeat_mark=scans[1];
            frame(1,0);
            take_fence(2,1);
            check(publications==0 && scans[1]==repeat_mark,
                  "stale pattern escaped before a fresh fence");
            return_fence(1,1,0);
            wait (scans[1]>repeat_mark);
            repeat (3) @(negedge px_clk);
            check(publications==1 && presented==1 && distinct_frames==1 && incomplete==0 && !path_fault,
                  "pattern did not restart cleanly after pixel clock resumed");
            $display("PASS cam0_ddr_sdr_stop_revocation");

            phase=10;
            @(negedge mem_clk);
            ignore_scan=1;
            block_read=1;
            wait (r_active);
            repeat (32) mem_tick;
            check(session_n && controller_n && locked && calibrated && !path_fault,
                  "short native response stall falsely revoked the session");
            block_read=0;
            wait (!r_active);
            @(negedge mem_clk);
            block_read=1;
            wait (r_active);
            mem_tick;
            repeat (NATIVE_TIMEOUT-1) mem_tick;
            check(!dut.native_stalled && !path_fault, "native read expired early");
            mem_tick;
            check(dut.native_stalled && !dut.shared_fault && !dut.scan_fault,
                  "read stall did not expire the native watchdog");
            repeat (NATIVE_TIMEOUT) mem_tick;
            check(locked && calibrated && mem_running && !session_n && !controller_n &&
                  last_loss==4 && !r_active && !awvalid && !arvalid && !f_req,
                  "non-progressing native request with live clocks was not isolated");

            locked=0;
            calibrated=0;
            visible=0;
            writes[0]=0;
            writes[1]=0;
            block_read=0;
            boot(3);
            ack_clear(2,1);
            check(!session_n && publications==0, "native stall recovery reused an old clear");
            ignore_scan=0;
            ack_clear(3,0);
            configure(3);
            frame(2,0);
            take_fence(3,1);
            repeat_mark=scans[2];
            return_fence(1,1,0);
            wait (scans[2]>repeat_mark);
            repeat (3) @(negedge px_clk);
            check(publications==1 && distinct_frames==1 && incomplete==0 && !path_fault,
                  "native stall recovery did not show a new complete page");
            $display("PASS cam0_ddr_native_progress_timeout");
        end else begin
            check(pclk_good==3 && pclk_bad==1, "unexpected camera frame verdict count");
            $display("PASS cam0_ddr_bad_frame_old_repeat");
            @(negedge mem_clk);
            block_read=1;
            wait (r_active);
            @(negedge mem_clk);
            ignore_scan=1;
            mem_running=0;
            wait (!session_n && !controller_n);
            #1;
            check(last_loss==3 && !awvalid && !arvalid, "stopped DDR preserved a stale session");
            repeat (18) @(negedge sys_clk);
            check(!controller_n && !session_n, "old high init flag restarted controller");
            locked=0;
            calibrated=0;
            visible=0;
            writes[0]=0;
            writes[1]=0;
            mem_running=1;
            boot(2);
            block_read=0;
            inject_old=1;
            repeat (2) mem_tick;
            inject_old=0;
            ack_clear(1,1);
            check(!session_n && !cfg_ready && publications==0, "old response reopened the pipe");
            ignore_scan=0;
            ack_clear(2,0);
            configure(2);
            line_data(1,0,W);
            repeat (12) mem_tick;
            check(writes[0]==0 && writes[1]==0 && !path_fault, "old injection reached a new frame");
            boundary;
            frame(3,0);
            phase=4;
            take_fence(2,1);
            check(rsp_id==0 && rsp_slot==0, "recovery did not reuse initial frame identity");
            rsp_epoch=1;
            return_fence(1,1,1);
            check(publications==0, "matching old slot/frame ID ignored epoch");
            rsp_epoch=2;
            return_fence(1,1,0);
            wait (scans[3]==1);
            repeat (3) @(negedge px_clk);
            check(publications==1 && pclk_good==1 && pclk_bad==0 &&
                  distinct_frames==1 && incomplete==0 && !path_fault, "fresh frame failed after recovery");
            $display("PASS cam0_ddr_stop_old_response_new_epoch");

            phase=5;
            wait (r_active);
            mem_tick;
            ignore_scan=1;
            wrong_rid=1;
            do @(posedge mem_clk); while (!rvalid);
            mem_tick;
            wrong_rid=0;
            wait (path_fault);
            wait (!session_n && !controller_n);
            #1;
            check(last_loss==4 && !awvalid && !arvalid && !f_req, "bad native read did not isolate session");
            repeat (18) @(negedge sys_clk);
            check(!controller_n && !session_n && !clear_req, "fault was cleared by stale high init flag");

            locked=0;
            calibrated=0;
            visible=0;
            writes[0]=0;
            writes[1]=0;
            boot(3);
            ack_clear(2,1);
            check(!session_n && !cfg_ready && publications==0, "previous clear reopened faulted session");
            ignore_scan=0;
            ack_clear(3,0);
            configure(3);
            boundary;
            frame(1,0);
            take_fence(3,1);
            check(publications==0, "new session published without a new fence");
            repeat_mark=scans[1];
            return_fence(1,1,0);
            wait (scans[1]>repeat_mark);
            repeat (3) @(negedge px_clk);
            check(publications==1 && pclk_good==1 && pclk_bad==0 &&
                  distinct_frames==1 && incomplete==0 && !path_fault, "fault recovery did not restart cleanly");
            $display("PASS cam0_ddr_native_fault_isolation");

            phase=6;
            line_data(2,0,W);
            line_data(2,1,W/2,0);
            check(writes[0]+writes[1]>0 && publications==1, "PCLK stop did not follow a partial DDR frame");
            pclk_running=0;
            ignore_scan=1;
            // The system clock still runs; this window is much shorter than
            // the good-frame timeout, so only the PCLK timeout can expire.
            repeat (48) @(negedge sys_clk);
            check(!controller_n && !session_n && !camera_n && last_loss==5 &&
                  !awvalid && !arvalid && !f_req && publications==0,
                  "camera clock loss did not invalidate the unresolved frame");
            check(!de && rgb==0, "live pixel clock did not clear SDR output after session loss");
            locked=0;
            calibrated=0;
            visible=0;
            writes[0]=0;
            writes[1]=0;
            href=0;
            pclk_running=1;
            boot(4);
            ack_clear(3,1);
            check(!session_n && !cfg_ready, "PCLK restart reused previous clear proof");
            ignore_scan=0;
            ack_clear(4,0);
            configure(4);
            line_data(3,0,W);
            repeat (12) mem_tick;
            check(writes[0]==0 && writes[1]==0, "PCLK restart accepted pixels before new boundary");
            boundary;
            frame(2,0);
            take_fence(4,1);
            repeat_mark=scans[2];
            return_fence(1,1,0);
            wait (scans[2]>repeat_mark);
            $display("PASS cam0_ddr_pclk_loss_recovery");

            phase=7;
            ignore_scan=1;
            repeat (100) @(negedge pclk);
            check(session_n, "healthy PCLK alone lost session before frame timeout");
            wait (!session_n && !controller_n);
            #1;
            check(last_loss==5 && pclk_running && !camera_n, "no-good-frame timeout not detected");
            $display("PASS cam0_ddr_frame_timeout");

            phase=8;
            locked=0;
            calibrated=0;
            boot(5);
            ignore_scan=0;
            ack_clear(5,0);
            configure(5);
            repeat (24) @(negedge sys_clk);
            check(session_n, "session lost before sensor configuration revocation");
            sensor_configured=0;
            repeat (6) @(negedge sys_clk);
            check(!session_n && !controller_n && last_loss==5, "configuration revocation not detected");
            $display("PASS cam0_ddr_camera_config_loss");
        end
        finished=1;
    end
    initial begin
        #(FULL_FRAME ? (VERIFY_SLOT_REUSE ? 200000000 : 110000000) : 8000000);
        $fatal(1, "timeout phase=%0d session=%b cfg=%b scans=%p captured=%0d/%0d publications=%0d dropped=%0d",
               phase, session_n, configured, scans, pclk_good, pclk_bad, publications, dropped);
    end
endmodule
