`timescale 1ns/1ps

// Internal raster source only. A board wrapper must qualify clock and link readiness.
module hdmi_test_pattern (
    input  wire        pix_clk,
    input  wire        async_reset_n,
    output reg  [23:0] rgb,
    output reg         de,
    output reg         hsync,
    output reg         vsync
);
    wire reset_n;
    wire [15:0] x, y;
    wire scan_de, scan_hsync, scan_vsync;
    reg [23:0] color;

    reset_sync pixel_reset (
        .clk(pix_clk), .async_reset_n(async_reset_n), .reset_n(reset_n)
    );
    video_scan_timing raster (
        .clk(pix_clk), .reset_n(reset_n), .x(x), .y(y),
        .de(scan_de), .hsync(scan_hsync), .vsync(scan_vsync),
        .frame_prepare(), .frame_start()
    );

    always @* begin
        if (!scan_de)
            color = 24'h000000;
        else if (x == 0 || x == 1919 || y == 0 || y == 1079)
            color = 24'h808080;
        else if (x < 240)
            color = 24'hffffff;
        else if (x < 480)
            color = 24'hffff00;
        else if (x < 720)
            color = 24'h00ffff;
        else if (x < 960)
            color = 24'h00ff00;
        else if (x < 1200)
            color = 24'hff00ff;
        else if (x < 1440)
            color = 24'hff0000;
        else if (x < 1680)
            color = 24'h0000ff;
        else
            color = 24'h000000;
    end

    // Data and control travel through the same register stage.
    always @(posedge pix_clk or negedge reset_n) begin
        if (!reset_n)
            {rgb, de, hsync, vsync} <= 27'b0;
        else
            {rgb, de, hsync, vsync} <= {color, scan_de, scan_hsync, scan_vsync};
    end
endmodule
