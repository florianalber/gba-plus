//
// cart_bus.sv — master for a Game Boy Advance Game Pak in the Pocket's slot
//
// Two jobs share one bus sequencer:
//
//   Copy  While the GBA is held in reset, the whole ROM is read through the
//         multiplexed halfword bus and handed to the SDRAM ROM loader, so the
//         game then runs from SDRAM exactly like a ROM file.
//
//   Live  During play, the memory mux forwards the game's own accesses to the
//         save window (0x0E..., /CS2, byte bus) and to 0x0D... (EEPROM, ROM
//         bus) one at a time. The game talks to the real save chip itself, so
//         no SRAM/Flash/EEPROM protocol is modelled here.
//
// Bus cycle (ROM bus): address on AD[15:0] and A[23:16], /CS falls and latches
// it, AD turns around, /RD (or /WR with data on AD) strobes, /CS rises. While
// /CS stays low, further /RD strobes read the following halfwords; the copy
// relatches the address every BLOCK halfwords.
//
// Bus cycle (save bus): address on AD[15:0], data on A[23:16], /CS2 low for
// the whole cycle, /RD or /WR strobes.
//
// ROM size is not looked up. A block whose every halfword reads back as the
// address the sequencer itself last drove on AD was not driven by the Game
// Pak. EMPTY_BLOCKS such blocks in a row end the copy early, and rom_end
// points behind the last driven block. A Game Pak that mirrors its ROM or
// keeps driving the bus is copied in full, which only costs time.
//
// Reference: BitBird GBA by kewalker (https://github.com/kewalker/gba-core)
// showed the ROM copy approach on the Pocket. The guard and strobe times
// below are its ROM reader's (8 and 20 cycles at 74.25 MHz) rescaled to
// this clock. No source text of that core is used here. See NOTICE.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//

