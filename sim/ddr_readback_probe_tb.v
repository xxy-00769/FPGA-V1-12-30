`timescale 1ns/1ps
module ddr_readback_probe_case (
    input wire clk,
    output reg finished=0
);
    reg reset_n=0, start=0, link_ready=0;
    reg [31:0] progress_budget=0;
    wire [2:0] fault_code, error_code;
    wire busy, passed, cancel;
    wire cmd_valid, cmd_ready, cmd_write;
    wire [27:0] cmd_addr;
    wire [3:0] cmd_len, cmd_id;
    wire wr_valid, wr_ready;
    wire [255:0] wr_data, rd_data;
    wire [31:0] wr_strb;
    wire rd_valid, rd_ready, rd_last;
    wire result_valid, result_ready, result_write;
    wire [1:0] result_status;
    wire [3:0] result_id;
    wire [27:0] axi_awaddr, axi_araddr;
    wire [3:0] axi_awlen, axi_awuser_id, axi_arlen, axi_aruser_id;
    wire axi_awvalid, axi_arvalid;
    reg axi_awready=0, axi_arready=0;
    wire [255:0] axi_wdata;
    wire [31:0] axi_wstrb;
    reg axi_wready=0, axi_wusero_last=0;
    reg [3:0] axi_wusero_id=0;
    reg [255:0] axi_rdata=0;
    reg [3:0] axi_rid=0;
    reg axi_rvalid=0, axi_rlast=0;

    ddr_readback_probe probe (.transport_fault(fault_code), .sweeps_passed(),
        .bad_beats(), .first_bad_addr(), .first_expected(), .first_actual(), .*);
    ddr_native_burst transport (.*);

    function [27:0] address_of;
        input integer block_no;
        begin
            case (block_no)
                0: address_of=28'h0380;
                1: address_of=28'h0400;
                2: address_of=28'h2380;
                3: address_of=28'h2400;
                default: address_of=28'hfffffff;
            endcase
        end
    endfunction
    function [255:0] sample;
        input integer phase, block_no, beat_no;
        integer i;
        reg [7:0] lane;
        begin
            for(i=0;i<32;i=i+1) begin
                lane=(block_no*64+beat_no*4) ^ (i*61) ^ 8'h96;
                if(phase==1 || (phase==2 && (i%2)==(beat_no%2))) lane=~lane;
                sample[i*8 +: 8]=lane;
            end
        end
    endfunction
    task tick;
        begin @(posedge clk); #1; end
    endtask
    task begin_probe;
        input [31:0] budget;
        begin
            @(negedge clk);
            reset_n=0;start=0;link_ready=0;axi_awready=0;axi_arready=0;
            axi_wready=0;axi_rvalid=0;
            repeat(3) tick;
            @(negedge clk);reset_n=1;start=1;progress_budget=budget;
            repeat(3) begin
                tick;
                if(busy || passed || axi_awvalid || axi_arvalid || error_code!=0)
                    $fatal(1,"probe started before link readiness");
            end
            @(negedge clk);link_ready=1;
            tick;
            @(negedge clk);start=0;
        end
    endtask
    task accept_write_phase;
        input integer round_no;
        integer block_no,b;
        reg [3:0] id;
        reg [31:0] expected_strb;
        begin
            for(block_no=0;block_no<4;block_no=block_no+1) begin
                wait(axi_awvalid || error_code!=0);
                @(negedge clk);
                id=round_no*4+block_no;
                if(error_code!=0 || !axi_awvalid || axi_arvalid || passed ||
                   {axi_awaddr,axi_awlen,axi_awuser_id} !== {address_of(block_no),4'd15,id})
                    $fatal(1,"probe write command order/address/mask phase");
                axi_awready=1;axi_wready=1;axi_wusero_id=id;
                for(b=0;b<16;b=b+1) begin
                    axi_wusero_last=(b==15);
                    expected_strb=round_no==0 ? 32'hffffffff :
                        (b%2==0 ? 32'h55555555 : 32'haaaaaaaa);
                    #1;
                    if(axi_wdata !== sample(round_no,block_no,b) || axi_wstrb !== expected_strb)
                        $fatal(1,"probe data or byte mask wrong");
                    tick;
                    @(negedge clk);axi_awready=0;
                end
                axi_wready=0;
            end
        end
    endtask
    task return_read;
        input integer block_no;
        input corrupt;
        integer b;
        reg [3:0] id;
        begin
            wait(axi_arvalid || error_code!=0);
            @(negedge clk);
            id=8+block_no;
            if(error_code!=0 || !axi_arvalid || axi_awvalid || passed ||
               {axi_araddr,axi_arlen,axi_aruser_id} !== {address_of(block_no),4'd15,id})
                $fatal(1,"probe read command order/address");
            axi_arready=1;axi_rvalid=1;axi_rid=id;
            for(b=0;b<16;b=b+1) begin
                axi_rlast=(b==15);
                axi_rdata=sample(2,block_no,b) ^ ((corrupt && b==0) ? 256'd1 : 256'd0);
                tick;
                @(negedge clk);axi_arready=0;
            end
            axi_rvalid=0;
        end
    endtask
    integer i;
    initial begin
        begin_probe(96);
        accept_write_phase(0);accept_write_phase(1);
        for(i=0;i<4;i=i+1) return_read(i,0);
        wait(passed || error_code!=0);
        repeat(3) tick;
        if(!passed || busy || error_code!=0 || fault_code!=0)
            $fatal(1,"probe did not pass full mask-pattern verification");
        @(negedge clk);link_ready=0;
        tick;
        @(negedge clk);link_ready=1;start=1;
        repeat(6) tick;
        if(passed || error_code!=2 || busy || axi_awvalid || axi_arvalid || !cancel)
            $fatal(1,"pass remained usable after DDR readiness was lost");
        $display("PASS ddr_probe_patterns_and_revocation");

        begin_probe(96);
        accept_write_phase(0);accept_write_phase(1);
        return_read(0,1);
        wait(error_code!=0 || passed);
        repeat(5) tick;
        if(error_code!=5 || passed || busy || !cancel || axi_awvalid || axi_arvalid)
            $fatal(1,"corrupt DDR read was not diagnosed");
        $display("PASS ddr_probe_corruption");

        begin_probe(0);
        repeat(3) tick;
        if(error_code!=1 || passed || busy || axi_awvalid) $fatal(1,"zero budget started test");
        begin_probe(64);
        wait(axi_awvalid || error_code!=0);
        repeat(68) tick;
        if(error_code!=3 || passed || busy || !cancel || !axi_awvalid)
            $fatal(1,"stalled diagnostic did not report timeout or preserve outstanding AW");
        $display("PASS ddr_probe_timeout");
        finished=1;
    end
endmodule
