// Backup of a Game Pak's save to the SD card.
//
// Taken from GBC Plus (src/gb/cart_backup.sv) with the file name shortened to
// game code and header checksum.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//
// After the save chip has been copied into the core's save memory
// (cart_save_import) and the export path holds its snapshot, this module asks
// the Pocket to create a file and to fill it from that snapshot, using the
// APF target commands "open file" (0x0192) and "data slot write" (0x0184) on
// a deferload slot. The file is
//
//   <folder><game code, 4 characters><header checksum, 4 hex digits>_<ring>.sav
//
// for example /Saves/gba/common/c_BPEE1A2B_3.sav. "ring" is a digit 0-7 taken
// from the clock, so a cartridge keeps up to eight backups and a broken save
// cannot overwrite all of them at once.
//
// The slot must not be marked core-specific (data.json parameter bit 1): the
// Pocket then accepts only the core's own folder and answered "malformed
// path" for common. common exists on every card; the core's own folders are
// only tried if it is refused (the same bitstream runs as release and beta
// core), and only exist once the Pocket has created them.
//
// Everything here runs on clk_74a, like the bridge.

`default_nettype none

module cart_backup #(
    parameter         FOLDER0  = "/Saves/gba/common/c_",                  // each a multiple of
    parameter         FOLDER1  = "/Saves/gba/florianalber.GBAPlus/",      // four characters
    parameter         FOLDER2  = "/Saves/gba/florianalber.GBAPlusBeta/",
    parameter integer TIMEOUT_BITS = 28          // gives up after 2^TIMEOUT_BITS clocks (3.6 s)
) (
    input  wire        clk,

    input  wire        start,        // level: the RAM copy is there and a backup is wanted
    input  wire [31:0] title,
    input  wire [15:0] checksum,
    input  wire [2:0]  ring,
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

  // 256 bytes of path (first byte in bits 31:24), then flags and size as plain
  // words. Every folder fills whole words, so game code and checksum each take
  // one word of their own and the read mux stays small.
  localparam integer W0 = $bits(FOLDER0) / 32;
  localparam integer W1 = $bits(FOLDER1) / 32;
  localparam integer W2 = $bits(FOLDER2) / 32;
  reg  [1:0] folder = 0;            // which folder this attempt uses
  wire [6:0] widx = bridge_addr[8:2];
  wire [6:0] fw   = folder == 2'd0 ? W0[6:0] : folder == 2'd1 ? W1[6:0] : W2[6:0];
  reg [31:0] word;
  always @* begin
    word = 32'd0;
    if (widx < fw) begin
      case (folder)
        2'd0:    word = FOLDER0[32*(W0-1-widx) +: 32];
        2'd1:    word = FOLDER1[32*(W1-1-widx) +: 32];
        default: word = FOLDER2[32*(W2-1-widx) +: 32];
      endcase
    end
    else if (widx == fw)          word = {clean(title[31:24]), clean(title[23:16]),
                                          clean(title[15:8]),  clean(title[7:0])};
    else if (widx == fw + 7'd1)   word = {hex(checksum[15:12]), hex(checksum[11:8]),
                                          hex(checksum[7:4]),   hex(checksum[3:0])};
    else if (widx == fw + 7'd2)   word = {"_", 5'b00110, ring, ".s"};
    else if (widx == fw + 7'd3)   word = {"av", 16'd0};
    else if (widx == 7'd64)       word = 32'd3;                 // create, resize
    else if (widx == 7'd65)       word = {14'd0, bytes};
  end
  // The bridge answers a read with the word latched at the previous read
  // strobe (the Pocket primes with a repeated first address). A word chosen
  // from the current address instead arrives one word early, and the Pocket
  // then sees the path from its second word on: "malformed path".
  always @(posedge clk)
    if (bridge_rd && bridge_addr[31:24] == 8'h28) bridge_rd_data <= word;

  localparam [2:0] IDLE = 0, OPEN = 1, OPEN_WAIT = 2, WRITE = 3, WRITE_WAIT = 4, DONE = 5;
  reg [2:0] state = IDLE;
  reg [TIMEOUT_BITS-1:0] timer = 0;
  reg [4:0] settle = 0;
  reg start_1 = 0, start_2 = 0;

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
        timer  <= 0;
        folder <= 0;
        if (start_2 && !finished) state <= OPEN;
      end
      OPEN: begin cmd_open <= 1; settle <= 0; state <= OPEN_WAIT; end
      OPEN_WAIT: begin
        cmd_open <= ~&settle;   // hold the request until the bridge has seen its edge
        if (done_now) begin
          if (cmd_err <= 3'd1) state <= WRITE;      // 0 opened, 1 created
          else if (folder != 2'd2) begin folder <= folder + 2'd1; state <= OPEN; end
          else begin failed <= 1; state <= DONE; end
        end
      end
      WRITE: begin cmd_write <= 1; settle <= 0; state <= WRITE_WAIT; end
      WRITE_WAIT: begin
        cmd_write <= ~&settle;
        if (done_now) begin
          failed <= (cmd_err != 0);
          state  <= DONE;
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
  end

endmodule

`default_nettype wire
