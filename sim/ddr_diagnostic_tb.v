`timescale 1ns/1ps
module ddr_diagnostic_tb;
    reg sys_clk=0, ddr_clk=0, run_ddr=1;
    always #10 sys_clk=~sys_clk;
    always #3.5 ddr_clk=run_ddr && !ddr_clk;
    reg reset_n=0, pll_lock=0, init_done=0;
    wire lock_sys, calibrated_sys, clock_alive_sys, passed_sys;
    wire [2:0] error_sys;
    wire [31:0] sweeps_passed;
    wire [4:0] bad_beats;
    wire [27:0] first_bad_addr;
    wire [255:0] first_expected, first_actual;
    wire [27:0] axi_awaddr, axi_araddr;
    wire [3:0] axi_awlen, axi_awuser_id, axi_arlen, axi_aruser_id;
    wire axi_awvalid, axi_arvalid;
    wire [255:0] axi_wdata;
    wire [31:0] axi_wstrb;
    wire axi_awready, axi_arready, axi_wready, axi_wusero_last;
    wire [3:0] axi_wusero_id, axi_rid;
    wire [255:0] axi_rdata;
    wire axi_rlast, axi_rvalid;

    ddr_diagnostic #(.CAL_CYCLES(24), .CLOCK_CYCLES(16), .PROGRESS_CYCLES(80))
        dut (.*);

    // Only a scripted user-port responder. The PHY and memory are not modeled.
    reg stall=0, corrupt=0, bad_id=0, ignore_mask=0, alias_bank=0;
    reg [255:0] saved [0:127];
    integer writes=0, reads=0, beat=0, lane, cycles=0;
    reg writing=0, reading=0;
    reg [3:0] burst_id=0;
    wire responder_reset_n = reset_n && pll_lock && init_done;
    wire [2:0] slot_no = (writes+reads)%8;
    wire [1:0] phase_no = ((writes+reads)/8)%4;
    wire [2:0] pattern_no = ((writes+reads)/32)%5;
    wire [31:0] sweep_no = (writes+reads)/160;
    wire [2:0] cell_no = alias_bank && slot_no==5 ? 3'd7 : slot_no;
    wire [3:0] next_id = {phase_no[1],slot_no};
    assign axi_awready = !stall && !writing && !reading && cycles%3!=0;
    assign axi_arready = !stall && !writing && !reading && cycles%4!=0;
    assign axi_wready = writing && cycles%4!=0;
    assign axi_wusero_id = burst_id ^ (bad_id ? 4'd1 : 4'd0);
    assign axi_wusero_last = beat == 15;
    assign axi_rvalid = reading && cycles%3!=0;
    assign axi_rid = burst_id;
    assign axi_rlast = beat == 15;
    assign axi_rdata = saved[16*cell_no+beat] ^ ((corrupt && beat<2) ? 256'd1 : 256'd0);

    function [27:0] block_addr(input [2:0] block_no);
        case (block_no)
            0: block_addr=28'h0380;
            1: block_addr=28'h0400;
            2: block_addr=28'h2380;
            3: block_addr=28'h2400;
            4: block_addr=28'h1ffff80;
            5: block_addr=28'h2000000;
            6: block_addr=28'hfffff80;
            7: block_addr=28'h0000000;
        endcase
    endfunction
    function [255:0] intended_data(input integer n);
        integer w, i;
        reg [31:0] random_word, tag, value;
        reg [27:0] address;
        begin
            address=block_addr(slot_no)+8*n;
            random_word={8'hb5,sweep_no[15:0],slot_no,5'b10101};
            for(i=0;i<n;i=i+1)
                random_word=(random_word/2) ^ (random_word%2 ? 32'h80200003 : 32'h0);
            for(w=0;w<8;w=w+1) begin
                tag=w*32'h9e3779b9;
                case(pattern_no)
                    0: value=32'h0;
                    1: value=32'hffffffff;
                    2: value=n%2 ? 32'haaaaaaaa : 32'h55555555;
                    3: value=16*address+w;
                    4: value=((random_word << (4*w)) | (random_word >> (32-4*w))) ^ tag;
                endcase
                intended_data[32*w +: 32]=(phase_no==2) ? ~value : value;
            end
        end
    endfunction
    wire [31:0] intended_mask = phase_no!=2 ? 32'hffffffff :
        ((beat%2)==(sweep_no%2) ? 32'h55555555 : 32'haaaaaaaa);
    always @(posedge ddr_clk or negedge responder_reset_n) begin
        if (!responder_reset_n) begin
            writes <= 0; reads <= 0; beat <= 0;
            writing <= 0; reading <= 0; burst_id <= 0; cycles <= 0;
        end else begin
            cycles <= cycles+1;
            if (axi_awvalid && axi_awready) begin
                if (phase_no[0] || {axi_awaddr,axi_awlen,axi_awuser_id} !==
                                   {block_addr(slot_no),4'd15,next_id})
                    $fatal(1,"unexpected AW (block %0d, phase %0d)",slot_no,phase_no);
                writing <= 1; burst_id <= axi_awuser_id; beat <= 0;
            end else if (axi_arvalid && axi_arready) begin
                if (!phase_no[0] || {axi_araddr,axi_arlen,axi_aruser_id} !==
                                    {block_addr(slot_no),4'd15,next_id})
                    $fatal(1,"unexpected AR (block %0d, phase %0d)",slot_no,phase_no);
                reading <= 1; burst_id <= axi_aruser_id; beat <= 0;
            end else if (axi_wready) begin
                if (!bad_id && {axi_wstrb,axi_wdata} !== {intended_mask,intended_data(beat)})
                    $fatal(1,"wrong pattern/mask (sweep %0d pattern %0d block %0d beat %0d)",
                           sweep_no,pattern_no,slot_no,beat);
                for (lane=0; lane<32; lane=lane+1)
                    if (axi_wstrb[lane] || ignore_mask)
                        saved[16*cell_no+beat][8*lane +: 8] <= axi_wdata[8*lane +: 8];
                if (beat == 15) begin writing <= 0; writes <= writes+1; end
                beat <= beat+1;
            end else if (axi_rvalid) begin
                if (beat == 15) begin reading <= 0; reads <= reads+1; end
                beat <= beat+1;
            end
        end
    end

    task tick;
        begin @(posedge sys_clk); #1; end
    endtask
    task restart;
        begin
            @(negedge sys_clk); reset_n=0; pll_lock=0; init_done=0;
            run_ddr=1; stall=0; corrupt=0; bad_id=0; ignore_mask=0; alias_bank=0;
            repeat(4) tick;
            @(negedge sys_clk); reset_n=1;
        end
    endtask
    task ready;
        begin @(negedge sys_clk); pll_lock=1; init_done=1; end
    endtask
    task expect_error(input [2:0] expected);
        integer n;
        begin
            for(n=0;n<10000 && error_sys==0;n=n+1) tick;
            if(error_sys!==expected || passed_sys || clock_alive_sys)
                $fatal(1,"expected fault %0d, got %0d",expected,error_sys);
        end
    endtask
    task expect_pass(input integer sweeps);
        integer n;
        begin
            for(n=0;n<10000 && (!passed_sys || sweeps_passed<sweeps) && error_sys==0;n=n+1) tick;
            if(!passed_sys || error_sys!=0 || !clock_alive_sys ||
               !calibrated_sys || !lock_sys || writes<80*sweeps || reads<80*sweeps || bad_beats!=0)
                $fatal(1,"no complete readback pass (fault=%0d sweeps=%0d wr=%0d rd=%0d)",
                       error_sys,sweeps_passed,writes,reads);
        end
    endtask
    task expect_quiet;
        integer completed;
        begin
            // Stop is synchronized; a transaction already issued may drain.
            repeat(32) tick;
            completed=writes+reads;
            repeat(32) tick;
            if(writes+reads!=completed || passed_sys || axi_awvalid || axi_arvalid ||
               writing || reading)
                $fatal(1,"failed session resumed native commands");
        end
    endtask
    task short_readiness_loss(input use_lock);
        begin
            restart; ready; expect_pass(1);
            @(negedge sys_clk); run_ddr=0;
            @(posedge sys_clk);
            #2;
            if(use_lock) pll_lock=0; else init_done=0;
            #4;
            if(use_lock) pll_lock=1; else init_done=1;
            // Still inside the 16-cycle watchdog budget. Neither status level
            // is low at a sys_clk edge and the DDR user clock remains stopped.
            repeat(5) tick;
            if(error_sys!==3'd3 || passed_sys || clock_alive_sys ||
               !calibrated_sys || !lock_sys)
                $fatal(1,"missed short PHY readiness loss (lock=%0d, error=%0d, pass=%0b)",
                       use_lock,error_sys,passed_sys);
            @(negedge sys_clk); run_ddr=1;
            expect_quiet;
            if(error_sys!==3'd3)
                $fatal(1,"short PHY readiness loss allowed a retry or a stale pass");
        end
    endtask
    initial begin
        restart;
        @(negedge sys_clk); pll_lock=1;
        repeat(6) tick;
        if(!lock_sys || calibrated_sys || passed_sys || writes!=0 || axi_awvalid)
            $fatal(1,"PLL lock alone started readback");
        expect_error(1);
        ready;
        repeat(10) tick;
        if(!calibrated_sys || error_sys!=1 || writes!=0)
            $fatal(1,"late calibration retried the run");
        $display("PASS ddr_diag_calibration_gate");

        restart; ready; expect_pass(2);
        $display("PASS ddr_diag_multi_region_five_patterns");
        @(negedge sys_clk); run_ddr=0;
        expect_error(2);
        if(!calibrated_sys || !lock_sys) $fatal(1,"clock timeout conflated with link loss");
        @(negedge sys_clk); run_ddr=1;
        expect_quiet;
        if(error_sys!=2)
            $fatal(1,"stale pass reused or unexpected retry");
        $display("PASS ddr_diag_clock_stop_and_sticky");

        restart;
        @(negedge sys_clk); run_ddr=0;
        ready; expect_error(2);
        @(negedge sys_clk); run_ddr=1;
        repeat(24) tick;
        if(axi_awvalid || axi_arvalid || writes!=0 || passed_sys)
            $fatal(1,"clock recovered into a timed-out start");

        restart; stall=1; ready;
        wait(axi_awvalid === 1'b1);
        @(negedge sys_clk); run_ddr=0;
        expect_error(2);
        @(negedge sys_clk); run_ddr=1;
        repeat(4) tick;
        if(!axi_awvalid || axi_awaddr!==28'h0380 || axi_awlen!==4'd15 ||
           axi_awuser_id!==4'd0 || writes!=0)
            $fatal(1,"revocation withdrew or modified the suspended AW");
        @(negedge sys_clk); stall=0;
        repeat(24) tick;
        if(error_sys!=2 || passed_sys || axi_awvalid || axi_arvalid ||
           writes!=1 || reads!=0 || writing)
            $fatal(1,"suspended AW did not drain exactly once");
        $display("PASS ddr_diag_no_initial_clock");

        restart; ready; expect_pass(1);
        @(negedge sys_clk); init_done=0; run_ddr=0;
        expect_error(3);
        short_readiness_loss(1'b0);
        short_readiness_loss(1'b1);
        $display("PASS ddr_diag_short_phy_loss_while_stopped");
        $display("PASS ddr_diag_readiness_loss");

        restart; corrupt=1; ready; expect_error(4);
        if(bad_beats!==5'd2 || first_bad_addr!==28'h380 ||
           first_expected!==256'd0 || first_actual!==256'd1)
            $fatal(1,"did not retain first corrupted beat");
        expect_quiet;
        if(bad_beats!==5'd2 || first_bad_addr!==28'h380 || first_actual!==256'd1)
            $fatal(1,"readback evidence was not sticky");
        restart; alias_bank=1; ready; expect_error(4);
        if(first_bad_addr!==28'h2000000 || bad_beats!==5'd16 ||
           first_expected[31:0]!==32'h20000000 || first_actual[31:0]!==32'h0)
            $fatal(1,"did not detect a bank alias through address-dependent pattern");
        restart; ignore_mask=1; ready; expect_error(4);
        if(bad_beats!==5'd16 || first_bad_addr!==28'h380 ||
           first_expected[31:0]!==32'h00ff00ff || first_actual!=={256{1'b1}})
            $fatal(1,"did not detect non-preserved masked bytes");
        $display("PASS ddr_diag_first_fault_bank_and_mask");
        restart; ready; expect_pass(1);
        @(negedge sys_clk); corrupt=1;
        expect_error(4);
        expect_quiet;
        if(sweeps_passed!=1 || bad_beats!=2)
            $fatal(1,"late read failure did not invalidate the earlier pass");
        $display("PASS ddr_diag_pass_revocation_on_late_error");
        restart; stall=1; ready; expect_error(4);
        if(!axi_awvalid || writes!=0)
            $fatal(1,"timeout withdrew outstanding AW before handshake");
        $display("PASS ddr_diag_readback_faults");

        restart; bad_id=1; ready; expect_error(5);
        restart; ready; expect_pass(1);
        $display("PASS ddr_diag_transport_and_reset");
        $display("PASS ddr_diagnostic_tb");
        $finish;
    end
    initial begin #2000000; $fatal(1,"DDR diagnostic simulation watchdog"); end
endmodule
