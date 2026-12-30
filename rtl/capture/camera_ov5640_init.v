`timescale 1ns/1ps
// One-shot initialization after an external startup sequencer is ready.
// Does not generate XCLK, camera reset or power timing. All controls use clk.
module camera_ov5640_init #(
    parameter integer CLOCK_HZ = 50000000,
    parameter integer SCCB_HZ = 100000,
    parameter integer WAIT_TICKS = 400,
    parameter ROTATE_180 = 0,
    parameter OFFICE_WB = 0,
    parameter LIMIT_GAIN = 0,
    parameter SENSOR_COLOR_BAR = 0,
    parameter RUNTIME_COLOR_BAR = 0,
    parameter SIMPLE_AWB = 0,
    parameter EV_TRIM = 0
) (
    input wire clk,
    input wire reset_n,
    input wire start,
    input wire startup_ready,
    output wire start_ready,
    inout wire scl,
    inout wire sda,
    output reg busy,
    output reg identified,
    output reg configured,
    output reg failed,
    output reg [15:0] sensor_id,
    output reg [15:0] confirmation_id,
    output reg [2:0] phase,
    output reg [2:0] error_stage,
    output reg [7:0] error_code,
    output reg [15:0] last_register,
    output reg [7:0] expected_value,
    output reg [7:0] observed_value,
    output reg [7:0] compare_mask,
    output reg [3:0] last_nacks,
    output reg last_timeout,
    // Optional lab command. The caller must quiesce DVP before requesting it.
    input wire runtime_request,
    input wire runtime_bars,
    output wire runtime_ready,
    output reg runtime_done
);
    localparam [3:0] IDLE=0, ID_REQUEST=1, ID_WAIT=2, ENTRY=3,
        WRITE_WAIT=4, DELAY_WAIT=5, VERIFY_REQUEST=6, VERIFY_WAIT=7,
        SUCCESS=8, FAILURE=9, MODE_WRITE=10, MODE_READ=11, MODE_VERIFY=12;
    localparam [2:0] PH_IDLE=0, PH_ID=1, PH_WRITE=2, PH_DELAY=3,
        PH_VERIFY=4, PH_DONE=5, PH_FAILED=6, PH_MODE=7;
    localparam [7:0] ERR_NACK=1, ERR_TIMEOUT=2, ERR_ID=3,
        ERR_READBACK=4, ERR_STARTUP_LOST=5, ERR_INTERNAL=6;
    localparam integer MS_CYCLES = CLOCK_HZ / 1000 + ((CLOCK_HZ % 1000) != 0);
    reg [3:0] state;
    reg [1:0] id_index;
    reg [8:0] index;
    reg [5:0] check_index;
    reg [31:0] delay_count;
    reg transport_reset_n, bus_request, bus_read;
    reg [15:0] bus_register;
    reg [7:0] bus_write_data;
    wire bus_ready, bus_done, bus_timeout;
    wire [3:0] bus_nacks;
    wire [7:0] bus_data;
    wire [23:0] entry, check_entry;
    wire entry_valid, entry_last, check_valid, check_last;
    wire [7:0] check_mask;
    assign start_ready = (state == IDLE) && startup_ready;
    assign runtime_ready = RUNTIME_COLOR_BAR && state == SUCCESS && startup_ready && bus_ready;
    camera_ov5640_profile #(
        .ROTATE_180(ROTATE_180), .OFFICE_WB(OFFICE_WB), .LIMIT_GAIN(LIMIT_GAIN),
        .SENSOR_COLOR_BAR(SENSOR_COLOR_BAR), .SIMPLE_AWB(SIMPLE_AWB), .EV_TRIM(EV_TRIM)
    ) profile (
        .index(index), .entry(entry), .entry_valid(entry_valid), .entry_last(entry_last),
        .check_index(check_index), .check_entry(check_entry),
        .check_mask(check_mask), .check_valid(check_valid), .check_last(check_last)
    );
    camera_sccb_master #(
        .CLOCK_HZ(CLOCK_HZ), .SCCB_HZ(SCCB_HZ), .WAIT_TICKS(WAIT_TICKS)
    ) transport (
        .clk(clk), .reset_n(transport_reset_n), .request(bus_request),
        .ready(bus_ready), .read_not_write(bus_read), .device_address(7'h3c),
        .register_address(bus_register), .write_data(bus_write_data),
        .scl(scl), .sda(sda), .busy(), .done(bus_done),
        .read_data(bus_data), .nack_mask(bus_nacks), .bus_timeout(bus_timeout)
    );

    // Error diagnostics describe the attempted operation, not a later entry.
    task fail_operation;
        input [7:0] code;
        input [2:0] stage;
        begin
            failed <= 1;
            configured <= 0;
            busy <= 0;
            error_code <= code;
            error_stage <= stage;
            phase <= PH_FAILED;
            state <= FAILURE;
            transport_reset_n <= 0;
            bus_request <= 0;
        end
    endtask

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= IDLE;
            id_index <= 0;
            index <= 0;
            check_index <= 0;
            delay_count <= 0;
            transport_reset_n <= 0;
            bus_request <= 0;
            bus_read <= 0;
            bus_register <= 0;
            bus_write_data <= 0;
            busy <= 0;
            identified <= 0;
            configured <= 0;
            failed <= 0;
            sensor_id <= 0;
            confirmation_id <= 0;
            phase <= PH_IDLE;
            error_stage <= PH_IDLE;
            error_code <= 0;
            last_register <= 0;
            expected_value <= 0;
            observed_value <= 0;
            compare_mask <= 0;
            last_nacks <= 0;
            last_timeout <= 0;
            runtime_done <= 0;
        end else begin
            bus_request <= 0;
            runtime_done <= 0;
            if (state != IDLE && state != FAILURE && !startup_ready) begin
                identified <= 0;
                fail_operation(ERR_STARTUP_LOST, phase);
            end else case (state)
                IDLE: if (start && start_ready) begin
                    transport_reset_n <= 1;
                    busy <= 1;
                    phase <= PH_ID;
                    state <= ID_REQUEST;
                end
                ID_REQUEST: if (bus_ready) begin
                    bus_read <= 1;
                    bus_register <= id_index[0] ? 16'h300b : 16'h300a;
                    last_register <= id_index[0] ? 16'h300b : 16'h300a;
                    expected_value <= id_index[0] ? 8'h40 : 8'h56;
                    compare_mask <= 8'hff;
                    observed_value <= 0;
                    bus_request <= 1;
                    state <= ID_WAIT;
                end
                ID_WAIT: if (bus_done) begin
                    last_nacks <= bus_nacks;
                    last_timeout <= bus_timeout;
                    observed_value <= bus_data;
                    if (bus_timeout || bus_nacks != 0)
                        fail_operation(bus_timeout ? ERR_TIMEOUT : ERR_NACK, PH_ID);
                    else begin
                        case (id_index)
                            0: sensor_id[15:8] <= bus_data;
                            1: sensor_id[7:0] <= bus_data;
                            2: confirmation_id[15:8] <= bus_data;
                            3: confirmation_id[7:0] <= bus_data;
                        endcase
                        if (id_index == 3) begin
                            if (sensor_id != 16'h5640 ||
                                {confirmation_id[15:8], bus_data} != sensor_id)
                                fail_operation(ERR_ID, PH_ID);
                            else begin
                                identified <= 1;
                                phase <= PH_WRITE;
                                state <= ENTRY;
                            end
                        end else begin
                            id_index <= id_index + 1'b1;
                            state <= ID_REQUEST;
                        end
                    end
                end
                ENTRY: begin
                    if (!entry_valid) fail_operation(ERR_INTERNAL, PH_WRITE);
                    else if (entry[23:8] == 16'hffff) begin
                        delay_count <= MS_CYCLES * entry[7:0];
                        phase <= PH_DELAY;
                        state <= DELAY_WAIT;
                    end else if (bus_ready) begin
                        bus_read <= 0;
                        bus_register <= entry[23:8];
                        bus_write_data <= entry[7:0];
                        last_register <= entry[23:8];
                        expected_value <= entry[7:0];
                        compare_mask <= 8'hff;
                        observed_value <= 0;
                        bus_request <= 1;
                        phase <= PH_WRITE;
                        state <= WRITE_WAIT;
                    end
                end
                WRITE_WAIT: if (bus_done) begin
                    last_nacks <= bus_nacks;
                    last_timeout <= bus_timeout;
                    if (bus_timeout || bus_nacks != 0)
                        fail_operation(bus_timeout ? ERR_TIMEOUT : ERR_NACK, PH_WRITE);
                    else begin
                        index <= index + 1'b1;
                        state <= ENTRY;
                    end
                end
                DELAY_WAIT: begin
                    if (delay_count != 0) delay_count <= delay_count - 1'b1;
                    else if (entry_last) begin
                        phase <= PH_VERIFY;
                        state <= VERIFY_REQUEST;
                    end else begin
                        index <= index + 1'b1;
                        phase <= PH_WRITE;
                        state <= ENTRY;
                    end
                end
                VERIFY_REQUEST: begin
                    if (!check_valid) fail_operation(ERR_INTERNAL, PH_VERIFY);
                    else if (bus_ready) begin
                        bus_read <= 1;
                        bus_register <= check_entry[23:8];
                        last_register <= check_entry[23:8];
                        expected_value <= check_entry[7:0];
                        compare_mask <= check_mask;
                        observed_value <= 0;
                        bus_request <= 1;
                        state <= VERIFY_WAIT;
                    end
                end
                VERIFY_WAIT: if (bus_done) begin
                    last_nacks <= bus_nacks;
                    last_timeout <= bus_timeout;
                    observed_value <= bus_data;
                    if (bus_timeout || bus_nacks != 0)
                        fail_operation(bus_timeout ? ERR_TIMEOUT : ERR_NACK, PH_VERIFY);
                    else if ((bus_data & compare_mask) != (expected_value & compare_mask))
                        fail_operation(ERR_READBACK, PH_VERIFY);
                    else if (check_last) begin
                        configured <= 1;
                        busy <= 0;
                        phase <= PH_DONE;
                        state <= SUCCESS;
                    end else begin
                        check_index <= check_index + 1'b1;
                        state <= VERIFY_REQUEST;
                    end
                end
                SUCCESS: if (RUNTIME_COLOR_BAR && runtime_ready && runtime_request) begin
                    bus_read <= 0;
                    bus_register <= 16'h503d;
                    bus_write_data <= runtime_bars ? 8'h80 : 8'h00;
                    bus_request <= 1;
                    last_register <= 16'h503d;
                    expected_value <= runtime_bars ? 8'h80 : 8'h00;
                    observed_value <= 0;
                    compare_mask <= 8'hff;
                    busy <= 1;
                    phase <= PH_MODE;
                    state <= MODE_WRITE;
                end
                MODE_WRITE: if (bus_done) begin
                    last_nacks <= bus_nacks;
                    last_timeout <= bus_timeout;
                    if (bus_timeout || bus_nacks != 0)
                        fail_operation(bus_timeout ? ERR_TIMEOUT : ERR_NACK, PH_MODE);
                    else state <= MODE_READ;
                end
                MODE_READ: if (bus_ready) begin
                    bus_read <= 1;
                    bus_request <= 1;
                    state <= MODE_VERIFY;
                end
                MODE_VERIFY: if (bus_done) begin
                    last_nacks <= bus_nacks;
                    last_timeout <= bus_timeout;
                    observed_value <= bus_data;
                    if (bus_timeout || bus_nacks != 0)
                        fail_operation(bus_timeout ? ERR_TIMEOUT : ERR_NACK, PH_MODE);
                    else if (bus_data != expected_value)
                        fail_operation(ERR_READBACK, PH_MODE);
                    else begin
                        runtime_done <= 1;
                        busy <= 0;
                        phase <= PH_DONE;
                        state <= SUCCESS;
                    end
                end
                FAILURE: state <= FAILURE;
                default: fail_operation(ERR_INTERNAL, phase);
            endcase
        end
    end
endmodule
