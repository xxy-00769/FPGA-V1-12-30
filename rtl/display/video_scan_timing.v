`timescale 1ns/1ps

// Candidate 1080p raster at the supplied pixel clock. No PLL or pad timing.
module video_scan_timing #(
    parameter integer H_ACTIVE = 1920,
    parameter integer H_FRONT = 88,
    parameter integer H_SYNC = 44,
    parameter integer H_BACK = 148,
    parameter integer V_ACTIVE = 1080,
    parameter integer V_FRONT = 4,
    parameter integer V_SYNC = 5,
    parameter integer V_BACK = 36
) (
    input  wire        clk,
    input  wire        reset_n,
    output reg  [15:0] x,
    output reg  [15:0] y,
    output wire        de,
    output wire        hsync,
    output wire        vsync,
    output wire        frame_prepare,
    output wire        frame_start
);
    localparam integer H_TOTAL = H_ACTIVE + H_FRONT + H_SYNC + H_BACK;
    localparam integer V_TOTAL = V_ACTIVE + V_FRONT + V_SYNC + V_BACK;
    localparam LEGAL = H_ACTIVE > 0 && V_ACTIVE > 0 &&
                       H_FRONT >= 0 && V_FRONT >= 0 &&
                       H_SYNC > 0 && V_SYNC > 0 && H_BACK >= 0 && V_BACK >= 0 &&
                       H_TOTAL <= 65536 && V_TOTAL <= 65536;
    localparam X_BITS = LEGAL ? $clog2(H_TOTAL) : 1;
    localparam Y_BITS = LEGAL ? $clog2(V_TOTAL) : 1;
    reg [X_BITS-1:0] cx;
    reg [Y_BITS-1:0] cy;
    reg in_h_active, in_v_active, hsync_r, vsync_r, frame_prepare_r, frame_start_r;
    wire [X_BITS-1:0] next_cx = (cx == H_TOTAL - 1) ? {X_BITS{1'b0}} : (cx + 1'b1);
    wire [Y_BITS-1:0] next_cy = (cx == H_TOTAL - 1) ?
        ((cy == V_TOTAL - 1) ? {Y_BITS{1'b0}} : (cy + 1'b1)) : cy;

    always @* begin
        x = cx;
        y = cy;
    end
    assign de = reset_n && LEGAL && in_h_active && in_v_active;
    assign hsync = reset_n && LEGAL && hsync_r;
    assign vsync = reset_n && LEGAL && vsync_r;
    assign frame_prepare = reset_n && LEGAL && frame_prepare_r;
    assign frame_start = reset_n && LEGAL && frame_start_r;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            cx <= 0;
            cy <= 0;
            in_h_active <= 1'b1;
            in_v_active <= 1'b1;
            hsync_r <= 1'b0;
            vsync_r <= 1'b0;
            frame_prepare_r <= 1'b0;
            frame_start_r <= 1'b1;
        end else if (LEGAL) begin
            cx <= next_cx;
            cy <= next_cy;
            in_h_active <= next_cx < H_ACTIVE;
            in_v_active <= next_cy < V_ACTIVE;
            hsync_r <= next_cx >= H_ACTIVE + H_FRONT && next_cx < H_ACTIVE + H_FRONT + H_SYNC;
            vsync_r <= next_cy >= V_ACTIVE + V_FRONT && next_cy < V_ACTIVE + V_FRONT + V_SYNC;
            frame_prepare_r <= next_cx == 0 && next_cy == V_ACTIVE;
            frame_start_r <= next_cx == 0 && next_cy == 0;
        end
    end
endmodule
