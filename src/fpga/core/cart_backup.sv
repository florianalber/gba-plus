// Backup of a Game Pak's save to the SD card.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//
// After the save chip has been copied into the core's save memory
// (cart_save_import) and the export path holds its snapshot, this module asks
// the Pocket to create a file and to fill it from that snapshot, using the
// APF target commands "open file" (0x0192) and "data slot write" (0x0184) on
// a deferload slot. The files are
//
//   <folder><game code><header checksum, 4 hex digits>_<ring>.sav
//   <folder><game code><header checksum, 4 hex digits>_L<long ring>.sav
//
// for example /Saves/gba/common/c_BPEE1A2B_3.sav. "ring" is a digit 0-7 taken
// from the clock, so a cartridge keeps up to eight backups and a broken save
// cannot overwrite all of them at once. The digit changes every 18 hours, so
// the eight are used up after six days. The second file with the same contents
// has a digit that changes every 24 days: what a cartridge held before its
// battery died stays for about half a year. (Same scheme as GBC Plus,
// src/gb/cart_backup.sv.)
//
// The slot must not be marked core-specific (data.json parameter bit 1): the
// Pocket then accepts only the core's own folder. common is tried first; the
// core's own folder follows if the Pocket refuses common or, as it does for a
// folder that is missing, reports a new file and creates none. That is why a
// file reported as new is opened once more without the create flag.
//
// Everything here runs on clk_74a, like the bridge.

