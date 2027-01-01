//
// cart_save_import.sv — read a Game Pak's save chip into the core's save RAM
//
// Runs once after the ROM copy, while the GBA is still in reset, and writes
// 16-bit words into the save RAM, from where the export path hands them to the
// Pocket for the backup file. Nothing is ever written to the save chip's
// memory: a Flash gets its bank command, an EEPROM its read requests.
//
//   SRAM, Flash 64K   the save window (0x0E000000, /CS2), 64K bytes; a 32K
//                     SRAM appears twice, as it does to a game
//   Flash 128K        two banks of 64K with the bank command in front of each;
//                     the chip is left on bank 0
//   EEPROM            on the ROM bus: a read request of 17 bits (1, 1, 14
//                     address bits, 0), then 68 read strobes (4 to skip and
//                     the 64 bits of one block, first bit on top of a byte).
//                     The file holds the blocks in order, as emulators keep
//                     them.
//
// The two EEPROM sizes take addresses of 6 or of 14 bits, and the ROM does not
// say which one is fitted. A small chip that gets the long request has its
// whole request in the first 9 bits: the upper 6 address bits are its block
// number. A large chip uses the lower 10 address bits. The chip is therefore
// read in up to three passes:
//
//   0  The 64 blocks of a small chip, block number in the upper address bits,
//      lower 8 bits zero. A small chip sees its own request followed by
//      zeros; a large chip sees a request for block 0, 256, 512 or 768. The
//      blocks are asked for in an order in which a large chip gives the same
//      block 16 times in a row. If blocks 4 to 63 do not follow that
//      pattern, it is a small chip: done.
//   1  All 1024 blocks of a large chip. If they differ within a run of 128,
//      it is a large chip: done.
//   2  Otherwise the chip says nothing about its size (it is empty or holds
//      a few values). Pass 0 again; its 512 bytes go to the file.
//
// So a small chip that holds a save only ever sees pass 0. The rules leave
// out the answers that a chip may refuse: a large one with upper address bits
// set (blocks 4 to 63 of pass 0 against 0 to 3), a small one with a 1 where
// its request ends (the second half of each 256 blocks in pass 1). (Telling
// the sizes apart by reading with the long request is the idea of BitBird GBA
// by kewalker, https://github.com/kewalker/gba-core; see NOTICE.)
//
// SPDX-License-Identifier: GPL-3.0-or-later
//

