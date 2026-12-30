`timescale 1ns/1ps

// Round-robin over staged clients; one accepted command owns the native port
// until its terminal result handshake, including canceled commands.
module ddr_burst_arbiter #(
    parameter integer CLIENTS = 3
) (
    input  wire                    clk,
    input  wire                    reset_n,
    input  wire                    link_ready,
    input  wire [CLIENTS-1:0]      client_cancel,
    input  wire [CLIENTS-1:0]      client_cmd_valid,
    output wire [CLIENTS-1:0]      client_cmd_ready,
    input  wire [CLIENTS-1:0]      client_cmd_write,
    input  wire [28*CLIENTS-1:0]   client_cmd_addr,
    input  wire [4*CLIENTS-1:0]    client_cmd_len,
    input  wire [4*CLIENTS-1:0]    client_cmd_id,
    input  wire [CLIENTS-1:0]      client_wr_valid,
    output wire [CLIENTS-1:0]      client_wr_ready,
    input  wire [256*CLIENTS-1:0]  client_wr_data,
    input  wire [32*CLIENTS-1:0]   client_wr_strb,
    output wire [CLIENTS-1:0]      client_rd_valid,
    input  wire [CLIENTS-1:0]      client_rd_ready,
    output wire [255:0]            client_rd_data,
    output wire                    client_rd_last,
    output wire [CLIENTS-1:0]      client_result_valid,
    input  wire [CLIENTS-1:0]      client_result_ready,
    output wire [1:0]              client_result_status,
    output wire [3:0]              client_result_id,
    output wire                    client_result_write,

    output wire                    native_cancel,
    output wire                    native_cmd_valid,
    input  wire                    native_cmd_ready,
    output wire                    native_cmd_write,
    output wire [27:0]             native_cmd_addr,
    output wire [3:0]              native_cmd_len,
    output wire [3:0]              native_cmd_id,
    output wire                    native_wr_valid,
    input  wire                    native_wr_ready,
    output wire [255:0]            native_wr_data,
    output wire [31:0]             native_wr_strb,
    input  wire                    native_rd_valid,
    output wire                    native_rd_ready,
    input  wire [255:0]            native_rd_data,
    input  wire                    native_rd_last,
    input  wire                    native_result_valid,
    output wire                    native_result_ready,
    input  wire [1:0]              native_result_status,
    input  wire [3:0]              native_result_id,
    input  wire                    native_result_write,
    input  wire                    native_fault,
    output wire                    fault
);
    localparam integer SEL_WIDTH = CLIENTS < 2 ? 1 : $clog2(CLIENTS);
    localparam [SEL_WIDTH-1:0] LAST_CLIENT = CLIENTS - 1;
    localparam [1:0] IDLE = 0, OFFER = 1, OWNED = 2, FAULT = 3;
    reg [1:0] state;
    reg [SEL_WIDTH-1:0] rr_next, selected, candidate;
    reg candidate_valid, selected_write;
    reg [3:0] selected_id;
    wire [CLIENTS-1:0] eligible = client_cmd_valid & ~client_cancel;
    wire bad_result = native_result_valid && (state != OWNED ||
                      native_result_id != selected_id || native_result_write != selected_write);
    wire bad_read = native_rd_valid && (state != OWNED || selected_write);
    wire quarantine = native_fault || bad_result || bad_read || (!link_ready && state == OWNED);
    wire enabled = reset_n && link_ready && !quarantine && state != FAULT;
    wire route_active = enabled && state == OWNED;

    // Prefer the first eligible client at or above rr_next, then wrap.
    integer i;
    always @* begin
        candidate = 0;
        candidate_valid = 0;
        for (i = CLIENTS - 1; i >= 0; i = i - 1) begin
            if (eligible[i]) begin
                candidate = i[SEL_WIDTH-1:0];
                candidate_valid = 1;
            end
        end
        for (i = CLIENTS - 1; i >= 0; i = i - 1) begin
            if (eligible[i] && i[SEL_WIDTH-1:0] >= rr_next)
                candidate = i[SEL_WIDTH-1:0];
        end
    end

    assign fault = reset_n && (state == FAULT || quarantine);
    assign native_cancel = state == OWNED && client_cancel[selected];
    assign native_cmd_valid = enabled && state == OFFER && eligible[selected];
    assign native_cmd_write = client_cmd_write[selected];
    assign native_cmd_addr = client_cmd_addr[28*selected +: 28];
    assign native_cmd_len = client_cmd_len[4*selected +: 4];
    assign native_cmd_id = client_cmd_id[4*selected +: 4];
    assign native_wr_valid = route_active && selected_write && client_wr_valid[selected];
    assign native_wr_data = client_wr_data[256*selected +: 256];
    assign native_wr_strb = client_wr_strb[32*selected +: 32];
    assign native_rd_ready = route_active && !selected_write && client_rd_ready[selected];
    assign native_result_ready = route_active && client_result_ready[selected];
    assign client_rd_data = native_rd_data;
    assign client_rd_last = native_rd_last;
    assign client_result_status = native_result_status;
    assign client_result_id = native_result_id;
    assign client_result_write = native_result_write;

    genvar c;
    generate for (c = 0; c < CLIENTS; c = c + 1) begin : lane
        localparam [SEL_WIDTH-1:0] INDEX = c;
        wire owner = route_active && selected == INDEX;
        assign client_cmd_ready[c] = native_cmd_valid && native_cmd_ready && selected == INDEX;
        assign client_wr_ready[c] = owner && selected_write && native_wr_ready;
        assign client_rd_valid[c] = owner && !selected_write && native_rd_valid;
        assign client_result_valid[c] = owner && native_result_valid;
    end endgenerate

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= IDLE;
            rr_next <= 0;
            selected <= 0;
            selected_id <= 0;
            selected_write <= 0;
        end else if (quarantine) begin
            state <= FAULT;
        end else begin
            case (state)
                IDLE: if (enabled && candidate_valid) begin
                    selected <= candidate;
                    state <= OFFER;
                end
                OFFER: begin
                    if (!eligible[selected]) begin
                        rr_next <= selected == LAST_CLIENT ? 0 : selected + 1'b1;
                        state <= IDLE;
                    end else if (native_cmd_valid && native_cmd_ready) begin
                        selected_id <= native_cmd_id;
                        selected_write <= native_cmd_write;
                        state <= OWNED;
                    end
                end
                OWNED: if (native_result_valid && native_result_ready) begin
                    rr_next <= selected == LAST_CLIENT ? 0 : selected + 1'b1;
                    state <= IDLE;
                end
                default: state <= FAULT;
            endcase
        end
    end
endmodule
