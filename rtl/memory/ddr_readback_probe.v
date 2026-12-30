`timescale 1ns/1ps
// Destructive diagnostic of selected volatile DDR ranges, not a commit fence.
module ddr_readback_probe #(
    parameter EXTENDED = 0
) (
    input wire clk,
    input wire reset_n,
    input wire start,
    input wire link_ready,
    input wire [31:0] progress_budget,
    input wire [2:0] transport_fault,
    output wire busy,
    output wire passed,
    output reg [2:0] error_code,
    output wire cancel,
    output reg [31:0] sweeps_passed,
    output reg [4:0] bad_beats,
    output reg [27:0] first_bad_addr,
    output reg [255:0] first_expected,
    output reg [255:0] first_actual,
    output wire cmd_valid,
    input wire cmd_ready,
    output wire cmd_write,
    output wire [27:0] cmd_addr,
    output wire [3:0] cmd_len,
    output wire [3:0] cmd_id,
    output wire wr_valid,
    input wire wr_ready,
    output wire [255:0] wr_data,
    output wire [31:0] wr_strb,
    input wire rd_valid,
    output wire rd_ready,
    input wire [255:0] rd_data,
    input wire rd_last,
    input wire result_valid,
    output wire result_ready,
    input wire [1:0] result_status,
    input wire [3:0] result_id,
    input wire result_write
);
    localparam IDLE=3'd0, ISSUE=3'd1, SUPPLY=3'd2, CHECK=3'd3,
               RESULT=3'd4, DONE=3'd5, FAILED=3'd6;
    localparam FILL=2'd0, MASK=2'd1, VERIFY_MASK=2'd2, VERIFY_FILL=2'd3;
    localparam ZEROS=3'd0, ONES=3'd1, ALTERNATING=3'd2, ADDRESS=3'd3, PRBS=3'd4;
    localparam BAD_BUDGET=3'd1, LOST=3'd2, STALLED=3'd3, BAD_RESULT=3'd4,
               BAD_DATA=3'd5, BAD_LAST=3'd6;
    reg [2:0] state;
    reg [1:0] phase;
    localparam [2:0] LAST_SLOT = EXTENDED ? 3'd7 : 3'd3;
    reg [2:0] slot, pattern_select;
    reg [3:0] beat;
    reg [31:0] prbs;
    reg [31:0] budget_left, budget;

    wire online = reset_n && link_ready && transport_fault == 0;
    assign busy = state == ISSUE || state == SUPPLY || state == CHECK || state == RESULT;
    assign passed = online && state != FAILED && bad_beats == 0 &&
                    (EXTENDED ? sweeps_passed != 0 : state == DONE);
    assign cancel = state == FAILED;
    assign cmd_valid = state == ISSUE && online;
    assign cmd_write = phase == FILL || phase == MASK;
    // 10 column, 15 row, 3 bank bits; one native address unit is four bytes.
    // Adjacent bursts straddle boundaries without any single burst crossing one.
    function [27:0] block_addr;
        input [2:0] block;
        begin
            case (block)
                3'd0: block_addr = 28'h0000380;
                3'd1: block_addr = 28'h0000400;
                3'd2: block_addr = 28'h0002380;
                3'd3: block_addr = 28'h0002400;
                3'd4: block_addr = 28'h1ffff80;
                3'd5: block_addr = 28'h2000000;
                3'd6: block_addr = 28'hfffff80;
                3'd7: block_addr = 28'h0000000;
            endcase
        end
    endfunction
    assign cmd_addr = block_addr(slot);
    assign cmd_len = 4'd15;
    wire masked = phase == MASK || phase == VERIFY_MASK;
    assign cmd_id = EXTENDED ? {masked, slot} : {phase, slot[1:0]};
    assign wr_valid = state == SUPPLY && online;
    assign rd_ready = state == CHECK && online;
    assign result_ready = online && (state == RESULT || state == FAILED);
    wire cmd_fire = cmd_valid && cmd_ready;
    wire wr_fire = wr_valid && wr_ready;
    wire rd_fire = rd_valid && rd_ready;
    wire result_fire = result_valid && result_ready;
    wire progress = cmd_fire || wr_fire || rd_fire || result_fire;
    wire [27:0] beat_addr = cmd_addr + {21'b0, beat, 3'b0};
    wire [31:0] mask = (beat[0] ^ (EXTENDED && sweeps_passed[0])) ?
                       32'haaaaaaaa : 32'h55555555;
    wire [255:0] original;
    wire [255:0] expected;
    assign wr_strb = phase == MASK ? mask : 32'hffffffff;

    genvar word_no, byte_no;
    generate
        if (EXTENDED) begin : extended_pattern
            for (word_no=0; word_no<8; word_no=word_no+1) begin : word_pattern
                localparam [3:0] WORD_TAG = word_no;
                localparam [31:0] WORD_SALT = word_no * 32'h9e3779b9;
                reg [31:0] value;
                always @* begin
                    case (pattern_select)
                        ZEROS:       value = 32'h0;
                        ONES:        value = 32'hffffffff;
                        ALTERNATING: value = beat[0] ? 32'haaaaaaaa : 32'h55555555;
                        ADDRESS:     value = {beat_addr, WORD_TAG};
                        PRBS:        value = (prbs << (word_no*4)) |
                                             (prbs >> (32-word_no*4));
                        default:     value = 32'h0;
                    endcase
                end
                assign original[word_no*32 +: 32] = pattern_select == PRBS ?
                                                   value ^ WORD_SALT : value;
            end
        end else begin : basic_pattern
            for (byte_no=0; byte_no<32; byte_no=byte_no+1) begin : byte_pattern
                localparam [7:0] BYTE_TAG = (byte_no * 8'h3d) ^ 8'h96;
                assign original[byte_no*8 +: 8] = {slot[1:0],beat,2'b00} ^ BYTE_TAG;
            end
        end
        for (byte_no=0; byte_no<32; byte_no=byte_no+1) begin : masked_byte
            assign expected[byte_no*8 +: 8] = (phase == VERIFY_MASK && mask[byte_no]) ?
                                             ~original[byte_no*8 +: 8] :
                                              original[byte_no*8 +: 8];
        end
    endgenerate
    assign wr_data = phase == MASK ? ~original : original;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= IDLE;
            error_code <= 0;
            phase <= FILL;
            slot <= 0;
            pattern_select <= ZEROS;
            beat <= 0;
            prbs <= 0;
            budget <= 0;
            budget_left <= 0;
            sweeps_passed <= 0;
            bad_beats <= 0;
            first_bad_addr <= 0;
            first_expected <= 0;
            first_actual <= 0;
        end else if ((busy || state == DONE) && !online) begin
            error_code <= LOST;
            state <= FAILED;
        end else if (busy && result_valid && state != RESULT) begin
            error_code <= BAD_RESULT;
            state <= FAILED;
        end else if (busy && !progress && budget_left == 1) begin
            error_code <= STALLED;
            state <= FAILED;
        end else begin
            if (busy) budget_left <= progress ? budget : budget_left - 1'b1;
            case (state)
                IDLE: if (start && online) begin
                    if (progress_budget == 0) begin
                        error_code <= BAD_BUDGET;
                        state <= FAILED;
                    end else begin
                        budget <= progress_budget;
                        budget_left <= progress_budget;
                        state <= ISSUE;
                    end
                end
                ISSUE: if (cmd_fire) begin
                    beat <= 0;
                    prbs <= {8'hb5, sweeps_passed[15:0], slot, 5'b10101};
                    state <= cmd_write ? SUPPLY : CHECK;
                end
                SUPPLY: if (wr_fire) begin
                    beat <= beat+1'b1;
                    prbs <= (prbs >> 1) ^ (prbs[0] ? 32'h80200003 : 32'h0);
                    if (beat == 15) state <= RESULT;
                end
                CHECK: if (rd_fire) begin
                    if (rd_last == (beat == 15)) begin
                        beat <= beat+1'b1;
                        prbs <= (prbs >> 1) ^ (prbs[0] ? 32'h80200003 : 32'h0);
                        if (beat == 15) state <= RESULT;
                        if (rd_data == expected) begin
                            // Leave sticky evidence unchanged on matching beats.
                        end else begin
                            bad_beats <= bad_beats + 1'b1;
                            if (bad_beats == 0) begin
                                first_bad_addr <= beat_addr;
                                first_expected <= expected;
                                first_actual <= rd_data;
                            end
                            // Complete this read before stopping; count all its bad beats.
                            if (!EXTENDED) begin
                                error_code <= BAD_DATA;
                                state <= FAILED;
                            end
                        end
                    end else begin
                        error_code <= BAD_LAST;
                        state <= FAILED;
                    end
                end
                RESULT: if (result_fire) begin
                    if (result_status != 0 || result_id != cmd_id || result_write != cmd_write) begin
                        error_code <= BAD_RESULT;
                        state <= FAILED;
                    end else if (bad_beats != 0) begin
                        error_code <= BAD_DATA;
                        state <= FAILED;
                    end else begin
                        state <= ISSUE;
                        slot <= slot == LAST_SLOT ? 3'd0 : slot+1'b1;
                        if (slot == LAST_SLOT) begin
                            case (phase)
                                FILL:        phase <= EXTENDED ? VERIFY_FILL : MASK;
                                VERIFY_FILL: phase <= MASK;
                                MASK:        phase <= VERIFY_MASK;
                                VERIFY_MASK: begin
                                    phase <= FILL;
                                    if (!EXTENDED || pattern_select == PRBS) begin
                                        pattern_select <= ZEROS;
                                        if (!(&sweeps_passed)) sweeps_passed <= sweeps_passed+1'b1;
                                        if (!EXTENDED) state <= DONE;
                                    end else begin
                                        pattern_select <= pattern_select+1'b1;
                                    end
                                end
                            endcase
                        end
                    end
                end
                DONE, FAILED: ;
                default: begin
                    error_code <= BAD_RESULT;
                    state <= FAILED;
                end
            endcase
        end
    end
endmodule
