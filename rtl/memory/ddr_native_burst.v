`timescale 1ns/1ps
// Serialized HMIC_S user port transport. No frame publication or write fence.
// All ports are in the DDR user clock domain. A reset after a fault must also
// invalidate/flush the controller and all clients before releasing link_ready.
module ddr_native_burst (
    input wire clk,
    input wire reset_n,
    input wire link_ready,
    input wire cancel,
    input wire cmd_valid,
    output wire cmd_ready,
    input wire cmd_write,
    input wire [27:0] cmd_addr,
    input wire [3:0] cmd_len,
    input wire [3:0] cmd_id,
    input wire wr_valid,
    output wire wr_ready,
    input wire [255:0] wr_data,
    input wire [31:0] wr_strb,
    output wire rd_valid,
    input wire rd_ready,
    output wire [255:0] rd_data,
    output wire rd_last,
    output wire result_valid,
    input wire result_ready,
    output reg [1:0] result_status,
    output reg [3:0] result_id,
    output reg result_write,
    output reg [2:0] fault_code,

    output wire [27:0] axi_awaddr,
    output wire [3:0] axi_awlen,
    output wire [3:0] axi_awuser_id,
    output wire axi_awvalid,
    input wire axi_awready,
    output wire [255:0] axi_wdata,
    output wire [31:0] axi_wstrb,
    input wire axi_wready,
    input wire [3:0] axi_wusero_id,
    input wire axi_wusero_last,
    output wire [27:0] axi_araddr,
    output wire [3:0] axi_arlen,
    output wire [3:0] axi_aruser_id,
    output wire axi_arvalid,
    input wire axi_arready,
    input wire [255:0] axi_rdata,
    input wire [3:0] axi_rid,
    input wire axi_rlast,
    input wire axi_rvalid
);
    localparam IDLE=4'd0, FILL=4'd1, AW=4'd2, WRITE=4'd3,
               AR=4'd4, READ=4'd5, DELIVER=4'd6, REPORT=4'd7, FAULT=4'd8;
    localparam TRANSFERRED=2'd0, CANCELED=2'd1, REJECTED=2'd2;
    localparam LINK_LOST=3'd1, UNEXPECTED_BEAT=3'd2, WRITE_ID=3'd3,
               WRITE_LAST=3'd4, READ_ID=3'd5, READ_LAST=3'd6;
    reg [3:0] state;
    reg [3:0] index;
    reg [3:0] len;
    reg [27:0] address;
    reg canceled;
    reg [255:0] data_buffer [0:15];
    reg [31:0] strb_buffer [0:15];

    wire enabled = reset_n && link_ready && state != FAULT;
    wire aw_fire = axi_awvalid && axi_awready;
    wire ar_fire = axi_arvalid && axi_arready;
    wire write_slot = state == WRITE || aw_fire;
    wire read_slot = state == READ || ar_fire;
    wire write_beat = enabled && axi_wready && write_slot;
    wire read_beat = enabled && axi_rvalid && read_slot;
    wire last_beat = index == len;
    wire unexpected = (axi_wready && !write_slot) || (axi_rvalid && !read_slot);
    // In IDLE/FILL/DELIVER/REPORT, write_slot and read_slot are always 0, so unexpected
    // reduces identically to (axi_wready || axi_rvalid) without pulling axi_awvalid/axi_awready
    // into rd_valid -> arbiter/bad_read -> arb_fault.
    wire unexpected_non_bus = axi_wready || axi_rvalid;
    wire [10:0] row_end = {1'b0, cmd_addr[9:0]} +
        (({7'b0, cmd_len} + 11'd1) << 3);
    // Restrict the first adapter to aligned transfers within one 1024-unit row.
    wire invalid_address = cmd_addr[2:0] != 0 || row_end > 11'd1024;

    assign cmd_ready = enabled && state == IDLE && !cancel && !unexpected_non_bus;
    assign wr_ready = enabled && state == FILL && !cancel && !unexpected_non_bus;
    assign rd_valid = enabled && state == DELIVER && !cancel && !unexpected_non_bus;
    assign rd_data = rd_valid ? data_buffer[index] : 256'd0;
    assign rd_last = rd_valid && last_beat;
    assign result_valid = enabled && state == REPORT && !unexpected_non_bus;
    assign axi_awvalid = enabled && state == AW;
    assign axi_arvalid = enabled && state == AR;
    assign axi_awaddr = address;
    assign axi_araddr = address;
    assign axi_awlen = len;
    assign axi_arlen = len;
    assign axi_awuser_id = result_id;
    assign axi_aruser_id = result_id;
    // Index zero is already available while AW is pending.
    assign axi_wdata = enabled && (state == AW || state == WRITE) ?
        data_buffer[index] : 256'd0;
    assign axi_wstrb = enabled && (state == AW || state == WRITE) ?
        strb_buffer[index] : 32'd0;

    always @(posedge clk) begin
        if (wr_valid && wr_ready) begin
            data_buffer[index] <= wr_data;
            strb_buffer[index] <= wr_strb;
        end else if (read_beat && !canceled && !cancel && !unexpected &&
                     axi_rid == result_id && axi_rlast == last_beat) begin
            data_buffer[index] <= axi_rdata;
        end
    end

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= IDLE;
            index <= 0;
            len <= 0;
            address <= 0;
            canceled <= 0;
            fault_code <= 0;
            result_id <= 0;
            result_write <= 0;
            result_status <= TRANSFERRED;
        end else if (state != FAULT) begin
            if (!link_ready && state != IDLE) begin
                state <= FAULT;
                fault_code <= LINK_LOST;
            end else if (enabled && unexpected) begin
                state <= FAULT;
                fault_code <= UNEXPECTED_BEAT;
            end else if (write_beat && axi_wusero_id != result_id) begin
                state <= FAULT;
                fault_code <= WRITE_ID;
            end else if (write_beat && axi_wusero_last != last_beat) begin
                state <= FAULT;
                fault_code <= WRITE_LAST;
            end else if (read_beat && axi_rid != result_id) begin
                state <= FAULT;
                fault_code <= READ_ID;
            end else if (read_beat && axi_rlast != last_beat) begin
                state <= FAULT;
                fault_code <= READ_LAST;
            end else begin
                case (state)
                    IDLE: if (cmd_valid && cmd_ready) begin
                        address <= cmd_addr;
                        len <= cmd_len;
                        result_id <= cmd_id;
                        result_write <= cmd_write;
                        index <= 0;
                        canceled <= 0;
                        if (invalid_address) begin
                            result_status <= REJECTED;
                            state <= REPORT;
                        end else begin
                            state <= cmd_write ? FILL : AR;
                        end
                    end
                    FILL: if (cancel) begin
                        result_status <= CANCELED;
                        state <= REPORT;
                    end else if (wr_valid && wr_ready) begin
                        index <= index + 1'b1;
                        if (last_beat) begin
                            index <= 0;
                            state <= AW;
                        end
                    end
                    AW, WRITE: begin
                        if (cancel) canceled <= 1'b1;
                        if (aw_fire) state <= WRITE;
                        if (write_beat) begin
                            index <= index + 1'b1;
                            if (last_beat) begin
                                result_status <= (canceled || cancel) ? CANCELED : TRANSFERRED;
                                state <= REPORT;
                            end
                        end
                    end
                    AR, READ: begin
                        if (cancel) canceled <= 1'b1;
                        if (ar_fire) state <= READ;
                        if (read_beat) begin
                            index <= index + 1'b1;
                            if (last_beat) begin
                                index <= 0;
                                if (canceled || cancel) begin
                                    result_status <= CANCELED;
                                    state <= REPORT;
                                end else begin
                                    state <= DELIVER;
                                end
                            end
                        end
                    end
                    DELIVER: if (cancel) begin
                        result_status <= CANCELED;
                        state <= REPORT;
                    end else if (rd_valid && rd_ready) begin
                        index <= index + 1'b1;
                        if (last_beat) begin
                            result_status <= TRANSFERRED;
                            state <= REPORT;
                        end
                    end
                    REPORT: if (result_valid && result_ready) state <= IDLE;
                    default: begin
                        fault_code <= UNEXPECTED_BEAT;
                        state <= FAULT;
                    end
                endcase
            end
        end
    end
endmodule
