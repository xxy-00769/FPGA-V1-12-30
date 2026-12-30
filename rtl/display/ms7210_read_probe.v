`timescale 1ns/1ps

// Read-only connection/profile and HPD tests. Not a transmitter initializer.
module ms7210_read_probe #(
    parameter integer CLOCK_HZ = 50000000,
    parameter integer I2C_HZ = 100000,
    parameter integer WAIT_TICKS = 400,
    parameter integer RESET_CLOCK_MAX_HZ = CLOCK_HZ  // Must bound the actual clk frequency.
) (
    input  wire        clk,
    input  wire        reset_n,
    input  wire        power_ready,
    input  wire        probe_request,
    input  wire        hpd_request,
    input  wire [6:0]  selected_address,
    output wire        chip_reset_n,
    output wire        awaiting_probe,
    inout  wire        scl,
    inout  wire        sda,
    output wire        profile_match,
    output wire        failed,
    output wire        hpd_ready,
    output reg         hpd_done,
    output reg         hpd_valid,
    output reg         hpd_sample,
    output reg  [2:0]  hpd_failure,
    output reg  [2:0]  failure,
    output reg  [2:0]  last_index,
    output reg  [39:0] observed
);
    // MS7210 B/0 Figure 6: keep reset low for strictly more than 10 ms after power is ready.
    localparam integer RESET_CYCLES = RESET_CLOCK_MAX_HZ/100 + 1;
    localparam integer CNT_BITS = RESET_CYCLES > 1 ? $clog2(RESET_CYCLES) : 1;
    localparam [2:0] HOLD_RESET = 0, AWAIT = 1, ISSUE = 2, RECEIVE = 3, MATCH = 4,
                     FAIL = 5, HPD_ISSUE = 6, HPD_RECEIVE = 7;
    localparam [2:0] BAD_ADDRESS = 1, TIMEOUT = 2, NACK = 3, BAD_VALUE = 4;
    localparam [15:0] HPD_STATUS_REG = 16'h0502;
    reg [2:0] state, index;
    reg [CNT_BITS-1:0] hold_cycles;
    reg previous_request, previous_hpd_request;
    reg [6:0] device_address;
    reg [15:0] read_reg;
    // The MES50HP MS7210 driver sends the low index byte first.
    // SCCB sends its upper byte first, so adapt only this device's wire index.
    wire [15:0] wire_register_index = {read_reg[7:0], read_reg[15:8]};
    reg [7:0] expected;
    wire probe_reset_n;
    wire bus_ready, bus_done, bus_timeout;
    wire [7:0] read_data;
    wire [3:0] nack_mask;
    wire reading_hpd = state == HPD_ISSUE || state == HPD_RECEIVE;
    wire bus_request = probe_reset_n && (state == ISSUE || state == HPD_ISSUE);

    // Read requests are synchronous to clk; power_ready is a platform declaration.
    reset_sync rst (.clk(clk), .async_reset_n(reset_n && power_ready), .reset_n(probe_reset_n));
    assign awaiting_probe = probe_reset_n && state == AWAIT;
    assign chip_reset_n = probe_reset_n && state != HOLD_RESET && state != FAIL;
    assign profile_match = probe_reset_n && (state == MATCH || reading_hpd);
    assign failed = probe_reset_n && state == FAIL;
    assign hpd_ready = probe_reset_n && state == MATCH;

    always @* begin
        if (reading_hpd)
            {read_reg, expected} = {HPD_STATUS_REG, 8'd0};
        else
            case (index)
                0: {read_reg, expected} = {16'h0000, 8'ha2};
                1: {read_reg, expected} = {16'h0001, 8'h20};
                2: {read_reg, expected} = {16'h0002, 8'h0a};
                3: {read_reg, expected} = {16'h1000, 8'h27};
                4: {read_reg, expected} = {16'h1001, 8'ha6};
                default: {read_reg, expected} = 0;
            endcase
    end

    camera_sccb_master #(.CLOCK_HZ(CLOCK_HZ), .SCCB_HZ(I2C_HZ), .WAIT_TICKS(WAIT_TICKS)) bus (
        .clk(clk), .reset_n(probe_reset_n), .request(bus_request),
        .ready(bus_ready), .read_not_write(1'b1), .device_address(device_address),
        .register_address(wire_register_index), .write_data(8'd0), .scl(scl), .sda(sda), .busy(),
        .done(bus_done), .read_data(read_data), .nack_mask(nack_mask), .bus_timeout(bus_timeout)
    );

    always @(posedge clk or negedge probe_reset_n) begin
        if (!probe_reset_n) begin
            state <= HOLD_RESET;
            index <= 0;
            hold_cycles <= 0;
            // Require a fresh edge after reset, not a stale asserted request.
            previous_request <= 1;
            previous_hpd_request <= 1;
            device_address <= 0;
            last_index <= 0;
            observed <= 0;
            failure <= 0;
            hpd_done <= 0;
            hpd_valid <= 0;
            hpd_sample <= 0;
            hpd_failure <= 0;
        end else begin
            previous_request <= probe_request;
            previous_hpd_request <= hpd_request;
            hpd_done <= 0;
            case (state)
                HOLD_RESET: if (hold_cycles == RESET_CYCLES - 1)
                    state <= AWAIT;
                else hold_cycles <= hold_cycles + 1'b1;
                AWAIT: if (probe_request && !previous_request) begin
                    if (selected_address != 7'h59 && selected_address != 7'h2b) begin
                        failure <= BAD_ADDRESS;
                        state <= FAIL;
                    end else begin
                        device_address <= selected_address;
                        state <= ISSUE;
                    end
                end
                ISSUE: if (bus_ready) state <= RECEIVE;
                RECEIVE: if (bus_done) begin
                    last_index <= index;
                    if (bus_timeout) begin
                        failure <= TIMEOUT;
                        state <= FAIL;
                    end else if (|nack_mask) begin
                        failure <= NACK;
                        state <= FAIL;
                    end else begin
                        observed[8*index+:8] <= read_data;
                        if (read_data != expected) begin
                            failure <= BAD_VALUE;
                            state <= FAIL;
                        end else if (index == 4)
                            state <= MATCH;
                        else begin
                            index <= index + 1'b1;
                            state <= ISSUE;
                        end
                    end
                end
                MATCH: if (hpd_request && !previous_hpd_request) begin
                    hpd_valid <= 0;
                    hpd_sample <= 0;
                    hpd_failure <= 0;
                    state <= HPD_ISSUE;
                end
                HPD_ISSUE: if (bus_ready) state <= HPD_RECEIVE;
                HPD_RECEIVE: if (bus_done) begin
                    // A status read is a snapshot; it never changes the ID result.
                    if (bus_timeout)
                        hpd_failure <= TIMEOUT;
                    else if (|nack_mask)
                        hpd_failure <= NACK;
                    else begin
                        hpd_sample <= read_data[0];
                        hpd_valid <= 1;
                    end
                    hpd_done <= 1;
                    state <= MATCH;
                end
                FAIL: begin end
                default: state <= FAIL;
            endcase
        end
    end
endmodule
