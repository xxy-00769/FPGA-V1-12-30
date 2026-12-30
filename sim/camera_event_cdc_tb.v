`timescale 1ns/1ps
module event_dvp_case #(
    parameter integer CASE_ID=0
) (
    input wire sink_clk,
    input wire other_finished,
    output reg finished=0
);
    localparam real HALF_PERIOD = CASE_ID == 0 ? 7.0 : 3.5;
    reg pclk=0, clock_running=1, reset_n=0, capture_enable=0;
    reg vsync=0, href=0;
    reg [7:0] data=0, tag=8'hb0+CASE_ID;
    wire rx_reset_n;
    wire pixel_valid, frame_start, frame_done, frame_good;
    wire [15:0] pixel_data, pixel_x, pixel_y;
    wire [31:0] frame_id, result_id, good_frames, bad_frames;
    wire [7:0] errors;
    wire source_ready, source_overflow, source_fault, sink_fault, sink_link_ready;
    reg sink_cancel=0, ready_enable=1, allow_fault=0;
    reg [31:0] random_state=32'h1742ac91+CASE_ID;
    wire event_ready=ready_enable && random_state[1:0] != 0;
    wire event_valid;
    wire [123:0] event_data;
    wire [123:0] expected_data={frame_start,frame_done,frame_good,pixel_valid,
        errors,result_id,frame_id,pixel_y,pixel_x,pixel_data};
    reg [123:0] queue[0:32767];
    integer tail=0, head=0, good_seen=0, bad_seen=0, combined_seen=0;
    integer frame_pixels=0, frame_number=0, previous_good=0, f;
    reg held=0;
    reg [123:0] held_data;
    reg active=0;
    reg [31:0] active_id=0;

    initial begin
        #(CASE_ID*1.3);
        forever begin #HALF_PERIOD; if(clock_running) pclk=!pclk; end
    end
    reset_sync rx_reset (
        .clk(pclk), .async_reset_n(reset_n), .reset_n(rx_reset_n)
    );
    // capture_enable is PCLK-local stimulus, NOT an example ctrl-domain CDC.
    camera_dvp_rx #(.FRAME_WIDTH(4),.FRAME_HEIGHT(3)) receiver (
        .pclk(pclk),.reset_n(rx_reset_n),.capture_enable(capture_enable),
        .vsync(vsync),.href(href),.data(data),
        .pixel_valid(pixel_valid),.pixel_data(pixel_data),
        .pixel_x(pixel_x),.pixel_y(pixel_y),.frame_start(frame_start),
        .frame_id(frame_id),.frame_done(frame_done),.frame_good(frame_good),
        .result_frame_id(result_id),.result_errors(errors),
        .good_frames(good_frames),.bad_frames(bad_frames)
    );
    camera_event_cdc dut (
        .reset_n(reset_n),.pclk(pclk),.pixel_valid(pixel_valid),
        .pixel_data(pixel_data),.pixel_x(pixel_x),.pixel_y(pixel_y),
        .frame_start(frame_start),.frame_id(frame_id),.frame_done(frame_done),
        .frame_good(frame_good),.result_frame_id(result_id),.result_errors(errors),
        .source_ready(source_ready),.source_overflow(source_overflow),
        .source_fault(source_fault),.sink_clk(sink_clk),.sink_cancel(sink_cancel),
        .sink_fault(sink_fault),.sink_link_ready(sink_link_ready),
        .event_valid(event_valid),.event_ready(event_ready),.event_data(event_data)
    );
    always @(posedge pclk or negedge reset_n) begin
        if(!reset_n) tail=0;
        else begin
            if(!allow_fault && source_fault) $fatal(1,"event%0d unexpected source fault",CASE_ID);
            if(source_ready && (pixel_valid || frame_start || frame_done)) begin
                if(tail >= 32768) $fatal(1,"event scoreboard capacity");
                queue[tail]=expected_data; tail=tail+1;
            end
        end
    end
    always @(negedge sink_clk) begin
        random_state={random_state[30:0],random_state[31]^random_state[21]^
            random_state[1]^random_state[0]};
    end
    always @(posedge sink_clk or negedge reset_n) begin
        if(!reset_n) begin
            head=0;good_seen=0;bad_seen=0;combined_seen=0;frame_pixels=0;
            active=0;active_id=0;held=0;
        end else begin
            if(!allow_fault && sink_fault) $fatal(1,"event%0d unexpected sink fault",CASE_ID);
            if(held && !sink_fault && !sink_cancel &&
               (!event_valid || event_data !== held_data))
                $fatal(1,"event%0d stalled output changed",CASE_ID);
            held=event_valid && !event_ready;
            held_data=event_data;
            if(event_valid && event_ready) begin
                if(head >= tail || event_data !== queue[head])
                    $fatal(1,"event%0d lost/reordered/corrupt event at %0d/%0d",CASE_ID,head,tail);
                head=head+1;
                if(event_data[120]) begin
                    if(!active || event_data[79:48] !== active_id ||
                        event_data[31:16] !== frame_pixels%4 ||
                        event_data[47:32] !== frame_pixels/4 ||
                        event_data[15:8] !== tag ||
                        event_data[7:0] !== (frame_pixels/4)*17+frame_pixels%4)
                        $fatal(1,"event%0d sink pixel geometry/data/session mismatch",CASE_ID);
                    frame_pixels=frame_pixels+1;
                end
                // The same entry can close the old frame AND open the next.
                if(event_data[122]) begin
                    if(!active || event_data[111:80] !== active_id ||
                        event_data[121] !== (event_data[119:112] == 0))
                        $fatal(1,"event%0d sink frame result identity mismatch",CASE_ID);
                    if(event_data[121]) begin
                        if(frame_pixels != 12) $fatal(1,"event incomplete good frame");
                        good_seen=good_seen+1;
                    end else bad_seen=bad_seen+1;
                    active=0;
                end
                if(event_data[123]) begin
                    if(active) $fatal(1,"event overlapping frame");
                    active=1;active_id=event_data[79:48];frame_pixels=0;
                end
                if(event_data[123] && event_data[122]) combined_seen=combined_seen+1;
            end
        end
    end
    task drive;
        input blank, valid;
        input [7:0] value;
        begin
            @(negedge pclk);vsync=blank;href=valid;data=value;
            @(posedge pclk);#1;
        end
    endtask
    task boundary;
        begin drive(0,0,0);drive(1,0,0);drive(0,0,0);end
    endtask
    task line;
        input integer y;
        integer x;
        begin
            for(x=0;x<4;x=x+1) begin drive(0,1,tag);drive(0,1,y*17+x);end
            drive(0,0,0);
        end
    endtask
    task frame;
        begin line(0);line(1);line(2);boundary;end
    endtask
    task drain;
        begin
            repeat(15) @(negedge sink_clk);
            wait(head == tail && !event_valid);
            repeat(10) @(negedge sink_clk);
            if(good_seen != good_frames || bad_seen != bad_frames)
                $fatal(1,"event%0d verdict/statistics delivery mismatch",CASE_ID);
        end
    endtask
    task new_session;
        begin
            @(negedge sink_clk);reset_n=0;capture_enable=0;vsync=0;href=0;
            sink_cancel=0;ready_enable=1;
            repeat(10) @(negedge sink_clk);
            tag=tag+2;
            reset_n=1;
            wait(source_ready && sink_link_ready);
            @(negedge pclk);allow_fault=0;capture_enable=1;
            boundary;
        end
    endtask
    initial begin
        new_session;
        if(CASE_ID == 1) begin
            // Healthy rear continues while the front performs all fault/reset cases.
            while(!other_finished) frame;
            @(negedge pclk);capture_enable=0;
            repeat(5) @(negedge pclk);
            drain;
            if(good_seen < 600 || combined_seen < 600) $fatal(1,"rear insufficient isolation run");
            $display("PASS event_dvp_isolation");
        end else begin
            for(f=0;f<600;f=f+1) frame;
            @(negedge pclk);capture_enable=0;
            repeat(5) @(negedge pclk);
            drain;
            if(good_seen != 600 || bad_seen != 1 || combined_seen != 600)
                $fatal(1,"normal event coverage mismatch");
            $display("PASS event_dvp_wrap_backpressure");

            // Only one row before ordinary PCLK-domain capture revocation.
            @(negedge pclk);capture_enable=1;
            boundary;line(0);
            @(negedge pclk);capture_enable=0;
            repeat(5) @(negedge pclk);
            drain;
            if(good_seen != 600 || bad_seen != 2) $fatal(1,"half frame mispublished");
            $display("PASS event_dvp_abort");

            // A full FIFO cannot backpressure a real sensor: poison the session.
            allow_fault=1;ready_enable=0;
            @(negedge pclk);capture_enable=1;
            boundary;
            while(!source_fault) frame;
            wait(sink_fault);
            if(!source_overflow || source_ready || event_valid || sink_link_ready)
                $fatal(1,"overflow did not poison both ends");
            @(negedge sink_clk);ready_enable=1;
            repeat(50) @(negedge sink_clk);
            if(!sink_fault || source_ready || event_valid) $fatal(1,"overflow auto-resumed");
            $display("PASS event_dvp_overflow");

            new_session;
            frame;frame;
            @(negedge pclk);capture_enable=0;
            repeat(5) @(negedge pclk);
            drain;
            if(good_seen != 2 || bad_seen != 1) $fatal(1,"new session leaked old FIFO");
            @(negedge pclk);capture_enable=1;
            boundary;line(0);
            @(negedge pclk);clock_running=0;allow_fault=1;
            @(negedge sink_clk);sink_cancel=1;
            @(negedge sink_clk);
            if(!sink_fault || event_valid || sink_link_ready) $fatal(1,"stopped-PCLK cancel failed");
            sink_cancel=0;
            repeat(20) @(negedge sink_clk);
            if(!sink_fault || event_valid) $fatal(1,"cancel auto-resumed");
            // The one-edge cancel is gone. A restarted source must see its
            // latched fault without needing another sink cancel or reset.
            clock_running=1;
            repeat(4) @(negedge pclk);
            if(source_ready || event_valid || sink_link_ready)
                $fatal(1,"resumed PCLK did not receive latched sink fault");
            clock_running=0;
            $display("PASS event_dvp_stopped_cancel");

            @(negedge sink_clk);reset_n=0;capture_enable=0;href=0;vsync=0;
            repeat(10) @(negedge sink_clk);
            reset_n=1;
            repeat(20) @(negedge sink_clk);
            if(source_ready || sink_link_ready || sink_fault || event_valid)
                $fatal(1,"reset released a stopped source session");
            tag=tag+2;clock_running=1;
            wait(source_ready && sink_link_ready);
            @(negedge pclk);allow_fault=0;capture_enable=1;
            boundary;frame;frame;frame;
            @(negedge pclk);capture_enable=0;
            repeat(5) @(negedge pclk);
            drain;
            if(good_seen != 3 || bad_seen != 1) $fatal(1,"reset recovery mismatch");
            $display("PASS event_dvp_reset_recovery");
        end
        finished=1;
    end
endmodule

module event_raw_case (
    input wire sink_clk,
    output reg finished=0
);
    reg pclk=0, reset_n=0, clock_running=0;
    reg [123:0] payload=0;
    wire source_ready, source_fault, source_overflow, sink_fault, sink_link_ready;
    wire event_valid;
    wire [123:0] event_data;
    integer sent=0, received=0;
    reg [31:0] random_state=32'hde91ab43;
    reg [123:0] queue[0:4095];
    reg random_mode=0, sink_cancel=0, event_ready=1;
    always #4 if(clock_running) pclk=!pclk;
    camera_event_cdc dut (
        .reset_n(reset_n),.pclk(pclk),.pixel_valid(payload[120]),
        .pixel_data(payload[15:0]),.pixel_x(payload[31:16]),.pixel_y(payload[47:32]),
        .frame_start(payload[123]),.frame_id(payload[79:48]),
        .frame_done(payload[122]),.frame_good(payload[121]),
        .result_frame_id(payload[111:80]),.result_errors(payload[119:112]),
        .source_ready(source_ready),.source_fault(source_fault),
        .source_overflow(source_overflow),.sink_clk(sink_clk),
        .sink_cancel(sink_cancel),.sink_fault(sink_fault),.sink_link_ready(sink_link_ready),
        .event_valid(event_valid),.event_ready(event_ready),.event_data(event_data)
    );
    always @(posedge pclk) begin
        if(random_mode && source_ready && (payload[123] || payload[122] || payload[120])) begin
            queue[sent]=payload;sent=sent+1;
        end
    end
    always @(posedge sink_clk) begin
        if(random_mode && event_valid && event_ready) begin
            if(received >= sent || event_data !== queue[received])
                $fatal(1,"raw FIFO all-bit payload/order mismatch");
            received=received+1;
        end
    end
    integer n;
    reg [123:0] seen_high=0, seen_low=0;
    initial begin
        // Source running before sink local release is NOT permission to start.
        clock_running=1;
        repeat(6) @(negedge pclk);
        reset_n=1;payload=124'h9000000000000000000000000000000;
        wait(source_fault);
        payload=0;
        wait(sink_fault);
        if(source_overflow || event_valid || source_ready)
            $fatal(1,"early source event fault handling mismatch");
        $display("PASS event_early_source");
        @(negedge sink_clk);reset_n=0;
        repeat(10) @(negedge sink_clk);
        reset_n=1;
        wait(source_ready && sink_link_ready);
        @(negedge pclk);random_mode=1;
        for(n=0;n<4000;n=n+1) begin
            // Enough sink bandwidth, but irregular asynchronous transfer.
            @(negedge pclk);
            random_state={random_state[30:0],random_state[31]^random_state[21]^
                random_state[1]^random_state[0]};
            if(n%3 == 0) begin
                payload={random_state[3:0],random_state,~random_state,
                    {random_state[7:0],random_state[31:8]},random_state[23:0]};
                if (!(payload[123] || payload[122] || payload[120])) payload[120]=1;
                seen_high=seen_high | payload;
                seen_low=seen_low | ~payload;
            end
            else payload=0;
        end
        @(negedge pclk);payload=0;
        wait(received == sent);
        repeat(20) @(negedge sink_clk);
        if(source_fault || sink_fault || sent < 1300 || event_valid || !(&seen_high) || !(&seen_low))
            $fatal(1,"raw FIFO random payload/empty test coverage");
        $display("PASS event_raw_payload");
        finished=1;
    end
endmodule

module camera_event_cdc_tb;
    reg sink_clk=0;
    always #5 sink_clk=!sink_clk;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    wire [2:0] finished;
    event_dvp_case front (
        .sink_clk(sink_clk),.other_finished(1'b0),.finished(finished[0])
    );
    event_dvp_case #(.CASE_ID(1)) rear (
        .sink_clk(sink_clk),.other_finished(finished[0]),.finished(finished[1])
    );
    event_raw_case raw (.sink_clk(sink_clk),.finished(finished[2]));
    initial begin
        wait(&finished);
        $display("PASS camera_event_cdc_tb");
        $finish;
    end
    initial begin #5000000; $fatal(1,"camera_event_cdc_tb timeout");end
endmodule
