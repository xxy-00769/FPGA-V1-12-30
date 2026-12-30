`timescale 1ns/1ps
// Reuse the linkage stimulus/scoreboard, but elaborate production frontends.
// CASE_ID denotes separate fault scenarios, not extra physical cameras.
module camera_frontend_tb;
    reg ctrl_clk=0;
    always #500 ctrl_clk=!ctrl_clk;
    wire [1:0] finished;
    camera_link_case #(.USE_FRONTEND(1)) normal (
        .ctrl_clk(ctrl_clk), .finished(finished[0])
    );
    camera_link_case #(.CASE_ID(1), .USE_FRONTEND(1)) rear_id_failure (
        .ctrl_clk(ctrl_clk), .finished(finished[1])
    );
    initial begin
        wait (&finished);
        $display("PASS camera_frontend_tb");
        $finish;
    end
    initial begin
        #2000000000;
        $fatal(1, "camera_frontend_tb timeout");
    end
endmodule
