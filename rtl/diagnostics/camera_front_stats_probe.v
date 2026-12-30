`timescale 1ns/1ps

// Offline physical probe of the camera counter snapshot CDC. No real DVP data.
module camera_front_stats_probe (
    input  wire sys_clk,
    input  wire cmos1_pclk,
    output reg  probe_led
);
    wire ctrl_clk, pclk, por_n, ctrl_reset_n, pclk_reset_n;
    GTP_CLKBUFG ctrl_buf (.CLKIN(sys_clk), .CLKOUT(ctrl_clk));
    GTP_CLKBUFG front_buf (.CLKIN(cmos1_pclk), .CLKOUT(pclk));
    power_on_reset #(.HOLD_CYCLES(16)) por (.clk(ctrl_clk), .reset_n(por_n));
    reset_sync ctrl_reset (.clk(ctrl_clk), .async_reset_n(por_n), .reset_n(ctrl_reset_n));
    reset_sync pixel_reset (.clk(pclk), .async_reset_n(por_n), .reset_n(pclk_reset_n));

    reg [31:0] synthetic_good, synthetic_bad;
    always @(posedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) begin
            synthetic_good <= 32'h12345678;
            synthetic_bad <= 32'h89abcdef;
        end else begin
            synthetic_good <= synthetic_good + 32'd1;
            synthetic_bad <= synthetic_bad + 32'd3;
        end
    end

    wire response_valid;
    wire [31:0] snapshot_good, snapshot_bad;
    wire [63:0] request_tick, return_tick;
    camera_stats_snapshot stats (
        .ctrl_clk(ctrl_clk), .pclk(pclk),
        .ctrl_reset_n(ctrl_reset_n), .pclk_reset_n(pclk_reset_n),
        .good_frames(synthetic_good), .bad_frames(synthetic_bad),
        .first_pixel_sample(17'd0), .snapshot_first_pixel(),
        .request_valid(1'b1), .request_ready(),
        .response_valid(response_valid), .response_ready(1'b1),
        .snapshot_good(snapshot_good), .snapshot_bad(snapshot_bad),
        .snapshot_request_tick(request_tick), .snapshot_return_tick(return_tick)
    );

    always @(posedge ctrl_clk or negedge ctrl_reset_n) begin
        if (!ctrl_reset_n)
            probe_led <= 1'b0;
        else if (response_valid)
            probe_led <= probe_led ^ ^{snapshot_good, snapshot_bad, request_tick, return_tick};
    end
endmodule
