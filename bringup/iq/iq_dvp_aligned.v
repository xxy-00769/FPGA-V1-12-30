`timescale 1ns/1ps
// Optional replacement for the selected demo channel only. The input bytes,
// HREF and VSYNC have already been registered on the rising edge of PCLK.
module iq_dvp_aligned (
    input wire pclk,
    input wire pll_locked,
    input wire config_done,
    input wire de_i,
    input wire [7:0] pdata_i,
    input wire vs_i,
    output wire pixel_clk,
    output reg de_o,
    output reg [15:0] pdata_o,
    output reg frame_byte_error_o
);
    wire pclk_reset_n, ready, io_clk;
    reg vs_d, armed, pending, pair_valid, pair_valid_d;
    reg partial_line;
    reg [7:0] first_byte;
    reg [15:0] pair_data;
    // Match the demo's rising frame event. Only HREF qualifies data; do not
    // assume that the entire high level of VSYNC is blanking.
    wire frame_edge = vs_i && !vs_d;
    wire take_byte = ready && de_i && (armed || frame_edge);
    wire second_byte = pending && !frame_edge;

    // Loss of the configuration PLL invalidates this receiver. Its lock is
    // not evidence of sensor power, PCLK presence or successful SCCB writes.
    reset_sync clock_release (
        .clk(pclk), .async_reset_n(pll_locked), .reset_n(pclk_reset_n)
    );
    cdc_bit_sync config_level (
        .clk(pclk), .reset_n(pclk_reset_n), .async_level(config_done), .level(ready)
    );
    always @(posedge pclk) begin
        if (!ready) begin
            vs_d <= 1;
            armed <= 0;
        end else begin
            vs_d <= vs_i;
            if (frame_edge) armed <= 1;
        end
    end
    GTP_IOCLKBUF #(.GATE_EN("FALSE")) u_GTP_IOCLKBUF (
        .CLKIN(pclk), .DI(armed), .CLKOUT(io_clk)
    );
    GTP_IOCLKDIV #(.GRS_EN("TRUE"), .DIV_FACTOR("2")) u_GTP_IOCLKDIV (
        .CLKIN(io_clk), .RST_N(armed), .CLKDIVOUT(pixel_clk)
    );

    always @(posedge pclk) begin
        if (!take_byte)
            pending <= 0;
        else begin
            pending <= !second_byte;
            if (!second_byte) first_byte <= pdata_i;
            else pair_data <= {first_byte, pdata_i};
        end
        pair_valid <= take_byte && second_byte;
        pair_valid_d <= ready && pair_valid;
    end

    // Word counts cannot see one stray byte at the end of a line.
    always @(posedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) partial_line <= 0;
        else if (!ready || !armed || frame_edge) partial_line <= 0;
        else if (!de_i && pending) partial_line <= 1;
    end

    // Launch the closing frame's status on the same edge as iq_wr_vsync.
    // Include the pending byte if HREF ends on the VS edge itself, and
    // hold the verdict across either phase of the /2 clock.
    always @(negedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) frame_byte_error_o <= 1;
        else if (frame_edge) frame_byte_error_o <= !ready || !armed || partial_line || pending;
    end

    // Each complete word spans exactly two PCLK periods. The demo write
    // buffer samples once at /2, regardless of the parity of the blanking.
    // Launch on the opposite edge to separate data and /2 sampling edges.
    always @(negedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) begin
            de_o <= 0;
            pdata_o <= 0;
        end else begin
            de_o <= ready && (pair_valid || pair_valid_d);
            pdata_o <= pair_data;
        end
    end
endmodule
