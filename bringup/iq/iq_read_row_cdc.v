`timescale 1ns/1ps
// One prefetched row at a time, using the S4 request/acknowledge pattern.
// Both ends rebase only after iq_scan_start's coordinated STOP.
module iq_read_row_cdc #(
    parameter [11:0] HEIGHT = 12'd720
) (
    input wire pixel_clk,
    input wire scan_active,
    input wire vs_pix,
    input wire de_re_pix,
    output reg row_visible = 1'b0,
    output reg deadline_missed = 1'b0,
    input wire core_clk,
    input wire read_session,
    input wire line_done,
    output wire read_admit,
    output reg frame_start = 1'b0,
    output reg line_request = 1'b0,
    output wire deadline_fault_core
);
    reg request = 1'b0;
    reg ack = 1'b0;
    wire request_core, ack_pixel, missed_core;
    cdc_bit_sync request_sync (
        .clk(core_clk), .reset_n(read_session), .async_level(request), .level(request_core)
    );
    cdc_bit_sync ack_sync (
        .clk(pixel_clk), .reset_n(scan_active), .async_level(ack), .level(ack_pixel)
    );
    cdc_bit_sync missed_sync (
        .clk(core_clk), .reset_n(read_session), .async_level(deadline_missed), .level(missed_core)
    );

    reg vs_d = 1'b0, de_d = 1'b0;
    reg [11:0] rows_left = 0;
    always @(posedge pixel_clk) begin
        if (!scan_active) begin
            request <= 1'b0;
            vs_d <= 1'b0;
            de_d <= 1'b0;
            rows_left <= 0;
            row_visible <= 1'b0;
            deadline_missed <= 1'b0;
        end else begin
            vs_d <= vs_pix;
            de_d <= de_re_pix;
            if (!deadline_missed) begin
                if (vs_pix && !vs_d) begin
                    row_visible <= 1'b0;
                    if (rows_left != 0 || request != ack_pixel) begin
                        deadline_missed <= 1'b1;
                    end else begin
                        request <= !request;
                        rows_left <= HEIGHT;
                    end
                end else if (de_re_pix && !de_d) begin
                    // Latch once, before pixel zero. A late ACK cannot change
                    // this row or allow any more requests in this scan session.
                    if (rows_left == 0 || request != ack_pixel) begin
                        row_visible <= 1'b0;
                        deadline_missed <= 1'b1;
                    end else begin
                        row_visible <= 1'b1;
                        rows_left <= rows_left - 1'b1;
                        if (rows_left != 12'd1)
                            request <= !request;
                    end
                end
            end
        end
    end

    reg [11:0] next_row = 0;
    reg busy = 1'b0;
    reg first_row = 1'b0;
    reg rebase_ack = 1'b1;
    assign deadline_fault_core = read_session && missed_core;
    assign read_admit = read_session && !deadline_fault_core && !rebase_ack;
    always @(posedge core_clk) begin
        frame_start <= 1'b0;
        line_request <= 1'b0;
        if (!read_session) begin
            next_row <= 0;
            busy <= 1'b0;
            first_row <= 1'b0;
            rebase_ack <= 1'b1;
        end else if (rebase_ack) begin
            // The next read_session is raised only after the pixel STOP ACK.
            // Clearing earlier could masquerade as completion of a zero token.
            ack <= 1'b0;
            rebase_ack <= 1'b0;
        end else if (read_admit) begin
            if (busy) begin
                if (first_row) begin
                    // Set the owner's page before offering the first row.
                    first_row <= 1'b0;
                    line_request <= 1'b1;
                end
                if (line_done) begin
                    ack <= !ack;
                    next_row <= next_row == HEIGHT - 1'b1 ? 12'd0 : next_row + 1'b1;
                    busy <= 1'b0;
                end
            end else if (request_core != ack) begin
                busy <= 1'b1;
                frame_start <= next_row == 0;
                first_row <= next_row == 0;
                line_request <= next_row != 0;
            end
        end
    end
endmodule
