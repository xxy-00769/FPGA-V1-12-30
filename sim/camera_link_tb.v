`timescale 1ns/1ps
// Shared test driver/cases. Default keeps the S2.3d test-only wiring.
// USE_FRONTEND selects the production wrapper, never a board top.
module camera_link_channel #(
    parameter integer CAMERA_ID=0,
    parameter integer HALF_PERIOD=3500,
    parameter integer PCLK_PHASE=0,
    parameter integer FAULT=0,
    parameter USE_FRONTEND=0
) (
    input wire ctrl_clk, reset_n, power_ready, xclk_ready, init_start,
    input wire capture_request, monitor_request, clock_running, feed,
    output wire configured, failed, start_ready, startup_ready, init_busy,
    output wire sensor_reset_n, capture_enable, capture_stopped, pclk_reset_n,
    output wire healthy, pclk_timeout, frame_timeout,
    output wire [7:0] init_error,
    output wire [31:0] good_frames, bad_frames,
    output reg [31:0] aborts=0,
    output reg source_idle=1
);
    reg pclk=0;
    initial begin
        #PCLK_PHASE;
        forever begin #HALF_PERIOD; if (clock_running) pclk=!pclk; end
    end
    tri1 scl, sda;
    wire identified;
    wire [31:0] model_reads, model_writes;
    wire capture_allowed, monitor_enable;
    wire pixel_valid, frame_start, frame_done, frame_good;
    wire [15:0] pixel_data, pixel_x, pixel_y;
    wire [31:0] frame_id, result_frame_id;
    wire [7:0] result_errors;
    wire budget_error;
    reg [31:0] pclk_budget=128, frame_budget=3000;
    localparam ROTATE_180 = USE_FRONTEND && CAMERA_ID == 1;
    localparam VSYNC_ACTIVE_HIGH = !(USE_FRONTEND && CAMERA_ID == 1);
    reg vsync=VSYNC_ACTIVE_HIGH ? 0 : 1, href=0;
    reg [7:0] data=0;

    generate if (USE_FRONTEND) begin : production
        wire [2:0] startup_phase, init_phase, error_stage;
        wire [15:0] sensor_id, confirmation_id, last_register;
        wire [7:0] expected_value, observed_value, compare_mask;
        wire [3:0] last_nacks;
        wire last_timeout;
        camera_frontend #(
            .CLOCK_HZ(1000000), .SCCB_HZ(62500), .WAIT_TICKS(40),
            .ROTATE_180(ROTATE_180), .FRAME_WIDTH(4), .FRAME_HEIGHT(3),
            .VSYNC_ACTIVE_HIGH(VSYNC_ACTIVE_HIGH)
        ) dut (
            .ctrl_clk(ctrl_clk), .reset_n(reset_n),
            .power_ready(power_ready), .xclk_ready(xclk_ready),
            .init_start(init_start), .capture_request(capture_request),
            .monitor_request(monitor_request), .pclk_timeout_cycles(pclk_budget),
            .frame_timeout_cycles(frame_budget), .scl(scl), .sda(sda),
            .sensor_reset_n(sensor_reset_n), .startup_ready(startup_ready),
            .startup_phase(startup_phase), .start_ready(start_ready), .init_busy(init_busy),
            .identified(identified), .configured(configured), .failed(failed),
            .sensor_id(sensor_id), .confirmation_id(confirmation_id),
            .init_phase(init_phase), .error_stage(error_stage),
            .init_error(init_error), .last_register(last_register),
            .expected_value(expected_value), .observed_value(observed_value),
            .compare_mask(compare_mask), .last_nacks(last_nacks),
            .last_timeout(last_timeout),
            .capture_allowed(capture_allowed), .capture_stopped(capture_stopped),
            .monitor_active(monitor_enable), .budget_error(budget_error),
            .pclk_progress(), .frame_progress(), .pclk_seen(), .frame_seen(),
            .pclk_timeout(pclk_timeout), .frame_timeout(frame_timeout),
            .stream_healthy(healthy), .pclk_timeout_count(), .frame_timeout_count(),
            .pclk(pclk), .vsync(vsync), .href(href), .data(data),
            .pclk_reset_n(pclk_reset_n), .capture_enable(capture_enable),
            .pixel_valid(pixel_valid), .pixel_data(pixel_data),
            .pixel_x(pixel_x), .pixel_y(pixel_y), .frame_start(frame_start),
            .frame_id(frame_id), .frame_done(frame_done), .frame_good(frame_good),
            .result_frame_id(result_frame_id), .result_errors(result_errors),
            .good_frames(good_frames), .bad_frames(bad_frames)
        );
        always @(posedge ctrl_clk) begin
            #4;
            if (reset_n && capture_allowed &&
                (sensor_id !== 16'h5640 || confirmation_id !== 16'h5640 ||
                 startup_phase !== 4 || init_phase !== 5 || error_stage !== 0 ||
                 init_error !== 0 || last_register !== 16'h3008 ||
                 expected_value !== 8'h02 || observed_value !== 8'h3f ||
                 compare_mask !== 8'hc0 || last_nacks !== 0 || last_timeout !== 0))
                $fatal(1, "cam%0d frontend successful diagnostic passthrough mismatch", CAMERA_ID);
            if (reset_n && failed && init_error == 3 &&
                (sensor_id !== 16'h5641 || confirmation_id !== 16'h5641 ||
                 init_phase !== 6 || error_stage !== 1 ||
                 last_register !== 16'h300b || expected_value !== 8'h40 ||
                 observed_value !== 8'h41 || compare_mask !== 8'hff))
                $fatal(1, "cam%0d frontend failure diagnostic passthrough mismatch", CAMERA_ID);
        end
    end else begin : legacy
    assign capture_allowed = configured && startup_ready &&
        power_ready && xclk_ready && !failed;
    assign monitor_enable = monitor_request && capture_request && capture_allowed;
    camera_startup_ctrl #(.CLOCK_HZ(1000000)) startup (
        .clk(ctrl_clk), .reset_n(reset_n), .power_ready(power_ready),
        .xclk_ready(xclk_ready), .sensor_reset_n(sensor_reset_n),
        .startup_ready(startup_ready), .phase()
    );
    camera_ov5640_init #(
        .CLOCK_HZ(1000000), .SCCB_HZ(62500), .WAIT_TICKS(40)
    ) initializer (
        .clk(ctrl_clk), .reset_n(reset_n), .start(init_start),
        .startup_ready(startup_ready), .start_ready(start_ready),
        .scl(scl), .sda(sda), .busy(init_busy), .identified(identified),
        .configured(configured), .failed(failed), .sensor_id(), .confirmation_id(),
        .phase(), .error_stage(), .error_code(init_error), .last_register(),
        .expected_value(), .observed_value(), .compare_mask(),
        .last_nacks(), .last_timeout(),
        .runtime_request(1'b0), .runtime_bars(1'b0), .runtime_ready(), .runtime_done()
    );
    camera_capture_ctrl control (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n), .configured(capture_allowed),
        .capture_request(capture_request), .pclk(pclk),
        .pclk_reset_n(pclk_reset_n), .capture_enable(capture_enable),
        .capture_stopped(capture_stopped)
    );
    camera_dvp_rx #(.FRAME_WIDTH(4), .FRAME_HEIGHT(3)) receiver (
        .pclk(pclk), .reset_n(pclk_reset_n), .capture_enable(capture_enable),
        .vsync(vsync), .href(href), .data(data),
        .pixel_valid(pixel_valid), .pixel_data(pixel_data),
        .pixel_x(pixel_x), .pixel_y(pixel_y),
        .frame_start(frame_start), .frame_id(frame_id),
        .frame_done(frame_done), .frame_good(frame_good),
        .result_frame_id(result_frame_id), .result_errors(result_errors),
        .good_frames(good_frames), .bad_frames(bad_frames)
    );
    camera_stream_watchdog watchdog (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n), .monitor_enable(monitor_enable),
        .pclk_timeout_cycles(pclk_budget), .frame_timeout_cycles(frame_budget),
        .pclk(pclk), .frame_done(frame_done), .frame_good(frame_good),
        .budget_error(budget_error), .pclk_progress(), .frame_progress(),
        .pclk_seen(), .frame_seen(), .pclk_timeout(pclk_timeout),
        .frame_timeout(frame_timeout), .stream_healthy(healthy),
        .pclk_timeout_count(), .frame_timeout_count()
    );
    end endgenerate
    ov5640_sccb_model #(.FAULT(FAULT), .ROTATE_180(ROTATE_180)) sensor (
        .reset_n(sensor_reset_n), .scl(scl), .sda(sda),
        .read_count(model_reads), .write_count(model_writes)
    );
    always @(posedge ctrl_clk) begin
        #3;
        if (reset_n) begin
            if (capture_allowed !== (configured && startup_ready &&
                power_ready && xclk_ready && !failed) ||
                monitor_enable !== (monitor_request && capture_request && capture_allowed))
                $fatal(1, "cam%0d permission/monitor wiring mismatch", CAMERA_ID);
            if (configured && (!identified || failed || init_busy ||
                model_reads != 43 || model_writes != 257))
                $fatal(1, "cam%0d configured without full real SCCB sequence", CAMERA_ID);
            if (healthy && (!monitor_enable || !configured || failed || budget_error))
                $fatal(1, "cam%0d invalid linked healthy state", CAMERA_ID);
            if ((scl !== 0 && scl !== 1) || (sda !== 0 && sda !== 1))
                $fatal(1, "cam%0d SCCB contention", CAMERA_ID);
        end
    end

    function [15:0] sample_pixel;
        input integer row, column;
        reg [7:0] tag, value;
        begin
            tag=8'h80+CAMERA_ID; value=row*17+column;
            sample_pixel={tag,value};
        end
    endfunction
    integer pixels=0, next_id=0, current_id=0, starts=0, results=0;
    integer checked_good=0, checked_bad=0;
    reg sampled_enable;
    always @(posedge pclk or negedge pclk_reset_n) begin
        if (!pclk_reset_n) begin
            pixels=0; next_id=0; current_id=0; starts=0; results=0;
            checked_good=0; checked_bad=0; aborts=0;
        end else begin
            sampled_enable=capture_enable;
            #2;
            if (!sampled_enable && (pixel_valid || frame_start || (frame_done && frame_good)))
                $fatal(1, "cam%0d accepted disabled data", CAMERA_ID);
            if (pixel_valid) begin
                if (pixel_x !== pixels%4 || pixel_y !== pixels/4 ||
                    pixel_data !== sample_pixel(pixel_y,pixel_x) || frame_id !== current_id)
                    $fatal(1, "cam%0d linked pixel/data/coordinate/ID mismatch", CAMERA_ID);
                pixels=pixels+1;
            end
            if (frame_done) begin
                if (result_frame_id !== current_id || frame_good !== (result_errors == 0))
                    $fatal(1, "cam%0d linked frame result mismatch", CAMERA_ID);
                results=results+1;
                if (frame_good) begin
                    if (pixels != 12) $fatal(1, "cam%0d incomplete good frame", CAMERA_ID);
                    checked_good=checked_good+1;
                end else checked_bad=checked_bad+1;
                if (result_errors[4]) begin
                    if (sampled_enable || frame_start || frame_good)
                        $fatal(1, "cam%0d invalid abort semantics", CAMERA_ID);
                    aborts=aborts+1;
                end
            end
            if (frame_start) begin
                if (frame_id !== next_id)
                    $fatal(1, "cam%0d frame sequence mismatch", CAMERA_ID);
                current_id=next_id; next_id=next_id+1;
                starts=starts+1; pixels=0;
            end
            if (good_frames !== checked_good || bad_frames !== checked_bad)
                $fatal(1, "cam%0d lost linked statistics", CAMERA_ID);
        end
    end
    task drive;
        input blank, active;
        input [7:0] value;
        begin
            @(negedge pclk);
            vsync=VSYNC_ACTIVE_HIGH ? blank : !blank; href=active; data=value;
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
    task good_frame;
        begin line(0); line(1); line(2); boundary; end
    endtask
    task ignore_tail;
        integer old_starts, old_results, old_pixels;
        begin
            old_starts=starts; old_results=results; old_pixels=pixels;
            line(0);
            if (starts != old_starts || results != old_results || pixels != old_pixels)
                $fatal(1, "cam%0d accepted tail before new boundary", CAMERA_ID);
        end
    endtask
    initial begin
        forever begin
            source_idle=1;
            wait (feed && capture_enable);
            source_idle=0;
            boundary;
            while (feed && capture_enable) good_frame;
        end
    end
endmodule

module camera_link_case #(
    parameter integer CASE_ID=0,
    parameter USE_FRONTEND=0
) (
    input wire ctrl_clk,
    output reg finished=0
);
    reg [1:0] reset_n=0, power_ready=0, xclk_ready=0, init_start=0;
    reg [1:0] capture_request=3, monitor_request=3, clock_running=3, feed=0;
    wire [1:0] configured, failed, start_ready, startup_ready, init_busy;
    wire [1:0] sensor_reset_n, capture_enable, capture_stopped, pclk_reset_n;
    wire [1:0] healthy, pclk_timeout, frame_timeout, source_idle;
    wire [7:0] front_error, rear_error;
    wire [31:0] front_good, rear_good, front_bad, rear_bad, front_aborts, rear_aborts;
    integer saved_aborts, saved_good, saved_rear_good;
    time front_configured_at;
    reg check_front_continuous=0, check_rear_continuous=0;
    always @(posedge ctrl_clk) begin
        #5;
        if (check_front_continuous && (!healthy[0] || failed[0] || !configured[0]))
            $fatal(1, "rear fault interrupted healthy front during linked test");
        if (check_rear_continuous && (!healthy[1] || failed[1] || !configured[1]))
            $fatal(1, "front fault/reset interrupted healthy rear during linked test");
    end
    camera_link_channel #(.USE_FRONTEND(USE_FRONTEND)) front (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n[0]),
        .power_ready(power_ready[0]), .xclk_ready(xclk_ready[0]),
        .init_start(init_start[0]), .capture_request(capture_request[0]),
        .monitor_request(monitor_request[0]), .clock_running(clock_running[0]),
        .feed(feed[0]), .configured(configured[0]), .failed(failed[0]),
        .start_ready(start_ready[0]), .startup_ready(startup_ready[0]),
        .init_busy(init_busy[0]), .sensor_reset_n(sensor_reset_n[0]),
        .capture_enable(capture_enable[0]), .capture_stopped(capture_stopped[0]),
        .pclk_reset_n(pclk_reset_n[0]), .healthy(healthy[0]),
        .pclk_timeout(pclk_timeout[0]), .frame_timeout(frame_timeout[0]),
        .init_error(front_error), .good_frames(front_good), .bad_frames(front_bad),
        .aborts(front_aborts), .source_idle(source_idle[0])
    );
    camera_link_channel #(
        .CAMERA_ID(1), .HALF_PERIOD(5500), .PCLK_PHASE(137),
        .USE_FRONTEND(USE_FRONTEND),
        .FAULT(CASE_ID == 1 ? 1 : 0)
    ) rear (
        .ctrl_clk(ctrl_clk), .reset_n(reset_n[1]),
        .power_ready(power_ready[1]), .xclk_ready(xclk_ready[1]),
        .init_start(init_start[1]), .capture_request(capture_request[1]),
        .monitor_request(monitor_request[1]), .clock_running(clock_running[1]),
        .feed(feed[1]), .configured(configured[1]), .failed(failed[1]),
        .start_ready(start_ready[1]), .startup_ready(startup_ready[1]),
        .init_busy(init_busy[1]), .sensor_reset_n(sensor_reset_n[1]),
        .capture_enable(capture_enable[1]), .capture_stopped(capture_stopped[1]),
        .pclk_reset_n(pclk_reset_n[1]), .healthy(healthy[1]),
        .pclk_timeout(pclk_timeout[1]), .frame_timeout(frame_timeout[1]),
        .init_error(rear_error), .good_frames(rear_good), .bad_frames(rear_bad),
        .aborts(rear_aborts), .source_idle(source_idle[1])
    );
    task ctrl_wait;
        input integer cycles;
        begin repeat (cycles) @(negedge ctrl_clk); end
    endtask
    task issue_start;
        input integer camera;
        begin
            @(negedge ctrl_clk);
            if (!start_ready[camera]) $fatal(1, "link start handshake unavailable");
            init_start[camera]=1;
            @(negedge ctrl_clk); init_start[camera]=0;
            if (!init_busy[camera]) $fatal(1, "link start not accepted");
        end
    endtask
    initial begin
        #(CASE_ID*239);
        ctrl_wait(4); reset_n=3; power_ready=3; xclk_ready=1;
        init_start=3;
        ctrl_wait(1); init_start=0;
        ctrl_wait(8000);
        if (configured || init_busy || startup_ready || !sensor_reset_n[0] ||
            sensor_reset_n[1] || capture_enable)
            $fatal(1, "link premature start or independent prerequisites failed");
        xclk_ready=3;
        wait (startup_ready[0]); issue_start(0);
        wait (startup_ready[1]); issue_start(1);

        if (CASE_ID == 1) begin
            wait (failed[1]);
            ctrl_wait(20);
            if (rear_error != 3 || configured[1] || capture_enable[1] ||
                healthy[1] || rear_good || rear_bad || rear_aborts || failed[0])
                $fatal(1, "rear bad ID leaked into capture/other channel");
            wait (configured[0]);
            @(negedge ctrl_clk); feed[0]=1;
            wait (healthy[0]);
            check_front_continuous=1;
            saved_good=front_good;
            @(negedge ctrl_clk); init_start[1]=1;
            ctrl_wait(1000); init_start[1]=0;
            if (!healthy[0] || failed[0] || front_good <= saved_good ||
                !failed[1] || start_ready[1] || init_busy[1] ||
                capture_enable[1] || rear_good || rear_bad)
                $fatal(1, "rear terminal failure disturbed front");
            $display("PASS camera_link_failure_isolation");
        end else begin
            wait (configured[0]); front_configured_at=$time;
            if (configured[1]) $fatal(1, "staggered configuration not exercised");
            @(negedge ctrl_clk); feed[0]=1;
            wait (healthy[0]);
            if (configured[1]) $fatal(1, "front did not operate before rear ready");
            wait (configured[1]);
            if ($time <= front_configured_at) $fatal(1, "configuration times not independent");
            @(negedge ctrl_clk); feed[1]=1;
            wait (&healthy);
            check_rear_continuous=1;
            $display("PASS camera_link_staggered");

            if (USE_FRONTEND) begin
                @(negedge ctrl_clk); monitor_request[0]=0;
                ctrl_wait(5);
                if (healthy[0] || front.budget_error || !capture_enable[0])
                    $fatal(1, "monitor disable changed capture or retained health");
                front.pclk_budget=0;
                monitor_request[0]=1;
                saved_good=front_good;
                ctrl_wait(1000);
                if (!front.budget_error || healthy[0] || !capture_enable[0] ||
                    front_good <= saved_good || !healthy[1])
                    $fatal(1, "external zero budget not isolated from capture");
                monitor_request[0]=0; ctrl_wait(5);
                front.pclk_budget=128; front.frame_budget=0;
                monitor_request[0]=1; ctrl_wait(5);
                if (!front.budget_error || healthy[0] || !capture_enable[0])
                    $fatal(1, "external frame budget not wired");
                monitor_request[0]=0; ctrl_wait(5);
                front.frame_budget=3000;
                monitor_request[0]=1; wait (healthy[0]);
                $display("PASS camera_frontend_budgets");
            end

            @(negedge ctrl_clk); feed[0]=0;
            wait (source_idle[0]); front.line(0);
            saved_aborts=front_aborts; saved_good=front_good;
            @(negedge ctrl_clk); capture_request[0]=0;
            wait (capture_stopped[0]); ctrl_wait(5);
            if (front_aborts != saved_aborts+1 || front_good != saved_good ||
                !pclk_reset_n[0] || !healthy[1])
                $fatal(1, "linked half-frame disable lost abort/statistics/isolation");
            capture_request[0]=1;
            wait (capture_enable[0]); front.ignore_tail;
            @(negedge ctrl_clk); feed[0]=1;
            wait (healthy[0]);
            $display("PASS camera_link_revoke");

            @(negedge ctrl_clk); feed[0]=0;
            wait (source_idle[0]); front.line(0);
            @(negedge front.pclk); clock_running[0]=0;
            saved_aborts=front_aborts; saved_good=front_good;
            ctrl_wait(3500);
            if (!pclk_timeout[0] || !frame_timeout[0] || healthy[0] || !healthy[1])
                $fatal(1, "linked stopped PCLK not isolated/diagnosed");
            capture_request[0]=0; ctrl_wait(1); capture_request[0]=1;
            ctrl_wait(20);
            if (capture_stopped[0]) $fatal(1, "stop acknowledged without PCLK");
            clock_running[0]=1;
            wait (capture_stopped[0]); wait (capture_enable[0]);
            ctrl_wait(200);
            if (front_aborts != saved_aborts+1 || front_good != saved_good || healthy[0])
                $fatal(1, "clock restart lost abort or invented a new frame");
            front.ignore_tail;
            @(negedge ctrl_clk); feed[0]=1;
            wait (healthy[0]);
            $display("PASS camera_link_clock_restart");

            @(negedge ctrl_clk); feed[0]=0;
            wait (source_idle[0]); front.line(0);
            saved_aborts=front_aborts;
            @(negedge ctrl_clk); xclk_ready[0]=0;
            #1;
            if (USE_FRONTEND && (!configured[0] || front.capture_allowed || front.monitor_enable))
                $fatal(1, "XCLK declaration did not directly revoke ctrl permission");
            wait (failed[0]); wait (capture_stopped[0]); ctrl_wait(5);
            if (front_error != 5 || configured[0] || sensor_reset_n[0] ||
                healthy[0] || front_aborts != saved_aborts+1 || !healthy[1])
                $fatal(1, "startup loss did not revoke linked camera safely");
            xclk_ready[0]=1;
            wait (startup_ready[0]);
            @(negedge ctrl_clk); init_start[0]=1;
            ctrl_wait(10); init_start[0]=0;
            if (!failed[0] || start_ready[0] || init_busy[0] || configured[0] || !healthy[1])
                $fatal(1, "startup restoration bypassed sticky failure/reset contract");
            $display("PASS camera_link_startup_loss");

            saved_rear_good=rear_good;
            @(negedge front.pclk); clock_running[0]=0;
            @(negedge ctrl_clk); #17; reset_n[0]=0;
            #5;
            if (pclk_reset_n[0] || capture_enable[0] || front_good || front_bad ||
                front_aborts || failed[0] || healthy[0])
                $fatal(1, "linked hard reset failed with stopped PCLK");
            ctrl_wait(5); reset_n[0]=1;
            wait (startup_ready[0]); issue_start(0);
            wait (configured[0]); ctrl_wait(3500);
            if (pclk_reset_n[0] || capture_enable[0] || front_good ||
                !pclk_timeout[0] || !frame_timeout[0] || !healthy[1] ||
                rear_good <= saved_rear_good || failed[1])
                $fatal(1, "SCCB/reset/other-channel independence with no PCLK failed");
            clock_running[0]=1;
            wait (capture_enable[0]);
            @(negedge ctrl_clk); feed[0]=1;
            wait (&healthy);
            if (front_aborts || front_bad || front_good == 0)
                $fatal(1, "hard reset recovery did not start fresh valid frames");
            $display("PASS camera_link_reset_recovery");
            if (USE_FRONTEND) begin
                @(negedge ctrl_clk); feed[0]=0;
                wait (source_idle[0]); front.line(0);
                saved_aborts=front_aborts; saved_good=front_good;
                @(negedge ctrl_clk); power_ready[0]=0;
                #1;
                if (!configured[0] || front.capture_allowed || front.monitor_enable)
                    $fatal(1, "power declaration did not directly revoke ctrl permission");
                wait (failed[0]); wait (capture_stopped[0]); ctrl_wait(5);
                if (front_error != 5 || configured[0] || sensor_reset_n[0] ||
                    healthy[0] || front_aborts != saved_aborts+1 ||
                    front_good != saved_good || !healthy[1])
                    $fatal(1, "power loss did not preserve abort/isolation");
                power_ready[0]=1; wait (startup_ready[0]);
                ctrl_wait(10);
                if (!failed[0] || configured[0] || start_ready[0] || init_busy[0])
                    $fatal(1, "frontend automatically retried after power restoration");
                $display("PASS camera_frontend_power_loss");
            end
        end
        @(negedge ctrl_clk);
        check_front_continuous=0; check_rear_continuous=0;
        $display("LINK_COUNTS case=%0d front_good=%0d rear_good=%0d front_bad=%0d rear_bad=%0d",
            CASE_ID, front_good, rear_good, front_bad, rear_bad);
        feed=0; monitor_request=0;
        $display("PASS camera_link_case_%0d", CASE_ID);
        finished=1;
    end
endmodule

module camera_link_tb;
    reg ctrl_clk=0;
    always #500 ctrl_clk=!ctrl_clk;
    wire [1:0] finished;
    camera_link_case normal (.ctrl_clk(ctrl_clk), .finished(finished[0]));
    camera_link_case #(.CASE_ID(1)) rear_id_failure (
        .ctrl_clk(ctrl_clk), .finished(finished[1])
    );
    initial begin
        wait (&finished);
        $display("PASS camera_link_tb");
        $finish;
    end
    initial begin
        #2000000000;
        $fatal(1, "camera_link_tb timeout");
    end
endmodule
