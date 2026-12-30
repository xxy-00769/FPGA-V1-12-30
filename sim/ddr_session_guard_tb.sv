`timescale 1ns/1ps

module ddr_session_guard_tb;
    localparam integer HOLD = 4, TIMEOUT = 18;
    localparam [2:0] RESTART = 1, PHY_LOST = 2, CLOCK_STOPPED = 3, CLIENT_FAULT = 4;
    reg sys_clk = 0, sys_reset_n = 1, ddr_clk = 0, ddr_run = 1;
    reg pll_lock = 0, init_done = 0, fault_ddr = 0, restart_sys = 0;
    reg clear_req_ready = 0, clear_rsp_valid = 0, clear_rsp_cleared = 0;
    reg [31:0] clear_rsp_ticket = 0;
    wire controller_reset_n, session_reset_n, clear_req_valid, clear_rsp_rejected;
    wire [31:0] clear_req_ticket;
    wire [2:0] last_loss;
    wire disabled_ctrl_n, disabled_session_n, disabled_req;
    reg allow_open = 0;
    integer ddr_edges = 0;

    always #5 sys_clk = !sys_clk;
    always #3 if (ddr_run) ddr_clk = !ddr_clk;
    always @(posedge ddr_clk) ddr_edges = ddr_edges + 1;
    always @(posedge session_reset_n)
        if (!allow_open) $fatal(1, "session opened without an eligible proof");
    always @(negedge sys_clk)
        if (sys_reset_n && {disabled_ctrl_n, disabled_session_n, disabled_req} !== 3'b000)
            $fatal(1, "unset timing budgets did not leave the clients closed");

    ddr_session_guard #(.RESET_HOLD_CYCLES(HOLD), .CLOCK_TIMEOUT_CYCLES(TIMEOUT)) dut (
        .sys_clk(sys_clk), .sys_reset_n(sys_reset_n), .ddr_clk(ddr_clk),
        .pll_lock(pll_lock), .init_done(init_done), .fault_ddr(fault_ddr),
        .restart_sys(restart_sys), .source_lost_sys(1'b0), .controller_reset_n(controller_reset_n),
        .session_reset_n(session_reset_n), .transport_ready_sys(), .clear_req_valid(clear_req_valid),
        .clear_req_ready(clear_req_ready), .clear_req_ticket(clear_req_ticket),
        .clear_rsp_valid(clear_rsp_valid), .clear_rsp_cleared(clear_rsp_cleared),
        .clear_rsp_ticket(clear_rsp_ticket), .clear_rsp_rejected(clear_rsp_rejected),
        .last_loss(last_loss)
    );
    ddr_session_guard unparameterized (
        .sys_clk(sys_clk), .sys_reset_n(sys_reset_n), .ddr_clk(ddr_clk),
        .pll_lock(pll_lock), .init_done(init_done), .fault_ddr(fault_ddr),
        .restart_sys(restart_sys), .source_lost_sys(1'b0), .controller_reset_n(disabled_ctrl_n),
        .session_reset_n(disabled_session_n), .transport_ready_sys(), .clear_req_valid(disabled_req),
        .clear_req_ready(clear_req_ready), .clear_req_ticket(),
        .clear_rsp_valid(clear_rsp_valid), .clear_rsp_cleared(clear_rsp_cleared),
        .clear_rsp_ticket(clear_rsp_ticket), .clear_rsp_rejected(), .last_loss()
    );

    task automatic sys_step;
        @(posedge sys_clk);
        #1;
    endtask

    task automatic assert_held(input integer cycles, input [31:0] ticket);
        repeat (cycles) begin
            sys_step();
            if ({controller_reset_n, session_reset_n, clear_req_valid} !== 3'b000 ||
                clear_req_ticket !== ticket)
                $fatal(1, "reset restarted before the boot prerequisite cleared: ticket %0d", ticket);
        end
    endtask

    task automatic calibrate(input [31:0] ticket);
        integer cycles;
        @(negedge sys_clk);
        init_done = 0;
        pll_lock = 0;
        for (cycles = 0; cycles < HOLD + 8 && controller_reset_n !== 1'b1;
             cycles = cycles + 1) sys_step();
        if (controller_reset_n !== 1'b1 || clear_req_ticket !== ticket)
            $fatal(1, "controller did not begin fresh ticket %0d", ticket);

        repeat (4) sys_step();
        if ({session_reset_n, clear_req_valid} !== 2'b00)
            $fatal(1, "request before PHY lock and calibration");
        @(negedge sys_clk);
        pll_lock = 1;
        repeat (4) sys_step();
        if ({session_reset_n, clear_req_valid} !== 2'b00)
            $fatal(1, "lock alone triggered the request");

        @(negedge sys_clk);
        init_done = 1;
        for (cycles = 0; cycles < TIMEOUT + 8 && clear_req_valid !== 1'b1;
             cycles = cycles + 1) sys_step();
        if (clear_req_valid !== 1'b1 || session_reset_n !== 1'b0)
            $fatal(1, "recalibration did not reach a closed proof request");
    endtask

    task automatic accept_request;
        @(negedge sys_clk);
        if (clear_req_valid !== 1'b1) $fatal(1, "proof request missing");
        clear_req_ready = 1;
        sys_step();
        if ({clear_req_valid, session_reset_n} !== 2'b00)
            $fatal(1, "request acceptance alone changed session readiness");
        @(negedge sys_clk);
        clear_req_ready = 0;
    endtask

    // A scripted provider tests the handshake only, not whether HMIC flushes.
    task automatic proof(input [31:0] ticket, input cleared, input ready,
                         input eligible, input expected_live);
        @(negedge sys_clk);
        clear_req_ready = ready;
        clear_rsp_ticket = ticket;
        clear_rsp_cleared = cleared;
        clear_rsp_valid = 1;
        allow_open = eligible;
        #1;
        if (clear_rsp_rejected !== !eligible)
            $fatal(1, "wrong proof verdict for ticket %0d; cleared=%0b ready=%0b",
                ticket, cleared, ready);
        sys_step();
        if (session_reset_n !== expected_live)
            $fatal(1, "wrong session readiness after proof for ticket %0d", ticket);
        @(negedge sys_clk);
        clear_req_ready = 0;
        clear_rsp_valid = 0;
        allow_open = 0;
    endtask

    task automatic await_revoke(input [2:0] reason);
        integer cycles;
        for (cycles = 0; cycles < TIMEOUT + 4 && controller_reset_n !== 1'b0;
             cycles = cycles + 1) sys_step();
        if ({controller_reset_n, session_reset_n, clear_req_valid} !== 3'b000 ||
            last_loss !== reason)
            $fatal(1, "expected loss %0d, actual %0d at cycle %0d", reason, last_loss, cycles);
    endtask

    integer stopped_at;
    initial begin
        #1 sys_reset_n = 0;
        repeat (3) sys_step();
        @(negedge sys_clk);
        sys_reset_n = 1;
        assert_held(HOLD - 1, 0);
        calibrate(1);

        repeat (5) begin
            sys_step();
            if (clear_req_valid !== 1'b1 || clear_req_ticket !== 32'd1 ||
                session_reset_n !== 1'b0)
                $fatal(1, "proof request changed during backpressure");
        end
        proof(1, 1, 0, 0, 0); // Before request is accepted.
        proof(1, 1, 1, 0, 0); // On the request-acceptance edge.
        proof(2, 1, 0, 0, 0);
        proof(1, 0, 0, 0, 0);
        repeat (4) sys_step();
        if (session_reset_n !== 1'b0) $fatal(1, "no proof opened the session");
        proof(1, 1, 0, 1, 1);
        proof(1, 1, 0, 0, 1); // Duplicate must be rejected.
        $display("PASS ddr_session_guard_transaction");

        // This complete drop and recovery lie between two sys sampling edges.
        @(negedge sys_clk);
        #1 pll_lock = 0;
        #1;
        if (session_reset_n !== 1'b0 || controller_reset_n !== 1'b1)
            $fatal(1, "sub-cycle lock loss did not asynchronously revoke clients");
        pll_lock = 1;
        #1;
        if (session_reset_n !== 1'b0)
            $fatal(1, "restored raw lock immediately reopened clients");
        await_revoke(PHY_LOST);
        assert_held(HOLD + 5, 1); // init_done remains high despite controller reset.
        calibrate(2);
        accept_request();
        proof(1, 1, 0, 0, 0);
        proof(2, 1, 0, 1, 1);
        $display("PASS ddr_session_guard_loss_and_stale_calibration");

        @(negedge ddr_clk);
        ddr_run = 0;
        stopped_at = ddr_edges;
        await_revoke(CLOCK_STOPPED);
        if (!pll_lock || !init_done || ddr_edges != stopped_at)
            $fatal(1, "clock-stop test changed PHY readiness or did not stop DDR edges");
        assert_held(HOLD + 5, 2);
        ddr_run = 1;
        calibrate(3);
        accept_request();
        proof(2, 1, 0, 0, 0);
        proof(3, 1, 0, 1, 1);
        $display("PASS ddr_session_guard_stopped_clock");

        @(negedge ddr_clk);
        fault_ddr = 1; // The shared client fault stays asserted until observed.
        await_revoke(CLIENT_FAULT);
        @(negedge sys_clk);
        init_done = 0;
        assert_held(HOLD + 5, 3); // Low init status alone cannot clear the live fault.
        @(negedge ddr_clk);
        fault_ddr = 0;
        calibrate(4);
        accept_request();
        proof(4, 1, 0, 1, 1);
        $display("PASS ddr_session_guard_shared_fault");

        @(negedge sys_clk);
        restart_sys = 1;
        await_revoke(RESTART);
        @(negedge sys_clk);
        init_done = 0;
        assert_held(HOLD + 5, 4);
        @(negedge sys_clk);
        restart_sys = 0;
        calibrate(5);
        accept_request();
        proof(4, 1, 0, 0, 0);
        proof(5, 1, 0, 1, 1);
        $display("PASS ddr_session_guard_restart");

        @(negedge sys_clk);
        restart_sys = 1;
        await_revoke(RESTART);
        @(negedge sys_clk);
        restart_sys = 0;
        calibrate(6);
        accept_request();
        #1 pll_lock = 0;
        #1 clear_rsp_ticket = 6;
        clear_rsp_valid = 1;
        clear_rsp_cleared = 1;
        #1;
        if (clear_rsp_rejected !== 1'b1)
            $fatal(1, "same-ticket proof accepted while raw PHY readiness was lost");
        pll_lock = 1;
        sys_step();
        if (session_reset_n) $fatal(1, "PHY loss and proof race opened the session");
        @(negedge sys_clk);
        clear_rsp_valid = 0;
        await_revoke(PHY_LOST);
        $display("PASS ddr_session_guard_proof_during_raw_loss");

        $display("PASS ddr_session_guard_tb");
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "session guard test timed out");
    end
endmodule
