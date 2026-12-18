//
// cart_save_import.sv — read a Game Pak's save chip into the core's save RAM
//
// MEASUREMENT PROTOTYPE: built to learn what a backup of the cartridge save
// costs. It has not run on a Pocket.
//
// Runs once after the ROM copy, while the GBA is still in reset. It reads the
// save window (0x0E000000, /CS2) byte by byte through cart_bus and writes
// 16-bit words into the save RAM, from where the existing export path can
// hand them to the Pocket. 32768 words are read; a 128K Flash is read as two
// banks of 64K with the bank command in front of each, and is left on bank 0.
// SRAM (32K) appears twice, as it does to a game. EEPROM is not read.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//

`default_nettype none

module cart_save_import (
    input  wire        clk,
    input  wire        start,           // level; low resets
    input  wire        flash_1m,

    // cart_bus live access, save bus
    output reg         req      = 1'b0, // level until done
    output reg         rnw      = 1'b1,
    output reg  [15:0] addr     = 16'd0,
    output reg  [7:0]  wdata    = 8'd0,
    input  wire        done,
    input  wire [7:0]  rdata,

    // save RAM, one word per pulse
    output reg         wr       = 1'b0,
    output wire [15:0] wr_addr,
    output reg  [15:0] wr_data  = 16'd0,
    input  wire        wr_idle,

    output reg         finished = 1'b0
);

    localparam [2:0] S_IDLE = 3'd0, S_CMD = 3'd1, S_LO = 3'd2, S_HI = 3'd3,
                     S_WR = 3'd4, S_WAIT = 3'd5, S_END = 3'd6;

    reg [2:0]  state = S_IDLE;
    reg [16:0] word  = 17'd0;       // bit 16: past the last word
    reg [1:0]  cmd   = 2'd0;
    reg        bank  = 1'b0;
    reg        guard = 1'b0;

    assign wr_addr = word[15:0];

    wire [16:0] last = flash_1m ? 17'h1_0000 : 17'h0_8000;

    always @(posedge clk) begin
        wr <= 1'b0;
        if (done)
            req <= 1'b0;

        if (!start) begin
            state    <= S_IDLE;
            finished <= 1'b0;
            req      <= 1'b0;
        end else case (state)
            S_IDLE: if (!finished) begin
                word  <= 17'd0;
                bank  <= 1'b0;
                cmd   <= 2'd0;
                state <= flash_1m ? S_CMD : S_LO;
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
                state <= S_WAIT;
            end

            S_WAIT: begin
                guard <= 1'b0;
                if (!guard && wr_idle) begin
                    word <= word + 1'b1;
                    if (word + 1'b1 == last) begin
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

            default: state <= S_IDLE;
        endcase
    end

endmodule

`default_nettype wire