`default_nettype none

module cart_backup #(
    parameter         FOLDER0  = "/Saves/gba/common/c_",                  // each a multiple of
    parameter         FOLDER1  = "/Saves/gba/florianalber.GBAPlus/",      // four characters
    parameter [3:0]   STRUCT_REGION = 4'h6,      // bridge_addr[31:28] of the parameter struct
    parameter integer TIMEOUT_BITS = 28          // a command gives up after 2^TIMEOUT_BITS clocks (3.6 s)
) (
    input  wire        clk,

    input  wire        start,        // level: the snapshot is there and a backup is wanted
    input  wire [31:0] title,        // game code
    input  wire [15:0] checksum,
    input  wire [2:0]  ring,
    input  wire [2:0]  long_ring,
    input  wire [17:0] bytes,
    output reg         finished = 0, // stays high until start goes low
    output reg         failed = 0,

    // parameter struct for "open file", read by the Pocket
    input  wire [31:0] bridge_addr,
    input  wire        bridge_rd,
    output reg  [31:0] bridge_rd_data = 32'd0,

    // target commands
    output reg         cmd_open = 0,
    output reg         cmd_write = 0,
    input  wire        cmd_done,
    input  wire [2:0]  cmd_err
);

  function automatic [7:0] clean(input [7:0] c);
    clean = ((c >= "A" && c <= "Z") || (c >= "a" && c <= "z") || (c >= "0" && c <= "9")) ? c : "_";
  endfunction
  function automatic [7:0] hex(input [3:0] n);
    hex = (n < 10) ? (8'h30 + n) : (8'h41 + n - 8'd10);
  endfunction

  reg folder    = 0;            // which folder this attempt uses
  reg long_pass = 0;            // the second, long lived file
  reg probe     = 0;            // open without creating: is the new file really there?

  // 256 bytes of path (first byte in bits 31:24), then flags and size as plain
  // words. Both folders fill whole words, so game code and checksum each take
  // one word of their own and the read mux stays small.
  localparam integer W0 = $bits(FOLDER0) / 32;
  localparam integer W1 = $bits(FOLDER1) / 32;
  wire [6:0] widx = bridge_addr[8:2];
  wire [6:0] fw   = folder ? W1[6:0] : W0[6:0];
  wire [7:0] digit = {5'b00110, long_pass ? long_ring : ring};
  reg [31:0] word;
  always @* begin
    word = 32'd0;
    if (widx < fw) begin
      if (folder) word = FOLDER1[32*(W1-1-widx) +: 32];
      else        word = FOLDER0[32*(W0-1-widx) +: 32];
    end
    else if (widx == fw)          word = {clean(title[31:24]), clean(title[23:16]),
                                          clean(title[15:8]),  clean(title[7:0])};
    else if (widx == fw + 7'd1)   word = {hex(checksum[15:12]), hex(checksum[11:8]),
                                          hex(checksum[7:4]),   hex(checksum[3:0])};
    else if (widx == fw + 7'd2)   word = long_pass ? {"_L", digit, "."} : {"_", digit, ".s"};
    else if (widx == fw + 7'd3)   word = long_pass ? {"sav", 8'd0} : {"av", 16'd0};
    else if (widx == 7'd64)       word = probe ? 32'd0 : 32'd3;     // create, resize
    else if (widx == 7'd65)       word = {14'd0, bytes};
  end
  // The bridge answers a read with the word latched at the previous read
  // strobe (the Pocket primes with a repeated first address). A word chosen
  // from the current address instead arrives one word early, and the Pocket
  // then sees the path from its second word on: "malformed path".
  always @(posedge clk)
    if (bridge_rd && bridge_addr[31:28] == STRUCT_REGION) bridge_rd_data <= word;

  localparam [2:0] IDLE = 0, OPEN = 1, OPEN_WAIT = 2, WRITE = 3, WRITE_WAIT = 4, DONE = 5;
  reg [2:0] state = IDLE;
  reg [TIMEOUT_BITS-1:0] timer = 0;
  reg [4:0] settle = 0;
  reg start_1 = 0, start_2 = 0;
  reg created = 0;              // the Pocket reported this file as new

  // cmd_done still shows the previous command for a few clocks after a new one is asked for
  wire done_now = cmd_done & (&settle);

  always @(posedge clk) begin
    {start_2, start_1} <= {start_1, start};
    cmd_open  <= 0;
    cmd_write <= 0;
    if (~&settle) settle <= settle + 5'd1;
    if (state != IDLE && state != DONE) timer <= timer + 1'd1;

    case (state)
      IDLE: begin
        timer     <= 0;
        folder    <= 0;
        long_pass <= 0;
        probe     <= 0;
        if (start_2 && !finished) state <= OPEN;
      end
      OPEN: begin cmd_open <= 1; settle <= 0; timer <= 0; state <= OPEN_WAIT; end
      OPEN_WAIT: begin
        cmd_open <= ~&settle;   // hold the request until the bridge has seen its edge
        if (done_now) begin
          if (probe) begin
            probe <= 0;
            if (cmd_err == 3'd0) begin
              // the new file is there: on to the second file, or done
              if (!long_pass) begin long_pass <= 1; state <= OPEN; end
              else state <= DONE;
            end
            else if (!folder) begin folder <= 1; state <= OPEN; end   // nothing was created
            else begin failed <= 1; state <= DONE; end
          end
          else if (cmd_err <= 3'd1) begin               // 0 opened, 1 created
            created <= cmd_err[0];
            state   <= WRITE;
          end
          else if (!folder) begin folder <= 1; state <= OPEN; end
          else begin failed <= 1; state <= DONE; end
        end
      end
      WRITE: begin cmd_write <= 1; settle <= 0; timer <= 0; state <= WRITE_WAIT; end
      WRITE_WAIT: begin
        cmd_write <= ~&settle;
        if (done_now) begin
          if (cmd_err != 0) begin
            // a file the Pocket only claimed to create cannot be written: as a failed probe
            if (created && !folder) begin folder <= 1; state <= OPEN; end
            else begin failed <= 1; state <= DONE; end
          end
          else if (created) begin probe <= 1; state <= OPEN; end
          else if (!long_pass) begin long_pass <= 1; state <= OPEN; end
          else state <= DONE;
        end
      end
      DONE: begin
        finished <= 1;
        if (!start_2) begin finished <= 0; failed <= 0; state <= IDLE; end
      end
      default: state <= IDLE;
    endcase

    if (&timer && state != IDLE && state != DONE) begin
      failed <= 1;
      state  <= DONE;
    end
    // start taken back: no further command
    if (!start_2 && state != IDLE && state != DONE) begin
      finished <= 0;
      failed   <= 0;
      state    <= IDLE;
    end
  end

endmodule

`default_nettype wire