`default_nettype none

module cart_bus #(
    // Clock periods of clk. Defaults assume about 100 MHz (10 ns).
    parameter int T_GUARD       = 11,   // setup, turnaround and recovery
    parameter int T_STROBE      = 27,   // /RD or /WR low: ROM copy and save bus
    parameter int T_STROBE_SLOW = 48,   // /RD or /WR low: live ROM-bus (EEPROM)
    parameter int BLOCK_BITS    = 12,   // halfwords per address latch (log2)
    parameter int EMPTY_BLOCKS  = 32,   // undriven blocks that end the copy
    parameter int WINDOW_BITS   = 24,   // ROM window in halfwords (log2)
    parameter int POWER_BITS    = 21    // settle time after enable (log2 clocks)
) (
    input  wire        clk,
    input  wire        enable,          // Game Pak selected and powered

    // ---- ROM copy ----
    input  wire        copy_start,      // level; copy runs once per enable
    output reg         copy_busy  = 1'b0,
    output reg         copy_done  = 1'b0,
    output reg         copy_ok    = 1'b0,   // header fixed byte 0x96 was read
    output reg  [13:0] cart_id    = 14'd0,  // checksum of header bytes 0xA0..0xBF (title, game code, version)
    output reg  [127:0] hdr_text  = 128'd0, // header bytes 0xA0..0xAF (title, game code), first byte in [127:120]
    output reg         wr_valid   = 1'b0,
    input  wire        wr_ready,
    output wire [24:0] wr_addr,             // byte address, halfword aligned
    output wire [15:0] wr_data,
    output reg  [25:0] rom_end    = 26'd0,  // byte address behind the ROM

    // ---- live access ----
    input  wire        req,             // level until done; none during a copy
    input  wire        rnw,
    input  wire        sram,            // 1: save bus (/CS2), 0: ROM bus
    input  wire        burst,           // a DMA runs: ROM-bus accesses keep /CS low
    input  wire [23:0] addr,            // ROM bus: halfword address; save: [15:0]
    input  wire [15:0] wdata,
    output reg         done       = 1'b0,
    output reg  [15:0] rdata      = 16'd0,

    // ---- pins ----
    output reg  [15:0] ad_out     = 16'd0,
    output reg         ad_oe      = 1'b0,
    input  wire [15:0] ad_in,
    output reg  [7:0]  ah_out     = 8'd0,
    output reg         ah_oe      = 1'b0,
    input  wire [7:0]  ah_in,
    output reg         cs_n       = 1'b1,
    output reg         cs2_n      = 1'b1,
    output reg         rd_n       = 1'b1,
    output reg         wr_n       = 1'b1,
    output wire        pins_on,         // control pins may leave their idle state
    // ---- trace of live ROM-bus strobes (measurement builds) ----
    output reg         ev       = 1'b0, // one clock per strobe
    output reg         ev_write = 1'b0,
    output reg         ev_new   = 1'b0, // the strobe followed an address latch
    output reg  [7:0]  ev_ah    = 8'd0,
    output reg  [15:0] ev_data  = 16'd0
);

    localparam int T_MAX  = (T_STROBE_SLOW > T_STROBE) ? T_STROBE_SLOW : T_STROBE;
    localparam int T_BITS = $clog2((T_MAX > T_GUARD ? T_MAX : T_GUARD) + 1);
    localparam int EMPTY_BITS = $clog2(EMPTY_BLOCKS + 1);

    localparam [T_BITS-1:0]     TG  = T_GUARD - 1;
    localparam [T_BITS-1:0]     TS  = T_STROBE - 1;
    localparam [T_BITS-1:0]     TSS = T_STROBE_SLOW - 1;
    localparam [EMPTY_BITS-1:0] EMPTY_LAST = EMPTY_BLOCKS - 1;

    localparam [2:0] S_IDLE    = 3'd0,
                     S_SETUP   = 3'd1,   // address driven
                     S_SELECT  = 3'd2,   // chip select low
                     S_TURN    = 3'd3,   // AD released (read) or carries data
                     S_STROBE  = 3'd4,   // /RD or /WR low
                     S_RECOVER = 3'd5,   // strobe high again
                     S_RELEASE = 3'd6,   // chip select high, pins released
                     S_OPEN    = 3'd7;   // ROM-bus /CS held low between accesses of a burst

    reg [2:0]        state = S_IDLE;
    reg [T_BITS-1:0] timer = '0;

    reg              op_copy  = 1'b0;
    reg              op_write = 1'b0;
    reg              op_sram  = 1'b0;
    reg [15:0]       op_wdata = 16'd0;

    reg [POWER_BITS-1:0] power_wait = '0;
    wire                 powered = &power_wait;

    // Copy position in halfwords; bit 24 is the carry out of the 32 MiB window.
    reg [24:0]           haddr      = 25'd0;
    reg [15:0]           block_tag  = 16'd0;   // AD value driven at the block latch
    reg                  block_open = 1'b0;    // every halfword so far equals it
    reg [EMPTY_BITS-1:0] empty_run  = '0;

    wire block_last = &haddr[BLOCK_BITS-1:0];
    wire timer_done = (timer == '0);

    // A live request is a level. If the memory mux is reset while it waits,
    // the request drops; the cycle still completes, but must not answer the
    // next request.
    reg dropped = 1'b0;
    reg closing = 1'b0;   // S_RELEASE after a burst: the waiting request is not answered yet
    reg cyc_new = 1'b0;   // this live access latched its own address

    assign pins_on = enable || (state != S_IDLE);

    // The copy stays in S_RECOVER until the loader has taken the halfword, so
    // the position and the value read are still the ones of that halfword.
    assign wr_addr = {haddr[23:0], 1'b0};
    assign wr_data = rdata;

    always @(posedge clk) begin
        done <= 1'b0;
        ev   <= 1'b0;

        if (wr_valid && wr_ready)
            wr_valid <= 1'b0;

        if (!enable)
            power_wait <= '0;
        else if (!powered)
            power_wait <= power_wait + 1'b1;

        if (!timer_done)
            timer <= timer - 1'b1;

        if (state == S_IDLE || state == S_OPEN)
            dropped <= 1'b0;
        else if (!op_copy && !req)
            dropped <= 1'b1;

        case (state)
            S_IDLE: begin
                ad_oe <= 1'b0;
                ah_oe <= 1'b0;
                cs_n  <= 1'b1;
                cs2_n <= 1'b1;
                rd_n  <= 1'b1;
                wr_n  <= 1'b1;

                // A copy cut short by a host reset starts over, and a finished
                // one is forgotten: the copy runs once per enable. The clear
                // also keeps synthesis from treating copy_done as a constant
                // (Quartus dropped the whole copy when it was only ever set).
                if (!enable) begin
                    copy_busy <= 1'b0;
                    copy_done <= 1'b0;
                end

                if (copy_busy && enable) begin
                    // next block of the running copy
                    op_copy    <= 1'b1;
                    op_write   <= 1'b0;
                    op_sram    <= 1'b0;
                    ad_out     <= haddr[15:0];
                    ah_out     <= haddr[23:16];
                    ad_oe      <= 1'b1;
                    ah_oe      <= 1'b1;
                    block_tag  <= haddr[15:0];
                    block_open <= 1'b1;
                    timer      <= TG;
                    state      <= S_SETUP;
                end else if (req && !done) begin
                    cyc_new  <= 1'b1;
                    op_copy  <= 1'b0;
                    op_write <= ~rnw;
                    op_sram  <= sram;
                    op_wdata <= wdata;
                    ad_out   <= addr[15:0];
                    ad_oe    <= 1'b1;
                    if (sram) begin
                        // data lines: driven only for a write
                        ah_out <= wdata[7:0];
                        ah_oe  <= ~rnw;
                    end else begin
                        ah_out <= addr[23:16];
                        ah_oe  <= 1'b1;
                    end
                    timer <= TG;
                    state <= S_SETUP;
                end else if (enable && copy_start && powered && !copy_done) begin
                    copy_busy <= 1'b1;
                    copy_ok   <= 1'b0;
                    cart_id   <= 14'd0;
                    haddr     <= 25'd0;
                    empty_run <= '0;
                    rom_end   <= 26'd0;
                end
            end

            S_SETUP: if (timer_done) begin
                if (op_sram) cs2_n <= 1'b0;
                else         cs_n  <= 1'b0;
                timer <= TG;
                state <= S_SELECT;
            end

            S_SELECT: if (timer_done) begin
                if (!op_sram) begin
                    // The ROM bus has latched the address; AD now carries data.
                    if (op_write) ad_out <= op_wdata;
                    else          ad_oe  <= 1'b0;
                end
                timer <= TG;
                state <= S_TURN;
            end

            S_TURN: if (timer_done) begin
                if (op_write) wr_n <= 1'b0;
                else          rd_n <= 1'b0;
                timer <= (!op_copy && !op_sram) ? TSS
                                                : TS;
                state <= S_STROBE;
            end

            S_STROBE: if (timer_done) begin
                rd_n <= 1'b1;
                wr_n <= 1'b1;
                if (!op_write)
                    rdata <= op_sram ? {8'd0, ah_in} : ad_in;
                if (!op_copy && !op_sram) begin
                    ev       <= 1'b1;
                    ev_write <= op_write;
                    ev_new   <= cyc_new;
                    ev_ah    <= ah_out;
                    ev_data  <= op_write ? op_wdata : ad_in;
                end
                if (op_copy) begin
                    wr_valid <= 1'b1;
                    if (ad_in != block_tag)
                        block_open <= 1'b0;
                    // Header byte 0xB2 is fixed at 0x96 on every Game Pak.
                    if (haddr[23:3] == 21'h00000A)
                        hdr_text <= {hdr_text[111:0], ad_in[7:0], ad_in[15:8]};
                    if (haddr[23:0] == 24'h000059 && ad_in[7:0] == 8'h96)
                        copy_ok <= 1'b1;
                    if (haddr[23:4] == 20'h00005)
                        cart_id <= {cart_id[12:0], cart_id[13]} ^ ad_in[13:0] ^ {12'd0, ad_in[15:14]};
                end
                timer <= TG;
                state <= S_RECOVER;
            end

            // Stay here until the loader has taken the halfword, so the next
            // strobe cannot overwrite it.
            S_RECOVER: if (timer_done && !wr_valid) begin
                if (op_copy && enable && !block_last) begin
                    haddr <= haddr + 1'b1;
                    rd_n  <= 1'b0;
                    timer <= TS;
                    state <= S_STROBE;
                end else if (!op_copy && !op_sram && burst && enable) begin
                    // EEPROM: every bit of one DMA transfer is a strobe of one
                    // chip select; the chip drops the command when /CS rises.
                    done  <= req && !dropped;
                    state <= S_OPEN;
                end else begin
                    cs_n  <= 1'b1;
                    cs2_n <= 1'b1;
                    ad_oe <= 1'b0;
                    ah_oe <= 1'b0;
                    timer <= TG;
                    state <= S_RELEASE;
                end
            end

            S_OPEN: begin
                if (!burst || !enable || (req && !done && (sram || op_write == rnw))) begin
                    // the burst is over, or another kind of access follows
                    cs_n    <= 1'b1;
                    ad_oe   <= 1'b0;
                    ah_oe   <= 1'b0;
                    closing <= 1'b1;
                    timer   <= TG;
                    state   <= S_RELEASE;
                end else if (req && !done) begin
                    // next halfword of the burst: the chip counts strobes
                    cyc_new  <= 1'b0;
                    op_wdata <= wdata;
                    if (op_write) ad_out <= wdata;
                    timer <= TG;
                    state <= S_TURN;
                end
            end

            S_RELEASE: if (timer_done) begin
                state   <= S_IDLE;
                closing <= 1'b0;
                if (closing) begin
                    // the request that ended the burst starts its own cycle
                end else if (!op_copy) begin
                    // No answer for a request the memory mux has withdrawn.
                    done <= req && !dropped;
                end else if (!enable) begin
                    copy_busy <= 1'b0;
                end else begin
                    haddr <= haddr + 1'b1;
                    if (block_open) begin
                        empty_run <= empty_run + 1'b1;
                    end else begin
                        empty_run <= '0;
                        rom_end   <= {haddr + 1'b1, 1'b0};
                    end
                    if ((block_open && empty_run == EMPTY_LAST) ||
                        &haddr[WINDOW_BITS-1:0]) begin
                        copy_busy <= 1'b0;
                        copy_done <= 1'b1;
                    end
                end
            end

            default: state <= S_IDLE;
        endcase
    end

endmodule

`default_nettype wire
