`timescale 1ns/1ps
// Same registered DVP bytes, three paths. Observe the two full-size paths
// before the demo frame store, and the TEST5 page before its status overlay.
module cam0_dvp_compare_tb;
    GTP_GRS GRS_INST (.GRS_N(1'b1));
    localparam W=1280, H=720;
    reg pclk=0, pix=0, ready=0, vs=0, href=0;
    reg [7:0] data=0;
    always #6 pclk = !pclk;
    always #13 pix = !pix;
    wire ac, av, bc, bv, valid, start_frame, done, good;
    wire [15:0] ad, bd, pd, px, py;
    cmos_8_16bit original (.pclk(pclk),.rst_n(ready),.de_i(href),.pdata_i(data),
        .vs_i(vs),.pixel_clk(ac),.de_o(av),.pdata_o(ad));
    iq_dvp_aligned trial (.pclk(pclk),.pll_locked(ready),.config_done(ready),
        .de_i(href),.pdata_i(data),.vs_i(vs),.pixel_clk(bc),.de_o(bv),.pdata_o(bd));
    camera_dvp_rx rx (.pclk(pclk),.reset_n(ready),.capture_enable(ready),
        .vsync(vs),.href(href),.data(data),.pixel_valid(valid),.pixel_data(pd),
        .pixel_x(px),.pixel_y(py),.frame_start(start_frame),.frame_done(done),
        .frame_good(good),.result_errors(),.frame_id(),.result_frame_id(),
        .good_frames(),.bad_frames());
    reg scan_vs=0, de=0;
    reg [11:0] x=0, y=0;
    preview_buffer #(.PAGE_CHECK(1)) page (
        .pclk(pclk),.pclk_reset_n(ready),.pixel_valid(valid),.pixel_data(pd),
        .pixel_x(px),.pixel_y(py),.frame_start(start_frame),.frame_done(done),
        .frame_good(good),.pix_clk(pix),.pix_reset_n(ready),.hs(1'b0),
        .vs(scan_vs),.de(de),.x(x),.y(y),.hs_out(),.vs_out(),.de_out(),.rgb565(),
        .diag_bars(1'b0),.diag_aborted(1'b0),.diag_held(1'b0));

    // The first half cycles through all 16-bit codes. The lower bands are
    // flat gray, two isolated dots (on/off grid), and 1-pixel stripes.
    function automatic [15:0] color(input integer col,row);
        if (row < 360) color = (row*W + col)*73 + 16'h4213;
        else if (row >= 540) color = col[0] ? 16'hffff : 16'h0000;
        else if (row==400 && (col==80 || col==101)) color = 16'h07e0;
        else color = 16'h8410;
    endfunction
    function automatic [15:0] raw(input integer index);
        reg [15:0] rgb;
        rgb = color(index%W,index/W);
        raw = {rgb[4:0],rgb[10:5],rgb[15:11]};
    endfunction
    integer na=0, nb=0, np=0, samples=0, scanned=0, dots=0, stripes=0, flat=0;
    integer verdicts=0, original_errors=0;
    reg compare=0, odd_gap=0;
    always @(posedge ac) if (compare && av) begin
        if (ad !== raw(na)) original_errors++;
        na++;
    end
    always @(posedge bc) if (compare && bv) begin
        if (bd !== raw(nb)) $fatal(1,"trial mismatch at %0d",nb);
        nb++;
    end
    always @(posedge pclk) if (compare) begin
        if (valid) begin
            if (pd !== raw(np) || px !== np%W || py !== np/W)
                $fatal(1,"TEST5 input mismatch at %0d",np);
            np++;
        end
        if (page.sample) samples++;
        if (done && !odd_gap) begin
            if (good !== 1 || page.commit !== 1) $fatal(1,"frame not published");
            verdicts++;
        end
    end
    always @(posedge pix) if (page.read_valid) begin : check_read
        integer col,row;
        col=scanned%W;
        row=scanned/W;
        if (page.read_word !== color(col-col%4,row-row%4))
            $fatal(1,"page mismatch at %0d,%0d",col,row);
        if (row>=360 && row<540 && page.read_word==16'h07e0) begin
            if (col<80 || col>=84 || row<400 || row>=404) $fatal(1,"unexpected dot");
            dots++;
        end
        if (row>=540 && page.read_word!=color(col,row)) stripes++;
        if (row>=360 && row<400 && page.read_word==16'h8410) flat++;
        scanned++;
    end
    task automatic send_lines(input integer rows, gap);
        reg [15:0] word;
        @(negedge pclk); vs=1;
        repeat(6) @(negedge pclk);
        vs=0;
        repeat(14) @(negedge pclk);
        compare=1;
        for (integer row=0;row<rows;row++) begin
            for (integer col=0;col<W;col++) begin
                word=raw(row*W+col);
                href=1; data=word[15:8];
                @(negedge pclk); data=word[7:0];
                @(negedge pclk);
            end
            href=0; data=0;
            repeat(gap) @(negedge pclk);
            if (na!=(row+1)*W || nb!=na || np!=na)
                $fatal(1,"line %0d counts %0d %0d %0d",row,na,nb,np);
        end
    endtask
    initial begin
        repeat(12) @(negedge pclk); ready=1;
        repeat(24) @(negedge pclk);
        send_lines(H,24);
        if (original_errors!=0) $fatal(1,"control mismatches %0d",original_errors);
        vs=1;
        repeat(8) @(negedge pclk); vs=0;
        if (verdicts!=1 || samples!=57600) $fatal(1,"bad publication");
        $display("PASS aligned original=%0d trial=%0d test5_rx=%0d samples=%0d",na,nb,np,samples);
        repeat(10) @(negedge pix); scan_vs=1;
        repeat(4) @(negedge pix); scan_vs=0;
        for (integer row=0;row<H;row++) begin
            for (integer col=0;col<W;col++) begin
                @(negedge pix); de=1; x=col; y=row;
            end
            @(negedge pix); de=0;
        end
        repeat(8) @(negedge pix);
        if (scanned!=W*H || dots!=16 || stripes!=115200 || flat!=51200)
            $fatal(1,"scan=%0d dots=%0d stripes=%0d flat=%0d",scanned,dots,stripes,flat);
        $display("PASS pre_overlay=%0d dot_pixels=%0d stripe_changes=%0d flat_gray=%0d",scanned,dots,stripes,flat);
        // Changing the inter-line blanking parity deliberately moves the
        // second line relative to the demo's free-running divided clock.
        @(negedge pclk); compare=0; ready=0;
        repeat(24) @(negedge pclk); ready=1;
        repeat(24) @(negedge pclk);
        na=0; nb=0; np=0; odd_gap=1;
        send_lines(2,25);
        if (!original_errors) $fatal(1,"negative control did not reproduce");
        $display("PASS odd_gap original_errors=%0d trial_errors=0 test5_rx_errors=0",original_errors);
        $finish;
    end
    initial #60000000 $fatal(1,"comparison timeout");
endmodule
