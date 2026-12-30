`timescale 1ns/1ps

module ms7210_read_probe_tb;
    reg clk = 0, reset_n = 0, power_ready = 0, request = 1;
    reg hpd_request = 1;
    reg hold_scl = 0, slave_low = 0;
    reg [6:0] address = 7'h59;
    tri1 scl, sda;
    assign scl = hold_scl ? 1'b0 : 1'bz;
    assign sda = slave_low ? 1'b0 : 1'bz;
    wire chip_reset_n, awaiting, match, failed;
    wire [2:0] failure, last_index;
    wire hpd_ready, hpd_done, hpd_valid, hpd_sample;
    wire [2:0] hpd_failure;
    wire [39:0] observed;
    integer starts = 0;
    always #500 clk = !clk;
    always @(negedge sda)
        if (scl === 1'b1) starts = starts+1;

    ms7210_read_probe #(
        .CLOCK_HZ(1000000), .I2C_HZ(50000), .WAIT_TICKS(16), .RESET_CLOCK_MAX_HZ(1010000)
    ) dut (
        .clk(clk), .reset_n(reset_n), .power_ready(power_ready), .probe_request(request),
        .hpd_request(hpd_request), .hpd_ready(hpd_ready), .hpd_done(hpd_done),
        .hpd_valid(hpd_valid), .hpd_sample(hpd_sample), .hpd_failure(hpd_failure),
        .selected_address(address), .chip_reset_n(chip_reset_n), .awaiting_probe(awaiting),
        .scl(scl), .sda(sda), .profile_match(match), .failed(failed), .failure(failure),
        .last_index(last_index), .observed(observed)
    );

    task automatic check(input logic ok, input string error);
        if (ok !== 1'b1) $fatal(1, "%s at %t",error,$time);
    endtask
    task automatic tick;
        @(negedge clk);
    endtask
    task automatic start_bus;
        do @(negedge sda); while (scl !== 1);
    endtask
    task automatic stop_bus;
        do @(posedge sda); while (scl !== 1);
    endtask
    task automatic read_wire_byte(input [7:0] expected, input bit ack);
        reg [7:0] value;
        for (integer b = 7; b >= 0; b = b-1) begin
            @(posedge scl); #1;
            value[b] = sda;
        end
        check(value === expected, $sformatf("wire byte %h != %h",value,expected));
        @(negedge scl); #1; slave_low = ack;
        @(posedge scl); #1; check(sda === !ack,"ACK contention");
        @(negedge scl); #1; slave_low = 0;
    endtask
    task automatic exchange(input [6:0] addr, input [15:0] idx,
                            input [7:0] resp, input bit reject);
        start_bus;
        read_wire_byte({addr,1'b0},1);
        read_wire_byte(idx[7:0],1);
        read_wire_byte(idx[15:8],1);
        start_bus;
        read_wire_byte({addr,1'b1},!reject);
        if (!reject) begin
            for (integer b = 7; b >= 0; b = b-1) begin
                slave_low = !resp[b];
                @(posedge scl); #1;
                check(sda === resp[b],"master drives on read data bit");
                @(negedge scl); #1;
            end
            slave_low = 0;
            @(posedge scl); #1; check(sda === 1,"final read byte must be NACKed");
            @(negedge scl);
        end
        stop_bus;
    endtask
    task automatic restart;
        time asserted_at;
        tick;
        power_ready = 0;
        request = 1;
        hpd_request = 1;
        hold_scl = 0;
        slave_low = 0;
        repeat (4) tick;
        check(!chip_reset_n && !match && !failed && scl && sda &&
              !hpd_ready && !hpd_done && !hpd_valid && !hpd_sample && hpd_failure == 0,
              "unpowered probe not idle");
        reset_n = 1;
        power_ready = 1;
        asserted_at = $time;
        @(posedge chip_reset_n);
        check($time-asserted_at > 10100000 && $time-asserted_at <= 10104000,
              "unexpected reset release time after stable power");
        repeat (24) tick;
        check(awaiting && starts == 0 && observed == 0,"stale request started a probe");
    endtask
    task automatic start_probe(input [6:0] addr);
        request = 0;
        address = addr;
        tick;
        request = 1;
        tick;
        request = 0;
        address = ~addr;
    endtask
    task automatic expect_failure(input [2:0] expected, idx);
        wait (failed);
        tick;
        check(!match && !chip_reset_n && failure == expected && last_index == idx,
              "fault reason, location or fail-closed reset");
    endtask
    task automatic start_hpd;
        tick;
        check(hpd_ready && match, "HPD requested before profile match");
        hpd_request = 0;
        tick;
        hpd_request = 1;
        tick;
        check(!hpd_ready && match && !hpd_valid && !hpd_sample && hpd_failure == 0,
              "HPD request did not invalidate the previous snapshot");
    endtask
    task automatic expect_hpd(input bit valid, sampled, input [2:0] reason);
        wait (hpd_done);
        tick;
        check(hpd_ready && hpd_done && hpd_valid == valid && hpd_sample == sampled &&
              hpd_failure == reason, "wrong HPD result");
        check(match && !failed && chip_reset_n && observed == 40'ha6270a20a2 &&
              last_index == 4 && failure == 0, "HPD changed the profile result");
        tick;
        check(!hpd_done && hpd_valid == valid && hpd_sample == sampled,
              "HPD completion was not a pulse or its snapshot was lost");
    endtask
    initial begin
        tick;
        reset_n = 1;
        power_ready = 1;
        repeat (6000) tick;
        check(!chip_reset_n && !awaiting && starts == 0,
              "chip reset released before the full power-stable interval");
        // restart drops power_ready before the wait completes and requires a full new interval.
        restart;
        $display("PASS hdmi_probe_reset");
        fork
            start_probe(7'h59);
            begin
                exchange(7'h59,16'h0000,8'ha2,0);
                exchange(7'h59,16'h0001,8'h20,0);
                exchange(7'h59,16'h0002,8'h0a,0);
                exchange(7'h59,16'h1000,8'h27,0);
                exchange(7'h59,16'h1001,8'ha6,0);
            end
        join
        wait (match);
        repeat (24) tick;
        check(match && !failed && starts == 10 && observed == 40'ha6270a20a2 && last_index == 4,
              "read-only profile was not completed exactly once");
        $display("PASS hdmi_probe_read_only");

        check(hpd_ready && !hpd_valid && !hpd_done, "early HPD request was replayed");
        fork
            start_hpd;
            exchange(7'h59,16'h0502,8'h81,0);
            begin
                @(negedge hpd_ready);
                tick;
                hpd_request = 0;
                tick;
                hpd_request = 1;
                tick;
                check(!hpd_ready && !hpd_done && !hpd_valid && match,
                      "test did not inject an HPD request during the transaction");
            end
        join
        expect_hpd(1,1,0);
        repeat (24) tick;
        check(starts == 12 && hpd_ready && hpd_valid && hpd_sample,
              "busy HPD request was replayed after completion");
        fork start_hpd; exchange(7'h59,16'h0502,8'hfe,0); join
        expect_hpd(1,0,0);
        check(starts == 14, "HPD zero did not complete as a valid read");
        fork start_hpd; exchange(7'h59,16'h0502,8'h00,1); join
        expect_hpd(0,0,3);
        check(starts == 16 && scl && sda, "HPD NACK did not release the bus");
        hold_scl = 1;
        start_hpd;
        expect_hpd(0,0,2);
        hold_scl = 0;
        tick;
        check(starts == 16 && scl && sda, "HPD timeout did not release the bus");
        fork start_hpd; exchange(7'h59,16'h0502,8'h01,0); join
        expect_hpd(1,1,0);
        check(starts == 18, "HPD did not recover on explicit request");
        fork start_hpd; start_bus; join
        power_ready = 0;
        #1;
        check(!match && !chip_reset_n && !hpd_ready && !hpd_done && !hpd_valid &&
              !hpd_sample && hpd_failure == 0 && scl && sda,
              "power loss did not invalidate or abort the HPD snapshot");
        $display("PASS hdmi_probe_hpd");

        starts = 0; restart;
        fork start_probe(7'h2b); exchange(7'h2b,16'h0000,8'h00,0); join
        expect_failure(4,0);
        check(starts == 2 && scl && sda, "bad data must stop without retry");
        starts = 0; restart;
        fork start_probe(7'h2b); exchange(7'h2b,16'h0000,8'h00,1); join
        expect_failure(3,0);
        check(starts == 2 && scl && sda,"NACK did not release bus");
        starts = 0; restart;
        hold_scl = 1;
        start_probe(7'h59);
        expect_failure(2,0);
        hold_scl = 0;
        tick;
        check(starts == 0 && scl && sda,"clock timeout did not release bus");
        restart;
        start_probe(7'h57);
        expect_failure(1,0);
        check(starts == 0,"invalid address drove the bus");
        $display("PASS hdmi_probe_errors");

        restart;
        fork start_probe(7'h59); start_bus; join
        power_ready = 0;
        #1;
        check(!match && !failed && !chip_reset_n && scl && sda,
              "loss of platform power did not tear down a partial probe");
        $display("PASS hdmi_probe_power_loss");
        $display("PASS ms7210_read_probe_tb");
        $finish;
    end
    initial begin #100000000; $fatal(1, "MS7210 test timeout"); end
endmodule
