`timescale 1ns/1ps
// CAM0 720p RGB565: 80 DDR beats per row, five 16-beat HMIC bursts.
// The explicit-slot path uses the frame lease, not the demo's VS parity.
module iq_read_line_owner #(
    parameter ADDR_WIDTH = 28,
    parameter LINE_ADDR_WIDTH = 22,
    parameter EXTERNAL_SLOT = 0
) (
    input wire clk,
    input wire read_enable,
    input wire frame_start,
    input wire line_request,
    input wire axi_arready,
    input wire axi_rvalid,
    input wire axi_rlast,
    input wire [3:0] axi_rid,
    output reg axi_arvalid = 1'b0,
    output reg [ADDR_WIDTH-1:0] axi_araddr = 0,
    output reg [8:0] ram_wr_addr = 0,
    output wire ram_wr_en,
    output wire line_accept,
    output wire [ADDR_WIDTH-1:0] line_addr,
    output reg line_done = 1'b0,
    output reg protocol_fault = 1'b0,
    output reg queue_overrun = 1'b0,
    input wire display_slot,
    output wire idle
);
    reg page = 1'b0;
    reg [LINE_ADDR_WIDTH-1:0] next_offset = 0;
    reg [8:0] next_ram_addr = 0;
    reg pending = 1'b0;
    reg [ADDR_WIDTH-1:0] pending_addr = 0;
    reg [8:0] pending_ram_addr = 0;

    reg active = 1'b0;
    reg stale = 1'b0;
    reg returning = 1'b0;
    reg [2:0] burst = 0;
    reg [3:0] beat = 0;

    wire invalidate = !read_enable || frame_start;
    wire ar_accept = axi_arvalid && axi_arready;
    wire have_return = returning || ar_accept;
    wire bad_return = axi_rvalid && (!have_return || axi_rid != 4'd0 ||
                                     axi_rlast != (beat == 4'd15));
    wire take_return = axi_rvalid && !bad_return && !protocol_fault;

    assign line_accept = pending && !active && !invalidate && !protocol_fault && !bad_return;
    assign line_addr = pending_addr;
    assign ram_wr_en = take_return && !stale && !invalidate;
    assign idle = !pending && !active && !axi_arvalid && !returning && !protocol_fault &&
                  !queue_overrun && !bad_return;

    always @(posedge clk) begin
        if (invalidate || bad_return || protocol_fault) begin
            pending <= 1'b0;
            if (read_enable && frame_start) begin
                page <= EXTERNAL_SLOT ? display_slot : !page;
                next_offset <= 0;
                next_ram_addr <= 0;
            end
        end else begin
            if (line_accept)
                pending <= 1'b0;
            if (line_request) begin
                // Advance by request, not by completion, so a dropped row
                // cannot shift the addresses of later rows.
                next_offset <= next_offset + 10'd640; // x32 native address units
                next_ram_addr <= next_ram_addr + 9'd80;
                if (!pending || line_accept) begin
                    pending <= 1'b1;
                    pending_addr <= {page, next_offset};
                    pending_ram_addr <= next_ram_addr;
                end else begin
                    queue_overrun <= 1'b1;
                end
            end
        end
    end

    always @(posedge clk) begin
        line_done <= 1'b0;
        if (bad_return)
            protocol_fault <= 1'b1;
        if (invalidate && active)
            stale <= 1'b1;

        // There is no RREADY on HMIC. Keep an advertised AR stable even
        // across STOP or VS, and drain its return before reusing the owner.
        // DFI ready loss is not evidence that the old transaction was flushed.
        if (ar_accept) begin
            axi_arvalid <= 1'b0;
            returning <= 1'b1;
        end

        if (take_return) begin
            beat <= beat + 1'b1;
            ram_wr_addr <= ram_wr_addr + 1'b1;
            if (axi_rlast) begin
                returning <= 1'b0;
                if (stale || invalidate || burst == 3'd4) begin
                    active <= 1'b0;
                    line_done <= !stale && !invalidate;
                end else begin
                    burst <= burst + 1'b1;
                    axi_araddr <= axi_araddr + 8'd128;
                    axi_arvalid <= 1'b1;
                end
            end
        end

        if (line_accept) begin
            active <= 1'b1;
            stale <= 1'b0;
            burst <= 0;
            beat <= 0;
            ram_wr_addr <= pending_ram_addr;
            axi_araddr <= pending_addr;
            axi_arvalid <= 1'b1;
        end
    end
endmodule
