`timescale 1ns/1ps
// Test-only protocol/storage responder. Not a physical OV5640 timing/ISP model.
// FAULT: 0 normal, 1 wrong ID, 2 inconsistent ID, 3 ID NACK, 4 write NACK,
// 5 verify NACK, 6 verify mismatch, 7 idle timeout, 8 write timeout,
// 9 verify timeout, 10 standby bit, 11 reset bit, 12 PCLK edge mismatch,
// 13 PCLK gated under VSYNC, 14 PCLK gated under HREF,
// 15 wrong interface, 16/17 MIPI TX/RX PHY not powered down,
// 18 PCLK pad disabled, 19 D[5] pad disabled, 20 wrong WB mode,
// 21 wrong gain limit, 22 wrong blue gain, 23 group launch NACK,
// 24 test-pattern enable bit did not read back.
module ov5640_sccb_model #(
    parameter integer FAULT = 0,
    parameter ROTATE_180 = 0,
    parameter OFFICE_WB = 0,
    parameter LIMIT_GAIN = 0,
    parameter SENSOR_COLOR_BAR = 0,
    parameter RUNTIME_COLOR_BAR = 0,
    parameter integer RUNTIME_BAD_READ = 0,
    parameter SIMPLE_AWB = 0,
    parameter EV_TRIM = 0,
    parameter integer TABLE_WAIT_NS = 100000000
) (
    input wire reset_n,
    inout wire scl,
    inout wire sda,
    output integer read_count = 0,
    output integer write_count = 0
);
    reg sensor_low = 0;
    reg hold_scl = (FAULT == 7);
    assign scl = hold_scl ? 1'b0 : 1'bz;
    assign sda = sensor_low ? 1'b0 : 1'bz;
    reg [7:0] registers [0:65535];
    reg [8:0] index = 0;
    reg [5:0] check_index = 0;
    wire [23:0] entry, check_entry;
    wire entry_valid, check_valid;
    wire [7:0] check_mask;
    camera_ov5640_profile #(.ROTATE_180(ROTATE_180)) reference_profile (
        .index(index), .entry(entry), .entry_valid(entry_valid),
        .check_index(check_index), .check_entry(check_entry),
        .check_mask(check_mask), .check_valid(check_valid), .check_last(), .entry_last()
    );
    time reset_written_at, configuration_written_at;
    reg operation_ok;
    integer runtime_operation = 0;

    task expect_start;
        begin : find_start
            forever begin
                @(negedge sda);
                if (scl === 1'b1) disable find_start;
            end
        end
    endtask

    task expect_stop;
        integer rises;
        begin
            rises = 0;
            fork : stop_watch
                begin forever begin @(posedge scl); rises = rises + 1; end end
                begin : find_stop
                    forever begin
                        @(posedge sda);
                        if (scl === 1'b1) disable find_stop;
                    end
                end
            join_any
            disable stop_watch;
            if (rises != 1) $fatal(1, "init model: extra bytes or missing STOP");
        end
    endtask

    task receive_byte;
        input [7:0] expected;
        input ack;
        integer b;
        reg [7:0] received;
        begin
            for (b = 7; b >= 0; b = b - 1) begin
                @(posedge scl); #1;
                received[b] = sda;
            end
            if (received !== expected)
                $fatal(1, "init model: received %02x expected %02x at table %0d/check %0d",
                    received, expected, index, check_index);
            @(negedge scl); #1; sensor_low = ack;
            @(posedge scl); #1;
            if (sda !== !ack) $fatal(1, "init model: ACK contention");
            @(negedge scl); #1; sensor_low = 0;
        end
    endtask

    task transmit_byte;
        input [7:0] value;
        integer b;
        begin
            for (b = 7; b >= 0; b = b - 1) begin
                sensor_low = !value[b];
                @(posedge scl); #1;
                if (sda !== value[b]) $fatal(1, "init model: read contention");
                @(negedge scl); #1;
            end
            sensor_low = 0;
            @(posedge scl); #1;
            if (sda !== 1'b1) $fatal(1, "init model: final master NACK missing");
            @(negedge scl); #1;
        end
    endtask

    task serve_read;
        input [15:0] address;
        integer reject_byte;
        reg [7:0] value;
        begin : read_operation
            operation_ok = 0;
            reject_byte = -1;
            if (FAULT == 3 && read_count == 0) reject_byte = 0;
            if (FAULT == 5 && read_count == 4) reject_byte = 3;
            expect_start;
            if (read_count == 4 && $time - configuration_written_at < TABLE_WAIT_NS)
                $fatal(1, "init model: final table wait shortened");
            receive_byte(8'h78, reject_byte != 0);
            if (reject_byte == 0) begin expect_stop; disable read_operation; end
            receive_byte(address[15:8], 1);
            receive_byte(address[7:0], 1);
            if (FAULT == 9 && read_count == 4) begin
                hold_scl = 1;
                disable read_operation;
            end
            expect_start;
            receive_byte(8'h79, reject_byte != 3);
            if (reject_byte == 3) begin expect_stop; disable read_operation; end
            if (address == 16'h300a) begin
                value = (FAULT == 2 && read_count == 2) ? 8'h57 : 8'h56;
            end else if (address == 16'h300b) begin
                value = (FAULT == 1) ? 8'h41 : 8'h40;
            end else if (address == 16'h3008) begin
                // Change all unverified low bits; only C0 should be compared.
                value = (registers[address] & 8'hc0) | 8'h3f;
                if (FAULT == 10) value = value | 8'h40;
                if (FAULT == 11) value = value | 8'h80;
            end else if (address == 16'h4740) begin
                // Vary both unverified polarities; this model does not drive DVP.
                value = 8'h23;
                if (FAULT == 12) value = value ^ 8'h20;
                if (FAULT == 13) value = value | 8'h08;
                if (FAULT == 14) value = value | 8'h04;
            end else begin
                value = registers[address];
                if (FAULT == 6 && read_count == 4) value = value ^ 8'h01;
                // Vary unchecked fields independently of the DUT's mask.
                case (address)
                    16'h3406: value = (FAULT == 20) ? 8'hfe : (value | 8'hfe);
                    16'h3400,16'h3402,16'h3404: begin
                        value = value | 8'hf0;
                        if (FAULT == 22 && address == 16'h3404) value = value ^ 8'h01;
                    end
                    16'h3a18: value = value | 8'hfc;
                    16'h3a19: if (FAULT == 21) value = 8'hf8;
                    16'h503d: if (FAULT == 24 || (RUNTIME_COLOR_BAR &&
                        runtime_operation != 0 && runtime_operation == RUNTIME_BAD_READ))
                        value = value ^ 8'h80;
                    16'h5000: value = value | 8'h58; // Flip unverified debug bits [6,4,3].
                    16'h5183: begin
                        value = value | 8'h03; // Flip unverified debug bits [1:0].
                        if (FAULT == 25) value = value ^ 8'h80;
                    end
                    16'h300e: begin
                        value = value ^ 8'h03;
                        if (FAULT == 15) value = value ^ 8'h04;
                        if (FAULT == 16) value = value ^ 8'h10;
                        if (FAULT == 17) value = value ^ 8'h08;
                    end
                    16'h3017: begin
                        value = value & 8'h7f;
                        if (FAULT == 18) value = value ^ 8'h10;
                    end
                    16'h3018: begin
                        value = value & 8'hf0;
                        if (FAULT == 19) value = value ^ 8'h80;
                    end
                endcase
            end
            transmit_byte(value);
            expect_stop;
            read_count = read_count + 1;
            operation_ok = 1;
        end
    endtask

    task serve_write;
        input [23:0] expected;
        reg reject;
        begin : write_operation
            operation_ok = 0;
            expect_start;
            if (index == 3 && $time - reset_written_at < TABLE_WAIT_NS)
                $fatal(1, "init model: reset table wait shortened");
            receive_byte(8'h78, 1);
            receive_byte(expected[23:16], 1);
            receive_byte(expected[15:8], 1);
            if (FAULT == 8 && write_count == 0) begin
                hold_scl = 1;
                disable write_operation;
            end
            reject = (FAULT == 4 && write_count == 0) ||
                     (FAULT == 23 && expected == 24'h3212a3);
            receive_byte(expected[7:0], !reject);
            expect_stop;
            if (reject) disable write_operation;
            registers[expected[23:8]] = expected[7:0];
            if (expected == 24'h300882) registers[16'h3008] = 8'h02;
            if (index == 1) reset_written_at = $time;
            configuration_written_at = $time;
            write_count = write_count + 1;
            operation_ok = 1;
        end
    endtask

    integer n;
    initial begin
        forever begin
            wait (reset_n === 1);
            read_count = 0;
            write_count = 0;
            runtime_operation = 0;
            index = 0;
            check_index = 0;
            reset_written_at = 0;
            configuration_written_at = 0;
            for (n = 0; n < 65536; n = n + 1) registers[n] = 0;
            fork : model_session
                begin
                    for (integer i = 0; i < 4; i = i + 1) begin
                        serve_read(i[0] ? 16'h300b : 16'h300a);
                        if (!operation_ok) wait (!reset_n);
                    end
                    for (integer i = 0; i <= 258; i = i + 1) begin
                        index = i; #1;
                        if (!entry_valid) $fatal(1, "init model: invalid reference entry");
                        if (entry[23:8] != 16'hffff) begin
                            // The reference ROM is always the untuned variant.
                            reg [23:0] exp_entry;
                            exp_entry = (LIMIT_GAIN && i == 33) ? 24'h3a197c : entry;
                            if (SIMPLE_AWB) begin
                                case (i)
                                    60:  exp_entry = 24'h500027;
                                    130: exp_entry = 24'h518158;
                                    131: exp_entry = 24'h518211;
                                    132: exp_entry = 24'h518380;
                                    146: exp_entry = 24'h5191ff;
                                    147: exp_entry = 24'h519200;
                                    148: exp_entry = 24'h5193f0;
                                    152: exp_entry = 24'h519702;
                                    159: exp_entry = 24'h519e00;
                                    default: ;
                                endcase
                            end
                            if (EV_TRIM) begin
                                case (i)
                                    61: exp_entry = 24'h3a0f28;
                                    62: exp_entry = 24'h3a1020;
                                    63: exp_entry = 24'h3a1b28;
                                    64: exp_entry = 24'h3a1e1e;
                                    65: exp_entry = 24'h3a1150;
                                    66: exp_entry = 24'h3a1f10;
                                    default: ;
                                endcase
                            end
                            serve_write(exp_entry);
                            if (!operation_ok) wait (!reset_n);
                        end
                    end
                    if (OFFICE_WB) begin
                        serve_write(24'h321203);
                        serve_write(24'h340601);
                        serve_write(24'h340005);
                        serve_write(24'h340148);
                        serve_write(24'h340204);
                        serve_write(24'h340300);
                        serve_write(24'h340407);
                        serve_write(24'h3405cf);
                        serve_write(24'h321213);
                        serve_write(24'h3212a3);
                        if (!operation_ok) wait (!reset_n);
                    end
                    if (SENSOR_COLOR_BAR) begin
                        serve_write(24'h503d80);
                        if (!operation_ok) wait (!reset_n);
                    end
                    for (integer i = 0; i < 38; i = i + 1) begin
                        check_index = i; #1;
                        if (!check_valid) $fatal(1, "init model: invalid check entry");
                        serve_read(check_entry[23:8]);
                        if (!operation_ok) wait (!reset_n);
                    end
                    if (OFFICE_WB) begin
                        serve_read(16'h3406);
                        for (integer i = 0; i < 6; i = i + 1)
                            serve_read(16'h3400 + i);
                    end
                    if (LIMIT_GAIN) begin
                        serve_read(16'h3a18);
                        serve_read(16'h3a19);
                    end
                    if (SENSOR_COLOR_BAR) serve_read(16'h503d);
                    if (SIMPLE_AWB) begin
                        serve_read(16'h5000);
                        serve_read(16'h5183);
                        if (FAULT != 25) serve_read(16'h5193);
                    end
                    if (EV_TRIM && !(SIMPLE_AWB && FAULT == 25)) serve_read(16'h3a0f);
                    if (!(SENSOR_COLOR_BAR && FAULT == 24) && !(SIMPLE_AWB && FAULT == 25))
                        serve_read(16'h3008);
                    if (RUNTIME_COLOR_BAR) begin : runtime_session
                        forever begin
                            runtime_operation = runtime_operation + 1;
                            serve_write(runtime_operation[0] ? 24'h503d80 : 24'h503d00);
                            if (!operation_ok) disable runtime_session;
                            serve_read(16'h503d);
                            if (!operation_ok || runtime_operation == RUNTIME_BAD_READ)
                                disable runtime_session;
                        end
                    end
                    expect_start;
                    $fatal(1, "init model: unexpected transaction after terminal readback");
                end
                begin @(negedge reset_n); end
            join_any
            disable model_session;
            sensor_low = 0;
            hold_scl = (FAULT == 7);
            wait (!reset_n);
        end
    end
endmodule
