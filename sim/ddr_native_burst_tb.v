`timescale 1ns/1ps
// Scripted port stimulus only; there is no DDR memory or controller model.
module ddr_native_burst_tb #(
    parameter RESET_CONTRACT_ONLY = 1'b0
);
    reg clk=0;
    always #5 clk=!clk;
    reg reset_n=0, link_ready=0, cancel=0;
    reg cmd_valid=0, cmd_write=0;
    reg [27:0] cmd_addr=0;
    reg [3:0] cmd_len=0, cmd_id=0;
    wire cmd_ready;
    reg wr_valid=0;
    wire wr_ready;
    reg [255:0] wr_data=0;
    reg [31:0] wr_strb=0;
    wire rd_valid, rd_last, result_valid, result_write;
    reg rd_ready=0, result_ready=0;
    wire [255:0] rd_data;
    wire [1:0] result_status;
    wire [3:0] result_id;
    wire [2:0] fault_code;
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

    ddr_native_burst dut (.*);
    wire probe_finished;
    generate if (!RESET_CONTRACT_ONLY) begin : normal_probe
        ddr_readback_probe_case probe_case (.clk(clk), .finished(probe_finished));
    end endgenerate

    function [255:0] pattern;
        input [3:0] id;
        input integer beat;
        reg [31:0] word;
        begin
            word=32'h9876ab10 ^ (32'h73ee9413 * (beat+1)) ^ {28'b0,id};
            pattern={word,~word,word^32'h3422fa32,{word[15:0],word[31:16]},
                     ~word,word,word+32'h13fece22,word^32'h2ab4f291};
        end
    endfunction
    function [31:0] strobe;
        input integer beat;
        begin
            strobe=(32'h5432fba1 << beat) | (32'h5432fba1 >> (32-beat));
        end
    endfunction
    task tick;
        begin @(posedge clk); #1; end
    endtask
    task reset_port;
        begin
            @(negedge clk);
            reset_n=0;link_ready=0;cancel=0;
            cmd_valid=0;wr_valid=0;rd_ready=0;result_ready=0;
            axi_awready=0;axi_arready=0;axi_wready=0;axi_rvalid=0;
            repeat(4) tick;
            @(negedge clk);reset_n=1;
            repeat(3) tick;
            if(cmd_ready || axi_awvalid || axi_arvalid || fault_code!=0)
                $fatal(1,"unready port accepted traffic");
            @(negedge clk);link_ready=1;
            tick;
            if(!cmd_ready || result_valid || rd_valid) $fatal(1,"reset recovery failed");
        end
    endtask
    task command;
        input write_cmd;
        input [27:0] addr;
        input [3:0] len,id;
        begin
            @(negedge clk);
            if(!cmd_ready) $fatal(1,"command accepted too early or failed to rearm");
            cmd_valid=1;cmd_write=write_cmd;cmd_addr=addr;cmd_len=len;cmd_id=id;
            tick;
            @(negedge clk);
            cmd_valid=0;cmd_addr=~addr;cmd_len=~len;cmd_id=~id;
        end
    endtask
    task payload;
        input [3:0] id;
        input integer count;
        integer i;
        begin
            for(i=0;i<count;i=i+1) begin
                @(negedge clk);
                if(!wr_ready || axi_awvalid || axi_arvalid || result_valid)
                    $fatal(1,"AW issued before staging the whole burst");
                if(i%3==0) begin
                    tick;
                    @(negedge clk);
                    if(!wr_ready || axi_awvalid) $fatal(1,"input bubble advanced payload");
                end
                wr_valid=1;wr_data=pattern(id,i);wr_strb=strobe(i);
                tick;
                @(negedge clk);wr_valid=0;wr_data=~wr_data;wr_strb=~wr_strb;
            end
        end
    endtask
    task check_address;
        input write_cmd;
        input [27:0] addr;
        input [3:0] len,id;
        begin
            if(write_cmd) begin
                if(!axi_awvalid || axi_arvalid ||
                   {axi_awaddr,axi_awlen,axi_awuser_id} !== {addr,len,id})
                    $fatal(1,"invalid or unstable AW");
            end else begin
                if(!axi_arvalid || axi_awvalid ||
                   {axi_araddr,axi_arlen,axi_aruser_id} !== {addr,len,id})
                    $fatal(1,"invalid or unstable AR");
            end
            if(cmd_ready || result_valid || rd_valid) $fatal(1,"early acceptance or output");
        end
    endtask
    task take_write;
        input [3:0] id;
        input integer beat;
        input last;
        input same_as_aw;
        begin
            @(negedge clk);
            axi_awready=same_as_aw;axi_wready=1;axi_wusero_id=id;axi_wusero_last=last;
            #1;
            if(axi_wdata !== pattern(id,beat) || axi_wstrb !== strobe(beat) || result_valid)
                $fatal(1,"DDR requested beat %0d before the correct data/strobe was available",beat);
            tick;
            @(negedge clk);axi_awready=0;axi_wready=0;
        end
    endtask
    task put_read;
        input [3:0] id;
        input integer beat;
        input last;
        input same_as_ar;
        begin
            @(negedge clk);
            if(rd_valid || result_valid || rd_ready) $fatal(1,"read delivered before full burst");
            axi_arready=same_as_ar;axi_rvalid=1;axi_rid=id;axi_rlast=last;
            axi_rdata=pattern(id,beat);
            tick;
            @(negedge clk);axi_arready=0;axi_rvalid=0;axi_rdata=~axi_rdata;
        end
    endtask
    task consume_read;
        input [3:0] id;
        input integer count;
        input integer total;
        integer i,j;
        begin
            for(i=0;i<count;i=i+1) begin
                for(j=0;j<=i%3;j=j+1) begin
                    tick;
                    if(!rd_valid || rd_data !== pattern(id,i) || rd_last !== (i==total-1) ||
                       result_valid || cmd_ready) $fatal(1,"stalled read beat changed: %0d",i);
                end
                @(negedge clk);rd_ready=1;
                tick;
                @(negedge clk);rd_ready=0;
            end
        end
    endtask
    task result;
        input [3:0] id;
        input write_cmd;
        input [1:0] status;
        integer j;
        begin
            for(j=0;j<4;j=j+1) begin
                tick;
                if(!result_valid || {result_id,result_write,result_status} !== {id,write_cmd,status} ||
                   cmd_ready || rd_valid || wr_ready || axi_awvalid || axi_arvalid || fault_code!=0)
                    $fatal(1,"early/wrong/unstable completion: id=%0d status=%0d fault=%0d",
                           id,result_status,fault_code);
            end
            @(negedge clk);result_ready=1;
            tick;
            @(negedge clk);result_ready=0;
            if(!cmd_ready || result_valid) $fatal(1,"result accepted more than once");
        end
    endtask
    task expect_fault;
        input [2:0] code;
        begin
            repeat(4) tick;
            if(fault_code !== code || cmd_ready || rd_valid || result_valid ||
               axi_awvalid || axi_arvalid || axi_wstrb!=0)
                $fatal(1,"expected quarantined fault %0d, got %0d",code,fault_code);
        end
    endtask

    localparam [3:0] CONTRACT_ID = 4'd2, CONTRACT_LEN = 4'd1;
    localparam [27:0] OLD_ADDR = 28'h380, NEW_ADDR = 28'h480;
    localparam [3:0] OLD_DATA_TAG = 4'ha, NEW_DATA_TAG = 4'hb;

    task take_contract_ar(input [27:0] addr);
        @(negedge clk);
        check_address(1'b0, addr, CONTRACT_LEN, CONTRACT_ID);
        axi_arready=1;
        tick;
        if (axi_arvalid !== 0 || axi_rvalid !== 0 || fault_code !== 0)
            $fatal(1,"contract experiment did not accept a separate AR at %h",addr);
        @(negedge clk);
        axi_arready=0;
    endtask

    // A boundary demonstration for the current untagged pins, not a
    // requirement to accept stale data. Revisit if the reset contract changes.
    task automatic reset_contract_case(input bit flush_old_queue);
        bit old_pending;
        reg [3:0] data_tag;
        command(0, OLD_ADDR, CONTRACT_LEN, CONTRACT_ID);
        take_contract_ar(OLD_ADDR);
        old_pending=1;
        fork
            reset_port;
            begin
                @(negedge reset_n);
                if (flush_old_queue) old_pending=0;
            end
        join

        command(0, NEW_ADDR, CONTRACT_LEN, CONTRACT_ID);
        take_contract_ar(NEW_ADDR);
        repeat (3) begin
            tick;
            if ({axi_arvalid,rd_valid,result_valid,fault_code} !== 0)
                $fatal(1,"contract experiment did not wait for the response");
        end

        // The scripted queue retains a fully legal old response if only the
        // client resets. Address and generation are not present on the R pins.
        data_tag=old_pending ? OLD_DATA_TAG : NEW_DATA_TAG;
        for (integer i=0; i<=CONTRACT_LEN; i=i+1) begin
            @(negedge clk);
            axi_rvalid=1; axi_rid=CONTRACT_ID; axi_rlast=i==CONTRACT_LEN;
            axi_rdata=pattern(data_tag,i);
            tick;
            if (i<CONTRACT_LEN && (rd_valid !== 0 || result_valid !== 0))
                $fatal(1,"contract experiment exposed a partial burst");
        end
        @(negedge clk);
        axi_rvalid=0;
        consume_read(data_tag,CONTRACT_LEN+1,CONTRACT_LEN+1);
        result(CONTRACT_ID,0,0);
        if (flush_old_queue)
            $display("PASS ddr_native_reset_flush_control");
        else
            $display("OBSERVED ddr_native_same_id_stale_response");
    endtask

    initial if (RESET_CONTRACT_ONLY) begin
        reset_port;
        reset_contract_case(0);
        reset_contract_case(1);
        $display("PASS ddr_native_reset_contract_diagnostic");
        $finish;
    end

    integer i,n,b;
    reg [3:0] id;
    initial if (!RESET_CONTRACT_ONLY) begin
        reset_port;
        // All burst lengths. Both contiguous and gapped bus traffic.
        for(n=1;n<=16;n=n+1) begin
            id=n*3;
            command(1,28'h580,n-1,id);
            payload(id,n);
            repeat(3) begin tick; check_address(1,28'h580,n-1,id); end
            if(n%2==0) begin
                @(negedge clk);axi_awready=1;
                tick;
                @(negedge clk);axi_awready=0;
            end
            for(b=0;b<n;b=b+1) begin
                if(b%3==0) repeat(2) tick;
                take_write(id,b,b==n-1,n%2!=0 && b==0);
            end
            result(id,1,0);
        end
        command(1,28'h3f0,3,4'hf); result(4'hf,1,2);
        command(0,28'h001,0,4'ha); result(4'ha,0,2);
        command(1,28'hffffff8,1,4'he); result(4'he,1,2);
        $display("PASS ddr_burst_write_and_bounds");

        for(n=1;n<=16;n=n+1) begin
            id=n*5;
            command(0,28'h380,n-1,id);
            repeat(3) begin tick; check_address(0,28'h380,n-1,id); end
            // First data may coincide with AR, remaining data is contiguous.
            @(negedge clk);axi_arready=1;axi_rvalid=1;axi_rid=id;
            for(b=0;b<n;b=b+1) begin
                if(rd_valid || result_valid) $fatal(1,"returned a partial burst");
                axi_rdata=pattern(id,b);axi_rlast=b==n-1;
                tick;
                @(negedge clk);axi_arready=0;
            end
            axi_rvalid=0;
            consume_read(id,n,n);
            result(id,0,0);
        end
        $display("PASS ddr_burst_read_and_backpressure");

        command(1,28'h0,3,4'h1);
        payload(4'h1,1);
        @(negedge clk);cancel=1;
        tick;
        @(negedge clk);cancel=0;
        result(4'h1,1,1);
        command(1,28'h80,2,4'h2); payload(4'h2,3);
        @(negedge clk);cancel=1;
        repeat(3) begin tick; check_address(1,28'h80,2,4'h2); end
        @(negedge clk);cancel=0;
        take_write(4'h2,0,0,1);take_write(4'h2,1,0,0);take_write(4'h2,2,1,0);
        result(4'h2,1,1);
        command(1,28'h80,1,4'h7);payload(4'h7,2);
        take_write(4'h7,0,0,1);
        @(negedge clk);cancel=1;
        take_write(4'h7,1,1,0);
        cancel=0;
        result(4'h7,1,1);
        $display("PASS ddr_burst_write_cancel_drain");

        command(0,28'h100,2,4'h3);
        @(negedge clk);cancel=1;
        tick;check_address(0,28'h100,2,4'h3);
        @(negedge clk);cancel=0;
        put_read(4'h3,0,0,1);put_read(4'h3,1,0,0);put_read(4'h3,2,1,0);
        result(4'h3,0,1);
        command(0,28'h100,1,4'h4);
        put_read(4'h4,0,0,1);
        @(negedge clk);cancel=1;
        tick;
        @(negedge clk);cancel=0;
        put_read(4'h4,1,1,0);
        result(4'h4,0,1);
        command(0,28'h100,1,4'h5);
        put_read(4'h5,0,0,1);put_read(4'h5,1,1,0);
        consume_read(4'h5,1,2);
        @(negedge clk);cancel=1;
        tick;
        @(negedge clk);cancel=0;
        result(4'h5,0,1);
        $display("PASS ddr_burst_read_cancel_drain");

        // Early/late LAST, ID mismatch, and unsolicited traffic are fatal.
        for(i=0;i<3;i=i+1) begin
            reset_port;
            command(1,28'h200,i==1 ? 0 : 1,4'h6);
            payload(4'h6,i==1 ? 1 : 2);
            @(negedge clk);axi_awready=1;axi_wready=1;
            axi_wusero_id=i==2 ? 4'h7 : 4'h6;axi_wusero_last=i==0;
            tick;
            @(negedge clk);axi_awready=0;axi_wready=0;
            expect_fault(i==2 ? 3 : 4);
            reset_port;
            command(0,28'h280,i==1 ? 0 : 1,4'h6);
            put_read(i==2 ? 4'h7 : 4'h6,0,i==0,1);
            expect_fault(i==2 ? 5 : 6);
        end
        reset_port;
        @(negedge clk);axi_rvalid=1;
        tick;
        @(negedge clk);axi_rvalid=0;
        expect_fault(2);
        reset_port;
        @(negedge clk);axi_wready=1;
        tick;
        @(negedge clk);axi_wready=0;
        expect_fault(2);
        $display("PASS ddr_burst_protocol_fault");

        reset_port;
        command(1,28'h0,1,4'h9);payload(4'h9,2);
        take_write(4'h9,0,0,1);
        @(negedge clk);link_ready=0;cancel=1;
        tick;
        @(negedge clk);link_ready=1;cancel=0;
        expect_fault(1);
        reset_port;
        command(0,28'h0,0,4'hc);put_read(4'hc,0,1,1);
        @(negedge clk);link_ready=0;rd_ready=1;
        tick;
        @(negedge clk);link_ready=1;
        expect_fault(1);
        reset_port;
        command(1,28'h0,0,4'hd);payload(4'hd,1);
        take_write(4'hd,0,1,1);result(4'hd,1,0);
        $display("PASS ddr_burst_link_loss_and_reset");
        wait(probe_finished);
        $display("PASS ddr_native_burst_tb");
        $finish;
    end
    initial begin #100000; $fatal(1,"ddr_native_burst_tb timeout"); end
endmodule
