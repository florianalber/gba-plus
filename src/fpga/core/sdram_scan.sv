//
// sdram_scan.sv - on-device SDRAM clock phase scan (diagnostic builds only)
//
// Built only when K3V_SDRAM_SCAN is defined. The GBA core stays in reset.
// The scan walks the dram_clk phase once around the clock period in 48 PLL
// steps (1/8 VCO period = 207 ps each), and at every step
//   1. re-initialises the SDRAM (a bad phase may have garbled its mode
//      register),
//   2. writes TEST_ENTRIES pseudo-random 64-bit entries through channel 3,
//   3. reads them back and compares.
// The result is drawn into the framebuffer as one bar per phase step:
//   green  = every pass so far was error free
//   red    = every pass so far had errors
//   yellow = mixed (marginal)
//   grey   = not tested yet
// The build's own phase (step 0) sits in the middle of the picture under the
// white marker; steps to the right are later clock phases, steps to the left
// earlier ones. After 48 steps the phase is back where it started and the
// scan repeats, accumulating results.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//

// ---------------------------------------------------------------------------
// One PLL phase step per request toggle. Runs on the PLL's scan clock.
// ---------------------------------------------------------------------------
module pll_phase_stepper (
    input  wire scanclk,
    input  wire req_toggle,      // any domain, toggles once per requested step
    output reg  ack_toggle = 0,  // follows req_toggle when the step is done
    output reg  timeout    = 0,  // sticky: phase_done did not behave as expected

    output reg  phase_en   = 0,
    input  wire phase_done
);
    reg  [2:0] req_sync  = 0;
    reg  [1:0] done_sync = 2'b11;
    reg  [1:0] state     = 0;
    reg [11:0] count     = 0;

    localparam S_IDLE = 2'd0, S_PULSE = 2'd1, S_WAIT_LOW = 2'd2, S_WAIT_HIGH = 2'd3;

    always @(posedge scanclk) begin
        req_sync  <= {req_sync[1:0], req_toggle};
        done_sync <= {done_sync[0], phase_done};
        count     <= count + 1'd1;

        case (state)
            S_IDLE: begin
                phase_en <= 0;
                count    <= 0;
                if (req_sync[2] != ack_toggle) begin
                    phase_en <= 1;
                    state    <= S_PULSE;
                end
            end
            // phase_en high for two scan clocks
            S_PULSE: if (count == 12'd1) begin
                phase_en <= 0;
                count    <= 0;
                state    <= S_WAIT_LOW;
            end
            // phase_done drops while the PLL shifts ...
            S_WAIT_LOW: begin
                if (!done_sync[1]) begin
                    count <= 0;
                    state <= S_WAIT_HIGH;
                end else if (&count) begin
                    timeout <= 1;
                    state   <= S_WAIT_HIGH;
                    count   <= 0;
                end
            end
            // ... and returns when the step is complete
            S_WAIT_HIGH: begin
                if (done_sync[1] && count >= 12'd8) begin
                    ack_toggle <= req_sync[2];
                    state      <= S_IDLE;
                end else if (&count) begin
                    timeout    <= 1;
                    ack_toggle <= req_sync[2];
                    state      <= S_IDLE;
                end
            end
        endcase
    end
endmodule


// ---------------------------------------------------------------------------
// Scan sequencer and picture
// ---------------------------------------------------------------------------
module sdram_scan #(
    parameter int unsigned TEST_ENTRIES = 4096,   // 64-bit entries per phase step
    parameter int unsigned STEPS        = 48      // PLL steps per dram_clk period
) (
    input  wire        clk,            // clk_sys
    input  wire        reset,          // PLL not locked
    input  wire        start,          // ROM download finished, SDRAM is free

    // PLL phase stepper handshake (toggles, cross to the scan clock)
    output reg         step_req = 0,
    input  wire        step_ack,
    input  wire        step_timeout,

    // SDRAM controller
    output reg         sdram_reset = 1,
    input  wire        sdram_ready,
    output reg         ch3_rd = 0,
    output reg         ch3_wr = 0,
    output reg  [24:0] ch3_addr = 0,
    output reg  [63:0] ch3_din = 0,
    input  wire [63:0] ch3_dout,
    input  wire        ch3_ready,

    // Framebuffer
    output reg  [15:0] pixel_addr = 0,
    output reg  [17:0] pixel_data = 0,
    output reg         pixel_we = 0
);
    localparam int unsigned CNT_W = $clog2(TEST_ENTRIES);

    // ------------------------------------------------------------------
    // Test pattern: 64-bit Galois LFSR, restarted for write and for read
    // ------------------------------------------------------------------
    localparam [63:0] LFSR_SEED = 64'h9E37_79B9_7F4A_7C15;
    reg [63:0] lfsr = LFSR_SEED;
    wire [63:0] lfsr_next = {1'b0, lfsr[63:1]} ^ (lfsr[0] ? 64'hD800_0000_0000_0000 : 64'h0);

    // DWORD address of entry i: stride 0x202 DWORDs walks columns, banks and
    // rows; bit 0 stays 0 (64-bit aligned), base is above ROM and EWRAM.
    reg [CNT_W:0] index = 0;
    reg    [24:0] entry_addr = 25'h0900000;

    // ------------------------------------------------------------------
    // Sequencer
    // ------------------------------------------------------------------
    localparam S_HOLD = 4'd0, S_INIT = 4'd1, S_WR = 4'd2, S_WR_WAIT = 4'd3,
               S_RD = 4'd4, S_RD_WAIT = 4'd5, S_RECORD = 4'd6, S_STEP = 4'd7,
               S_STEP_WAIT = 4'd8, S_SETTLE = 4'd9;
    reg  [3:0] state = S_HOLD;
    reg [15:0] timer = 0;
    reg  [5:0] step  = 0;                 // phase steps away from the build's phase
    reg        failed = 0;
    reg        step_ack_s1 = 0, step_ack_s2 = 0;
    reg        start_s = 0;

    reg [STEPS-1:0] ever_fail = 0;
    reg [STEPS-1:0] ever_pass = 0;
    reg             pass_blink = 0;       // toggles after each full round

    always @(posedge clk) begin
        ch3_rd <= 0;
        ch3_wr <= 0;
        timer  <= timer + 1'd1;
        step_ack_s1 <= step_ack;
        step_ack_s2 <= step_ack_s1;
        start_s     <= start;

        case (state)
            S_HOLD: begin
                sdram_reset <= 1;
                timer       <= 0;
                if (start_s) state <= S_INIT;
            end

            // SDRAM reset for 64 clocks, then wait for its init sequence
            S_INIT: begin
                if (timer == 16'd64) sdram_reset <= 0;
                if (timer > 16'd128 && sdram_ready && !sdram_reset) begin
                    lfsr       <= LFSR_SEED;
                    index      <= 0;
                    entry_addr <= 25'h0900000;
                    failed     <= 0;
                    state      <= S_WR;
                end
            end

            S_WR: begin
                ch3_wr   <= 1;
                ch3_addr <= entry_addr;
                ch3_din  <= lfsr;
                state    <= S_WR_WAIT;
            end
            S_WR_WAIT: if (ch3_ready) begin
                lfsr       <= lfsr_next;
                index      <= index + 1'd1;
                entry_addr <= entry_addr + 25'h0000202;
                if (index == TEST_ENTRIES - 1) begin
                    lfsr       <= LFSR_SEED;
                    index      <= 0;
                    entry_addr <= 25'h0900000;
                    state      <= S_RD;
                end else begin
                    state <= S_WR;
                end
            end

            S_RD: begin
                ch3_rd   <= 1;
                ch3_addr <= entry_addr;
                state    <= S_RD_WAIT;
            end
            S_RD_WAIT: if (ch3_ready) begin
                if (ch3_dout != lfsr) failed <= 1;
                lfsr       <= lfsr_next;
                index      <= index + 1'd1;
                entry_addr <= entry_addr + 25'h0000202;
                state      <= (index == TEST_ENTRIES - 1) ? S_RECORD : S_RD;
            end

            S_RECORD: begin
                if (failed) ever_fail[step] <= 1;
                else        ever_pass[step] <= 1;
                state <= S_STEP;
            end

            // one PLL step later, with the SDRAM held in reset across it
            S_STEP: begin
                sdram_reset <= 1;
                step_req    <= ~step_req;
                state       <= S_STEP_WAIT;
            end
            S_STEP_WAIT: if (step_ack_s2 == step_req) begin
                if (step == STEPS - 1) begin
                    step       <= 0;
                    pass_blink <= ~pass_blink;
                end else begin
                    step <= step + 1'd1;
                end
                timer <= 0;
                state <= S_SETTLE;
            end
            // let the shifted clock run for a while before the SDRAM init
            S_SETTLE: if (timer == 16'd2000) begin
                timer <= 0;
                state <= S_INIT;
            end

            default: state <= S_HOLD;
        endcase

        if (reset) begin
            state       <= S_HOLD;
            sdram_reset <= 1;
            step        <= 0;
            ever_fail   <= 0;
            ever_pass   <= 0;
        end
    end

    // ------------------------------------------------------------------
    // Picture: 48 columns of 5 pixels, repainted continuously
    // ------------------------------------------------------------------
    reg  [7:0] px = 0;          // 0..239
    reg  [7:0] py = 0;          // 0..159
    reg  [5:0] col = 0;         // 0..47, picture column
    reg  [2:0] sub = 0;         // 0..4 inside a column
    reg [15:0] addr = 0;

    // picture column -> phase step: step 0 is drawn at column STEPS/2
    wire [5:0] col_step = (col >= STEPS / 2) ? col - 6'(STEPS / 2) : col + 6'(STEPS / 2);

    localparam [17:0] C_BLACK   = {6'd0,  6'd0,  6'd0},
                      C_GREY    = {6'd14, 6'd14, 6'd14},
                      C_TICK    = {6'd36, 6'd36, 6'd36},
                      C_WHITE   = {6'd63, 6'd63, 6'd63},
                      C_GREEN_A = {6'd0,  6'd56, 6'd8},
                      C_GREEN_B = {6'd0,  6'd40, 6'd6},
                      C_RED_A   = {6'd60, 6'd4,  6'd4},
                      C_RED_B   = {6'd42, 6'd3,  6'd3},
                      C_YELLOW  = {6'd60, 6'd54, 6'd0},
                      C_CYAN    = {6'd0,  6'd50, 6'd60},
                      C_MAGENTA = {6'd60, 6'd0,  6'd60},
                      C_BLUE    = {6'd8,  6'd16, 6'd60};

    reg [17:0] colour;
    always @(*) begin
        colour = C_BLACK;
        if (py >= 8'd4 && py < 8'd12 && px < 8'd10) begin
            colour = pass_blink ? C_BLUE : C_WHITE;               // alive: flips every round
        end else if (py >= 8'd4 && py < 8'd12 && px >= 8'd230) begin
            colour = step_timeout ? C_MAGENTA : C_BLACK;          // PLL step did not complete
        end else if (sub == 3'd4) begin
            colour = C_BLACK;                                     // gap between columns
        end else if (py >= 8'd20 && py < 8'd28) begin
            if (col_step == step) colour = C_CYAN;                // step under test
        end else if (py >= 8'd32 && py < 8'd44) begin
            if (col_step == 6'd0) colour = C_WHITE;               // the build's own phase
        end else if (py >= 8'd48 && py < 8'd112) begin
            case ({ever_fail[col_step], ever_pass[col_step]})
                2'b01:   colour = col[0] ? C_GREEN_A : C_GREEN_B;
                2'b10:   colour = col[0] ? C_RED_A   : C_RED_B;
                2'b11:   colour = C_YELLOW;
                default: colour = C_GREY;
            endcase
        end else if (py >= 8'd116 && py < 8'd124) begin
            if (col_step[1:0] == 2'd0) colour = C_TICK;           // every 4 steps
        end else if (py >= 8'd124 && py < 8'd132) begin
            if (col_step == 6'd0 || col_step == 6'd12 ||
                col_step == 6'd24 || col_step == 6'd36) colour = C_TICK;  // every 12 steps
        end
    end

    always @(posedge clk) begin
        pixel_we   <= 1;
        pixel_addr <= addr;
        pixel_data <= colour;

        addr <= addr + 1'd1;
        px   <= px + 1'd1;
        sub  <= sub + 1'd1;
        if (sub == 3'd4) begin
            sub <= 0;
            col <= col + 1'd1;
        end
        if (px == 8'd239) begin
            px  <= 0;
            sub <= 0;
            col <= 0;
            py  <= py + 1'd1;
            if (py == 8'd159) begin
                py   <= 0;
                addr <= 0;
            end
        end

        if (reset) begin
            pixel_we <= 0;
            addr <= 0; px <= 0; py <= 0; col <= 0; sub <= 0;
        end
    end
endmodule
