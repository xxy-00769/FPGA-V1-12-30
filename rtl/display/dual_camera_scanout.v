`timescale 1ns/1ps

// DDR display leases enter in the DDR domain. Only RAM contents and single
// control bits cross into pixel_clk; a common reset drops both sides.
module dual_camera_scanout #(
    parameter integer FRAME_WIDTH = 1280,
    parameter integer FRAME_HEIGHT = 720,
    parameter integer ENABLE_CAM1 = 1,
    parameter integer SLOT_BITS = 1,
    parameter integer OUTPUT_PIPE = 0
) (
    input  wire                   ddr_clk,
    input  wire                   pixel_clk,
    input  wire                   reset_n,
    input  wire                   ddr_ready,
    input  wire                   shared_fault,
    input  wire [1:0]             display_valid,
    input  wire [2*SLOT_BITS-1:0] display_slot,
    input  wire [63:0] display_epoch,
    input  wire [63:0] display_frame_id,
    input  wire [55:0] display_native_base,
    output wire [1:0]  display_boundary,
    output wire [1:0]  display_idle,
    output wire        fault,

    output wire        read_cmd_valid,
    input  wire        read_cmd_ready,
    output wire [27:0] read_cmd_addr,
    output wire [3:0]  read_cmd_len,
    output wire        read_cancel,
    input  wire        read_valid,
    output wire        read_ready,
    input  wire [255:0] read_data,
    input  wire        read_last,
    input  wire        read_result_valid,
    output wire        read_result_ready,
    input  wire [1:0]  read_result_status,

    input  wire [15:0] scan_x,
    input  wire [15:0] scan_y,
    input  wire        scan_de,
    input  wire        scan_hsync,
    input  wire        scan_vsync,
    input  wire        frame_prepare,
    input  wire        frame_start,
    output wire        video_de,
    output wire        video_hsync,
    output wire        video_vsync,
    output wire [15:0] video_rgb565,
    output wire        video_camera_valid,
    output reg  [1:0]  missing_line,
    output wire [1:0]  presented, distinct_presented, incomplete,
    output wire [63:0] presented_count, distinct_count, incomplete_count
);
    localparam integer REAR_WIDTH = FRAME_WIDTH/2;
    localparam integer REAR_HEIGHT = FRAME_HEIGHT/2;
    localparam integer CAMERAS = ENABLE_CAM1 ? 2 : 1;
    localparam [1:0] USE_CAMERA = ENABLE_CAM1 ? 2'b11 : 2'b01;
    localparam LEGAL = FRAME_WIDTH >= 256 && FRAME_WIDTH <= 8176 && FRAME_WIDTH % 256 == 0 &&
                       FRAME_HEIGHT >= 2 && FRAME_HEIGHT <= 65534 && FRAME_HEIGHT % 2 == 0;
    wire ddr_reset_n, pixel_reset_n;
    reset_sync ddr_reset (.clk(ddr_clk), .async_reset_n(reset_n), .reset_n(ddr_reset_n));
    reset_sync px_reset (.clk(pixel_clk), .async_reset_n(reset_n), .reset_n(pixel_reset_n));

    // Start a new scan lease in vertical blanking. Do not toggle again until
    // the DDR side has drained all old jobs/banks and latched the new slots.
    reg px_batch, ddr_batch, sample_slots, batch_started;
    reg prepared, scanning, scan_started;
    wire batch_request, batch_ack;
    cdc_bit_sync request_sync (.clk(ddr_clk), .reset_n(ddr_reset_n),
        .async_level(px_batch), .level(batch_request));
    cdc_bit_sync complete_sync (.clk(pixel_clk), .reset_n(pixel_reset_n),
        .async_level(ddr_batch), .level(batch_ack));
    wire transition = batch_request != ddr_batch;

    localparam integer DESC_WIDTH = 82 + SLOT_BITS;
    reg [1:0] live;
    reg [2*SLOT_BITS-1:0] batch_slot;
    reg [63:0] batch_epoch, batch_frame;
    reg [55:0] batch_base;
    reg [15:0] next_y [0:1];
    reg [1:0] rows_left;
    wire [1:0] lease_ok, px_live;
    wire [3:0] begin_ready, box_beat_ready, box_result_ready, line_valid, pixel_valid;
    wire [3:0] line_release, pixel_request;
    wire [DESC_WIDTH-1:0] line_desc [0:3];
    wire [15:0] pixel_data [0:3];
    wire [1:0] row_claim;
    reg job_active, last_camera;
    reg [1:0] job_bank;
    wire quiescent = !job_active && row_claim == 0 && (&begin_ready[1:0]) &&
                     (!ENABLE_CAM1 || (&begin_ready[3:2]));
    wire safe_switch = LEGAL && ddr_reset_n && ddr_ready && !fault &&
                       transition && !sample_slots && quiescent;
    assign display_idle = USE_CAMERA & {2{quiescent && !fault}};
    assign display_boundary = USE_CAMERA & {2{safe_switch}};

    // Drive scheduling and cancel from registered live (updated every cycle from lease_ok);
    // frame_row_reader independently re-validates display_* on IDLE->OFFER and during IN_FLIGHT.
    wire [1:0] eligible = live & rows_left &
                          {|begin_ready[3:2], |begin_ready[1:0]};
    wire camera = eligible[1] && (!eligible[0] || !last_camera);
    wire [1:0] chosen_bank = camera ? {1'b1, !begin_ready[2]} : {1'b0, !begin_ready[0]};
    wire offer = LEGAL && batch_started && !job_active && (|eligible) &&
                 !transition && !sample_slots && !fault;
    wire row_ready;
    wire start_job = offer && row_ready;
    wire cancel_job = job_active && (transition || !live[job_bank[1]]);
    wire [DESC_WIDTH-1:0] request_desc = {ddr_batch, camera, batch_slot[SLOT_BITS*camera +: SLOT_BITS],
                               batch_epoch[32*camera +: 32], batch_frame[32*camera +: 32],
                               next_y[camera]};
    wire beat_valid, row_result_valid;
    wire [255:0] beat_data;
    wire [11:0] beat_index;
    wire [1:0] row_status;
    wire result_camera;
    wire [SLOT_BITS-1:0] result_slot;
    wire [31:0] result_epoch, result_frame_id;
    wire [15:0] result_y;
    wire result_take = job_active && box_result_ready[job_bank];
    wire [DESC_WIDTH-1:0] result_desc = {ddr_batch, result_camera, result_slot, result_epoch,
                              result_frame_id, result_y};

    frame_row_reader #(.FRAME_WIDTH(FRAME_WIDTH), .FRAME_HEIGHT(FRAME_HEIGHT),
                       .SLOT_BITS(SLOT_BITS)) reader (
        .clk(ddr_clk), .reset_n(ddr_reset_n), .ddr_ready(ddr_ready), .shared_fault(shared_fault),
        .display_valid(display_valid), .display_slot(display_slot), .display_epoch(display_epoch),
        .display_frame_id(display_frame_id), .display_native_base(display_native_base),
        .row_claim(row_claim), .fault(fault), .row_valid(offer), .row_ready(row_ready),
        .row_camera(camera), .row_slot(batch_slot[SLOT_BITS*camera +: SLOT_BITS]), .row_epoch(batch_epoch[32*camera +: 32]),
        .row_frame_id(batch_frame[32*camera +: 32]), .row_y(next_y[camera]), .abort(cancel_job),
        .read_cmd_valid(read_cmd_valid), .read_cmd_ready(read_cmd_ready), .read_cmd_addr(read_cmd_addr),
        .read_cmd_len(read_cmd_len), .read_cancel(read_cancel), .read_valid(read_valid),
        .read_ready(read_ready), .read_data(read_data), .read_last(read_last),
        .read_result_valid(read_result_valid), .read_result_ready(read_result_ready),
        .read_result_status(read_result_status), .beat_valid(beat_valid),
        .beat_ready(job_active && box_beat_ready[job_bank]), .beat_data(beat_data),
        .beat_index(beat_index), .beat_row_last(), .result_valid(row_result_valid),
        .result_ready(result_take), .result_status(row_status), .result_camera(result_camera),
        .result_slot(result_slot), .result_epoch(result_epoch),
        .result_frame_id(result_frame_id), .result_y(result_y)
    );

    always @(posedge ddr_clk or negedge ddr_reset_n) begin
        if (!ddr_reset_n) begin
            ddr_batch <= 0;
            sample_slots <= 0;
            batch_started <= 0;
            live <= 0;
            batch_slot <= 0;
            batch_epoch <= 0;
            batch_frame <= 0;
            batch_base <= 0;
            rows_left <= 0;
            next_y[0] <= 0;
            next_y[1] <= 0;
            job_active <= 0;
            job_bank <= 0;
            last_camera <= 1;
        end else begin
            if (safe_switch) begin
                sample_slots <= 1;
                live <= 0;
            end else if (sample_slots) begin
                sample_slots <= 0;
                batch_started <= 1;
                ddr_batch <= batch_request;
                live <= display_valid & USE_CAMERA & {2{!fault}};
                batch_slot <= display_slot;
                batch_epoch <= display_epoch;
                batch_frame <= display_frame_id;
                batch_base <= display_native_base;
                rows_left <= display_valid & USE_CAMERA;
                next_y[0] <= 0;
                next_y[1] <= 0;
            end else begin
                live <= lease_ok;
                if (start_job) begin
                    job_active <= 1;
                    job_bank <= chosen_bank;
                    last_camera <= camera;
                    if (next_y[camera] >= FRAME_HEIGHT - (camera ? 2 : 1))
                        rows_left[camera] <= 0;
                    else
                        next_y[camera] <= next_y[camera] + (camera ? 16'd2 : 16'd1);
                end
                if (row_result_valid && result_take)
                    job_active <= 0;
            end
        end
    end

    wire this_frame_ready = prepared && batch_ack == px_batch;
    wire may_scan = !frame_prepare && (frame_start ? this_frame_ready : scanning);
    wire scan_window = scan_started || frame_start;
    wire front_window = scan_de && scan_x < FRAME_WIDTH && scan_y < FRAME_HEIGHT;
    wire rear_window = ENABLE_CAM1 && scan_de && scan_x >= FRAME_WIDTH && scan_x < FRAME_WIDTH+REAR_WIDTH &&
                       scan_y < REAR_HEIGHT;
    wire front_first = front_window && scan_x == 0;
    wire rear_first = rear_window && scan_x == FRAME_WIDTH;
    wire [15:0] rear_y = {scan_y[14:0], 1'b0};
    wire [15:0] rear_x_offset = scan_x - FRAME_WIDTH;
    wire [12:0] rear_x = {rear_x_offset[11:0], 1'b0};
    wire [3:0] matching_line;
    reg [1:0] line_bank, line_selected;
    wire front_has_row = |matching_line[1:0];
    wire rear_has_row = |matching_line[3:2];
    wire [1:0] front_bank = front_first ? {1'b0, !matching_line[0]} : {1'b0,line_bank[0]};
    wire [1:0] rear_bank = rear_first ? {1'b1, !matching_line[2]} : {1'b1,line_bank[1]};
    wire front_use = may_scan && front_window && px_live[0] &&
                     (front_first ? front_has_row : line_selected[0] && matching_line[front_bank]);
    wire rear_use = may_scan && rear_window && px_live[1] &&
                    (rear_first ? rear_has_row : line_selected[1] && matching_line[rear_bank]);
    reg [1:0] video_bank;
    reg       video_de_s0, video_hsync_s0, video_vsync_s0;

    // Optional per-bank output register stage (OUTPUT_PIPE=1) isolates each bank's BRAM + 16:1
    // local lane mux from the cross-die 4:1 bank mux for comfortable 148.4375 MHz closure.
    generate if (OUTPUT_PIPE) begin : out_pipe
        reg [15:0] pixel_data_r0 /* synthesis syn_preserve = 1 */;
        reg [15:0] pixel_data_r1 /* synthesis syn_preserve = 1 */;
        reg [15:0] pixel_data_r2 /* synthesis syn_preserve = 1 */;
        reg [15:0] pixel_data_r3 /* synthesis syn_preserve = 1 */;
        reg [3:0]  pixel_valid_r;
        reg [1:0]  video_bank_r;
        reg        video_de_r, video_hsync_r, video_vsync_r;
        always @(posedge pixel_clk or negedge pixel_reset_n) begin
            if (!pixel_reset_n) begin
                pixel_data_r0 <= 16'd0;
                pixel_data_r1 <= 16'd0;
                pixel_data_r2 <= 16'd0;
                pixel_data_r3 <= 16'd0;
                pixel_valid_r <= 4'd0;
                video_bank_r  <= 2'd0;
                video_de_r    <= 1'b0;
                video_hsync_r <= 1'b0;
                video_vsync_r <= 1'b0;
            end else begin
                pixel_data_r0 <= pixel_data[0];
                pixel_data_r1 <= pixel_data[1];
                pixel_data_r2 <= pixel_data[2];
                pixel_data_r3 <= pixel_data[3];
                pixel_valid_r <= pixel_valid;
                video_bank_r  <= video_bank;
                video_de_r    <= video_de_s0;
                video_hsync_r <= video_hsync_s0;
                video_vsync_r <= video_vsync_s0;
            end
        end
        wire [15:0] mux_rgb565 = (video_bank_r == 2'd0) ? pixel_data_r0 :
                                 (video_bank_r == 2'd1) ? pixel_data_r1 :
                                 (video_bank_r == 2'd2) ? pixel_data_r2 : pixel_data_r3;
        assign video_de           = video_de_r;
        assign video_hsync        = video_hsync_r;
        assign video_vsync        = video_vsync_r;
        assign video_camera_valid = video_de_r && pixel_valid_r[video_bank_r];
        assign video_rgb565       = video_camera_valid ? mux_rgb565 : 16'd0;
    end else begin : out_direct
        assign video_de           = video_de_s0;
        assign video_hsync        = video_hsync_s0;
        assign video_vsync        = video_vsync_s0;
        assign video_camera_valid = video_de_s0 && pixel_valid[video_bank];
        assign video_rgb565       = video_camera_valid ? pixel_data[video_bank] : 16'd0;
    end endgenerate

    // The accepted RAM request becomes the output pixel on this same edge.
    genvar s;
    generate for (s = 0; s < CAMERAS; s = s + 1) begin : statistics
        localparam integer LAST_X = s ? FRAME_WIDTH + REAR_WIDTH - 1 : FRAME_WIDTH - 1;
        localparam integer LAST_Y = s ? REAR_HEIGHT - 1 : FRAME_HEIGHT - 1;
        wire line_first = s ? rear_first : front_first;
        // line_key is only consumed on line_first (when bank is determined solely by matching_line[2*s]),
        // removing scan_x/front_first from the 64-bit line_key mux for clean 148.4375 MHz timing.
        wire [63:0] first_line_key = s ? (matching_line[2] ? line_desc[2][79:16] : line_desc[3][79:16]) :
                                         (matching_line[0] ? line_desc[0][79:16] : line_desc[1][79:16]);
        display_frame_stats #(.SINGLE_CYCLE_LINE(0)) stats (
            .clk(pixel_clk), .reset_n(pixel_reset_n), .in_window(s ? rear_window : front_window),
            .first_pixel(line_first && scan_y == 0), .last_pixel(scan_x == LAST_X && scan_y == LAST_Y),
            .line_first(line_first), .lease_live(px_live[s]), .pixel_used(s ? rear_use : front_use),
            .line_key(first_line_key), .presented(presented[s]),
            .distinct_presented(distinct_presented[s]), .incomplete(incomplete[s]),
            .presented_count(presented_count[32*s+:32]), .distinct_count(distinct_count[32*s+:32]),
            .incomplete_count(incomplete_count[32*s+:32])
        );
    end endgenerate

    genvar i;
    generate for (i = 0; i < CAMERAS; i = i + 1) begin : camera_lease
        assign lease_ok[i] = live[i] && display_valid[i] && !fault &&
                             batch_slot[SLOT_BITS*i +: SLOT_BITS] == display_slot[SLOT_BITS*i +: SLOT_BITS] &&
                             batch_epoch[32*i +: 32] == display_epoch[32*i +: 32] &&
                             batch_frame[32*i +: 32] == display_frame_id[32*i +: 32] &&
                             batch_base[28*i +: 28] == display_native_base[28*i +: 28];
        cdc_bit_sync live_sync (.clk(pixel_clk), .reset_n(pixel_reset_n),
            .async_level(live[i]), .level(px_live[i]));
    end endgenerate
    genvar b;
    generate for (b = 0; b < 2*CAMERAS; b = b + 1) begin : bank
        localparam [1:0] BANK = b;
        localparam LANE = b / 2;
        wire [15:0] scan_src_y = LANE ? rear_y : scan_y;
        wire [15:0] cached_y = line_desc[b][15:0];
        wire right_of_window = LANE ? scan_x >= FRAME_WIDTH + REAR_WIDTH : scan_x >= FRAME_WIDTH;
        wire past_row = scan_window && (scan_src_y > cached_y ||
                                       (scan_src_y == cached_y && right_of_window));
        wire current_line = line_desc[b][DESC_WIDTH-1] == px_batch && line_desc[b][DESC_WIDTH-2] == LANE;
        assign matching_line[b] = line_valid[b] && current_line && cached_y == scan_src_y;
        assign line_release[b] = line_valid[b] &&
                                 (frame_prepare || !prepared || !current_line || !px_live[LANE] || past_row);
        assign pixel_request[b] = LANE ? (rear_use && rear_bank == BANK) :
                                        (front_use && front_bank == BANK);
        display_row_mailbox #(.FRAME_WIDTH(FRAME_WIDTH), .DESC_WIDTH(DESC_WIDTH)) row (
            .write_clk(ddr_clk), .pixel_clk(pixel_clk), .reset_n(reset_n),
            .begin_valid(start_job && chosen_bank == BANK), .begin_ready(begin_ready[b]),
            .begin_desc(request_desc), .beat_valid(beat_valid && job_active && job_bank == BANK),
            .beat_ready(box_beat_ready[b]), .beat_data(beat_data), .beat_index(beat_index),
            .result_valid(row_result_valid && job_active && job_bank == BANK),
            .result_ready(box_result_ready[b]), .result_desc(result_desc), .result_good(row_status == 0),
            .abort_line(cancel_job && job_bank == BANK), .row_committed(), .row_discarded(),
            .line_valid(line_valid[b]), .line_desc(line_desc[b]), .line_release(line_release[b]),
            .pixel_request(pixel_request[b]), .pixel_x(LANE ? rear_x : scan_x[12:0]),
            .pixel_valid(pixel_valid[b]), .pixel_rgb565(pixel_data[b])
        );
    end endgenerate

    genvar unused_bank;
    generate if (!ENABLE_CAM1) begin : rear_disabled
        assign {lease_ok[1], px_live[1], presented[1], distinct_presented[1], incomplete[1]} = 0;
        assign {presented_count[63:32], distinct_count[63:32], incomplete_count[63:32]} = 0;
        for (unused_bank = 2; unused_bank < 4; unused_bank = unused_bank + 1) begin : bank
            assign {begin_ready[unused_bank], box_beat_ready[unused_bank],
                    box_result_ready[unused_bank], line_valid[unused_bank], pixel_valid[unused_bank],
                    line_release[unused_bank], pixel_request[unused_bank], matching_line[unused_bank]} = 0;
            assign line_desc[unused_bank] = 0;
            assign pixel_data[unused_bank] = 0;
        end
    end endgenerate

    always @(posedge pixel_clk or negedge pixel_reset_n) begin
        if (!pixel_reset_n) begin
            px_batch <= 0;
            prepared <= 0;
            scanning <= 0;
            scan_started <= 0;
            line_bank <= 0;
            line_selected <= 0;
            video_bank <= 0;
            video_de_s0 <= 0;
            video_hsync_s0 <= 0;
            video_vsync_s0 <= 0;
            missing_line <= 0;
        end else begin
            video_de_s0 <= scan_de;
            video_hsync_s0 <= scan_hsync;
            video_vsync_s0 <= scan_vsync;
            video_bank <= rear_use ? rear_bank : front_bank;
            missing_line <= {rear_first && may_scan && px_live[1] && !rear_use,
                             front_first && may_scan && px_live[0] && !front_use};
            if (frame_prepare) begin
                prepared <= batch_ack == px_batch;
                if (batch_ack == px_batch) px_batch <= !px_batch;
                scanning <= 0;
                scan_started <= 0;
                line_selected <= 0;
            end else begin
                if (frame_start) begin
                    scanning <= this_frame_ready;
                    scan_started <= 1;
                end
                if (front_first) begin
                    line_bank[0] <= front_bank[0];
                    line_selected[0] <= front_use;
                end
                if (rear_first) begin
                    line_bank[1] <= rear_bank[0];
                    line_selected[1] <= rear_use;
                end
            end
        end
    end
endmodule
