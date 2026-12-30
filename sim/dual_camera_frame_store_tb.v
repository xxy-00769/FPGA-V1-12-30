`timescale 1ns/1ps

module dual_camera_frame_store_tb;
    localparam integer W = 16, H = 32;
    localparam [27:0] F0 = 28'h0010000, F1 = 28'h0020000,
                      R0 = 28'h0050000, R1 = 28'h0060000;
    localparam [111:0] BASES = {R1, R0, F1, F0};
    reg clk = 0, reset_n = 0, ddr_ready = 0;
    reg [1:0] pclk = 0, sensor_reset_n = 0, enable_capture = 0;
    reg [1:0] vsync = 0, href = 0, sink_cancel = 0;
    reg [7:0] dvp [0:1];
    always #5 clk = ~clk;
    always #7 pclk[0] = ~pclk[0];
    initial begin #1.3; forever #3.5 pclk[1] = ~pclk[1]; end
    GTP_GRS GRS_INST (.GRS_N(1'b1));

    wire [1:0] source_ready, source_fault, sink_fault, stream_ready, ev_valid, ev_ready;
    wire [247:0] ev_data;
    reg cfg_valid = 0;
    reg [111:0] cfg_bases = 0;
    wire cfg_ready, cfg_rejected, configured;
    reg [63:0] active_epoch = {32'd29, 32'd17}, stream_epoch = {32'd29, 32'd17};
    reg [1:0] invalidate = 0;
    wire [1:0] req_valid, req_slot, req_complete, rsp_ready, rsp_rejected;
    wire [63:0] req_epoch, req_id;
    wire [55:0] req_base;
    reg [1:0] req_ready = 0, rsp_valid = 0, rsp_slot = 0, rsp_quiet = 0, rsp_visible = 0;
    reg [63:0] rsp_epoch = 0, rsp_id = 0;
    reg [1:0] display_boundary = 0, display_idle = 0;
    wire [1:0] owned, shown, show_slot, updated, dropped, bad, lane_fault;
    wire [63:0] show_epoch, show_id;
    wire [55:0] show_base;
    wire [3:0] published;
    wire shared_fault;

    wire [27:0] awaddr;
    wire [3:0] awlen, awid;
    wire awvalid, arvalid;
    wire [255:0] wdata;
    wire [31:0] wstrb;
    reg hold_front_tail = 0, allow_w = 1, w_active = 0;
    reg [3:0] w_id = 0, w_index = 0;
    integer cycle = 0;
    wire awready = !w_active && cycle % 4 != 0 &&
                   !(hold_front_tail && awaddr == F0 + 128);
    wire wready = w_active && allow_w && cycle % 3 != 0;

    genvar ch;
    generate for (ch = 0; ch < 2; ch = ch + 1) begin : camera
        wire rx_reset_n, pixel_valid, frame_start, frame_done, frame_good;
        wire [15:0] pixel, x, y;
        wire [31:0] id, result_id;
        wire [7:0] errors;
        reset_sync rx_reset (.clk(pclk[ch]), .async_reset_n(sensor_reset_n[ch]), .reset_n(rx_reset_n));
        camera_dvp_rx #(.FRAME_WIDTH(W), .FRAME_HEIGHT(H)) rx (
            .pclk(pclk[ch]), .reset_n(rx_reset_n), .capture_enable(enable_capture[ch]),
            .vsync(vsync[ch]), .href(href[ch]), .data(dvp[ch]), .pixel_valid(pixel_valid),
            .pixel_data(pixel), .pixel_x(x), .pixel_y(y), .frame_start(frame_start),
            .frame_id(id), .frame_done(frame_done), .frame_good(frame_good),
            .result_frame_id(result_id), .result_errors(errors), .good_frames(), .bad_frames()
        );
        camera_event_cdc events (
            .reset_n(sensor_reset_n[ch]), .pclk(pclk[ch]), .pixel_valid(pixel_valid),
            .pixel_data(pixel), .pixel_x(x), .pixel_y(y), .frame_start(frame_start), .frame_id(id),
            .frame_done(frame_done), .frame_good(frame_good), .result_frame_id(result_id),
            .result_errors(errors), .source_ready(source_ready[ch]), .source_overflow(),
            .source_fault(source_fault[ch]), .sink_clk(clk), .sink_cancel(sink_cancel[ch]),
            .sink_fault(sink_fault[ch]), .sink_link_ready(stream_ready[ch]),
            .event_valid(ev_valid[ch]), .event_ready(ev_ready[ch]), .event_data(ev_data[124*ch +: 124])
        );
    end endgenerate

    dual_camera_frame_store #(.FRAME_WIDTH(W), .FRAME_HEIGHT(H)) dut (
        .clk(clk), .reset_n(reset_n), .ddr_ready(ddr_ready), .config_valid(cfg_valid),
        .transport_reset_n(1'b0), .transport_link_ready(1'b0), .transport_admit(1'b0),
        .config_ready(cfg_ready), .config_bases(cfg_bases), .config_rejected(cfg_rejected),
        .storage_configured(configured), .stream_ready(stream_ready), .invalidate(invalidate),
        .event_valid(ev_valid), .active_epoch(active_epoch), .stream_epoch(stream_epoch),
        .event_ready(ev_ready), .frame_start_ready(), .event_data(ev_data),
        .fence_req_valid(req_valid), .fence_req_slot(req_slot), .fence_req_complete(req_complete),
        .fence_req_ready(req_ready), .fence_req_epoch(req_epoch), .fence_req_frame_id(req_id),
        .fence_req_base(req_base), .fence_rsp_valid(rsp_valid), .fence_rsp_slot(rsp_slot),
        .fence_rsp_quiescent(rsp_quiet), .fence_rsp_visible(rsp_visible),
        .fence_rsp_ready(rsp_ready), .fence_rsp_rejected(rsp_rejected),
        .fence_rsp_epoch(rsp_epoch), .fence_rsp_frame_id(rsp_id),
        .display_boundary(display_boundary), .display_idle(display_idle),
        .display_owned(owned), .display_valid(shown), .display_slot(show_slot),
        .display_updated(updated), .display_epoch(show_epoch), .display_frame_id(show_id),
        .display_native_base(show_base), .published(published), .start_dropped(dropped),
        .bad_frame_end(bad), .lane_fault(lane_fault), .shared_fault(shared_fault),
        .read_cmd_valid(1'b0), .read_cancel(1'b0), .read_cmd_ready(),
        .read_cmd_addr(28'd0), .read_cmd_len(4'd0), .read_valid(), .read_last(),
        .read_ready(1'b0), .read_data(), .read_result_valid(), .read_result_ready(1'b0),
        .read_result_status(),
        .axi_awaddr(awaddr), .axi_awlen(awlen), .axi_awuser_id(awid),
        .axi_awvalid(awvalid), .axi_awready(awready), .axi_wdata(wdata), .axi_wstrb(wstrb),
        .axi_wready(wready), .axi_wusero_id(w_id), .axi_wusero_last(&w_index),
        .axi_araddr(), .axi_arlen(), .axi_aruser_id(), .axi_arvalid(arvalid), .axi_arready(1'b0),
        .axi_rdata(256'd0), .axi_rid(4'd0), .axi_rlast(1'b0), .axi_rvalid(1'b0)
    );

    reg [27:0] next_aw [0:1];
    reg [7:0] tag [0:1];
    integer allowed_aw [0:1], next_row [0:1], allowed_publish [0:1];
    integer aw_count [0:1], beats [0:1], pub_count [0:1], combine_count [0:1];
    integer drop_count [0:1], bad_count [0:1];
    reg [1:0] allow_fifo_fault = 0;
    integer i, n;

    function automatic [15:0] rgb(input [7:0] seed, input integer x, y);
        rgb = {seed ^ y[7:0], (x[7:0] * 8'd11) ^ y[7:0]};
    endfunction
    task automatic check(input logic ok, input string why);
        if (ok !== 1'b1) $fatal(1, "%s at %t", why, $time);
    endtask
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic drive(input integer c, input bit blank, line_valid, input [7:0] val);
        @(negedge pclk[c]);
        vsync[c] = blank;
        href[c] = line_valid;
        dvp[c] = val;
        @(posedge pclk[c]); #1;
    endtask
    task automatic border(input integer c);
        drive(c, 0, 0, 0);
        drive(c, 1, 0, 0);
        drive(c, 0, 0, 0);
    endtask
    task automatic rows(input integer c, count, input [7:0] seed);
        reg [15:0] value;
        for (integer y = 0; y < count; y = y + 1) begin
            for (integer x = 0; x < W; x = x + 1) begin
                value = rgb(seed, x, y);
                drive(c, 0, 1, value[15:8]);
                drive(c, 0, 1, value[7:0]);
            end
            drive(c, 0, 0, 0);
        end
    endtask
    task automatic expect_write(input integer c, input [27:0] base_addr,
                                input [7:0] seed, input integer bursts);
        next_aw[c] = base_addr;
        next_row[c] = 0;
        tag[c] = seed;
        allowed_aw[c] = aw_count[c] + bursts;
    endtask
    task automatic offer_config(input [111:0] addr, input bit good);
        check(cfg_ready, "config not ready");
        cfg_bases = addr;
        cfg_valid = 1;
        tick;
        cfg_valid = 0;
        check(configured === good && cfg_rejected === !good, "address map gate");
    endtask
    task automatic restart;
        reset_n = 0;
        ddr_ready = 0;
        sensor_reset_n = 0;
        enable_capture = 0;
        sink_cancel = 0;
        allow_fifo_fault = 0;
        invalidate = 0;
        vsync = 0;
        href = 0;
        active_epoch = {32'd29, 32'd17};
        stream_epoch = active_epoch;
        allow_w = 1;
        hold_front_tail = 0;
        req_ready = 0;
        rsp_valid = 0;
        display_idle = 0;
        display_boundary = 0;
        repeat (5) tick;
        for (integer c = 0; c < 2; c = c + 1) begin
            allowed_aw[c] = 0;
            allowed_publish[c] = 0;
        end
        reset_n = 1;
        sensor_reset_n = 3;
        repeat (5) tick;
    endtask
    task automatic start_camera(input integer c);
        wait (source_ready[c] && stream_ready[c]);
        @(negedge pclk[c]); enable_capture[c] = 1;
        border(c);
    endtask
    task automatic accept_fence(input integer c, input bit slot,
                                input [31:0] epoch, id, input [27:0] base_addr,
                                input bit full_frame);
        while (!req_valid[c]) tick;
        repeat (3) begin
            check(req_valid[c] && req_slot[c] === slot &&
                  req_epoch[32*c +: 32] === epoch && req_id[32*c +: 32] === id &&
                  req_base[28*c +: 28] === base_addr &&
                  req_complete[c] === full_frame, "unstable or wrong fence descriptor");
            tick;
        end
        req_ready[c] = 1;
        tick;
        req_ready[c] = 0;
        check(rsp_ready[c] && !req_valid[c], "fence handshake");
    endtask
    task automatic fence_response(input integer c, input bit slot,
                                  input [31:0] epoch, id, input bit quiet, visible, reject);
        rsp_slot[c] = slot;
        rsp_epoch[32*c +: 32] = epoch;
        rsp_id[32*c +: 32] = id;
        rsp_quiet[c] = quiet;
        rsp_visible[c] = visible;
        rsp_valid[c] = 1;
        @(posedge clk);
        check(rsp_ready[c] && rsp_rejected[c] === reject, "fence response not checked");
        tick;
        rsp_valid[c] = 0;
    endtask
    task automatic display_edge(input [1:0] channels, idle_mask);
        display_idle = idle_mask;
        display_boundary = channels;
        tick;
        display_boundary = 0;
    endtask

    // Stimulus for the native pins only. No memory array or DDR behavior is inferred.
    always @(posedge clk) begin
        cycle <= cycle + 1;
        if (!reset_n) begin
            w_active <= 0;
            w_index <= 0;
            w_id <= 0;
            for (i = 0; i < 2; i = i + 1) begin
                aw_count[i] <= 0; beats[i] <= 0; pub_count[i] <= 0;
                combine_count[i] <= 0; drop_count[i] <= 0; bad_count[i] <= 0;
            end
        end else begin
            check(!arvalid, "unexpected native read");
            check(((source_fault | sink_fault) & ~allow_fifo_fault) === 0, "unexpected FIFO fault");
            for (i = 0; i < 2; i = i + 1) begin
                if (ev_valid[i] && ev_ready[i] && ev_data[124*i + 122] && ev_data[124*i + 123])
                    combine_count[i] <= combine_count[i] + 1;
                if (dropped[i]) drop_count[i] <= drop_count[i] + 1;
                if (bad[i]) bad_count[i] <= bad_count[i] + 1;
                if (|published[2*i +: 2]) begin
                    check(pub_count[i] < allowed_publish[i] && !shared_fault &&
                          published[2*i +: 2] != 2'b11, "early or duplicate frame publication");
                    pub_count[i] <= pub_count[i] + 1;
                end
            end
            if (awvalid && awready) begin
                check(awid < 2 && awlen === 15 && aw_count[awid] < allowed_aw[awid] &&
                      awaddr === next_aw[awid], "write address, lane, length or slot mismatch");
                w_id <= awid;
                w_active <= 1;
                w_index <= 0;
                next_aw[awid] <= next_aw[awid] + 128;
                aw_count[awid] <= aw_count[awid] + 1;
            end
            if (wready && !shared_fault) begin
                check(wstrb === 32'hffffffff, "write strobes");
                for (n = 0; n < W; n = n + 1)
                    check(wdata[16*n +: 16] === rgb(tag[w_id], n, next_row[w_id]),
                          "wdata pixel pattern or beat order");
                next_row[w_id] <= next_row[w_id] + 1;
                beats[w_id] <= beats[w_id] + 1;
                w_index <= w_index + 1'b1;
                if (&w_index) w_active <= 0;
            end
        end
    end

    initial begin
        restart;
        offer_config({R1, R0, F1, F0 + 28'd1}, 0);
        offer_config({R1, F0 + 28'd128, F1, F0}, 0);
        offer_config({28'hfffff80, R0, F1, F0}, 0);
        offer_config(BASES, 1);
        check(!cfg_ready, "config remains mutable");
        cfg_bases = 0;
        cfg_valid = 1;
        tick;
        cfg_valid = 0;
        ddr_ready = 1;
        $display("PASS store_config");

        expect_write(0, F0, 8'h76, 2);
        expect_write(1, R0, 8'ha9, 2);
        hold_front_tail = 1;
        fork
            begin start_camera(0); rows(0,H,8'h76); border(0); end
            begin start_camera(1); rows(1,H,8'ha9); border(1); end
        join
        while (combine_count[0] == 0) tick;
        check(beats[0] == 16 && !req_valid[0] && pub_count[0] == 0,
              "EOF before trailing DDR burst did not wait");
        hold_front_tail = 0;
        accept_fence(0, 0, 17, 0, F0, 1);
        accept_fence(1, 0, 29, 0, R0, 1);
        check(combine_count[1] == 1 && beats[0] == H && beats[1] == H && shown === 0,
              "two full rasters or combined EOF/SOF missing");
        $display("PASS store_dual_raster");

        fence_response(0, 1, 17, 0, 1, 1, 1);
        fence_response(0, 0, 18, 0, 1, 1, 1);
        fence_response(0, 0, 17, 1, 1, 1, 1);
        fence_response(0, 0, 17, 0, 0, 1, 1);
        display_edge(3,3);
        check(owned === 0 && rsp_ready === 3, "unfenced frames reached display");
        allowed_publish[0] = 1;
        allowed_publish[1] = 1;
        fence_response(0, 0, 17, 0, 1, 1, 0);
        fence_response(1, 0, 29, 0, 1, 1, 0);
        repeat (6) tick;
        check(pub_count[0] == 1 && pub_count[1] == 1 && owned === 0,
              "both frames must publish but not switch without boundary");
        display_edge(3,3);
        check(shown === 3 && updated === 3 && show_slot === 0 && show_id === 0 &&
              show_epoch === active_epoch && show_base === {R0, F0}, "first dual display");

        expect_write(0, F1, 8'h35, 2);
        expect_write(1, R1, 8'hcb, 2);
        fork
            begin rows(0,H,8'h35); border(0); end
            begin rows(1,H,8'hcb); border(1); end
        join
        accept_fence(0, 1, 17, 1, F1, 1);
        accept_fence(1, 1, 29, 1, R1, 1);
        allowed_publish[0] = 2;
        fence_response(0, 1, 17, 1, 1, 1, 0);
        fence_response(1, 1, 29, 1, 1, 0, 0);
        repeat (6) tick;
        display_edge(3,2);
        check(updated === 0 && show_base === {R0,F0} &&
              pub_count[0] == 2 && pub_count[1] == 1,
              "busy old front read or invisible rear incorrectly switched");
        $display("PASS store_fence_and_display");

        rows(0,H,8'h13); border(0);
        repeat (12) tick;
        check(drop_count[0] == 1 && beats[0] == 2*H,
              "SOF was dropped before the next camera event needed a slot");
        // An empty frame's next EOF/SOF also reaches the admission deadline,
        // without consuming the new SOF when the preceding one is dropped.
        border(0);
        repeat (12) tick;
        check(drop_count[0] == 2 && beats[0] == 2*H && show_base === {R0,F0},
              "both front slots busy did not drop complete and empty frames");
        display_edge(3,3);
        check(updated === 1 && show_id === {32'd0,32'd1} &&
              show_base === {R0,F1} && show_slot === 1, "safe front switch");
        $display("PASS store_no_slot");

        expect_write(0, F0, 8'h96, 1);
        allow_w = 0;
        rows(0,16,8'h96);
        wait (w_active);
        tick;
        active_epoch[31:0] = 18;
        allow_fifo_fault[0] = 1;
        sink_cancel[0] = 1;
        repeat (10) tick;
        check(shown === 2 && owned === 3 && !req_valid[0] && beats[0] == 2*H,
              "revocation must hide only the old front and wait for drain");
        allow_w = 1;
        accept_fence(0, 0, 17, 4, F0, 0);
        fence_response(0, 0, 18, 4, 1, 1, 1);
        fence_response(0, 0, 17, 4, 1, 1, 0);
        repeat (5) tick;
        check(beats[0] == 2*H + 16 && pub_count[0] == 2 &&
              bad_count[0] == 1 && shown === 2, "canceled old epoch published or did not drain");
        display_edge(1,0);
        check(owned === 3, "revoked display freed while read still busy");
        display_edge(1,1);
        check(owned === 2, "revoked front display not released at idle boundary");

        sensor_reset_n[0] = 0;
        enable_capture[0] = 0;
        href[0] = 0;
        vsync[0] = 0;
        repeat (8) tick;
        stream_epoch[31:0] = 18;
        sink_cancel[0] = 0;
        expect_write(0, F0, 8'h71, 2);
        sensor_reset_n[0] = 1;
        start_camera(0);
        allow_fifo_fault[0] = 0;
        rows(0,H,8'h71); border(0);
        accept_fence(0, 0, 18, 0, F0, 1);
        allowed_publish[0] = 3;
        fence_response(0, 0, 18, 0, 1, 1, 0);
        repeat (5) tick;
        display_edge(3,3);
        check(shown === 3 && updated === 1 && show_epoch === active_epoch &&
              show_id === 0 && show_base === {R0,F0} && pub_count[0] == 3 &&
              pub_count[1] == 1, "front FIFO reset/new epoch did not preserve rear frame");
        $display("PASS store_cancel_and_epoch");

        restart;
        offer_config(BASES, 1);
        ddr_ready = 1;
        expect_write(0, F0, 8'h4d, 2);
        start_camera(0);
        rows(0,H,8'h4d); border(0);
        accept_fence(0, 0, 17, 0, F0, 1);
        expect_write(1, R0, 8'hfe, 1);
        start_camera(1);
        allow_w = 0;
        rows(1,16,8'hfe);
        while (!w_active) tick;
        tick;
        allow_w = 1;
        while (beats[1] < 3) tick;
        allow_w = 0;
        check(w_active && w_id == 1 && w_index == 3 && beats[1] == 3 &&
              aw_count[1] == 1 && rsp_ready === 1 && req_valid === 0,
              "DDR loss must interrupt actual writes while front awaits its fence");
        ddr_ready = 0;
        rsp_valid[0] = 1;
        rsp_slot[0] = 0;
        rsp_epoch[31:0] = 17;
        rsp_id[31:0] = 0;
        rsp_quiet[0] = 1;
        rsp_visible[0] = 1;
        display_edge(3,3);
        check(shared_fault && lane_fault === 3 && rsp_ready === 0 && req_valid === 0 &&
              ev_ready === 0 && owned === 0 && shown === 0 && published === 0 &&
              !awvalid && wstrb === 0, "DDR loss not quarantined");
        ddr_ready = 1;
        allow_w = 1;
        repeat (10) begin
            tick;
            check(shared_fault && lane_fault === 3 && rsp_ready === 0 && req_valid === 0 &&
                  ev_ready === 0 && owned === 0 && shown === 0 && !awvalid && wstrb === 0 &&
                  beats[1] == 3 && pub_count[0] == 0 && pub_count[1] == 0,
                  "DDR must not auto-resume on ready");
        end

        // Reset the native endpoint and both FIFOs along with the store.
        restart;
        active_epoch = {32'd30, 32'd18};
        stream_epoch = active_epoch;
        offer_config(BASES, 1);
        ddr_ready = 1;
        check(!shared_fault && !w_active && !awvalid && rsp_ready === 0 &&
              req_valid === 0 && owned === 0 && shown === 0 && beats[0] == 0 && beats[1] == 0,
              "old native transaction or fence survived coordinated reset");
        expect_write(0, F0, 8'h69, 2);
        expect_write(1, R0, 8'h27, 2);
        fork
            begin start_camera(0); rows(0,H,8'h69); border(0); end
            begin start_camera(1); rows(1,H,8'h27); border(1); end
        join
        accept_fence(0, 0, 18, 0, F0, 1);
        accept_fence(1, 0, 30, 0, R0, 1);
        fence_response(0, 0, 17, 0, 1, 1, 1);
        display_edge(3,3);
        check(rsp_ready === 3 && owned === 0 && shown === 0 &&
              pub_count[0] == 0 && pub_count[1] == 0 && beats[0] == H && beats[1] == H,
              "old response or unfinished page entered the new session");
        allowed_publish[0] = 1;
        allowed_publish[1] = 1;
        fence_response(0, 0, 18, 0, 1, 1, 0);
        fence_response(1, 0, 30, 0, 1, 1, 0);
        repeat (5) tick;
        display_edge(3,3);
        check(shown === 3 && show_epoch === active_epoch && show_id === 0 &&
              show_base === {R0,F0} && pub_count[0] == 1 && pub_count[1] == 1,
              "new frames did not recover the two slots at the safe boundary");
        $display("PASS store_ddr_partial_write_recovery");
        $display("PASS store_ddr_loss");
        $display("PASS dual_camera_frame_store_tb");
        $finish;
    end
    initial begin #300000; $fatal(1, "dual camera store timeout"); end
endmodule