`default_nettype none

module cart_save_import (
    input  wire        clk,
    input  wire        start,           // level; low resets
    input  wire        flash_1m,
    input  wire        eeprom,

    // cart_bus live access
    output reg         req      = 1'b0, // level until done
    output reg         rnw      = 1'b1,
    output wire        sram,            // 1: save bus, 0: ROM bus (EEPROM)
    output reg         burst    = 1'b0, // EEPROM: the bits of a request or an answer share one chip select
    output reg  [15:0] addr     = 16'd0, // save bus address
    output reg  [7:0]  wdata    = 8'd0,  // save bus: a byte; EEPROM: bit 0
    input  wire        done,
    input  wire [7:0]  rdata,            // save bus: a byte; EEPROM: bit 0

    // save RAM, one word per pulse
    output reg         wr       = 1'b0,
    output wire [15:0] wr_addr,
    output reg  [15:0] wr_data  = 16'd0,
    input  wire        wr_idle,

    output reg         finished = 1'b0,
    output reg  [1:0]  size     = 2'd0,  // what was read: 0 512 bytes, 1 8K, 2 64K, 3 128K
    output reg         blank    = 1'b1   // every byte read is the same: no save chip, or an empty one
);

    localparam [3:0] S_IDLE = 4'd0, S_CMD = 4'd1, S_LO = 4'd2, S_HI = 4'd3,
                     S_WR = 4'd4, S_WAIT = 4'd5, S_END = 4'd6,
                     S_EREQ = 4'd7, S_EREAD = 4'd8;

    reg [3:0]  state = S_IDLE;
    reg [16:0] word  = 17'd0;       // bit 16: past the last word
    reg [1:0]  cmd   = 2'd0;
    reg        bank  = 1'b0;
    reg        guard = 1'b0;
    reg [7:0]  first = 8'd0;

    // EEPROM
    reg        ee     = 1'b0;       // this run reads an EEPROM
    reg [1:0]  pass   = 2'd0;
    reg [6:0]  bitn   = 7'd0;       // bit of the request (0..16) or of the answer (0..67)
    reg [14:0] sh     = 15'd0;
    reg [63:0] prev   = 64'd0;      // the block read before this one
    reg        differ = 1'b0;       // this block is not the block before
    reg        varied = 1'b0;       // blocks differed where pass 0 or 1 asks for the same

    wire       narrow = (pass != 2'd1);

    // Pass 0 and 2 count the blocks as i = 0..63 and ask for block
    // {i[3:0], i[5:4]}: 0, 4, 8, ... 60, then 1, 5, ... A large chip answers
    // each of these four runs with one block.
    wire [5:0]  sblock = {word[5:2], word[7:6]};
    wire [13:0] field  = narrow ? {sblock, 8'd0} : {4'd0, word[11:2]};
    wire        req_bit = (bitn < 7'd2)  ? 1'b1 :
                          (bitn < 7'd16) ? field[4'd15 - bitn[3:0]] : 1'b0;

    assign wr_addr = (ee && narrow) ? {8'd0, sblock, word[1:0]} : word[15:0];
    assign sram    = ~ee;

    wire [16:0] last = flash_1m ? 17'h1_0000 : 17'h0_8000;

    // "word" already points at the block after the one just read.
    wire        run_start  = narrow ? (word[5:2] == 4'd1 || word[5:2] == 4'd2)
                                   : (word[8:2] == 7'd1);
    wire        varied_now = varied | (differ & ~run_start);
    wire        pass_end   = (word == (narrow ? 17'd256 : 17'd4096));

    always @(posedge clk) begin
        wr <= 1'b0;
        if (done)
            req <= 1'b0;

        if (!start) begin
            state    <= S_IDLE;
            finished <= 1'b0;
            req      <= 1'b0;
            burst    <= 1'b0;
        end else case (state)
            S_IDLE: if (!finished) begin
                word   <= 17'd0;
                bank   <= 1'b0;
                cmd    <= 2'd0;
                blank  <= 1'b1;
                ee     <= eeprom & ~flash_1m;
                pass   <= 2'd0;
                bitn   <= 7'd0;
                differ <= 1'b0;
                varied <= 1'b0;
                state  <= flash_1m ? S_CMD : eeprom ? S_EREQ : S_LO;
            end

            // 5555=AA, 2AAA=55, 5555=B0, 0000=bank
            S_CMD: if (!req && !done) begin
                req   <= 1'b1;
                rnw   <= 1'b0;
                addr  <= (cmd == 2'd1) ? 16'h2AAA : (cmd == 2'd3) ? 16'h0000 : 16'h5555;
                wdata <= (cmd == 2'd0) ? 8'hAA : (cmd == 2'd1) ? 8'h55 :
                         (cmd == 2'd2) ? 8'hB0 : {7'd0, bank};
                cmd   <= cmd + 1'b1;
                if (cmd == 2'd3)
                    state <= S_END;
            end

            // the command's last write is out; go on reading or stop
            S_END: if (!req && !done) begin
                if (word == last) begin
                    size     <= flash_1m ? 2'd3 : 2'd2;
                    finished <= 1'b1;
                    state    <= S_IDLE;
                end else
                    state <= S_LO;
            end

            S_LO: if (!req && !done) begin
                req   <= 1'b1;
                rnw   <= 1'b1;
                addr  <= {word[14:0], 1'b0};
                state <= S_HI;
            end

            S_HI: if (done) begin
                wr_data[7:0] <= rdata;
                req   <= 1'b1;
                rnw   <= 1'b1;
                addr  <= {word[14:0], 1'b1};
                state <= S_WR;
            end

            S_WR: if (done)
                wr_data[15:8] <= rdata;
            else if (!req && wr_idle) begin
                wr    <= 1'b1;
                guard <= 1'b1;
                if (word == 17'd0)
                    first <= wr_data[7:0];
                if (wr_data[15:8] != wr_data[7:0] || (word != 17'd0 && wr_data[7:0] != first))
                    blank <= 1'b0;
                state <= S_WAIT;
            end

            S_WAIT: begin
                guard <= 1'b0;
                if (!guard && wr_idle) begin
                    word <= word + 1'b1;
                    if (ee)
                        state <= S_EREAD;
                    else if (word + 1'b1 == last) begin
                        // back to bank 0 behind the last word
                        bank  <= 1'b0;
                        state <= flash_1m ? S_CMD : S_END;
                    end else if (word[15:0] == 16'h7FFF) begin
                        bank  <= 1'b1;
                        state <= S_CMD;
                    end else
                        state <= S_LO;
                end
            end

            // EEPROM: the read request for the block at "word", bit by bit
            S_EREQ: if (!req && !done) begin
                if (bitn == 7'd17) begin
                    bitn  <= 7'd0;
                    state <= S_EREAD;
                end else begin
                    req   <= 1'b1;
                    rnw   <= 1'b0;
                    burst <= 1'b1;
                    wdata <= {7'd0, req_bit};
                    bitn  <= bitn + 1'b1;
                end
            end

            // EEPROM: the answer. Every 16 bits make a word of the save RAM,
            // first byte in the lower half.
            S_EREAD: if (done) begin
                bitn <= bitn + 1'b1;
                if (bitn >= 7'd4) begin
                    sh   <= {sh[13:0], rdata[0]};
                    prev <= {prev[62:0], rdata[0]};
                    if (rdata[0] != prev[63])
                        differ <= 1'b1;
                    if (bitn[3:0] == 4'd3) begin       // bits 19, 35, 51, 67
                        wr_data <= {sh[6:0], rdata[0], sh[14:7]};
                        state   <= S_WR;
                    end
                end
            end else if (!req) begin
                if (bitn == 7'd68) begin
                    // the block is in
                    bitn   <= 7'd0;
                    differ <= 1'b0;
                    varied <= varied_now;
                    state  <= S_EREQ;
                    if (pass_end) begin
                        if (pass == 2'd2 || varied_now) begin
                            burst    <= 1'b0;
                            size     <= narrow ? 2'd0 : 2'd1;
                            finished <= 1'b1;
                            state    <= S_IDLE;
                        end else begin
                            pass   <= pass + 1'b1;
                            word   <= 17'd0;
                            blank  <= 1'b1;
                            varied <= 1'b0;
                        end
                    end
                end else begin
                    req   <= 1'b1;
                    rnw   <= 1'b1;
                    burst <= 1'b1;
                end
            end

            default: state <= S_IDLE;
        endcase
    end

endmodule

`default_nettype wire
