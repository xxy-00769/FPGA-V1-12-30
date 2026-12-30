`timescale 1ns/10fs

module hdmi_test2_tb;
    localparam integer SAMPLE_WIDTH = 320, SAMPLE_HEIGHT = 180;
    localparam integer WORDS = SAMPLE_WIDTH * SAMPLE_HEIGHT;
    localparam integer ACTIVE_PIXELS = 1280 * 720;
    GTP_GRS GRS_INST (.GRS_N(1'b1));

    bit sys_clk;
    always #10 sys_clk = !sys_clk;
    wire pix_clk, hs, vs, de, rst_n, scl;
    tri1 sda;
    wire [23:0] rgb;
    hdmi_test2_top dut (
        .sys_clk(sys_clk), .rstn_out(rst_n), .iic_tx_scl(scl), .iic_tx_sda(sda),
        .pix_clk(pix_clk), .hs_out(hs), .vs_out(vs), .de_out(de),
        .r_out(rgb[23:16]), .g_out(rgb[15:8]), .b_out(rgb[7:0])
    );

    function automatic [15:0] pattern(input integer tag, col, row);
        reg [5:0] green;
        reg [4:0] rb;
        reg [15:0] address;
        integer marker;
        begin
            pattern = 16'h1082;
            if (row < 60) begin
                case (col / 40)
                    0: pattern = 16'hffff;
                    1: pattern = 16'hffe0;
                    2: pattern = 16'h07ff;
                    3: pattern = 16'h07e0;
                    4: pattern = 16'hf81f;
                    5: pattern = 16'hf800;
                    6: pattern = 16'h001f;
                    default: pattern = 16'h0000;
                endcase
            end else if (row < 100) begin
                if (col < 256) begin
                    green = col / 4;
                    rb = col / 8;
                    pattern = {rb,green,rb};
                end else begin
                    case ((col - 256) / 16)
                        0: pattern = 16'hf800;
                        1: pattern = 16'h07e0;
                        2: pattern = 16'h001f;
                        default: pattern = 16'hffff;
                    endcase
                end
            end else if (row < 140) begin
                case (col / 80)
                    1: pattern[10] = 1;
                    2: pattern[10] = (col / 2) % 2;
                    3: pattern[10] = col % 2;
                    default: pattern[10] = 0;
                endcase
            end else if (row < 160) begin
                marker = tag ? 272 : 32;
                pattern[10] = col >= marker && col < marker + 16;
            end else begin
                address = row * SAMPLE_WIDTH + col;
                pattern = address ^ (tag ? 16'h5a5a : 16'h0000);
            end
        end
    endfunction

    reg [15:0] expected565 [0:1][0:WORDS-1];
    wire [1:0] write_en;
    wire [15:0] write_addr [0:1], write_data [0:1];
    assign write_en[0] = dut.preview.pages[0].storage.wr_en;
    assign write_en[1] = dut.preview.pages[1].storage.wr_en;
    assign write_addr[0] = dut.preview.pages[0].storage.wr_addr;
    assign write_addr[1] = dut.preview.pages[1].storage.wr_addr;
    assign write_data[0] = dut.preview.pages[0].storage.wr_data;
    assign write_data[1] = dut.preview.pages[1].storage.wr_data;

    bit checking_reset, source_open, target_page, expected_publish;
    integer raw_frames = 0, starts = 0, commits = 0, written = 0;
    integer page_writes [0:1], overlap [0:1];
    reg [15:0] seen_one, seen_zero, word_expected;
    always @(posedge dut.preview.pclk) begin
        if (dut.wr_reset_n === 1'b1 && !checking_reset) begin
            if (dut.preview.publish !== expected_publish)
                $fatal(1, "Publication changed without a completed page");
            if (dut.frame_start) begin
                if (source_open || starts != commits || raw_frames != starts + 1 ||
                    {dut.de,dut.y} !== {1'b1,12'd32} ||
                    dut.preview.ack_cam !== expected_publish)
                    $fatal(1, "Write started outside its raster line or before page ACK");
                source_open = 1;
                target_page = !expected_publish;
                written = 0;
                seen_one = 0;
                seen_zero = 0;
                starts++;
            end
            case (write_en)
                2'b00: if (dut.preview.sample !== 1'b0)
                    $fatal(1, "Sample not sent to RAM");
                2'b01, 2'b10: begin
                    if (!source_open || dut.frame_start || dut.frame_done || written >= WORDS ||
                        {dut.pixel_valid,dut.preview.sample} !== 2'b11 ||
                        write_en !== (target_page ? 2'b10 : 2'b01))
                        $fatal(1, "Unexpected RAM write page=%b ordinal=%0d", write_en,written);
                    if (dut.preview.visible && dut.preview.display_page === target_page)
                        $fatal(1, "Write to currently displayed page %0d", target_page);
                    if (write_addr[target_page] !== written[15:0] ||
                        dut.preview.written !== written[15:0])
                        $fatal(1, "RAM page %0d expected address %0d actual %0d",
                               target_page,written,write_addr[target_page]);
                    word_expected = expected565[commits % 2][written];
                    if (write_data[target_page] !== word_expected ||
                        dut.pixel_data !== {word_expected[4:0],word_expected[10:5],word_expected[15:11]})
                        $fatal(1, "RAM page %0d address %0d expected RGB565=%h actual=%h input=%h",
                               target_page,written,word_expected,write_data[target_page],dut.pixel_data);
                    seen_one |= write_data[target_page];
                    seen_zero |= ~write_data[target_page];
                    if (dut.preview.visible && dut.de)
                        overlap[dut.preview.display_page]++;
                    page_writes[target_page]++;
                    written++;
                end
                default: $fatal(1, "Invalid RAM write enables %b", write_en);
            endcase
            if (dut.frame_done) begin
                if (!source_open || dut.frame_start || written != WORDS ||
                    dut.preview.commit !== 1'b1 || seen_one !== 16'hffff || seen_zero !== 16'hffff)
                    $fatal(1, "Incomplete frame count=%0d one=%h zero=%h",written,seen_one,seen_zero);
                expected_publish = target_page;
                source_open = 0;
                commits++;
            end else if (dut.preview.commit !== 1'b0) begin
                $fatal(1, "RAM page committed outside frame_done");
            end
        end
    end

    // A synchronized page request can take effect only at a fresh blanked VS edge.
    bit last_raw_vs, last_page;
    integer swaps = 0;
    realtime boundary_time = -1.0, last_fall;
    always @(posedge pix_clk) begin
        if (dut.pix_reset_n === 1'b1 && !checking_reset) begin
            if (dut.vs && !last_raw_vs) begin
                if (dut.de !== 1'b0) $fatal(1, "Active video at vertical boundary");
                raw_frames++;
                boundary_time = $realtime;
            end
            last_raw_vs = dut.vs;
        end
    end
    always @(dut.preview.display_page or dut.preview.visible) begin : check_page
        realtime change_time;
        change_time = $realtime;
        #0.001;
        if (dut.pix_reset_n === 1'b1 && !checking_reset) begin
            if (change_time != boundary_time || dut.preview.visible !== 1'b1 ||
                dut.preview.display_page !== !last_page ||
                dut.preview.display_page !== dut.preview.page_pix ||
                commits != swaps + 1)
                $fatal(1, "Display changed page outside a completed frame's safe boundary");
            last_page = dut.preview.display_page;
            swaps++;
        end
    end
    always @(negedge pix_clk) last_fall = $realtime;
    always @(rgb or hs or vs or de)
        if (dut.pix_reset_n === 1'b1 && !checking_reset && $realtime != last_fall)
            $fatal(1, "HDMI outputs changed outside falling-edge launch");

    task automatic check_frame(input integer tag, output realtime origin);
        integer active, sample_row_base;
        bit visible;
        reg [15:0] sample_color;
        reg [23:0] expected;
        begin
            active = 0;
            for (int row = 0; row < 750; row++) begin
                sample_row_base = ((row - 25) / 4) * SAMPLE_WIDTH;
                for (int col = 0; col < 1650; col++) begin
                    @(posedge pix_clk);
                    if (row == 0 && col == 0) origin = $realtime;
                    visible = col >= 260 && col < 1540 && row >= 25 && row < 745;
                    if (visible) active++;
                    if (visible && (active == 1 || active == ACTIVE_PIXELS)) begin
                        if (tag < 0) begin
                            if (swaps != 0 || dut.preview.visible !== 1'b0)
                                $fatal(1, "Startup raster exposed an unpublished page");
                        end else if (swaps != tag + 1 || dut.preview.display_page !== (tag == 0)) begin
                            $fatal(1, "Tag %0d wrong display page or swap count",tag);
                        end
                    end
                    if (visible && tag >= 0) begin
                        if ((col - 260) % 4 == 0) begin
                            sample_color = expected565[tag][sample_row_base + (col - 260) / 4];
                            expected = {sample_color[15:11],3'b0,
                                        sample_color[10:5],2'b0,sample_color[4:0],3'b0};
                        end
                    end else expected = 24'h000000;
                    if ({hs,vs,de,rgb} !== {col < 40,row < 5,visible,expected})
                        $fatal(1, "Tag %0d raster %0d,%0d expected=%b/%h actual=%b/%h",tag,col,row,
                               {col < 40,row < 5,visible},expected,{hs,vs,de},rgb);
                end
            end
            if (active != ACTIVE_PIXELS) $fatal(1, "Tag %0d active count %0d",tag,active);
        end
    endtask

    initial begin
        realtime start_black, start_a, start_b;
        for (int tag = 0; tag < 2; tag++)
            for (int row = 0; row < SAMPLE_HEIGHT; row++)
                for (int col = 0; col < SAMPLE_WIDTH; col++)
                    expected565[tag][row * SAMPLE_WIDTH + col] = pattern(tag,col,row);
        page_writes[0] = 0;
        page_writes[1] = 0;
        overlap[0] = 0;
        overlap[1] = 0;
        wait (dut.pix_reset_n === 1'b1);
        @(posedge vs);
        check_frame(-1,start_black);
        check_frame(0,start_a);
        check_frame(1,start_b);
        if (start_a - start_black < 33330000 || start_a - start_black > 33345000 ||
            start_b - start_a < 33330000 || start_b - start_a > 33345000)
            $fatal(1, "Unexpected frame period");
        if (starts != 3 || commits != 3 || source_open || page_writes[0] != WORDS ||
            page_writes[1] != 2 * WORDS || overlap[0] == 0 || overlap[1] == 0)
            $fatal(1, "Bad page or overlap counts: starts=%0d commits=%0d writes=%0d/%0d overlap=%0d/%0d",
                   starts,commits,page_writes[0],page_writes[1],overlap[0],overlap[1]);
        $display("PASS hdmi_test2 writes page1=115200 page0=57600 full_pages=3 all_16_bits");
        $display("PASS hdmi_test2 raster black=921600 page1=921600 page0=921600");
        checking_reset = 1;
        force dut.locked = 1'b0;
        #2;
        if ({rst_n,dut.wr_reset_n,dut.pix_reset_n,dut.preview.publish,dut.preview.taking,
             dut.preview.display_page,dut.preview.visible} !== 7'b0)
            $fatal(1, "RAM publication, display or TX reset failed on lock loss");
        repeat (4) @(posedge pix_clk);
        if ({hs,vs,de,rgb} !== 27'b0) $fatal(1, "Video not blanked on lock loss");
        $display("PASS hdmi_test2_tb");
        $finish;
    end

    initial #125000000 $fatal(1, "TEST2 timeout");
endmodule
