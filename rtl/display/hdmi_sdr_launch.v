`timescale 1ns/1ps

// The video core registers data and controls on the rising pixel edge.
// Launch them together on the falling edge for the MS7210 SDR interface.
module hdmi_sdr_launch (
    // The caller asserts asynchronously and releases on the rising pixel edge.
    input wire pixel_clk, pixel_reset_n,
    input wire video_de, video_hsync, video_vsync,
    input wire [23:0] video_rgb,
    output reg hdmi_de, hdmi_hsync, hdmi_vsync,
    output reg [23:0] hdmi_rgb
);
    // Revoking the video session must also clear an already launched pixel
    // when the pixel clock is stopped.
    always @(negedge pixel_clk or negedge pixel_reset_n) begin
        if (!pixel_reset_n)
            {hdmi_de, hdmi_hsync, hdmi_vsync, hdmi_rgb} <= 27'd0;
        else
            {hdmi_de, hdmi_hsync, hdmi_vsync, hdmi_rgb} <=
                {video_de, video_hsync, video_vsync, video_rgb};
    end
endmodule
