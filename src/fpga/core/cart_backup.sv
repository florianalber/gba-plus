// Backup of a Game Pak's save to the SD card.
//
// MEASUREMENT PROTOTYPE: built to learn what the backup costs. It has not
// run on a Pocket. Taken from GBC Plus (src/gb/cart_backup.sv) with the file
// name shortened to game code and header checksum.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//
// After the cartridge's RAM has been copied into the core (cart_bus), this
// module asks the Pocket to create a file and to fill it from the core's save
// memory, using the APF target commands "open file" (0x0192) and "data slot
// write" (0x0184) on a deferload slot. The file is
//
//   <PREFIX><game code, 4 characters>_<header checksum>_<ring>.sav
//
// for example /Saves/gba/florianalber.GBAPlus/BPEE_1A2B_3.sav. "ring" is a
// digit 0-7 taken from the clock, so a cartridge keeps up to eight backups
// and a broken save cannot overwrite all of them at once.
//
// Everything here runs on clk_74a, like the bridge.

`default_nettype none

module cart_backup #(
    parameter         PREFIX   = "/Saves/gba/florianalber.GBAPlus/",
    parameter [15:0]  SLOT_ID  = 16'd20,
    parameter [31:0]  DATA_ADDR = 32'h20000000,  // bridge address the save memory is read at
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
    output wire [31:0] bridge_rd_data,

    // target commands
    output reg         cmd_open = 0,
    output reg         cmd_write = 0,
    input  wire        cmd_done,
    input  wire [2:0]  cmd_err,
    output wire [15:0] cmd_id,
    output wire [31:0] cmd_bridgeaddr,
    output wire [31:0] cmd_length
);

  // PREFIX may come padded with leading zero bytes (a ?: of two strings of different length)
  function automatic integer prefix_len(input integer n);
    integer j;
    begin
      prefix_len = n;
      for (j = n - 1; j >= 0 && PREFIX[8*j +: 8] == 8'h00; j = j - 1) prefix_len = j;
    end
  endfunction
  localparam integer PLEN = prefix_len($bits(PREFIX) / 8);
  localparam integer NLEN = PLEN + 4 + 1 + 4 + 1 + 1 + 4;   // path length without the terminator

  function automatic [7:0] clean(input [7:0] c);
    clean = ((c >= "A" && c <= "Z") || (c >= "a" && c <= "z") || (c >= "0" && c <= "9")) ? c : "_";
  endfunction
  function automatic [7:0] hex(input [3:0] n);
    hex = (n < 10) ? (8'h30 + n) : (8'h41 + n - 8'd10);
  endfunction

  function automatic [7:0] path_byte(input integer i);
    integer k;
    begin
      k = i - PLEN;
      if (i < PLEN)        path_byte = PREFIX[8*(PLEN-1-i) +: 8];
      else if (k < 4)      path_byte = clean(title[8*(3-k) +: 8]);
      else if (k == 4)     path_byte = "_";
      else if (k < 9)      path_byte = hex(checksum[4*(8-k) +: 4]);
      else if (k == 9)     path_byte = "_";
      else if (k == 10)    path_byte = hex({1'b0, ring});
      else if (k == 11)    path_byte = ".";
      else if (k == 12)    path_byte = "s";
      else if (k == 13)    path_byte = "a";
      else if (k == 14)    path_byte = "v";
      else                 path_byte = 8'h00;
    end
  endfunction

  // 256 bytes of path (first byte in bits 31:24), then flags and size as plain words
  wire [6:0] widx = bridge_addr[8:2];
  reg [31:0] word;
  integer b;
  always @* begin
    word = 32'd0;
    if (widx == 7'd64)      word = 32'd3;                 // create, resize
    else if (widx == 7'd65) word = {14'd0, bytes};
    else if (widx < 7'd64)
      for (b = 0; b < 4; b = b + 1)
        word[8*(3-b) +: 8] = path_byte({25'd0, widx[5:0], 2'd0} + b);
  end
  assign bridge_rd_data = word;

  assign cmd_id         = SLOT_ID;
  assign cmd_bridgeaddr = DATA_ADDR;
  assign cmd_length     = {14'd0, bytes};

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
        timer <= 0;
        if (start_2 && !finished) state <= OPEN;
      end
      OPEN: begin cmd_open <= 1; settle <= 0; state <= OPEN_WAIT; end
      OPEN_WAIT: begin
        cmd_open <= ~&settle;   // hold the request until the bridge has seen its edge
        if (done_now) begin
          if (cmd_err <= 3'd1) state <= WRITE;      // 0 opened, 1 created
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
