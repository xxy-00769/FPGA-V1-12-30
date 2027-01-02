`timescale 1ns/1ps

// 4-key hardware debouncer and interactive mode controller (sys_clk domain, 50 MHz).
// All MES50HP onboard user keys (KEY1..KEY4 = K18, L15, J17, K16) are active-LOW
// with external 3.3V pull-ups.
//   KEY1: Cycle real-time ISP mode: 0=RAW -> 1=GRAY -> 2=GAUSS -> 3=SOBEL -> 4=EDGE+
//   KEY2: Cycle ADAS warning demo : 0=SAFE -> 1=FCW -> 2=BSW -> 3=RCW
//   KEY3: Toggle CAM0 split-screen comparison (FULL <-> SPLIT: left RAW | right ISP)
//   KEY4: Reset all modes back to defaults (RAW + FULL + SAFE)
module key_ctrl #(
    parameter integer DEB_CYCLES   = 1000000, // 20 ms @ 50 MHz
    parameter integer BLINK_CYCLES = 6250000, // ~4 Hz alert blink toggle @ 50 MHz
    parameter integer ACK_CYCLES   = 7500000  // 150 ms key-press LED flash @ 50 MHz
) (
    input  wire       sys_clk,
    input  wire       sys_reset_n,
    input  wire [3:0] key_n,

    output reg  [2:0] isp_mode,
    output reg        isp_split,
    output reg  [1:0] warn_mode,
    output reg        warn_blink,
    output reg        key_ack_led
);
    // 2-stage async synchronizer per key (active-low -> invert after sync)
    wire [3:0] key_sync_n;
    genvar i;
    generate for (i = 0; i < 4; i = i + 1) begin : key_sync
        cdc_bit_sync u_sync (
            .clk(sys_clk),
            .reset_n(sys_reset_n),
            .async_level(key_n[i]),
            .level(key_sync_n[i])
        );
    end endgenerate

    reg [19:0] deb_cnt [0:3];
    reg [3:0]  key_stable_n;
    reg [3:0]  key_stable_d;
    wire [3:0] key_press = key_stable_d & ~key_stable_n; // clean 1-cycle falling-edge pulse

    integer k;
    always @(posedge sys_clk or negedge sys_reset_n) begin
        if (!sys_reset_n) begin
            for (k = 0; k < 4; k = k + 1) deb_cnt[k] <= 20'd0;
            key_stable_n <= 4'b1111;
            key_stable_d <= 4'b1111;
        end else begin
            key_stable_d <= key_stable_n;
            for (k = 0; k < 4; k = k + 1) begin
                if (key_sync_n[k] == key_stable_n[k]) begin
                    deb_cnt[k] <= 20'd0;
                end else if (deb_cnt[k] >= DEB_CYCLES - 1) begin
                    key_stable_n[k] <= key_sync_n[k];
                    deb_cnt[k] <= 20'd0;
                end else begin
                    deb_cnt[k] <= deb_cnt[k] + 20'd1;
                end
            end
        end
    end

    reg [23:0] blink_cnt;
    reg [23:0] ack_cnt;

    always @(posedge sys_clk or negedge sys_reset_n) begin
        if (!sys_reset_n) begin
            isp_mode    <= 3'd0; // RAW
            isp_split   <= 1'b0; // FULL
            warn_mode   <= 2'd0; // SAFE
            blink_cnt   <= 24'd0;
            warn_blink  <= 1'b0;
            ack_cnt     <= 24'd0;
            key_ack_led <= 1'b0;
        end else begin
            // Alert blink generator (~4 Hz)
            if (blink_cnt >= BLINK_CYCLES - 1) begin
                blink_cnt  <= 24'd0;
                warn_blink <= ~warn_blink;
            end else begin
                blink_cnt <= blink_cnt + 24'd1;
            end

            // Key-press visual feedback timer (150 ms)
            if (|key_press) begin
                ack_cnt     <= 24'd0;
                key_ack_led <= 1'b1;
            end else if (key_ack_led) begin
                if (ack_cnt >= ACK_CYCLES - 1) begin
                    ack_cnt     <= 24'd0;
                    key_ack_led <= 1'b0;
                end else begin
                    ack_cnt <= ack_cnt + 24'd1;
                end
            end

            // Mode state transitions
            if (key_press[3]) begin
                // KEY4: reset all modes to clean default
                isp_mode  <= 3'd0;
                isp_split <= 1'b0;
                warn_mode <= 2'd0;
            end else begin
                if (key_press[0]) begin
                    isp_mode <= (isp_mode >= 3'd4) ? 3'd0 : (isp_mode + 3'd1);
                end
                if (key_press[1]) begin
                    warn_mode <= warn_mode + 2'd1;
                end
                if (key_press[2]) begin
                    isp_split <= ~isp_split;
                end
            end
        end
    end
endmodule
