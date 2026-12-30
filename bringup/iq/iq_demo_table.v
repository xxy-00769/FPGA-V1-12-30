`timescale 1ns/1ps
// Adapter ONLY for the demo writer. Keep its original 100 placeholder
// transactions; never send the new initializer's millisecond wait tokens.
module iq_demo_table #(
    parameter OFFICE_WB = 0,
    parameter LIMIT_GAIN = 0
) (
    input wire [8:0] reg_index,
    output wire [23:0] reg_data,
    output wire table_done
);
    wire placeholder = reg_index >= 2 && reg_index < 102;
    wire [8:0] index = (reg_index < 2) ? reg_index :
                       placeholder ? 9'd2 : reg_index - 9'd99;
    wire [23:0] entry;
    wire entry_last, entry_valid;
    camera_ov5640_profile #(
        .OFFICE_WB(OFFICE_WB), .LIMIT_GAIN(LIMIT_GAIN)
    ) profile (
        .index(index), .entry(entry), .entry_valid(entry_valid), .entry_last(entry_last),
        .check_index(6'd0), .check_entry(), .check_mask(), .check_valid(), .check_last()
    );
    assign table_done = entry_last || !entry_valid;
    assign reg_data = (placeholder || table_done) ? 24'hffffff : entry;
endmodule
