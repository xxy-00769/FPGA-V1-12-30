`timescale 1ns/1ps

module cam0_ddr_scan_faults_tb;
    localparam integer W=512, H=4, HF=8, HS=8, HB=32, HT=W+HF+HS+HB;
    localparam integer LINE_BEATS=W/16, FRAME_BEATS=H*LINE_BEATS;
    localparam integer OLD_TAG=11, PARTIAL_TAG=21, FRESH_TAG=26;
    localparam [27:0] F0=28'h10000, F1=F0+8*FRAME_BEATS;
    localparam [27:0] LATE_ADDR=F0+W+128; // Row 2, second burst.
    bit sys_clk=0, mem_clk=0, pixel_clk=0, pclk=0, mem_running=1;
    always #10 sys_clk = !sys_clk;
    always #5 if (mem_running) mem_clk = !mem_clk;
    always #13 pixel_clk = !pixel_clk;
    always #7 pclk = !pclk;
    GTP_GRS GRS_INST (.GRS_N(1'b1));

    reg sys_n=0, locked=0, calibrated=0;
    wire controller_n, session_n, clear_req, clear_rejected;
    wire [2:0] last_loss;
    wire [31:0] clear_ticket, epoch;
    bit clear_ready=0, clear_rsp=0;
    reg [31:0] rsp_ticket=0;
    bit sensor_vsync=0, sensor_href=0, cfg=0, f_take=0, f_rsp=0;
    reg [7:0] sensor_d=0;
    reg [31:0] f_rsp_epoch=0;
    wire cfg_ready, configured, camera_n, f_req, f_slot, f_complete, f_ready, f_rejected;
    wire [27:0] f_base, awaddr, araddr;
    wire [31:0] f_epoch, f_id, pubs, presented, distinct_count, incomplete, good, bad;
    wire fault, de, hs, vs, awvalid, arvalid;
    wire [3:0] awlen, awid, arlen, arid;
    wire [23:0] rgb;
    wire [255:0] wdata;
    wire [31:0] wstrb;

    bit write_active=0, read_active=0, hold_tail=1, inject_old=0;
    reg [1:0] visible=0;
    integer wd=0, rd=0, wi=0, ri=0, write_tag=OLD_TAG;
    integer writes[0:1], read_commands=0, read_beats=0, core_edges=0, pixel_edges=0;
    integer hdr_commits=0, stage=0;
    reg [255:0] memory[0:2*FRAME_BEATS-1], old_data;
    wire [27:0] pending_addr = F0+rd*8;
    wire tail_held = read_active && hold_tail && pending_addr==LATE_ADDR && ri==15;
    wire awready = controller_n && !write_active && !read_active;
    wire arready = awready;
    wire wready = controller_n && write_active;
    wire normal_return = controller_n && read_active && !tail_held;
    wire [9:0] filled[0:1];
    assign filled[0] = dut.core.scanout.bank[0].row.written;
    assign filled[1] = dut.core.scanout.bank[1].row.written;

    cam0_ddr_video #(
        .FRAME_WIDTH(W), .FRAME_HEIGHT(H), .H_FRONT(HF), .H_SYNC(HS), .H_BACK(HB),
        .V_FRONT(2), .V_SYNC(2), .V_BACK(4), .RESET_HOLD_CYCLES(8),
        .CLOCK_TIMEOUT_CYCLES(32), .NATIVE_PROGRESS_TIMEOUT_CYCLES(4096)
    ) dut (
        .sys_clk(sys_clk), .sys_reset_n(sys_n), .ddr_clk(mem_clk), .pixel_clk(pixel_clk),
        .pll_lock(locked), .init_done(calibrated), .restart_sys(1'b0),
        .controller_reset_n(controller_n), .session_reset_n(session_n), .clear_req_valid(clear_req),
        .clear_req_ready(clear_ready), .clear_req_ticket(clear_ticket), .clear_rsp_valid(clear_rsp),
        .clear_rsp_cleared(1'b1), .clear_rsp_ticket(rsp_ticket), .clear_rsp_rejected(clear_rejected),
        .last_loss(last_loss), .pclk(pclk), .sensor_configured(1'b1), .dvp_vsync(sensor_vsync),
        .dvp_href(sensor_href), .dvp_d(sensor_d), .pattern_start_valid(1'b0), .pattern_frame_id(32'd0),
        .pattern_start_ready(), .config_valid(cfg), .config_bases({F1,F0}), .config_ready(cfg_ready),
        .config_rejected(), .storage_configured(configured), .fence_req_valid(f_req),
        .fence_req_slot(f_slot), .fence_req_complete(f_complete), .fence_req_ready(f_take),
        .fence_req_epoch(f_epoch), .fence_req_frame_id(f_id), .fence_req_base(f_base),
        .fence_rsp_valid(f_rsp), .fence_rsp_slot(1'b0), .fence_rsp_quiescent(1'b1),
        .fence_rsp_visible(1'b1), .fence_rsp_epoch(f_rsp_epoch), .fence_rsp_frame_id(32'd0),
        .fence_rsp_ready(f_ready), .fence_rsp_rejected(f_rejected), .camera_pclk_reset_n(camera_n),
        .camera_good_count(good), .camera_bad_count(bad), .session_epoch(epoch), .ddr_published_count(pubs),
        .start_dropped(), .bad_frame_end(), .pipeline_fault(fault), .display_presented(presented),
        .display_distinct(distinct_count), .display_incomplete(incomplete),
        .hdmi_de(de), .hdmi_hsync(hs), .hdmi_vsync(vs), .hdmi_rgb(rgb),
        .axi_awaddr(awaddr), .axi_awlen(awlen), .axi_awuser_id(awid), .axi_awvalid(awvalid),
        .axi_awready(awready), .axi_wdata(wdata), .axi_wstrb(wstrb), .axi_wready(wready),
        .axi_wusero_id(4'd0), .axi_wusero_last(wi==15),
        .axi_araddr(araddr), .axi_arlen(arlen), .axi_aruser_id(arid), .axi_arvalid(arvalid),
        .axi_arready(arready), .axi_rdata(inject_old ? old_data : memory[rd+ri]),
        .axi_rid(4'd2), .axi_rlast(inject_old || ri==15), .axi_rvalid(inject_old || normal_return)
    );

    task automatic check(input logic ok, input string why);
        if (ok !== 1'b1) $fatal(1, "%s (stage=%0d, %0t)", why,stage,$time);
    endtask
    function automatic [15:0] color(input integer tag, x, y);
        color = {5'(tag),6'(3*x+y*11+tag),5'(5*x+y*7+tag)};
    endfunction
    function automatic [23:0] expand(input [15:0] c);
        expand = {c[15:11],c[15:13],c[10:5],c[10:9],c[4:0],c[4:2]};
    endfunction

    // The scripted responder accepts one native burst at a time. Simulated
    // reset/visibility are not a claim that the board PHY obeys this contract.
    always @(posedge mem_clk) begin : native
        integer slot, index, x, y;
        core_edges <= core_edges+1;
        if (!controller_n) begin
            write_active <= 0;
            read_active <= 0;
        end
        if (!session_n) check(!awvalid && !arvalid && !f_req, "traffic escaped a closed session");
        if (awvalid && awready) begin
            slot = (awaddr>=F1);
            check(awid==0 && awlen==15 && !visible[slot] &&
                  awaddr==(slot ? F1 : F0)+writes[slot]*8, "write not on the next unleased burst");
            wd <= (awaddr-F0)/8;
            wi <= 0;
            write_active <= 1;
        end
        if (wready) begin
            index = (wd+wi)%FRAME_BEATS;
            slot = (wd+wi)/FRAME_BEATS;
            x = 16*(index%LINE_BEATS);
            y = index/LINE_BEATS;
            check(wstrb==='1 && index==writes[slot], "incorrect native write address or strobe");
            for (integer lane=0; lane<16; lane++)
                check(wdata[16*lane+:16]===color(write_tag,x+lane,y), "wrong native write pixel");
            memory[wd+wi] <= wdata;
            writes[slot] <= writes[slot]+1;
            if (wi==15) write_active <= 0;
            else wi <= wi+1;
        end
        if (arvalid && arready) begin
            slot = (araddr>=F1);
            check(araddr>=F0 && araddr<F1+8*FRAME_BEATS && araddr%128==0 &&
                  arid==2 && arlen==15 && visible[slot], "read outside a visible page");
            rd <= (araddr-F0)/8;
            ri <= 0;
            read_active <= 1;
            read_commands <= read_commands+1;
        end
        if (normal_return) begin
            read_beats <= read_beats+1;
            if (ri==15) read_active <= 0;
            else ri <= ri+1;
        end
        if (dut.core.scanout.bank[0].row.row_committed || dut.core.scanout.bank[1].row.row_committed)
            hdr_commits <= hdr_commits+1;
    end
    always @(posedge pixel_clk) pixel_edges <= pixel_edges+1;

    task automatic boot(input integer ticket);
        wait (controller_n);
        repeat (4) @(negedge sys_clk);
        {locked,calibrated}=2'b11;
        wait (clear_req);
        @(negedge sys_clk);
        check(clear_ticket==ticket && !session_n && !cfg_ready, "unproved post-init session");
        clear_ready=1;
        @(negedge sys_clk);
        clear_ready=0;
    endtask
    task automatic clear_proof(input integer ticket, input bit reject);
        @(negedge sys_clk);
        rsp_ticket=ticket;
        clear_rsp=1;
        #1;
        check(clear_rejected===reject, "old clear proof was accepted or fresh proof rejected");
        @(negedge sys_clk);
        clear_rsp=0;
    endtask
    task automatic configure(input integer generation);
        wait (cfg_ready);
        @(negedge mem_clk);
        check(epoch==generation, "incorrect DDR generation");
        cfg=1;
        @(negedge mem_clk);
        cfg=0;
        check(configured, "slot map was not accepted");
        wait (camera_n);
        repeat (12) @(negedge pclk);
    endtask
    task automatic boundary;
        @(negedge pclk);
        sensor_vsync=1;
        repeat (4) @(negedge pclk);
        sensor_vsync=0;
        repeat (3) @(negedge pclk);
    endtask
    task automatic line(input integer tag, y);
        reg [15:0] sample;
        @(negedge pclk);
        sensor_href=1;
        for (integer x=0; x<W; x++) begin
            sample=color(tag,x,y);
            // Feed camera-space bytes; assert RGB-space data at write and SDR.
            sensor_d={sample[4:0],sample[10:8]};
            @(negedge pclk);
            sensor_d={sample[7:5],sample[15:11]};
            @(negedge pclk);
        end
        sensor_href=0;
        repeat (4) @(negedge pclk);
    endtask
    task automatic write_frame(input integer tag, generation);
        write_tag=tag;
        boundary();
        for (integer y=0; y<H; y++) line(tag,y);
        boundary();
        wait (f_req);
        @(negedge mem_clk);
        check(f_complete && !f_slot && f_id==0 && f_epoch==generation && f_base==F0 &&
              !write_active && writes[0]==FRAME_BEATS && good==1 && bad==0 &&
              pubs==0 && !dut.core.display_valid[0], "fence not tied to a fresh, complete page");
        f_take=1;
        @(negedge mem_clk);
        f_take=0;
        check(f_ready, "missing complete frame's fence response window");
    endtask
    task automatic frame_proof(input integer generation, input bit reject);
        @(negedge mem_clk);
        f_rsp_epoch=generation;
        f_rsp=1;
        #1;
        check(f_rejected===reject, "frame fence confused an old epoch with a new capture");
        if (!reject) visible[0]=1;
        @(negedge mem_clk);
        f_rsp=0;
    endtask

    task automatic at_pixel(input integer x, y);
        do @(negedge pixel_clk);
        while (dut.core.scan_x!=x || dut.core.scan_y!=y);
    endtask
    task automatic score_frame(input integer tag, input bit late);
        integer missing, delivered, black;
        bit miss;
        missing=0;
        delivered=0;
        black=0;
        at_pixel(0,0);
        for (integer y=0; y<H; y++) begin
            for (integer x=0; x<HT; x++) begin
                @(posedge pixel_clk);
                check(dut.core.scan_x==x && dut.core.scan_y==y, "raster slipped in scored frame");
                @(negedge pixel_clk); #1;
                miss = late && y>=2 && x<W;
                check(dut.core.missing_line[0] === (miss && x==0), "missing row flag not isolated to its head");
                if (x<W) begin
                    check(de && dut.core.video_camera_valid===!miss &&
                          rgb===(miss ? 24'd0 : expand(color(tag,x,y))), "wrong SDR pixel or row identity");
                    if (miss) black++;
                    else delivered++;
                    if (dut.core.missing_line[0]) missing++;
                end else check(!de && rgb===0, "old row leaked into blanking");
            end
        end
        check(delivered==W*(late ? 2 : H) && black==W*(late ? 2 : 0) &&
              missing==(late ? 2 : 0), "incorrect scan pixel accounting");
        $display("SCAN_CHECK tag=%0d delivered=%0d black=%0d missing_rows=%0d",tag,delivered,black,missing);
    endtask

    task automatic check_partial_row(input integer bank);
        check(dut.core.scanout.job_active && dut.core.scanout.row_claim==2'b01 &&
              dut.core.scanout.job_bank==bank && dut.core.scanout.reader.beat_index==16 &&
              dut.core.scanout.reader.result_y==2 && dut.core.scanout.reader.result_epoch==1 &&
              dut.core.scanout.reader.result_frame_id==0 && dut.core.scanout.reader.result_slot==0 &&
              filled[bank]==16 && !dut.core.scanout.line_valid[bank] &&
              !dut.core.scanout.row_result_valid && !arvalid && !awvalid,
              "late partial line lost its original mailbox or row identity");
    endtask
    task automatic delay_tail;
        integer bank, ar_before, returns_before, pause_ps;
        realtime held_at;
        wait (tail_held);
        held_at=$realtime;
        @(negedge mem_clk);
        bank=dut.core.scanout.job_bank;
        ar_before=read_commands;
        returns_before=read_beats;
        check_partial_row(bank);
        at_pixel(8,3);
        @(negedge mem_clk);
        check(session_n && !fault && read_commands==ar_before && read_beats==returns_before,
              "read moved to a new burst before the late tail returned");
        check_partial_row(bank);
        pause_ps=$rtoi(1000.0*($realtime-held_at)+0.5);
        hold_tail=0;
        wait (dut.core.scanout.row_result_valid);
        @(negedge mem_clk);
        check(dut.core.scanout.row_status==0 && dut.core.scanout.result_y==2 &&
              dut.core.scanout.result_epoch==1 && dut.core.scanout.result_frame_id==0 &&
              dut.core.scanout.result_slot==0 && read_beats==returns_before+1 &&
              read_commands==ar_before && filled[bank]==LINE_BEATS,
              "delayed terminal result was not for the original complete row");
        $display("LATE_TAIL hold_ps=%0d partial_beats=16 result_row=2 result_epoch=1 next_ar_before_result=0",pause_ps);
    endtask

    initial begin : cases
        integer bank, stopped_edges, active_edges, before_ar, before_commits, stop_to_revoke_ps;
        realtime stopped_at;
        writes[0]=0;
        writes[1]=0;
        repeat (4) @(negedge sys_clk);
        sys_n=1;
        boot(1);
        clear_proof(1,0);
        configure(1);
        write_frame(OLD_TAG,1);
        frame_proof(1,0);
        wait (dut.core.display_valid[0]);
        stage=1;
        fork
            score_frame(OLD_TAG,1);
            delay_tail();
        join
        check(pubs==1 && presented==0 && distinct_count==0 && incomplete==1 && !fault,
              "late scan counted as a complete presentation");
        score_frame(OLD_TAG,0);
        check(pubs==1 && presented==1 && distinct_count==1 && incomplete==1 && !fault,
              "late row affected the next complete scan");
        $display("PASS cam0_scan_tail_identity");

        stage=2;
        write_tag=PARTIAL_TAG;
        line(PARTIAL_TAG,0);
        wait (writes[1]==LINE_BEATS);
        check(pubs==1 && !f_req, "partial capture published before its frame verdict");
        at_pixel(0,H);
        hold_tail=1;
        wait (tail_held);
        at_pixel(24,1);
        @(negedge mem_clk);
        bank=dut.core.scanout.job_bank;
        check_partial_row(bank);
        check(de && rgb!=0 && locked && calibrated && pubs==1 && good==1 &&
              !f_req && writes[1]==LINE_BEATS, "did not stop with a visible page and tentative next frame");
        old_data=memory[rd+ri];
        stopped_edges=core_edges;
        active_edges=pixel_edges;
        before_ar=read_commands;
        before_commits=hdr_commits;
        stopped_at=$realtime;
        mem_running=0;
        wait (!session_n && !controller_n);
        #1;
        stop_to_revoke_ps=$rtoi(1000.0*($realtime-stopped_at)+0.5);
        check(last_loss==3 && locked && calibrated && core_edges==stopped_edges &&
              !dut.pixel_reset_n && {de,hs,vs,rgb}===27'd0 &&
              dut.core.scanout.line_valid==0 && !dut.core.scanout.job_active &&
              pubs==0 && presented==0 && incomplete==0 && !f_req,
              "old row, incomplete frame, or output survived asynchronous stop");
        repeat (2*HT+1) @(negedge pixel_clk);
        check(core_edges==stopped_edges && pixel_edges-active_edges>2*HT &&
              locked && calibrated && !session_n && !controller_n && {de,hs,vs,rgb}===27'd0,
              "old ready flags reopened the stopped session");
        $display("CLOCK_STOP revoke_ps=%0d core_edges=0 pixel_edges=%0d partial_write_beats=%0d",
                 stop_to_revoke_ps,pixel_edges-active_edges,writes[1]);
        $display("PASS cam0_scan_stop_quarantine");

        stage=3;
        mem_running=1;
        repeat (12) @(negedge mem_clk);
        check(!controller_n && !session_n && !clear_req, "clock resume bypassed the required init-low");
        visible=0;
        writes[0]=0;
        writes[1]=0;
        calibrated=0;
        hold_tail=0;
        boot(2);
        @(negedge mem_clk);
        inject_old=1;
        repeat (2) @(negedge mem_clk);
        inject_old=0;
        clear_proof(1,1);
        check(!session_n && !fault && !f_req && pubs==0 && read_commands==before_ar &&
              hdr_commits==before_commits && dut.core.scanout.line_valid==0 && rgb===0,
              "stale read or clear proof escaped quarantine");
        clear_proof(2,0);
        configure(2);
        line(PARTIAL_TAG,1);
        repeat (12) @(negedge mem_clk);
        check(writes[0]==0 && writes[1]==0 && good==0 && pubs==0 && read_commands==before_ar,
              "capture resumed inside the aborted camera frame");
        write_frame(FRESH_TAG,2);
        frame_proof(1,1);
        check(pubs==0 && hdr_commits==before_commits && read_commands==before_ar,
              "old epoch published a same-slot, same-frame-ID replacement");
        frame_proof(2,0);
        wait (dut.core.display_valid[0]);
        score_frame(FRESH_TAG,0);
        check(pubs==1 && presented==1 && distinct_count==1 && incomplete==0 && !fault &&
              epoch==2 && good==1 && bad==0 && read_commands==before_ar+H*(LINE_BEATS/16),
              "fresh capture or scan did not restart from a clean session");
        $display("RECOVERED ticket=2 epoch=2 slot=0 frame_id=0 pixels=%0d native_read_bursts=%0d",
                 W*H,read_commands-before_ar);
        $display("PASS cam0_scan_fresh_session");
        $display("PASS cam0_ddr_scan_faults_tb");
        $finish;
    end
    initial #3000000 $fatal(1, "CAM0 scan fault timeout stage=%0d",stage);
endmodule
