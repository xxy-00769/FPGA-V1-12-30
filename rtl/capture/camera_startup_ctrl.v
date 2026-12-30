`timescale 1ns/1ps
// Reset-only sequencer for the reference module's externally powered 24MHz XCLK.
// Both ready inputs are qualified persistent levels in clk, not physical probes.
module camera_startup_ctrl #(
    parameter integer CLOCK_HZ = 50000000
) (
    input wire clk,
    input wire reset_n,
    input wire power_ready,
    input wire xclk_ready,
    output reg sensor_reset_n,
    output reg startup_ready,
    output reg [2:0] phase
);
    localparam [2:0] WAIT_CONDITIONS=0, POWER_SETTLE=1, RESET_HOLD=2,
                     SCCB_SETTLE=3, READY=4;
    localparam integer MS_CYCLES = CLOCK_HZ / 1000 + ((CLOCK_HZ % 1000) != 0);
    localparam integer POWER_CYCLES = MS_CYCLES * 5;
    localparam integer RESET_CYCLES = MS_CYCLES;
    localparam integer SCCB_CYCLES = MS_CYCLES * 20;
    localparam integer COUNT_WIDTH = SCCB_CYCLES < 2 ? 1 : $clog2(SCCB_CYCLES);
    reg [COUNT_WIDTH-1:0] count;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            phase <= WAIT_CONDITIONS;
            count <= 0;
            sensor_reset_n <= 0;
            startup_ready <= 0;
        end else if (!power_ready || !xclk_ready) begin
            phase <= WAIT_CONDITIONS;
            count <= 0;
            sensor_reset_n <= 0;
            startup_ready <= 0;
        end else case (phase)
            WAIT_CONDITIONS: begin
                count <= 0;
                phase <= POWER_SETTLE;
            end
            POWER_SETTLE: begin
                if (count == POWER_CYCLES - 1) begin
                    count <= 0;
                    phase <= RESET_HOLD;
                end else count <= count + 1'b1;
            end
            RESET_HOLD: begin
                if (count == RESET_CYCLES - 1) begin
                    count <= 0;
                    sensor_reset_n <= 1;
                    phase <= SCCB_SETTLE;
                end else count <= count + 1'b1;
            end
            SCCB_SETTLE: begin
                if (count == SCCB_CYCLES - 1) begin
                    count <= 0;
                    startup_ready <= 1;
                    phase <= READY;
                end else count <= count + 1'b1;
            end
            READY: count <= 0;
            default: begin
                phase <= WAIT_CONDITIONS;
                count <= 0;
                sensor_reset_n <= 0;
                startup_ready <= 0;
            end
        endcase
    end

    // synthesis translate_off
    initial begin
        if (CLOCK_HZ < 1) $fatal(1, "CLOCK_HZ must be positive");
    end
    // synthesis translate_on
endmodule
