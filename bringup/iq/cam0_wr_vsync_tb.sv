`timescale 1ns/1ps

module cam0_wr_vsync_tb;
    localparam integer WIDTH = 1280, HEIGHT = 720;
    GTP_GRS GRS_INST (.GRS_N(1'b1));

    reg pclk = 0, run_pclk = 1, ddr_clk = 0, ddr_ready = 0;
    reg locked = 0, configured = 0;
    reg vs = 0, href = 0;
    reg [7:0] data = 0;
    always #5.950 if (run_pclk) pclk = !pclk;
    always #4.503 ddr_clk = !ddr_clk;

    // Model the same first-stage DVP registers as the snapshot top.
    reg vs_pclk, href_pclk;
    reg [7:0] data_pclk;
    always @(posedge pclk) begin
        vs_pclk <= vs;
        href_pclk <= href;
        data_pclk <= data;
    end

    wire vs_wr, pixel_clk, de;
    wire [15:0] rgb565;
    iq_wr_vsync retime (.pclk(pclk), .vs_pclk(vs_pclk), .vs_wr(vs_wr));
    iq_dvp_aligned receive (
        .pclk(pclk), .pll_locked(locked), .config_done(configured),
        .de_i(href_pclk), .pdata_i(data_pclk), .vs_i(vs_pclk),
        .pixel_clk(pixel_clk), .de_o(de), .pdata_o(rgb565)
    );

    // Check the real demo writer and RAM write port; no DDR consumer.
    wr_buf #(
        .ADDR_WIDTH(28), .H_NUM(WIDTH), .V_NUM(HEIGHT), .DQ_WIDTH(32),
        .LEN_WIDTH(32), .PIX_WIDTH(16), .LINE_ADDR_WIDTH(22), .FRAME_CNT_WIDTH(6)
    ) writer (
        .ddr_clk(ddr_clk), .ddr_rstn(ddr_ready), .wr_clk(pixel_clk),
        .wr_fsync(vs_pclk), .wr_fsync_pixel(vs_wr), .wr_en(de),
        .wr_data({rgb565[4:0], rgb565[10:5], rgb565[15:11]}),
        .rd_bac(1'b0), .ddr_wreq(), .ddr_waddr(), .ddr_wr_len(),
        .ddr_wrdy(1'b0), .ddr_wdone(1'b0), .ddr_wdata(), .ddr_wdata_req(1'b0),
        .frame_wcnt(), .frame_wirq()
    );

    function automatic [15:0] pixel(input integer frame, index);
        reg [31:0] value;
        value = (index * 32'h045d9f3b) ^ ((index / WIDTH) * 32'h9e3779b9)
                ^ ((frame + 1) * 32'h85ebca6b);
        pixel = value[15:0] ^ value[31:16];
    endfunction

    function automatic [15:0] stored(input integer frame, index);
        reg [15:0] raw;
        raw = pixel(frame, index);
        stored = {raw[4:0], raw[10:5], raw[15:11]};
    endfunction

    reg check_pixels = 0, check_ram = 0;
    integer current_frame = -1, pixels = 0, words = 0, pixel_clocks = 0, frame_resets = 0;
    integer frame_pixels = 0, raw_ddr_edges = 0, negedge_changes = 0;
    initial begin : retime_check
        reg sampled;
        forever begin
            @(negedge pclk);
            sampled = vs_pclk;
            if (sampled !== vs_wr) begin
                #0.001;
                if (vs_wr !== sampled) $fatal(1, "VSYNC retime missed the falling edge");
                negedge_changes = negedge_changes + 1;
            end
        end
    end

    initial begin : ddr_path_check
        reg raw, previous_raw;
        forever begin
            @(posedge ddr_clk);
            raw = vs_pclk;
            if (raw !== previous_raw) begin
                #0.001;
                if (writer.rd_fsync_1d !== raw) $fatal(1, "DDR VSYNC no longer samples raw input");
                raw_ddr_edges = raw_ddr_edges + 1;
                previous_raw = raw;
            end
        end
    end

    always @(posedge pixel_clk) begin
        pixel_clocks = pixel_clocks + 1;
        if (check_ram && writer.wr_rst === 1'b1 && writer.wr_fram_buf.wr_rst === 1'b0) begin
            if (pixels != 0 || words != 0 || de !== 1'b0 ||
                writer.wr_fram_buf.wr_en !== 1'b0)
                $fatal(1, "frame=%0d write reset overlapped active data", current_frame);
            frame_resets = frame_resets + 1;
        end
        if (de !== 1'b0) begin
            if (de !== 1'b1 || !check_pixels || pixels >= frame_pixels ||
                rgb565 !== pixel(current_frame, pixels))
                $fatal(1, "frame=%0d pixel=%0d expected=%h got=%h de=%b",
                       current_frame, pixels, pixel(current_frame, pixels), rgb565, de);
            pixels = pixels + 1;
        end
        if (writer.wr_fram_buf.wr_rst === 1'b0 && writer.wr_fram_buf.wr_en !== 1'b0) begin
            if (writer.wr_fram_buf.wr_en !== 1'b1 || !check_ram || words >= frame_pixels/2 ||
                writer.wr_fram_buf.wr_addr !== words[11:0] ||
                writer.wr_fram_buf.wr_data !== {stored(current_frame, 2*words+1),
                                               stored(current_frame, 2*words)})
                $fatal(1, "frame=%0d word=%0d addr=%h data=%h enable=%b",
                       current_frame, words, writer.wr_fram_buf.wr_addr,
                       writer.wr_fram_buf.wr_data, writer.wr_fram_buf.wr_en);
            words = words + 1;
        end
    end

    task automatic drive(input bit frame_level, valid, input [7:0] sample);
        @(negedge pclk);
        #1;
        vs = frame_level;
        href = valid;
        data = sample;
    endtask

    task automatic pause_mid_byte_pair;
        integer saved_pixels, saved_words, saved_clocks;
        saved_pixels = pixels;
        saved_words = words;
        saved_clocks = pixel_clocks;
        run_pclk = 0;
        #371.370;
        if (pixels != saved_pixels || words != saved_words || pixel_clocks != saved_clocks)
            $fatal(1, "Capture advanced while PCLK and input bytes were paused");
        run_pclk = 1;
        $display("PASS PCLK pause inside byte pair without missing source edges");
    endtask

    task automatic send_frame(input integer id, width, height, input bit active_vs, accept, pause_bus);
        integer idx, expected_words;
        reg [15:0] value;
        current_frame = id;
        frame_pixels = width*height;
        pixels = 0;
        words = 0;
        frame_resets = 0;
        check_pixels = 1;
        check_ram = accept;
        idx = 0;
        repeat (8) drive(1,0,0);
        repeat (12 + (id & 1)) drive(active_vs,0,0);
        for (integer y = 0; y < height; y++) begin
            for (integer x = 0; x < width; x++) begin
                value = pixel(id, idx);
                idx = idx + 1;
                drive(active_vs,1,value[15:8]);
                if (pause_bus && y == 351 && x == 627) pause_mid_byte_pair();
                drive(active_vs,1,value[7:0]);
            end
            repeat (23 + ((y + id) & 1)) drive(active_vs,0,0);
            expected_words = accept ? (y+1)*(width/2) : 0;
            if (pixels != (y+1)*width || words != expected_words)
                $fatal(1, "frame=%0d line=%0d pixels=%0d packed_words=%0d", id, y, pixels, words);
        end
        repeat (12) drive(0,0,0);
        if (pixels != frame_pixels || words != (accept ? frame_pixels/2 : 0) ||
            frame_resets != (accept ? 1 : 0))
            $fatal(1, "frame=%0d boundary mismatch pixels=%0d words=%0d resets=%0d",
                   id, pixels, words, frame_resets);
        check_pixels = 0;
        check_ram = 0;
        $display("PASS frame=%0d active_vsync=%0d lines=%0d pixels=%0d packed=%0d resets=%0d",
                 id, active_vs, height, pixels, words, frame_resets);
    endtask

    initial begin
        repeat (12) drive(0,0,0);
        locked = 1;
        ddr_ready = 1;
        repeat (12) drive(0,1,8'hca);
        configured = 1;
        repeat (20) drive(0,1,8'h5e);
        repeat (16) drive(0,0,0);
        if (pixel_clocks != 0) $fatal(1, "Pixel clock armed in a partial startup frame");
        // The first qualified VSYNC starts /2; DDR readiness needs two /2
        // clocks to reach the unchanged writer, so this first window is not stored.
        send_frame(0, 64, 1, 0, 0, 0);
        send_frame(1, WIDTH, HEIGHT, 0, 1, 1);
        send_frame(2, WIDTH, HEIGHT, 1, 1, 0);

        run_pclk = 0;
        locked = 0;
        #113.370;
        if (de !== 1'b0) $fatal(1, "Capture valid survived PLL lock loss");
        run_pclk = 1;
        repeat (12) drive(0,0,0);
        repeat (7) drive(0,1,8'h91);
        locked = 1;
        repeat (21) drive(0,1,8'ha4);
        repeat (16) drive(0,0,0);
        send_frame(3, WIDTH, HEIGHT, 0, 1, 0);
        if (raw_ddr_edges < 8 || negedge_changes < 8)
            $fatal(1, "VSYNC branches were not exercised");
        $display("PASS startup partial frame and lock-loss rearm after a fresh VSYNC");
        $display("PASS consecutive full frames, 23/24 PCLK line gaps, first/last word and address wrap");
        $finish;
    end

    initial #85000000 $fatal(1, "Full-resolution writer test timeout");
endmodule
