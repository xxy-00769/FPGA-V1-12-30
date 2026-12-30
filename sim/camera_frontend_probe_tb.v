`timescale 1ns/1ps
// Read every live bank within a single clock-stable testbench interval.
// Reconstructing the views here is NOT a synthesizable CDC or stream consumer.
module camera_probe_case #(
    parameter integer CASE_ID=0,
    parameter OFFICE_WB=0, LIMIT_GAIN=0
) (
    input wire ctrl_clk,
    input wire both_streams_ready,
    input wire front_finished,
    output reg stream_ready=0,
    output reg finished=0
);
    reg reset_n=0, power_ready=0, xclk_ready=0, init_start=0;
    reg capture_request=1, monitor_request=1, clock_running=1, feed=0;
    reg [31:0] pclk_budget=128, frame_budget=3000;
    reg pclk=0;
    localparam HALF_PERIOD = CASE_ID == 0 ? 3500 : 5500;
    localparam ACTIVE_HIGH = CASE_ID == 0;
    localparam HREF_ACTIVE_HIGH = CASE_ID == 0;
    localparam EXPECTED_READS = 43 + (OFFICE_WB ? 7 : 0) + (LIMIT_GAIN ? 2 : 0);
    localparam EXPECTED_WRITES = 257 + (OFFICE_WB ? 10 : 0);
    reg vsync=ACTIVE_HIGH ? 0 : 1, href=!HREF_ACTIVE_HIGH;
    reg [7:0] data=0;
    reg [2:0] ctrl_select=0, pixel_select=0;
    wire [31:0] ctrl_word, pixel_word;
    wire sensor_reset_n;
    tri1 scl, sda;
    wire [31:0] model_reads, model_writes;
    reg [31:0] c[0:7], p[0:7];
    reg sampled_enable;
    integer n, k;
    integer pixels=0, next_id=0, current_id=0, good=0, bad=0, aborts=0;
    integer saved_good, saved_aborts;
    reg source_idle=1, saw_busy=0, saw_pclk_progress=0, saw_frame_progress=0;
    reg check_healthy=0;

    initial begin
        #(CASE_ID*137);
        forever begin #HALF_PERIOD; if (clock_running) pclk=!pclk; end
    end
    camera_frontend_probe #(
        .CLOCK_HZ(1000000), .SCCB_HZ(62500), .WAIT_TICKS(40),
        .ROTATE_180(CASE_ID == 1), .FRAME_WIDTH(4), .FRAME_HEIGHT(3),
        .VSYNC_ACTIVE_HIGH(ACTIVE_HIGH), .HREF_ACTIVE_HIGH(HREF_ACTIVE_HIGH),
        .OFFICE_WB(OFFICE_WB), .LIMIT_GAIN(LIMIT_GAIN)
    ) dut (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n),
        .power_ready(power_ready), .xclk_ready(xclk_ready),
        .init_start(init_start), .capture_request(capture_request),
        .monitor_request(monitor_request), .pclk_timeout_cycles(pclk_budget),
        .frame_timeout_cycles(frame_budget), .scl(scl), .sda(sda),
        .sensor_reset_n(sensor_reset_n), .ctrl_word_select(ctrl_select),
        .ctrl_word(ctrl_word), .pclk(pclk), .vsync(vsync), .href(href),
        .data(data), .pixel_word_select(pixel_select), .pixel_word(pixel_word)
    );
    ov5640_sccb_model #(
        .ROTATE_180(CASE_ID == 1), .OFFICE_WB(OFFICE_WB), .LIMIT_GAIN(LIMIT_GAIN)
    ) sensor (
        .reset_n(sensor_reset_n), .scl(scl), .sda(sda),
        .read_count(model_reads), .write_count(model_writes)
    );

    // Separate scan loops only observe their own domains, after RTL NBA updates.
    always @(posedge ctrl_clk or negedge reset_n) begin
        #1;
        for (n=0;n<8;n=n+1) begin
            ctrl_select=n; #0.01; c[n]=ctrl_word;
        end
        ctrl_select=0;
        if (c[7] !== 0 || c[0][31:18] !== 0 || c[2][31:22] !== 0 ||
            c[3][31:16] !== 0 || c[4][31:24] !== 0)
            $fatal(1, "probe%0d ctrl reserved bits/bank mismatch", CASE_ID);
        if (reset_n) begin
            if (c[0][17] !== sensor_reset_n)
                $fatal(1, "probe%0d RESETB observation mismatch", CASE_ID);
            if (c[0][6] && (!c[0][3] || c[0][5] || c[0][2] ||
                model_reads !== EXPECTED_READS || model_writes !== EXPECTED_WRITES ||
                c[1] !== 32'h56405640 || c[3] !== 16'h3008 ||
                c[4] !== 32'h00c03f02))
                $fatal(1, "probe%0d successful initialization banks mismatch", CASE_ID);
            if (c[0][6] && c[2] !== ((5 << 11) | (4 << 8)))
                $fatal(1, "probe%0d successful phase/error bank mismatch", CASE_ID);
            if (c[0][5] && (c[0][4] || c[2][7:0] != 5 ||
                c[2][13:11] != 6 || c[2][16:14] != 5))
                $fatal(1, "probe%0d startup-loss diagnostics mismatch", CASE_ID);
            if (check_healthy && (!c[0][16] || !c[0][4] || c[0][5]))
                $fatal(1, "probe%0d other-channel fault disturbed healthy stream", CASE_ID);
            if (c[0][2]) saw_busy=1;
            if (c[0][10]) saw_pclk_progress=1;
            if (c[0][11]) saw_frame_progress=1;
        end
    end
    function [15:0] sample_pixel;
        input integer row, column;
        reg [7:0] tag, value;
        begin tag=8'h90+CASE_ID; value=row*17+column; sample_pixel={tag,value}; end
    endfunction
    always @(posedge pclk or negedge reset_n) begin
        sampled_enable=p[0][1];
        #1;
        for (k=0;k<8;k=k+1) begin
            pixel_select=k; #0.01; p[k]=pixel_word;
        end
        pixel_select=0;
        if (p[7] !== 0 || p[0][31:14] !== 0 || p[1][31:16] !== 0)
            $fatal(1, "probe%0d pixel reserved bits/bank mismatch", CASE_ID);
        if (!reset_n || !p[0][0]) begin
            pixels=0; next_id=0; current_id=0; good=0; bad=0; aborts=0;
            if (p[0] !== 0 || p[1] !== 0 || p[2] !== 0 ||
                p[3] !== 0 || p[4] !== 0 || p[5] !== 0 || p[6] !== 0)
                $fatal(1, "probe%0d pixel reset banks did not clear", CASE_ID);
        end else begin
            if (!sampled_enable && (p[0][2] || p[0][3] || (p[0][4] && p[0][5])))
                $fatal(1, "probe%0d accepted disabled pixels/verdict", CASE_ID);
            if (p[0][2]) begin
                if (p[2][15:0] !== pixels%4 || p[2][31:16] !== pixels/4 ||
                    p[1][15:0] !== sample_pixel(pixels/4,pixels%4) ||
                    p[3] !== current_id)
                    $fatal(1, "probe%0d pixel/coordinate/frame bank mismatch", CASE_ID);
                pixels=pixels+1;
            end
            if (p[0][4]) begin
                if (p[4] !== current_id || p[0][5] !== (p[0][13:6] == 0))
                    $fatal(1, "probe%0d result banks mismatch", CASE_ID);
                if (p[0][5]) begin
                    if (pixels != 12) $fatal(1, "probe%0d incomplete good frame", CASE_ID);
                    good=good+1;
                end else bad=bad+1;
                if (p[0][10]) aborts=aborts+1;
            end
            if (p[0][3]) begin
                if (p[3] !== next_id) $fatal(1, "probe%0d frame ID sequence", CASE_ID);
                current_id=next_id; next_id=next_id+1; pixels=0;
            end
            if (p[5] !== good || p[6] !== bad)
                $fatal(1, "probe%0d statistics banks mismatch", CASE_ID);
        end
    end
    task drive;
        input blank, active;
        input [7:0] value;
        begin
            @(negedge pclk); vsync=ACTIVE_HIGH ? blank : !blank;
            href=HREF_ACTIVE_HIGH ? active : !active; data=value;
            @(posedge pclk); #4;
        end
    endtask
    task boundary;
        begin drive(0,0,0); drive(1,0,0); drive(0,0,0); end
    endtask
    task line;
        input integer row;
        integer x;
        reg [15:0] value;
        begin
            for (x=0;x<4;x=x+1) begin
                value=sample_pixel(row,x);
                drive(0,1,value[15:8]); drive(0,1,value[7:0]);
            end
            drive(0,0,0);
        end
    endtask
    initial begin
        forever begin
            source_idle=1;
            wait (feed && p[0][1]); source_idle=0;
            boundary;
            while (feed && p[0][1]) begin line(0); line(1); line(2); boundary; end
        end
    end
    task ctrl_wait;
        input integer cycles;
        begin repeat(cycles) @(negedge ctrl_clk); end
    endtask
    task start_stream;
        begin
            wait (c[0][1]); @(negedge ctrl_clk); init_start=1;
            ctrl_wait(1); init_start=0;
            wait (c[0][4]); @(negedge ctrl_clk); feed=1;
            wait (c[0][16]);
            // c[0] is scanned first; wait until the remaining banks settle.
            @(negedge ctrl_clk);
            if (!saw_busy || !saw_pclk_progress || !saw_frame_progress ||
                c[0][13:12] !== 2'b11 || c[5] || c[6] || good == 0)
                $fatal(1, "probe%0d normal control observation coverage", CASE_ID);
        end
    endtask
    initial begin
        ctrl_wait(4+CASE_ID*8000);
        reset_n=1; power_ready=1; xclk_ready=1;
        start_stream;
        if (OFFICE_WB || LIMIT_GAIN)
            $display("PASS camera_probe_iq_%0d wb=%0d limit=%0d writes=%0d reads=%0d",
                CASE_ID, OFFICE_WB, LIMIT_GAIN, model_writes, model_reads);
        else
            $display("PASS camera_probe_configured_%0d", CASE_ID);
        if (CASE_ID == 1) check_healthy=1;
        stream_ready=1;
        wait (both_streams_ready);
        if (CASE_ID == 1) begin
            // Keep the rear running while the front exercises every fault below.
            saved_good=good;
            wait (front_finished);
            if (good <= saved_good) $fatal(1, "probe rear made no progress during front faults");
            check_healthy=0;
        end else begin
            @(negedge ctrl_clk); feed=0;
            wait (source_idle); line(0);
            @(negedge pclk); clock_running=0;
            saved_good=good; saved_aborts=aborts;
            ctrl_wait(3500);
            if (!c[0][14] || !c[0][15] || c[0][16] || c[5] !== 1 || c[6] !== 1)
                $fatal(1, "probe independent-clock timeout banks mismatch");
            capture_request=0; ctrl_wait(1); capture_request=1;
            clock_running=1;
            wait (aborts == saved_aborts+1);
            wait (p[0][1]); ctrl_wait(100);
            if (good != saved_good || c[0][16]) $fatal(1, "probe restart invented good frame");
            @(negedge ctrl_clk); feed=1; wait (c[0][16]);
            $display("PASS camera_probe_clock_restart");

            @(negedge ctrl_clk); monitor_request=0;
            ctrl_wait(5); pclk_budget=0; monitor_request=1;
            ctrl_wait(5);
            if (!c[0][9] || c[0][16] || !p[0][1] || c[5] !== 1 || c[6] !== 1)
                $fatal(1, "probe invalid budget/status/count mapping");
            monitor_request=0; ctrl_wait(5); pclk_budget=128;
            monitor_request=1; wait (c[0][16]);
            $display("PASS camera_probe_budget");

            @(negedge ctrl_clk); feed=0;
            wait (source_idle); line(0);
            saved_aborts=aborts;
            @(negedge ctrl_clk); xclk_ready=0;
            #0.1;
            if (ctrl_word[6] || ctrl_word[8] || !ctrl_word[4])
                $fatal(1, "probe live permission not revoked before next ctrl edge");
            wait (c[0][5]); wait (c[0][7]); ctrl_wait(5);
            if (sensor_reset_n || p[0][1] || aborts != saved_aborts+1)
                $fatal(1, "probe loss/abort/stopped observation mismatch");
            xclk_ready=1; ctrl_wait(27000);
            if (!c[0][5] || c[0][1] || c[0][4] || c[0][16])
                $fatal(1, "probe bypassed sticky failure");
            $display("PASS camera_probe_startup_loss");

            @(negedge pclk); clock_running=0;
            @(negedge ctrl_clk); reset_n=0;
            #5;
            if (sensor_reset_n || c[0] || c[1] || c[2] || c[3] || c[4] || c[5] || c[6] ||
                p[0] || p[1] || p[2] || p[3] || p[4] || p[5] || p[6])
                $fatal(1, "probe asynchronous common-reset observations did not clear");
            ctrl_wait(5); reset_n=1;
            ctrl_wait(100);
            if (p[0] || p[5] || p[6]) $fatal(1, "probe released stopped pixel clock");
            clock_running=1;
            $display("PASS camera_probe_reset");
            if (OFFICE_WB || LIMIT_GAIN) begin
                saw_busy=0; saw_pclk_progress=0; saw_frame_progress=0;
                start_stream;
                $display("PASS camera_probe_iq_recovery writes=%0d reads=%0d", model_writes, model_reads);
            end
        end
        @(negedge ctrl_clk); feed=0; monitor_request=0;
        $display("PASS camera_probe_case_%0d", CASE_ID);
        finished=1;
    end
endmodule

module camera_frontend_probe_tb;
    reg ctrl_clk=0;
    always #500 ctrl_clk=!ctrl_clk;
    wire [1:0] finished;
    wire [1:0] stream_ready;
    wire [1:0] iq_finished, iq_ready;
    camera_probe_case front (
        .ctrl_clk(ctrl_clk), .both_streams_ready(&stream_ready),
        .front_finished(1'b0),
        .stream_ready(stream_ready[0]), .finished(finished[0])
    );
    camera_probe_case #(.CASE_ID(1)) rear (
        .ctrl_clk(ctrl_clk), .both_streams_ready(&stream_ready),
        .front_finished(finished[0]),
        .stream_ready(stream_ready[1]), .finished(finished[1])
    );
    camera_probe_case #(.OFFICE_WB(1)) office_front (
        .ctrl_clk(ctrl_clk), .both_streams_ready(&iq_ready),
        .front_finished(1'b0),
        .stream_ready(iq_ready[0]), .finished(iq_finished[0])
    );
    camera_probe_case #(.CASE_ID(1), .LIMIT_GAIN(1)) limited_rear (
        .ctrl_clk(ctrl_clk), .both_streams_ready(&iq_ready),
        .front_finished(iq_finished[0]),
        .stream_ready(iq_ready[1]), .finished(iq_finished[1])
    );
    initial begin
        wait (&finished && &iq_finished);
        $display("PASS camera_frontend_probe_tb");
        $finish;
    end
    initial begin
        #1200000000;
        $fatal(1, "camera_frontend_probe_tb timeout");
    end
endmodule
