`timescale 1ns/1ps
// Both resets assert together, including while either clock is stopped, and
// release synchronously in their own domains. Independent resets are invalid.
// The payload is sampled at one PCLK edge; no PCLK means no new sample.
module camera_stats_snapshot #(
    parameter INCLUDE_FIRST_PIXEL = 0
) (
    input  wire        ctrl_clk,
    input  wire        pclk,
    input  wire        ctrl_reset_n,
    input  wire        pclk_reset_n,
    input  wire [31:0] good_frames,
    input  wire [31:0] bad_frames,
    input  wire [16:0] first_pixel_sample,
    input  wire        request_valid,
    output wire        request_ready,
    output wire        response_valid,
    input  wire        response_ready,
    output reg  [31:0] snapshot_good,
    output reg  [31:0] snapshot_bad,
    output reg  [16:0] snapshot_first_pixel,
    output reg  [63:0] snapshot_request_tick,
    output reg  [63:0] snapshot_return_tick
);
    localparam [1:0] IDLE = 0, WAIT_SAMPLE = 1, LATCH_SAMPLE = 2, RESPOND = 3;
    localparam integer PAYLOAD_WIDTH = INCLUDE_FIRST_PIXEL ? 81 : 64;
    reg [1:0] state;
    reg request_token, sampled_token;
    reg [63:0] ctrl_tick;
    wire request_at_pclk, sampled_at_ctrl;
    cdc_bit_sync request_sync (
        .clk(pclk), .reset_n(pclk_reset_n), .async_level(request_token), .level(request_at_pclk)
    );
    cdc_bit_sync sampled_sync (
        .clk(ctrl_clk), .reset_n(ctrl_reset_n), .async_level(sampled_token), .level(sampled_at_ctrl)
    );

    // The token acknowledges the RAM write on the same PCLK edge. Neither
    // another write nor the next request may overtake the control-domain read.
    wire write_sample = pclk_reset_n && request_at_pclk != sampled_token;
    wire read_sample = ctrl_reset_n && state == WAIT_SAMPLE && sampled_at_ctrl == request_token;
    wire [80:0] payload = {first_pixel_sample, good_frames, bad_frames};
    wire [PAYLOAD_WIDTH-1:0] ram_sample;
    wire [80:0] sample = ram_sample;
    ipml_sdpram_v1_13_event_fifo #(
        .c_WR_ADDR_WIDTH(9), .c_WR_DATA_WIDTH(PAYLOAD_WIDTH),
        .c_RD_ADDR_WIDTH(9), .c_RD_DATA_WIDTH(PAYLOAD_WIDTH), .c_OUTPUT_REG(0),
        .c_WR_CLK_EN(1), .c_RD_CLK_EN(1), .c_RESET_TYPE("ASYNC_RESET")
    ) counters (
        .wr_data(payload[PAYLOAD_WIDTH-1:0]), .wr_addr(9'd0), .wr_en(write_sample),
        .wr_clk(pclk), .wr_clk_en(1'b1), .wr_rst(!pclk_reset_n),
        .wr_byte_en(4'b1111), .wr_addr_strobe(1'b0),
        .rd_data(ram_sample), .rd_addr(9'd0), .rd_clk(ctrl_clk), .rd_clk_en(read_sample),
        .rd_rst(!ctrl_reset_n), .rd_oce(1'b1), .rd_addr_strobe(1'b0)
    );

    assign request_ready = ctrl_reset_n && state == IDLE;
    assign response_valid = ctrl_reset_n && state == RESPOND;

    always @(posedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) sampled_token <= 0;
        else if (write_sample) sampled_token <= request_at_pclk;
    end

    always @(posedge ctrl_clk or negedge ctrl_reset_n) begin
        if (!ctrl_reset_n) begin
            state <= IDLE;
            request_token <= 0;
            snapshot_good <= 0;
            snapshot_bad <= 0;
            snapshot_first_pixel <= 0;
            ctrl_tick <= 0;
            snapshot_request_tick <= 0;
            snapshot_return_tick <= 0;
        end else begin
            ctrl_tick <= ctrl_tick + 1'b1;
            // These control-domain edges bound the RAM write, not consumer latency.
            case (state)
                IDLE: if (request_valid) begin
                    snapshot_request_tick <= ctrl_tick;
                    request_token <= !request_token;
                    state <= WAIT_SAMPLE;
                end
                WAIT_SAMPLE: if (read_sample) state <= LATCH_SAMPLE;
                LATCH_SAMPLE: begin
                    {snapshot_first_pixel, snapshot_good, snapshot_bad} <= sample;
                    snapshot_return_tick <= ctrl_tick;
                    state <= RESPOND;
                end
                RESPOND: if (response_ready) state <= IDLE;
            endcase
        end
    end
endmodule
