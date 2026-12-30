`timescale 1ns/1ps

module preview_check_panel (
    input wire pix_clk, pix_reset_n,
    input wire [11:0] x, y,
    input wire stats_valid, bars, held, checked, scan_invalid, crc_fault,
    input wire [6:0] good_frames, bad_frames,
    input wire [127:0] lane_counts,
    output wire overlay,
    output wire [15:0] color
);
    localparam [5:0]
        A = 6'h0a, B = 6'h0b, C = 6'h0c, D = 6'h0d, E = 6'h0e, F = 6'h0f,
        G = 6'h10, H = 6'h11, I = 6'h12, K = 6'h13, L = 6'h14, N = 6'h15,
        O = 6'h16, R = 6'h17, S = 6'h18, T = 6'h19, U = 6'h1a, V = 6'h1b,
        W = 6'h1c, X = 6'h1d, COLON = 6'h1e, SPACE = 6'h1f;

    // 32 x 4 cells, each 16 pixels square, starting at (0,640).
    wire inside_panel = x[11:9] == 0 && y[11:6] == 6'd10;
    wire [4:0] cell_x = x[8:4];
    wire [1:0] cell_y = y[5:4];
    wire [2:0] lane = cell_x[4:2];
    wire [3:0] counter_index = {cell_y == 2'd2, lane};
    wire [7:0] count = stats_valid ? lane_counts[8 * counter_index +: 8] : 8'd0;
    wire [6:0] good = stats_valid ? good_frames : 7'd0;
    wire [6:0] bad = stats_valid ? bad_frames : 7'd0;
    wire [23:0] check_label =
        scan_invalid ? {I, N, V, SPACE} :
        !stats_valid ? {W, A, I, T} :
        crc_fault    ? {F, A, I, L} :
        !checked     ? {U, N, C, K} : {O, K, SPACE, SPACE};
    wire emphasize = cell_y == 0 && cell_x >= 10 && cell_x < 14 &&
                     (scan_invalid || crc_fault);

    reg [5:0] code;
    always @* begin
        code = SPACE;
        case (cell_y)
            2'd0: case (cell_x)
                5'd0:  code = bars ? B : L;
                5'd1:  code = bars ? A : I;
                5'd2:  code = bars ? R : V;
                5'd3:  code = bars ? S : E;
                5'd5:  code = held ? H : R;
                5'd6:  code = held ? O : U;
                5'd7:  code = held ? L : N;
                5'd8:  code = held ? D : SPACE;
                5'd10: code = check_label[23:18];
                5'd11: code = check_label[17:12];
                5'd12: code = check_label[11:6];
                5'd13: code = check_label[5:0];
                5'd15: code = G;
                5'd16: code = COLON;
                5'd17: code = {3'b0, good[6:4]};
                5'd18: code = {2'b0, good[3:0]};
                5'd20: code = X;
                5'd21: code = COLON;
                5'd22: code = {3'b0, bad[6:4]};
                5'd23: code = {2'b0, bad[3:0]};
                default: code = SPACE;
            endcase
            2'd1: case (cell_x[1:0])
                2'd1: code = D;
                2'd2: code = {3'b0, lane};
                default: code = SPACE;
            endcase
            default: case (cell_x[1:0])
                2'd0: code = lane != 0 ? SPACE : cell_y == 2'd2 ? H : L;
                2'd1: code = {2'b0, count[7:4]};
                2'd2: code = {2'b0, count[3:0]};
                default: code = SPACE;
            endcase
        endcase
    end

    function [23:0] glyph;
        input [5:0] symbol;
        begin
            // Six rows, with the top-left dot at bit 23.
            case (symbol)
                6'd0:  glyph = 24'h69bd96;
                6'd1:  glyph = 24'h262227;
                6'd2:  glyph = 24'h69124f;
                6'd3:  glyph = 24'he16196;
                6'd4:  glyph = 24'h26af22;
                6'd5:  glyph = 24'hf8e196;
                6'd6:  glyph = 24'h68e996;
                6'd7:  glyph = 24'hf12444;
                6'd8:  glyph = 24'h696996;
                6'd9:  glyph = 24'h699716;
                A:     glyph = 24'h69f999;
                B:     glyph = 24'he9e99e;
                C:     glyph = 24'h788887;
                D:     glyph = 24'he9999e;
                E:     glyph = 24'hf8e88f;
                F:     glyph = 24'hf8e888;
                G:     glyph = 24'h78b997;
                H:     glyph = 24'h99f999;
                I:     glyph = 24'h722227;
                K:     glyph = 24'h9acaa9;
                L:     glyph = 24'h88888f;
                N:     glyph = 24'h9db999;
                O:     glyph = 24'h699996;
                R:     glyph = 24'he9ea99;
                S:     glyph = 24'h78611e;
                T:     glyph = 24'hf22222;
                U:     glyph = 24'h999996;
                V:     glyph = 24'h999966;
                W:     glyph = 24'h999bf9;
                X:     glyph = 24'h996699;
                COLON: glyph = 24'h044044;
                default: glyph = 24'd0;
            endcase
        end
    endfunction

    reg inside_d, emphasize_d;
    reg [5:0] code_d;
    reg [2:0] glyph_x, glyph_y;
    wire [23:0] bitmap = glyph(code_d);
    reg [3:0] row;
    reg dot;
    always @* begin
        case (glyph_y)
            3'd1: row = bitmap[23:20];
            3'd2: row = bitmap[19:16];
            3'd3: row = bitmap[15:12];
            3'd4: row = bitmap[11:8];
            3'd5: row = bitmap[7:4];
            3'd6: row = bitmap[3:0];
            default: row = 4'd0;
        endcase
        case (glyph_x)
            3'd2: dot = row[3];
            3'd3: dot = row[2];
            3'd4: dot = row[1];
            3'd5: dot = row[0];
            default: dot = 1'b0;
        endcase
    end

    // The buffer samples this color beside its RAM data on the next edge.
    always @(posedge pix_clk) begin
        inside_d <= pix_reset_n && inside_panel;
        emphasize_d <= emphasize;
        code_d <= code;
        glyph_x <= x[3:1];
        glyph_y <= y[3:1];
    end
    assign overlay = pix_reset_n && inside_d;
    assign color = !overlay ? 16'h0000 : !dot ? 16'h0843 :
                   emphasize_d ? 16'hfd20 : 16'hffff;
endmodule
