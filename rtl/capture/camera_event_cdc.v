`timescale 1ns/1ps
// One camera's tentative DVP events, NOT complete-frame publication.
// Shared reset_n MUST invalidate both ends and all downstream transactions.
// No independent FIFO-end reset. Caller holds reset for the vendor minimum.
// Reset release is gated by both local clock-domain reset synchronizers.
// Source must wait for source_ready before starting a new capture session.
// Full/early events or sink_cancel poison the session until shared reset.
module camera_event_cdc (
    input wire reset_n,
    input wire pclk,
    input wire pixel_valid,
    input wire [15:0] pixel_data,
    input wire [15:0] pixel_x,
    input wire [15:0] pixel_y,
    input wire frame_start,
    input wire [31:0] frame_id,
    input wire frame_done,
    input wire frame_good,
    input wire [31:0] result_frame_id,
    input wire [7:0] result_errors,
    output wire source_ready,
    output reg source_overflow,
    output reg source_fault,

    input wire sink_clk,
    // Synchronous to sink_clk. Must be asserted independently of a stopped PCLK
    // when permission/DDR readiness is lost. Sticky; dropping it is NOT restart.
    input wire sink_cancel,
    output wire sink_fault,
    output wire sink_link_ready,
    output wire event_valid,
    input wire event_ready,
    output wire [123:0] event_data
);
    wire source_reset_n, sink_reset_n;
    wire sink_up_source, source_up_sink, sink_fault_source, source_fault_sink;
    wire full, empty;
    wire [127:0] read_data;
    wire event_present = pixel_valid || frame_start || frame_done;
    // Flags and both IDs share one entry: end(old) and start(new) may coincide.
    wire [127:0] write_data = {4'd0, frame_start, frame_done, frame_good,
        pixel_valid, result_errors, result_frame_id, frame_id,
        pixel_y, pixel_x, pixel_data};
    wire source_live = source_reset_n && sink_up_source && !sink_fault_source;
    wire sink_live = sink_reset_n && source_up_sink && !sink_fault &&
        !source_fault_sink && !sink_cancel;
    wire write_enable = source_ready && event_present;
    reg sink_fault_latched;
    // Decoupled 4-entry registered sink slice breaks BRAM-to-ingress and
    // event_ready-to-FIFO-rd_en timing paths while keeping 1 word/cycle throughput.
    reg ram_valid;
    reg [123:0] buf_mem [0:3];
    reg [1:0] buf_wr_ptr, buf_rd_ptr;
    reg [2:0] buf_count;
    wire can_pop = (buf_count < 3'd2) || (buf_count == 3'd2 && !ram_valid);
    wire read_enable = sink_live && !empty && can_pop;

    reset_sync source_reset (
        .clk(pclk), .async_reset_n(reset_n), .reset_n(source_reset_n)
    );
    reset_sync sink_reset (
        .clk(sink_clk), .async_reset_n(reset_n), .reset_n(sink_reset_n)
    );
    cdc_bit_sync sink_up_sync (
        .clk(pclk), .reset_n(source_reset_n),
        .async_level(sink_reset_n), .level(sink_up_source)
    );
    cdc_bit_sync source_up_sync (
        .clk(sink_clk), .reset_n(sink_reset_n),
        .async_level(source_reset_n), .level(source_up_sink)
    );
    cdc_bit_sync sink_fault_sync (
        .clk(pclk), .reset_n(source_reset_n),
        .async_level(sink_fault_latched), .level(sink_fault_source)
    );
    cdc_bit_sync source_fault_sync (
        .clk(sink_clk), .reset_n(sink_reset_n),
        .async_level(source_fault), .level(source_fault_sink)
    );
    assign source_ready = source_live && !source_fault && !full;
    // Block the local sink immediately; only the sticky registered level
    // crosses back to the source clock.
    assign sink_fault = sink_fault_latched || source_fault_sink || sink_cancel;
    assign sink_link_ready = sink_live;
    assign event_valid = sink_live && (buf_count != 3'd0);
    assign event_data = buf_mem[buf_rd_ptr];
    wire event_fire = event_valid && event_ready;

    always @(posedge pclk or negedge source_reset_n) begin
        if (!source_reset_n) begin
            source_overflow <= 0;
            source_fault <= 0;
        end else if (!source_fault && !sink_fault_source && event_present) begin
            if (!sink_up_source || full) begin
                source_fault <= 1;
                if (full) source_overflow <= 1;
            end
        end
    end
    always @(posedge sink_clk) begin
        if (sink_live && ram_valid)
            buf_mem[buf_wr_ptr] <= read_data[123:0];
    end
    always @(posedge sink_clk or negedge sink_reset_n) begin
        if (!sink_reset_n) begin
            sink_fault_latched <= 0;
            ram_valid <= 0;
            buf_wr_ptr <= 0;
            buf_rd_ptr <= 0;
            buf_count <= 0;
        end else begin
            if (sink_cancel || source_fault_sink) sink_fault_latched <= 1;
            if (!sink_live) begin
                ram_valid <= 0;
                buf_wr_ptr <= 0;
                buf_rd_ptr <= 0;
                buf_count <= 0;
            end else begin
                ram_valid <= read_enable;
                if (ram_valid) buf_wr_ptr <= buf_wr_ptr + 2'd1;
                if (event_fire) buf_rd_ptr <= buf_rd_ptr + 2'd1;
                case ({ram_valid, event_fire})
                    2'b10: buf_count <= buf_count + 3'd1;
                    2'b01: buf_count <= buf_count - 3'd1;
                    default: buf_count <= buf_count;
                endcase
            end
        end
    end

    // One pointer pair for the whole event word. With no prefetch or output
    // register, read_enable updates the synchronous DRM output for output_valid.
    ipml_fifo_v1_14_event_fifo #(
        .c_SIM_DEVICE("LOGOS"), .c_FIFO_TYPE("ASYN"),
        .c_WR_DEPTH_WIDTH(9), .c_RD_DEPTH_WIDTH(9),
        .c_WR_DATA_WIDTH(128), .c_RD_DATA_WIDTH(128),
        .c_RESET_TYPE("ASYNC_RESET"), .c_OUTPUT_REG(0),
        .c_PREFETCH_EN(0), .c_RD_OCE_EN(0), .c_DATA_VALID_EN(0),
        .c_WR_BYTE_EN(0), .c_BE_WIDTH(1)
    ) U_ipml_fifo (
        .wr_clk(pclk), .wr_rst(!source_reset_n), .wr_data(write_data),
        .wr_en(write_enable), .wr_full(full), .wr_byte_en(1'b0),
        .almost_full(), .wr_water_level(),
        .rd_clk(sink_clk), .rd_rst(!sink_reset_n), .rd_data(read_data),
        .rd_en(read_enable), .rd_empty(empty), .rd_oce(1'b1),
        .almost_empty(), .rd_water_level(), .data_valid()
    );
endmodule
