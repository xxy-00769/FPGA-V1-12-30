`timescale 1ns/1ps

module display_row_mailbox_tb;
    localparam [81:0] FRONT = {1'b0,1'b1,32'h159af403,32'h0000a781,16'd719},
                      REAR = {1'b1,1'b0,32'had970064,32'hffffb12e,16'd42};
    reg write_clk = 0, pixel_clk = 0, pixel_running = 1, reset_n = 0;
    always #5 write_clk = !write_clk;
    initial begin #2.3; forever #3.7 if (pixel_running) pixel_clk = !pixel_clk; end
    GTP_GRS GRS_INST (.GRS_N(1'b1));

    reg begin_valid = 0, beat_valid = 0, result_valid = 0, result_good = 0, abort_line = 0;
    reg [81:0] begin_desc = 0, result_desc = 0;
    reg [11:0] beat_index = 0;
    reg [255:0] beat_data = 0;
    wire begin_ready, beat_ready, result_ready, committed, discarded;
    wire line_valid, pixel_valid;
    wire [81:0] line_desc;
    wire [15:0] pixel;
    reg line_release = 0, pixel_request = 0;
    reg [12:0] pixel_x = 0;

    display_row_mailbox dut (
        .write_clk(write_clk), .pixel_clk(pixel_clk), .reset_n(reset_n),
        .begin_valid(begin_valid), .begin_ready(begin_ready), .begin_desc(begin_desc),
        .beat_valid(beat_valid), .beat_ready(beat_ready), .beat_data(beat_data), .beat_index(beat_index),
        .result_valid(result_valid), .result_ready(result_ready), .result_desc(result_desc),
        .result_good(result_good), .abort_line(abort_line),
        .row_committed(committed), .row_discarded(discarded),
        .line_valid(line_valid), .line_desc(line_desc), .line_release(line_release),
        .pixel_request(pixel_request), .pixel_x(pixel_x), .pixel_valid(pixel_valid), .pixel_rgb565(pixel)
    );

    function automatic [15:0] pattern(input [15:0] seed, input integer x);
        pattern = (x * 16'h1fb) ^ seed ^ {x[5:0],x[12:3]};
    endfunction
    function automatic [255:0] payload(input [15:0] seed, input integer word_index);
        for (integer k = 0; k < 16; k = k + 1)
            payload[16*k +: 16] = pattern(seed,word_index*16+k);
    endfunction
    task automatic check(input logic valid, input string why);
        if (valid !== 1'b1) $fatal(1,"%s at %t",why,$time);
    endtask
    task automatic tick;
        @(negedge write_clk);
    endtask
    task automatic wait_empty;
        while (!begin_ready) tick;
        check(!line_valid && !pixel_valid && !result_ready && !beat_ready,"prior line not released");
    endtask
    task automatic begin_row(input [81:0] desc);
        wait_empty;
        begin_desc = desc;
        begin_valid = 1;
        tick;
        begin_valid = 0;
        check(!begin_ready && beat_ready && result_ready && !line_valid,"line reservation");
    endtask
    task automatic words(input integer count, input [15:0] seed, input bit wrong_order);
        for (integer n = 0; n < count; n = n + 1) begin
            if (n % 5 == 0) tick;
            check(beat_ready && !line_valid,"line shown before result");
            beat_index = (wrong_order && n == 17) ? 12'd31 : n;
            beat_data = payload(seed,n);
            beat_valid = 1;
            tick;
            beat_valid = 0;
        end
    endtask
    task automatic finish_row(input [81:0] desc, input bit good);
        result_desc = desc;
        result_good = good;
        result_valid = 1;
        check(result_ready,"mailbox did not accept terminal result");
        tick;
        result_valid = 0;
    endtask
    task automatic check_discard;
        check(discarded && !committed, "invalid row should have been discarded");
        repeat (8) begin
            tick;
            check(begin_ready && !line_valid && !pixel_valid,"invalid row leaked past the RAM");
        end
    endtask
    task automatic check_read(input [81:0] desc, input [15:0] seed, input bit reverse);
        integer x;
        wait (line_valid);
        for (integer n = 0; n < 1280; n = n + 1) begin
            x = reverse ? 1279-n : n;
            @(negedge pixel_clk);
            check(line_valid && line_desc === desc && !begin_ready,"line or identity not held");
            pixel_request = 1;
            pixel_x = x;
            @(posedge pixel_clk); #1;
            check(pixel_valid && pixel === pattern(seed,x),"pixel address, data or RAM latency");
        end
        @(negedge pixel_clk);
        pixel_x = 1280;
        @(posedge pixel_clk); #1;
        check(!pixel_valid && pixel === 0,"out-of-range pixel leaked RAM data");
        @(negedge pixel_clk);
        pixel_request = 0;
    endtask
    task automatic release_row;
        @(negedge pixel_clk);
        line_release = 1;
        pixel_request = 1;
        pixel_x = 0;
        @(posedge pixel_clk); #1;
        check(!line_valid && !pixel_valid, "release concurrent with lookup escaped");
        @(negedge pixel_clk);
        line_release = 0;
        pixel_request = 0;
        tick;
        wait_empty;
    endtask
    task automatic commit_row(input [81:0] desc, input [15:0] seed);
        begin_row(desc);
        words(80,seed,0);
        repeat (4) tick;
        check(!line_valid && !begin_ready && !committed,"row before terminal result");
        finish_row(desc,1);
        tick;
        check(committed && !discarded && !begin_ready,"complete row did not commit");
    endtask

    initial begin
        repeat (5) tick;
        reset_n = 1;
        commit_row(FRONT,16'hd86a);
        check_read(FRONT,16'hd86a,0);
        release_row;

        begin_row(REAR);
        words(79,16'h0f34,0);
        beat_index = 79;
        beat_data = payload(16'h0f34,79);
        beat_valid = 1;
        finish_row(REAR,1);
        beat_valid = 0;
        tick;
        check(committed && !discarded,"same-cycle final beat/result not handled");
        check_read(REAR,16'h0f34,1);
        release_row;
        $display("PASS mailbox_full_rows");

        begin_row(FRONT);
        words(79,16'h8643,0);
        finish_row(FRONT,1);
        check_discard;
        begin_row(FRONT);
        words(80,16'h8643,1);
        finish_row(FRONT,1);
        check_discard;
        begin_row(REAR);
        words(80,16'hf043,0);
        finish_row(FRONT,1);
        check_discard;
        begin_row(REAR);
        words(80,16'hf043,0);
        finish_row(REAR,0);
        check_discard;
        begin_row(FRONT);
        words(80,16'h8643,0);
        finish_row(FRONT,1);
        abort_line = 1;
        tick;
        abort_line = 0;
        #1;
        check_discard;
        $display("PASS mailbox_poison");

        @(negedge pixel_clk); pixel_running = 0;
        commit_row(FRONT,16'h18eb);
        repeat (15) begin
            tick;
            check(!begin_ready && !line_valid,"stopped pixel clock released write slot");
        end
        pixel_running = 1;
        check_read(FRONT,16'h18eb,0);
        @(negedge pixel_clk); pixel_running = 0;
        reset_n = 0;
        repeat (5) tick;
        check(!line_valid && !pixel_valid && !begin_ready,"reset did not invalidate stopped pixel domain");
        reset_n = 1;
        commit_row(REAR,16'he432);
        pixel_running = 1;
        check_read(REAR,16'he432,1);
        release_row;
        $display("PASS mailbox_stop_reset");
        $display("PASS display_row_mailbox_tb");
        $finish;
    end
    initial begin #200000; $fatal(1,"line mailbox timeout"); end
endmodule
