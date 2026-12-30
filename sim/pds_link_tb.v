`timescale 1ns/1ps
module pds_link_tb;
    reg primitive_input = 0;
    wire buffered, inverted;

    GTP_GRS GRS_INST (.GRS_N(1'b1));
    GTP_BUF buffer_check (.I(primitive_input), .Z(buffered));
    GTP_INV inverter_check (.I(buffered), .Z(inverted));
    reset_cdc_tb reset_checks ();

    initial begin
        #2;
        if (buffered !== 0 || inverted !== 1)
            $fatal(1, "PDS primitive low-input check failed");
        primitive_input = 1;
        #2;
        if (buffered !== 1 || inverted !== 0)
            $fatal(1, "PDS primitive high-input check failed");
        primitive_input = 0;
        #2;
        if (buffered !== 0 || inverted !== 1)
            $fatal(1, "PDS primitive recovery check failed");
        $display("PASS pds_primitive_smoke");
    end
endmodule
