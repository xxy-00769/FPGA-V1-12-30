`timescale 1ns/1ps
// Pin-level behavioral responders, not sensor register/init models.
module camera_sccb_case #(
    parameter integer CASE_ID = 0,
    parameter integer HALF_PERIOD = 500,
    parameter integer CLOCK_HZ = 1000000,
    parameter integer SCCB_HZ = 62500,
    parameter integer START_DELAY = 0
) (output reg finished = 0);
    reg clk = 0;
    always #HALF_PERIOD clk = !clk;
    reg reset_n = 0;
    reg request = 0;
    reg read_not_write = 0;
    reg [6:0] device_address = 0;
    reg [15:0] register_address = 0;
    reg [7:0] write_data = 0;
    wire ready, busy, done, bus_timeout;
    wire [7:0] read_data;
    wire [3:0] nack_mask;
    tri1 scl, sda;
    reg sensor_low = 0;
    reg hold_scl = 0, hold_sda = 0;
    assign scl = hold_scl ? 1'b0 : 1'bz;
    assign sda = (sensor_low || hold_sda) ? 1'b0 : 1'bz;
    camera_sccb_master #(
        .CLOCK_HZ(CLOCK_HZ), .SCCB_HZ(SCCB_HZ), .WAIT_TICKS(40)
    ) dut (
        .clk(clk), .reset_n(reset_n), .request(request), .ready(ready),
        .read_not_write(read_not_write), .device_address(device_address),
        .register_address(register_address), .write_data(write_data),
        .scl(scl), .sda(sda), .busy(busy), .done(done), .read_data(read_data),
        .nack_mask(nack_mask), .bus_timeout(bus_timeout)
    );

    reg previous_done = 0;
    integer completed = 0;
    integer start_count = 0, stop_count = 0;
    reg check_pin_timing = 0;
    time scl_changed_at = 0;
    localparam integer QUARTER_NS = (CLOCK_HZ / (4 * SCCB_HZ)) * 2 * HALF_PERIOD;
    always @(negedge sda)
        if (scl === 1'b1) start_count = start_count + 1;
    always @(posedge sda)
        if (scl === 1'b1) stop_count = stop_count + 1;
    always @(scl) begin
        if (reset_n && check_pin_timing && $time - scl_changed_at < QUARTER_NS)
            $fatal(1, "SCL phase shorter than configured quarter period");
        scl_changed_at = $time;
    end
    always @(posedge clk) begin
        #2;
        if (reset_n) begin
            if (done && previous_done) $fatal(1, "done must pulse for one cycle");
            if (ready !== !busy) $fatal(1, "ready/busy contract");
            if (done && busy) $fatal(1, "done while busy");
            if (scl !== 0 && scl !== 1) $fatal(1, "SCL contention or X");
            if (sda !== 0 && sda !== 1) $fatal(1, "SDA contention or X");
            if (done) completed = completed + 1;
        end
        previous_done = done;
    end

    // Check the wire bus, never the master's internal state progression.
    task expect_start;
        begin : search_start
            forever begin
                @(negedge sda);
                if (scl === 1'b1) disable search_start;
            end
        end
    endtask

    task expect_stop;
        integer rises;
        begin
            rises = 0;
            fork : stop_watch
                begin
                    forever begin @(posedge scl); rises = rises + 1; end
                end
                begin : find_stop
                    forever begin
                        @(posedge sda);
                        if (scl === 1'b1) disable find_stop;
                    end
                end
            join_any
            disable stop_watch;
            if (rises != 1) $fatal(1, "extra/missing SCL edges before STOP: %0d", rises);
        end
    endtask

    task receive_byte;
        input [7:0] expected;
        input ack;
        reg [7:0] value;
        integer bit_no;
        begin
            for (bit_no = 7; bit_no >= 0; bit_no = bit_no - 1) begin
                @(posedge scl); #1;
                value[bit_no] = sda;
            end
            if (value !== expected)
                $fatal(1, "bus%0d wire byte %02x != %02x", CASE_ID, value, expected);
            @(negedge scl); #1;
            sensor_low = ack;
            @(posedge scl); #1;
            if (sda !== !ack) $fatal(1, "ACK wire contention");
            @(negedge scl); #1;
            sensor_low = 0;
        end
    endtask

    task transmit_byte;
        input [7:0] value;
        integer bit_no;
        begin
            for (bit_no = 7; bit_no >= 0; bit_no = bit_no - 1) begin
                sensor_low = !value[bit_no];
                @(posedge scl); #1;
                if (sda !== value[bit_no]) $fatal(1, "master drives read data");
                @(negedge scl); #1;
            end
            sensor_low = 0;
            @(posedge scl); #1;
            if (sda !== 1'b1) $fatal(1, "master must NACK final read byte");
            @(negedge scl); #1;
        end
    endtask

    task sensor_exchange;
        input is_read;
        input [6:0] address;
        input [15:0] reg_address;
        input [7:0] value;
        input integer reject_byte;
        integer byte_no;
        reg [7:0] expected;
        begin : exchange
            expect_start;
            for (byte_no = 0; byte_no < 4; byte_no = byte_no + 1) begin
                case (byte_no)
                    0: expected = {address, 1'b0};
                    1: expected = reg_address[15:8];
                    2: expected = reg_address[7:0];
                    3: expected = is_read ? {address, 1'b1} : value;
                endcase
                if (is_read && byte_no == 3) expect_start;
                receive_byte(expected, byte_no != reject_byte);
                if (byte_no == reject_byte) begin
                    expect_stop;
                    disable exchange;
                end
            end
            if (is_read) transmit_byte(value);
            expect_stop;
        end
    endtask

    task issue;
        input is_read;
        input [6:0] address;
        input [15:0] reg_address;
        input [7:0] value;
        begin
            @(negedge clk);
            if (!ready) $fatal(1, "test requested on busy bus");
            read_not_write = is_read;
            device_address = address;
            register_address = reg_address;
            write_data = value;
            request = 1;
            @(posedge clk); #1;
            if (!busy || ready) $fatal(1, "request not accepted");
            @(negedge clk);
            request = 0;
            // Mutating the command after acceptance must not affect the wire.
            read_not_write = !is_read;
            device_address = ~address;
            register_address = ~reg_address;
            write_data = ~value;
        end
    endtask

    task await_result;
        input expected_timeout;
        input [3:0] expected_nacks;
        input check_read;
        input [7:0] expected_data;
        begin
            @(posedge done); #3;
            if (busy || !ready) $fatal(1, "completion not idle");
            if (bus_timeout !== expected_timeout || nack_mask !== expected_nacks)
                $fatal(1, "bus%0d result timeout=%b mask=%x expected=%b/%x",
                    CASE_ID, bus_timeout, nack_mask, expected_timeout, expected_nacks);
            if (check_read && read_data !== expected_data)
                $fatal(1, "read data %02x != %02x", read_data, expected_data);
            if (dut.scl_low !== 0 || dut.sda_low !== 0)
                $fatal(1, "master pins not released at completion");
            @(negedge clk);
            repeat (8) begin
                @(posedge clk); #3;
                if (done || busy) $fatal(1, "unexpected queued/repeated transaction");
            end
        end
    endtask

    task transfer;
        input is_read;
        input [6:0] address;
        input [15:0] reg_address;
        input [7:0] value;
        input integer reject_byte;
        reg [3:0] expected_nacks;
        integer previous_starts, previous_stops, expected_starts;
        begin
            expected_nacks = (reject_byte < 0) ? 4'h0 : (4'hf << reject_byte);
            previous_starts = start_count;
            previous_stops = stop_count;
            expected_starts = (is_read && (reject_byte < 0 || reject_byte == 3)) ? 2 : 1;
            check_pin_timing = 1;
            fork
                sensor_exchange(is_read, address, reg_address, value, reject_byte);
                begin
                    issue(is_read, address, reg_address, value);
                    // A pulse while busy is ignored, not queued.
                    repeat (5) @(negedge clk);
                    request = 1;
                    @(negedge clk); request = 0;
                    await_result(0, expected_nacks, is_read && reject_byte < 0, value);
                end
            join
            check_pin_timing = 0;
            if (start_count - previous_starts != expected_starts ||
                stop_count - previous_stops != 1)
                $fatal(1, "unexpected START/STOP count");
            if (scl !== 1 || sda !== 1) $fatal(1, "bus not free after STOP");
        end
    endtask

    integer i, before_reset, before_stuck_start;
    initial begin
        #START_DELAY;
        repeat (4) @(negedge clk);
        reset_n = 1;
        repeat (4) @(negedge clk);
        // Different buses run concurrently; no synchronization is assumed.
        transfer(0, 7'h3c, 16'h3808, 8'h05, -1);
        transfer(1, 7'h3c, 16'h300a, 8'h56, -1);
        transfer(0, 7'h12, 16'hffff, 8'h00, -1);
        transfer(1, 7'h12, 16'h0000, 8'h00, -1);
        transfer(0, 7'h3c, 16'h1234, 8'hff, -1);
        transfer(1, 7'h3c, 16'h4321, 8'hff, -1);
        transfer(1, 7'h3c, 16'ha55a, 8'h96, -1);
        for (i = 0; i < 4; i = i + 1) begin
            transfer(0, 7'h3c, 16'h3035, 8'h21, i);
            transfer(1, 7'h3c, 16'h300b, 8'h40, i);
        end

        // Legal clock stretching, including input synchronization latency.
        fork
            begin
                @(negedge scl); hold_scl = 1;
                repeat (25) @(negedge clk);
                hold_scl = 0;
            end
            transfer(1, 7'h3c, 16'h300b, 8'h40, -1);
        join

        // Both stuck idle signals must time out and recover after release.
        hold_scl = 1;
        repeat (4) @(negedge clk);
        issue(0, 7'h3c, 16'h3808, 8'h05);
        await_result(1, 4'hf, 0, 0);
        hold_scl = 0;
        repeat (4) @(negedge clk);
        hold_sda = 1;
        repeat (4) @(negedge clk);
        issue(1, 7'h3c, 16'h300a, 0);
        await_result(1, 4'hf, 0, 0);
        hold_sda = 0;
        repeat (4) @(negedge clk);
        transfer(1, 7'h3c, 16'h300a, 8'h56, -1);

        // SCL gets stuck part-way through the register address.
        fork
            begin
                expect_start;
                receive_byte(8'h78, 1);
                @(negedge scl); hold_scl = 1;
            end
            begin
                issue(0, 7'h3c, 16'h3808, 8'h05);
                await_result(1, 4'he, 0, 0);
            end
        join
        hold_scl = 0;
        repeat (4) @(negedge clk);
        transfer(0, 7'h3c, 16'h3808, 8'h05, -1);

        // All four ACKs do not mean success if SDA never releases for STOP.
        fork
            begin
                expect_start;
                receive_byte(8'h78, 1);
                receive_byte(8'h38, 1);
                receive_byte(8'h08, 1);
                receive_byte(8'h05, 1);
                hold_sda = 1;
            end
            begin
                issue(0, 7'h3c, 16'h3808, 8'h05);
                await_result(1, 4'h0, 0, 0);
            end
        join
        hold_sda = 0;
        repeat (4) @(negedge clk);

        // Reset cancels an in-flight command without claiming completion.
        before_reset = completed;
        issue(0, 7'h3c, 16'h3808, 8'h05);
        repeat (17) @(negedge clk);
        #17; reset_n = 0;
        #3;
        if (busy || done || dut.scl_low || dut.sda_low) $fatal(1, "reset did not abort");
        repeat (5) @(negedge clk);
        reset_n = 1;
        repeat (8) @(negedge clk);
        if (completed != before_reset || done || busy) $fatal(1, "reset produced done");
        transfer(1, 7'h3c, 16'h300b, 8'h40, -1);

        // Do not assume idle-high synchronizer values immediately after reset.
        hold_scl = 1;
        #17; reset_n = 0;
        repeat (4) @(negedge clk);
        reset_n = 1;
        request = 1;
        read_not_write = 0;
        @(negedge clk); request = 0;
        before_stuck_start = start_count;
        await_result(1, 4'hf, 0, 0);
        if (start_count != before_stuck_start) $fatal(1, "START on busy bus after reset");
        hold_scl = 0;
        repeat (4) @(negedge clk);
        transfer(1, 7'h3c, 16'h300b, 8'h40, -1);
        $display("PASS camera_sccb_source_%0d", CASE_ID);
        finished = 1;
    end
endmodule

module camera_sccb_wide_case #(
    parameter integer WIDE_DIV = 0
) (output reg finished = 0);
    reg clk = 0;
    always #5 clk = !clk;
    reg reset_n = 0, request = 0;
    wire ready, busy, done, bus_timeout;
    wire [7:0] read_data;
    wire [3:0] nack_mask;
    tri1 scl, sda;
    assign scl = 1'b0;
    localparam integer DIV = WIDE_DIV ? 70000 : 4;
    localparam integer WAIT = WIDE_DIV ? 4 : 70000;
    // Deliberately accelerated wall clock: checks cycle counts, not bus timing.
    camera_sccb_master #(
        .CLOCK_HZ(DIV * 400), .SCCB_HZ(100), .WAIT_TICKS(WAIT)
    ) dut (
        .clk(clk), .reset_n(reset_n), .request(request), .ready(ready),
        .read_not_write(1'b0), .device_address(7'h3c),
        .register_address(16'h3008), .write_data(8'h02),
        .scl(scl), .sda(sda), .busy(busy), .done(done),
        .read_data(read_data), .nack_mask(nack_mask), .bus_timeout(bus_timeout)
    );
    integer cycles;
    initial begin
        repeat (4) @(negedge clk);
        reset_n = 1;
        repeat (4) @(negedge clk);
        request = 1;
        @(negedge clk); request = 0;
        cycles = 0;
        while (!done) begin
            @(posedge clk); #1;
            cycles = cycles + 1;
            if (cycles > DIV * (WAIT + 1)) $fatal(1, "wide counter failed to terminate");
        end
        if (!bus_timeout || nack_mask !== 4'hf || busy || !ready ||
            cycles < DIV * (WAIT - 1))
            $fatal(1, "wide counter premature/wrong completion: %0d", cycles);
        $display("PASS camera_sccb_wide_%0d", WIDE_DIV);
        finished = 1;
    end
endmodule

module camera_sccb_tb;
    wire bus0_done, bus1_done, wide_wait_done, wide_div_done;
    camera_sccb_case bus0 (.finished(bus0_done));
    camera_sccb_case #(
        .CASE_ID(1), .HALF_PERIOD(250), .CLOCK_HZ(2000000),
        .SCCB_HZ(100000), .START_DELAY(137)
    ) bus1 (.finished(bus1_done));
    camera_sccb_wide_case wide_wait (.finished(wide_wait_done));
    camera_sccb_wide_case #(.WIDE_DIV(1)) wide_div (.finished(wide_div_done));
    initial begin
        wait (bus0_done && bus1_done && wide_wait_done && wide_div_done);
        $display("PASS camera_sccb_tb");
        $finish;
    end
    initial begin
        #100000000;
        $fatal(1, "camera_sccb_tb watchdog");
    end
endmodule
