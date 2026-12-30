`timescale 1ns/1ps
// Reference 720p register profile, not a measured frame-rate guarantee.
// ffffNN means wait NN milliseconds; it is never sent as a register write.
module camera_ov5640_profile #(
    parameter ROTATE_180 = 0,
    parameter OFFICE_WB = 0,
    parameter LIMIT_GAIN = 0,
    parameter SENSOR_COLOR_BAR = 0,
    parameter SIMPLE_AWB = 0,
    parameter EV_TRIM = 0
) (
    input wire [8:0] index,
    output reg [23:0] entry,
    output wire entry_valid,
    input wire [5:0] check_index,
    output reg [23:0] check_entry,
    output wire [7:0] check_mask,
    output wire check_valid,
    output wire check_last,
    output wire entry_last
);
    localparam [8:0] BASE_LAST_INDEX = OFFICE_WB ? 9'd268 : 9'd258;
    localparam [8:0] LAST_INDEX = BASE_LAST_INDEX + (SENSOR_COLOR_BAR ? 9'd1 : 9'd0);
    localparam [5:0] GAIN_CHECK = OFFICE_WB ? 6'd45 : 6'd38;
    localparam [5:0] COLOR_BAR_CHECK = GAIN_CHECK + (LIMIT_GAIN ? 6'd2 : 6'd0);
    localparam [5:0] SIMPLE_AWB_CHECK = COLOR_BAR_CHECK + (SENSOR_COLOR_BAR ? 6'd1 : 6'd0);
    localparam [5:0] EV_TRIM_CHECK = SIMPLE_AWB_CHECK + (SIMPLE_AWB ? 6'd3 : 6'd0);
    localparam [5:0] LAST_CHECK_INDEX = EV_TRIM_CHECK + (EV_TRIM ? 6'd1 : 6'd0);
    localparam [23:0] GAIN_CAP = 24'h3a197c;
    localparam [23:0] COLOR_BAR_WORD = 24'h503d80; // OV5640 Table 7-21: standard eight bars.
    assign entry_valid = index <= LAST_INDEX;
    assign entry_last = index == LAST_INDEX;
    assign check_valid = check_index <= LAST_CHECK_INDEX;
    assign check_last = check_index == LAST_CHECK_INDEX;

    // DVP application guide 4.9.5: one atomic office-light preset, not
    // a calibration for outdoor operation. Share the words with readback.
    function [23:0] office_word;
        input [8:0] offset;
        begin
            case (offset)
                0: office_word = 24'h340601;
                1: office_word = 24'h340005;
                2: office_word = 24'h340148;
                3: office_word = 24'h340204;
                4: office_word = 24'h340300;
                5: office_word = 24'h340407;
                6: office_word = 24'h3405cf;
                default: office_word = 0;
            endcase
        end
    endfunction

    // Do not compare reserved/debug fields or the write-only group command.
    assign check_mask = (check_index == 34) ? 8'h2c :
                        (check_index == 35) ? 8'h1c :
                        (check_index == 36) ? 8'h7f :
                        (check_index == 37) ? 8'hf0 :
                        (check_entry[23:8] == 16'h3406) ? 8'h01 :
                        (check_entry[23:8] == 16'h3400 ||
                         check_entry[23:8] == 16'h3402 ||
                         check_entry[23:8] == 16'h3404) ? 8'h0f :
                        (check_entry[23:8] == 16'h3a18) ? 8'h03 :
                        (check_entry[23:8] == 16'h5000) ? 8'ha7 :
                        (check_entry[23:8] == 16'h5183) ? 8'hfc :
                        (check_index == LAST_CHECK_INDEX) ? 8'hc0 : 8'hff;
    always @* begin
        case (index)
            0: entry=24'h310311; 1: entry=24'h300882;
            2: entry=24'hffff64; 3: entry=24'h300842;
            4: entry=24'h310303; 5: entry=24'h3017ff;
            6: entry=24'h3018ff; 7: entry=24'h30341a;
            8: entry=24'h303713; 9: entry=24'h310801;
            10: entry=24'h363036; 11: entry=24'h36310e;
            12: entry=24'h3632e2; 13: entry=24'h363312;
            14: entry=24'h3621e0; 15: entry=24'h3704a0;
            16: entry=24'h37035a; 17: entry=24'h371578;
            18: entry=24'h371701; 19: entry=24'h370b60;
            20: entry=24'h37051a; 21: entry=24'h390502;
            22: entry=24'h390610; 23: entry=24'h39010a;
            24: entry=24'h373112; 25: entry=24'h360008;
            26: entry=24'h360133; 27: entry=24'h302d60;
            28: entry=24'h362052; 29: entry=24'h371b20;
            30: entry=24'h471c50; 31: entry=24'h3a1343;
            32: entry=24'h3a1800; 33: entry=24'h3a19f8;
            34: entry=24'h363513; 35: entry=24'h363603;
            36: entry=24'h363440; 37: entry=24'h362201;
            38: entry=24'h3c0134; 39: entry=24'h3c0428;
            40: entry=24'h3c0598; 41: entry=24'h3c0600;
            42: entry=24'h3c0708; 43: entry=24'h3c0800;
            44: entry=24'h3c091c; 45: entry=24'h3c0a9c;
            46: entry=24'h3c0b40; 47: entry=24'h381000;
            48: entry=24'h381110; 49: entry=24'h381200;
            50: entry=24'h370864; 51: entry=24'h400102;
            52: entry=24'h40051a; 53: entry=24'h300000;
            54: entry=24'h3004ff; 55: entry=24'h300e58;
            56: entry=24'h302e00; 57: entry=24'h430060;
            58: entry=24'h501f01; 59: entry=24'h440e00;
            60: entry=24'h5000a7; 61: entry=24'h3a0f30;
            62: entry=24'h3a1028; 63: entry=24'h3a1b30;
            64: entry=24'h3a1e26; 65: entry=24'h3a1160;
            66: entry=24'h3a1f14; 67: entry=24'h580023;
            68: entry=24'h580114; 69: entry=24'h58020f;
            70: entry=24'h58030f; 71: entry=24'h580412;
            72: entry=24'h580526; 73: entry=24'h58060c;
            74: entry=24'h580708; 75: entry=24'h580805;
            76: entry=24'h580905; 77: entry=24'h580a08;
            78: entry=24'h580b0d; 79: entry=24'h580c08;
            80: entry=24'h580d03; 81: entry=24'h580e00;
            82: entry=24'h580f00; 83: entry=24'h581003;
            84: entry=24'h581109; 85: entry=24'h581207;
            86: entry=24'h581303; 87: entry=24'h581400;
            88: entry=24'h581501; 89: entry=24'h581603;
            90: entry=24'h581708; 91: entry=24'h58180d;
            92: entry=24'h581908;
            93: entry=24'h581a05; 94: entry=24'h581b06;
            95: entry=24'h581c08; 96: entry=24'h581d0e;
            97: entry=24'h581e29; 98: entry=24'h581f17;
            99: entry=24'h582011; 100: entry=24'h582111;
            101: entry=24'h582215; 102: entry=24'h582328;
            103: entry=24'h582446; 104: entry=24'h582526;
            105: entry=24'h582608; 106: entry=24'h582726;
            107: entry=24'h582864; 108: entry=24'h582926;
            109: entry=24'h582a24; 110: entry=24'h582b22;
            111: entry=24'h582c24; 112: entry=24'h582d24;
            113: entry=24'h582e06; 114: entry=24'h582f22;
            115: entry=24'h583040; 116: entry=24'h583142;
            117: entry=24'h583224; 118: entry=24'h583326;
            119: entry=24'h583424; 120: entry=24'h583522;
            121: entry=24'h583622; 122: entry=24'h583726;
            123: entry=24'h583844; 124: entry=24'h583924;
            125: entry=24'h583a26; 126: entry=24'h583b28;
            127: entry=24'h583c42; 128: entry=24'h583dce;
            129: entry=24'h5180ff; 130: entry=24'h5181f2;
            131: entry=24'h518200; 132: entry=24'h518314;
            133: entry=24'h518425; 134: entry=24'h518524;
            135: entry=24'h518609; 136: entry=24'h518709;
            137: entry=24'h518809; 138: entry=24'h518975;
            139: entry=24'h518a54; 140: entry=24'h518be0;
            141: entry=24'h518cb2; 142: entry=24'h518d42;
            143: entry=24'h518e3d; 144: entry=24'h518f56;
            145: entry=24'h519046; 146: entry=24'h5191f8;
            147: entry=24'h519204; 148: entry=24'h519370;
            149: entry=24'h5194f0; 150: entry=24'h5195f0;
            151: entry=24'h519603; 152: entry=24'h519701;
            153: entry=24'h519804; 154: entry=24'h519912;
            155: entry=24'h519a04; 156: entry=24'h519b00;
            157: entry=24'h519c06; 158: entry=24'h519d82;
            159: entry=24'h519e38; 160: entry=24'h548001;
            161: entry=24'h548108; 162: entry=24'h548214;
            163: entry=24'h548328; 164: entry=24'h548451;
            165: entry=24'h548565; 166: entry=24'h548671;
            167: entry=24'h54877d; 168: entry=24'h548887;
            169: entry=24'h548991; 170: entry=24'h548a9a;
            171: entry=24'h548baa; 172: entry=24'h548cb8;
            173: entry=24'h548dcd; 174: entry=24'h548edd;
            175: entry=24'h548fea; 176: entry=24'h54901d;
            177: entry=24'h53811e; 178: entry=24'h53825b;
            179: entry=24'h538308; 180: entry=24'h53840a;
            181: entry=24'h53857e; 182: entry=24'h538688;
            183: entry=24'h53877c; 184: entry=24'h53886c;
            185: entry=24'h538910; 186: entry=24'h538a01;
            187: entry=24'h538b98; 188: entry=24'h558006;
            189: entry=24'h558340; 190: entry=24'h558410;
            191: entry=24'h558910; 192: entry=24'h558a00;
            193: entry=24'h558bf8; 194: entry=24'h501d40;
            195: entry=24'h530008; 196: entry=24'h530130;
            197: entry=24'h530210; 198: entry=24'h530300;
            199: entry=24'h530408; 200: entry=24'h530530;
            201: entry=24'h530608; 202: entry=24'h530716;
            203: entry=24'h530908; 204: entry=24'h530a30;
            205: entry=24'h530b04; 206: entry=24'h530c06;
            207: entry=24'h502500; 208: entry=24'h300802;
            209: entry=24'h303521; 210: entry=24'h303669;
            211: entry=24'h3c0708;
            212: entry=ROTATE_180 ? 24'h382041 : 24'h382047;
            213: entry=ROTATE_180 ? 24'h382106 : 24'h382100;
            214: entry=24'h381431; 215: entry=24'h381531;
            216: entry=24'h380000; 217: entry=24'h380100;
            218: entry=24'h380200; 219: entry=24'h3803fa;
            220: entry=24'h38040a; 221: entry=24'h38053f;
            222: entry=24'h380606; 223: entry=24'h3807a9;
            224: entry=24'h380805; 225: entry=24'h380900;
            226: entry=24'h380a02; 227: entry=24'h380bd0;
            228: entry=24'h380c07; 229: entry=24'h380d64;
            230: entry=24'h380e02; 231: entry=24'h380fe4;
            232: entry=24'h381304; 233: entry=24'h361800;
            234: entry=24'h361229; 235: entry=24'h370952;
            236: entry=24'h370c03; 237: entry=24'h3a0202;
            238: entry=24'h3a03e0; 239: entry=24'h3a0800;
            240: entry=24'h3a096f; 241: entry=24'h3a0a00;
            242: entry=24'h3a0b5c; 243: entry=24'h3a0e06;
            244: entry=24'h3a0d08; 245: entry=24'h3a1402;
            246: entry=24'h3a15e0; 247: entry=24'h400402;
            248: entry=24'h30021c; 249: entry=24'h3006c3;
            250: entry=24'h471303; 251: entry=24'h440704;
            252: entry=24'h460b37; 253: entry=24'h460c20;
            254: entry=24'h483716; 255: entry=24'h382404;
            256: entry=24'h500183; 257: entry=24'h350300;
            258: entry=24'hffff64;
            default: entry=0;
        endcase
        // Keep auto exposure/gain and the original frame interval. Limit
        // only the maximum gain, before wakeup. Group 3 launches in stream.
        if (LIMIT_GAIN && index == 33) entry = GAIN_CAP;
        if (SIMPLE_AWB) begin
            case (index)
                60:  entry = 24'h500027; // Disable mismatched 2011 LENC; keep RAW GMA/BPC/WPC/CIP.
                130: entry = 24'h518158; // Datasheet Simple AWB control default.
                131: entry = 24'h518211; // Datasheet Simple AWB counter default.
                132: entry = 24'h518380; // Bit[7]=1: Simple AWB (gray-world, lens-independent).
                146: entry = 24'h5191ff; // Full AWB top limit.
                147: entry = 24'h519200; // Full AWB bottom limit.
                148: entry = 24'h5193f0; // Restore symmetric Red limit (0xF0, matching G/B).
                152: entry = 24'h519702; // Datasheet Simple AWB local limit default.
                159: entry = 24'h519e00; // Datasheet Simple AWB stable select default.
                default: ;
            endcase
        end
        // Optional -0.5 EV AEC target trim (halfway between App Guide EV -1 and EV -2)
        // for tighter contrast and lower highlight washout under indoor LED lighting.
        if (EV_TRIM) begin
            case (index)
                61: entry = 24'h3a0f28;
                62: entry = 24'h3a1020;
                63: entry = 24'h3a1b28;
                64: entry = 24'h3a1e1e;
                65: entry = 24'h3a1150;
                66: entry = 24'h3a1f10;
                default: ;
            endcase
        end
        if (OFFICE_WB && index >= 258 && index <= BASE_LAST_INDEX) begin
            if (index == 258) entry = 24'h321203;
            else if (index == 266) entry = 24'h321213;
            else if (index == 267) entry = 24'h3212a3;
            else if (index == BASE_LAST_INDEX) entry = 24'hffff64;
            else entry = office_word(index - 9'd259);
        end
        // The initializer finishes its write table only after a delay entry.
        if (SENSOR_COLOR_BAR && index == BASE_LAST_INDEX) entry = COLOR_BAR_WORD;
        else if (SENSOR_COLOR_BAR && entry_last) entry = 24'hffff64;
    end
    always @* begin
        case (check_index)
            0: check_entry=24'h380805; 1: check_entry=24'h380900;
            2: check_entry=24'h380a02; 3: check_entry=24'h380bd0;
            4: check_entry=24'h501f01; 5: check_entry=24'h430060;
            6: check_entry=24'h30341a; 7: check_entry=24'h303521;
            8: check_entry=24'h303669; 9: check_entry=24'h303713;
            10: check_entry=24'h310801; 11: check_entry=24'h382404;
            12: check_entry=24'h460c20;
            13: check_entry=ROTATE_180 ? 24'h382041 : 24'h382047;
            14: check_entry=ROTATE_180 ? 24'h382106 : 24'h382100;
            15: check_entry=24'h381431; 16: check_entry=24'h381531;
            17: check_entry=24'h500183; 18: check_entry=24'h380c07;
            19: check_entry=24'h380d64; 20: check_entry=24'h380e02;
            21: check_entry=24'h380fe4; 22: check_entry=24'h380000;
            23: check_entry=24'h380100; 24: check_entry=24'h380200;
            25: check_entry=24'h3803fa; 26: check_entry=24'h38040a;
            27: check_entry=24'h38053f; 28: check_entry=24'h380606;
            29: check_entry=24'h3807a9; 30: check_entry=24'h381304;
            31: check_entry=24'h30021c; 32: check_entry=24'h3006c3;
            33: check_entry=24'h350300; 34: check_entry=24'h474020;
            35: check_entry=24'h300e58; 36: check_entry=24'h3017ff;
            37: check_entry=24'h3018ff;
            LAST_CHECK_INDEX: check_entry=24'h300802;
            default: check_entry=0;
        endcase
        if (OFFICE_WB && check_index >= 38 && check_index < GAIN_CHECK)
            check_entry = office_word({3'b0, check_index} - 9'd38);
        if (LIMIT_GAIN && check_index == GAIN_CHECK) check_entry = 24'h3a1800;
        if (LIMIT_GAIN && check_index == GAIN_CHECK + 6'd1) check_entry = GAIN_CAP;
        if (SENSOR_COLOR_BAR && check_index == COLOR_BAR_CHECK) check_entry = COLOR_BAR_WORD;
        if (SIMPLE_AWB && check_index == SIMPLE_AWB_CHECK) check_entry = 24'h500027;
        if (SIMPLE_AWB && check_index == SIMPLE_AWB_CHECK + 6'd1) check_entry = 24'h518380;
        if (SIMPLE_AWB && check_index == SIMPLE_AWB_CHECK + 6'd2) check_entry = 24'h5193f0;
        if (EV_TRIM && check_index == EV_TRIM_CHECK) check_entry = 24'h3a0f28;
    end
endmodule
