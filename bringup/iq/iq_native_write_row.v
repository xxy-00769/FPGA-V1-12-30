`timescale 1ns/1ps

// CAM0 demo row RAM (512x256, one-cycle read) to the existing S3 native
// write adapter. Transport completion is not a DRAM fence.
module iq_native_write_row (
    input wire clk, cold_reset_n,
    input wire phy_permit, video_permit,
    input wire row_start, row_first, row_slot,
    output wire row_ready, row_done, closed,
    output reg [8:0] ram_addr,
    input wire [255:0] ram_data,
    output wire [27:0] axi_awaddr,
    output wire [3:0] axi_awlen, axi_awid,
    output wire axi_awvalid,
    input wire axi_awready,
    output wire [255:0] axi_wdata,
    output wire [31:0] axi_wstrb,
    input wire axi_wready,
    input wire [3:0] axi_wid,
    input wire axi_wlast
);
    localparam [2:0] IDLE=0, COMMAND=1, FETCH=2, FILL=3, WAIT_RESULT=4;
    reg [2:0] state, burst;
    reg [3:0] beat;
    reg [21:0] offset;
    reg slot, ack, failed, phy_seen, phy_lost, video_seen, video_lost;
    wire phy, video;
    reset_sync phy_release (.clk(clk), .async_reset_n(cold_reset_n && phy_permit), .reset_n(phy));
    reset_sync video_release (.clk(clk), .async_reset_n(cold_reset_n && video_permit), .reset_n(video));

    wire link_ready = phy && !phy_lost;
    wire [2:0] native_fault;
    assign closed = failed || phy_lost || video_lost || (phy_seen && !phy) ||
                    (video_seen && !video) || (|native_fault);
    wire admit = cold_reset_n && link_ready && video && !closed;
    assign row_ready = admit && state == IDLE && !ack;
    assign row_done = admit && ack;

    wire cmd_ready, wr_ready, result_valid, result_write;
    wire [1:0] result_status;
    wire [3:0] result_id;
    localparam [3:0] ROW_WRITE_ID = 0;
    ddr_native_burst native_write (
        .clk(clk), .reset_n(cold_reset_n), .link_ready(link_ready), .cancel(!admit),
        .cmd_valid(admit && state == COMMAND), .cmd_ready(cmd_ready), .cmd_write(1'b1),
        .cmd_addr({5'b0, slot, offset}), .cmd_len(4'd15), .cmd_id(ROW_WRITE_ID),
        .wr_valid(admit && state == FILL), .wr_ready(wr_ready), .wr_data(ram_data), .wr_strb(32'hffffffff),
        .rd_valid(), .rd_ready(1'b0), .rd_data(), .rd_last(),
        .result_valid(result_valid), .result_ready(1'b1), .result_status(result_status),
        .result_id(result_id), .result_write(result_write), .fault_code(native_fault),
        .axi_awaddr(axi_awaddr), .axi_awlen(axi_awlen), .axi_awuser_id(axi_awid),
        .axi_awvalid(axi_awvalid), .axi_awready(axi_awready),
        .axi_wdata(axi_wdata), .axi_wstrb(axi_wstrb), .axi_wready(axi_wready),
        .axi_wusero_id(axi_wid), .axi_wusero_last(axi_wlast),
        .axi_araddr(), .axi_arlen(), .axi_aruser_id(), .axi_arvalid(), .axi_arready(1'b0),
        .axi_rdata(256'b0), .axi_rid(4'b0), .axi_rlast(1'b0), .axi_rvalid(1'b0)
    );

    // Neither a business revoke nor re-calibration resets native state.
    // After a live PHY loss there is no known safe recovery except cold boot.
    always @(posedge clk or negedge cold_reset_n) begin
        if (!cold_reset_n) begin
            phy_seen <= 0;
            phy_lost <= 0;
            video_seen <= 0;
            video_lost <= 0;
        end else begin
            if (phy) phy_seen <= 1;
            else if (phy_seen) phy_lost <= 1;
            if (admit) video_seen <= 1;
            else if (video_seen && !video) video_lost <= 1;
        end
    end

    always @(posedge clk or negedge cold_reset_n) begin
        if (!cold_reset_n) begin
            state <= IDLE;
            burst <= 0;
            beat <= 0;
            offset <= 0;
            ram_addr <= 0;
            slot <= 0;
            ack <= 0;
            failed <= 0;
        end else begin
            ack <= 0;
            if (admit) begin
                if (row_start && !row_ready) failed <= 1;
                case (state)
                    IDLE: if (row_start && row_ready) begin
                        if (row_first) begin
                            ram_addr <= 0;
                            offset <= 0;
                        end
                        slot <= row_slot;
                        burst <= 0;
                        state <= COMMAND;
                    end
                    COMMAND: if (cmd_ready) begin
                        beat <= 0;
                        state <= FETCH;
                    end
                    FETCH: state <= FILL;
                    FILL: if (wr_ready) begin
                        ram_addr <= ram_addr + 1'b1;
                        beat <= beat + 1'b1;
                        state <= (&beat) ? WAIT_RESULT : FETCH;
                    end
                    WAIT_RESULT: if (result_valid) begin
                        if (result_status != 0 || !result_write || result_id != ROW_WRITE_ID)
                            failed <= 1;
                        else begin
                            offset <= offset + 22'd128;
                            if (burst == 4) begin
                                ack <= 1;
                                state <= IDLE;
                            end else begin
                                burst <= burst + 1'b1;
                                state <= COMMAND;
                            end
                        end
                    end
                    default: failed <= 1;
                endcase
            end
        end
    end
endmodule
