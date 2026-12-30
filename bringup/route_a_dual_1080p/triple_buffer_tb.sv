`timescale 1ns/1ps

// Targeted async cadence verification comparing NUM_SLOTS=2 vs NUM_SLOTS=3
// under real OV5640 30 Hz (1.3 ms VBLANK / 33.3 ms period) vs 60 Hz display (16.67 ms period)
// timing ratios (scaled 1000x: 333 cycles cam frame, 13 cycles cam VBLANK, 167 cycles disp period).
// Proves:
//   1. NUM_SLOTS=2 drops ~50% of frames (matching real silicon CAP:30 -> DDR:15 -> DISP:15!)
//   2. NUM_SLOTS=3 drops ZERO frames across 20 consecutive frames, displays ALL 20 distinct frames
//      in exact monotonic order with zero slot collisions, AND handles slow/paused display safely
//      via stale-PENDING supersede without ever dropping a camera start!
module triple_buffer_tb;
    reg clk = 0;
    always #5 clk = ~clk;

    reg reset_n = 0;
    reg [31:0] epoch = 32'd1;

    // --- DUT A: 2-slot legacy ---
    reg        s2_start = 0, s2_end = 0, s2_ret = 0, s2_bnd = 0;
    reg        s2_end_slot = 0, s2_ret_slot = 0;
    reg [31:0] s2_start_id = 0, s2_end_id = 0, s2_ret_id = 0;
    wire       s2_grant, s2_wslot, s2_drop, s2_avail, s2_downed, s2_dvalid, s2_dslot, s2_dupd;
    wire [1:0] s2_pub;
    wire [31:0] s2_did;
    frame_slot_owner #(.NUM_SLOTS(2)) u_slot2 (
        .clk(clk), .reset_n(reset_n), .active_epoch(epoch), .invalidate(1'b0),
        .frame_start(s2_start), .start_frame_id(s2_start_id),
        .start_granted(s2_grant), .start_slot(s2_wslot), .start_dropped(s2_drop), .slot_available(s2_avail),
        .frame_end(s2_end), .end_slot(s2_end_slot), .end_epoch(epoch), .end_frame_id(s2_end_id), .end_good(1'b1),
        .write_retired(s2_ret), .retired_slot(s2_ret_slot), .retired_epoch(epoch), .retired_frame_id(s2_ret_id),
        .retired_complete(1'b1), .retired_visible(1'b1), .write_discard(), .published(s2_pub),
        .display_boundary(s2_bnd), .display_idle(1'b1), .display_owned(s2_downed),
        .display_valid(s2_dvalid), .display_slot(s2_dslot), .display_epoch(), .display_frame_id(s2_did),
        .display_updated(s2_dupd)
    );

    // --- DUT B: 3-slot triple buffer ---
    reg        s3_start = 0, s3_end = 0, s3_ret = 0, s3_bnd = 0;
    reg [1:0]  s3_end_slot = 0, s3_ret_slot = 0;
    reg [31:0] s3_start_id = 0, s3_end_id = 0, s3_ret_id = 0;
    wire       s3_grant, s3_drop, s3_avail, s3_downed, s3_dvalid, s3_dupd;
    wire [1:0] s3_wslot, s3_dslot;
    wire [2:0] s3_pub;
    wire [31:0] s3_did;
    frame_slot_owner #(.NUM_SLOTS(3)) u_slot3 (
        .clk(clk), .reset_n(reset_n), .active_epoch(epoch), .invalidate(1'b0),
        .frame_start(s3_start), .start_frame_id(s3_start_id),
        .start_granted(s3_grant), .start_slot(s3_wslot), .start_dropped(s3_drop), .slot_available(s3_avail),
        .frame_end(s3_end), .end_slot(s3_end_slot), .end_epoch(epoch), .end_frame_id(s3_end_id), .end_good(1'b1),
        .write_retired(s3_ret), .retired_slot(s3_ret_slot), .retired_epoch(epoch), .retired_frame_id(s3_ret_id),
        .retired_complete(1'b1), .retired_visible(1'b1), .write_discard(), .published(s3_pub),
        .display_boundary(s3_bnd), .display_idle(1'b1), .display_owned(s3_downed),
        .display_valid(s3_dvalid), .display_slot(s3_dslot), .display_epoch(), .display_frame_id(s3_did),
        .display_updated(s3_dupd)
    );

    integer cyc;
    integer s2_drops = 0, s2_pubs = 0, s2_disp_distinct = 0;
    integer s3_drops = 0, s3_pubs = 0, s3_disp_distinct = 0;
    reg [31:0] s2_last_did = 0, s3_last_did = 0;

    // Active writer trackers
    reg s2_wr_en = 0, s2_wr_slot = 0;
    reg [31:0] s2_wr_id = 0;
    reg s3_wr_en = 0;
    reg [1:0] s3_wr_slot = 0;
    reg [31:0] s3_wr_id = 0;

    // Camera frame cadence: period=333 cycles, active=320 cycles (VBLANK=13 cycles, exact 1.3ms/33.3ms ratio!)
    // Display cadence: period=167 cycles (exact 16.67ms vs 33.3ms async 60Hz vs 30Hz!)
    localparam integer CAM_PERIOD  = 333;
    localparam integer CAM_ACTIVE  = 320;
    localparam integer DISP_PERIOD = 167;

    integer cam_phase, disp_phase, fid;
    reg disp_enable;

    task step_cycle;
        begin
            @(negedge clk);
            s2_start = 0; s2_end = 0; s2_ret = 0; s2_bnd = 0;
            s3_start = 0; s3_end = 0; s3_ret = 0; s3_bnd = 0;

            if (disp_enable && disp_phase == 0) begin
                s2_bnd = 1;
                s3_bnd = 1;
            end

            if (cam_phase == 0) begin
                fid = fid + 1;
                s2_start = 1; s2_start_id = fid;
                s3_start = 1; s3_start_id = fid;
                #1;
                if (s2_grant) begin
                    if (s2_downed && s2_dslot == s2_wslot)
                        $fatal(1, "s2 slot collision!");
                    s2_wr_en = 1; s2_wr_slot = s2_wslot; s2_wr_id = fid;
                end else begin
                    s2_drops = s2_drops + 1;
                    s2_wr_en = 0;
                end
                if (s3_grant) begin
                    if (s3_downed && s3_dslot == s3_wslot)
                        $fatal(1, "s3 slot collision!");
                    s3_wr_en = 1; s3_wr_slot = s3_wslot; s3_wr_id = fid;
                end else begin
                    s3_drops = s3_drops + 1;
                    s3_wr_en = 0;
                end
            end else if (cam_phase == CAM_ACTIVE) begin
                if (s2_wr_en) begin
                    s2_end = 1; s2_end_slot = s2_wr_slot; s2_end_id = s2_wr_id;
                    s2_ret = 1; s2_ret_slot = s2_wr_slot; s2_ret_id = s2_wr_id;
                    s2_wr_en = 0;
                end
                if (s3_wr_en) begin
                    s3_end = 1; s3_end_slot = s3_wr_slot; s3_end_id = s3_wr_id;
                    s3_ret = 1; s3_ret_slot = s3_wr_slot; s3_ret_id = s3_wr_id;
                    s3_wr_en = 0;
                end
            end

            @(posedge clk);
            #1;
            if (|s2_pub) s2_pubs = s2_pubs + 1;
            if (|s3_pub) s3_pubs = s3_pubs + 1;
            if (s2_dupd) begin
                if (s2_did <= s2_last_did) $fatal(1, "s2 non-monotonic frame_id %0d <= %0d", s2_did, s2_last_did);
                s2_last_did = s2_did;
                s2_disp_distinct = s2_disp_distinct + 1;
            end
            if (s3_dupd) begin
                if (s3_did <= s3_last_did) $fatal(1, "s3 non-monotonic frame_id %0d <= %0d", s3_did, s3_last_did);
                s3_last_did = s3_did;
                s3_disp_distinct = s3_disp_distinct + 1;
            end

            cam_phase  = (cam_phase + 1) % CAM_PERIOD;
            disp_phase = (disp_phase + 1) % DISP_PERIOD;
        end
    endtask

    initial begin
        fid = 0;
        cam_phase = 0;
        disp_phase = 55; // Arbitrary async phase offset relative to camera
        disp_enable = 1;
        repeat (4) @(posedge clk);
        reset_n = 1;

        // Phase 1: 20 full 30 Hz camera frames vs 60 Hz display
        repeat (20 * CAM_PERIOD + 200) step_cycle;
        $display("Phase 1 (30Hz cam vs 60Hz disp, 20 frames):");
        $display("  2-slot: pubs=%0d drops=%0d disp_distinct=%0d", s2_pubs, s2_drops, s2_disp_distinct);
        $display("  3-slot: pubs=%0d drops=%0d disp_distinct=%0d", s3_pubs, s3_drops, s3_disp_distinct);
        if (s2_drops < 8)
            $fatal(1, "Expected 2-slot halving drops >= 8, got %0d", s2_drops);
        if (s3_drops != 0 || s3_pubs != 20 || s3_disp_distinct != 20)
            $fatal(1, "3-slot failed full 30fps zero-drop: pubs=%0d drops=%0d disp=%0d",
                   s3_pubs, s3_drops, s3_disp_distinct);

        // Phase 2: Pause display completely for 6 camera frames (tests stale-PENDING supersede!)
        disp_enable = 0;
        repeat (6 * CAM_PERIOD) step_cycle;
        if (s3_drops != 0 || s3_pubs != 26)
            $fatal(1, "3-slot dropped while display paused: pubs=%0d drops=%0d", s3_pubs, s3_drops);

        // Resume display: next boundary must immediately present the freshest completed frame (26!)
        disp_enable = 1;
        disp_phase = 0;
        step_cycle;
        step_cycle;
        if (s3_did != 32'd26)
            $fatal(1, "After display pause, expected freshest frame 26, got %0d", s3_did);

        $display("Phase 2 PASS: 0 drops during paused display, resumed directly onto freshest frame %0d!", s3_did);
        $display("PASS triple_buffer_tb");
        $finish;
    end
endmodule
