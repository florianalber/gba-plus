// Time of day and play time for the text in the corner of the game
// (screen_overlay.sv, menu "Show Time").
//
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Three clocks, all counted here from the Pocket's 74.25 MHz:
//
//   Clock            the time of day. The Pocket tells it once, when the
//                    core starts (host command 0x0090); from there the core
//                    counts.
//   This Session     how long the game has run since the core was started.
//   Total Play Time  the same, added up over all sessions of a game. It lives
//                    in a file of 16 bytes next to the save (a nonvolatile
//                    data slot): the Pocket writes the file into the record
//                    below before the game starts and reads the record back
//                    when the core is quit, the Pocket goes to sleep or is
//                    switched off.
//
// Play time only runs while "running" is high: a game is out of reset and the
// Pocket's menu is closed. All counters are kept in decimal digits (BCD), so
// nothing has to be divided to show them or to store them.
//
// The record, as the bytes of the file:
//
//   0..3    "PLAY"
//   4..7    0H HH MM SS   hours (three digits), minutes, seconds, as BCD
//   8..11   bytes 4..7 inverted
//   12..15  zero
//
// A file that does not have this shape counts as none: the total starts at
// zero. The Pocket may take its time over the record while the game goes on:
// all its words show the time of the moment the Pocket began to read.
//
// The idea of these three displays comes from BitBird GBA by kewalker; the
// code and the file format are this core's own.

`default_nettype none

module play_clock #(
    parameter integer CLK_HZ = 74_250_000,
    parameter [3:0]   REGION = 4'h7          // bridge_addr[31:28] of the record
) (
    input  wire        clk,

    input  wire [1:0]  mode,                 // 0 off, 1 clock, 2 session time, 3 total time
    input  wire        rtc_valid,            // the Pocket's time of day, one clock
    input  wire [23:0] rtc_time_bcd,         // 0xHHMMSS
    input  wire        running,

    input  wire        bridge_wr,
    input  wire        bridge_rd,
    input  wire [31:0] bridge_addr,
    input  wire [31:0] bridge_wr_data,
    output reg  [31:0] bridge_rd_data = 32'd0,

    // text for the overlay; it changes once a second at most
    output reg  [2:0]  disp_len = 3'd0,      // characters, 0 = nothing to show
    output reg  [23:0] disp_txt = 24'd0      // 4 bits each, first in the top bits: 0-9, 10 = ":"
);

  localparam [31:0] MAGIC = "PLAY";

  // BCD 00..59, one up
  function automatic [6:0] inc60(input [6:0] v);
    inc60 = v[3:0] != 4'd9 ? {v[6:4], v[3:0] + 4'd1} :
            v[6:4] != 3'd5 ? {v[6:4] + 3'd1, 4'd0} : 7'd0;
  endfunction
  // one BCD digit up, with the carry out
  function automatic [4:0] inc10(input [3:0] v);
    inc10 = v == 4'd9 ? {1'b1, 4'd0} : {1'b0, v + 4'd1};
  endfunction

  // ---- one second ----
  reg [26:0] div = 27'd0;
  wire       tick = div == 27'(CLK_HZ - 1);
  always @(posedge clk)
    div <= (tick || rtc_valid) ? 27'd0 : div + 27'd1;

  // ---- time of day ----
  reg       w_valid = 1'b0;
  reg [5:0] w_h = 6'd0;          // BCD 00..23
  reg [6:0] w_m = 7'd0;
  reg [6:0] w_s = 7'd0;
  always @(posedge clk) begin
    if (rtc_valid) begin
      w_valid <= 1'b1;
      w_h     <= rtc_time_bcd[21:16];
      w_m     <= rtc_time_bcd[14:8];
      w_s     <= rtc_time_bcd[6:0];
    end else if (tick) begin
      w_s <= inc60(w_s);
      if (w_s == 7'h59) begin
        w_m <= inc60(w_m);
        if (w_m == 7'h59)
          w_h <= w_h == 6'h23      ? 6'h00 :
                 w_h[3:0] == 4'd9  ? {w_h[5:4] + 2'd1, 4'd0} : {w_h[5:4], w_h[3:0] + 4'd1};
      end
    end
  end

  // ---- session time: stops at 99:59 ----
  reg [5:0] s_s = 6'd0;          // 0..59, never shown
  reg [6:0] s_m = 7'd0;
  reg [7:0] s_h = 8'd0;          // BCD 00..99
  wire      s_full = s_h == 8'h99 && s_m == 7'h59;
  wire [4:0] s_h0 = inc10(s_h[3:0]);
  always @(posedge clk) begin
    if (tick && running && !s_full) begin
      s_s <= s_s == 6'd59 ? 6'd0 : s_s + 6'd1;
      if (s_s == 6'd59) begin
        s_m <= inc60(s_m);
        if (s_m == 7'h59)
          s_h <= {s_h[7:4] + {3'd0, s_h0[4]}, s_h0[3:0]};
      end
    end
  end

  // ---- total time: stops at 999:59:59 ----
  reg [6:0]  t_s = 7'd0;
  reg [6:0]  t_m = 7'd0;
  reg [11:0] t_h = 12'd0;        // BCD 000..999
  wire       t_full = t_h == 12'h999 && t_m == 7'h59 && t_s == 7'h59;
  wire [4:0] t_h0 = inc10(t_h[3:0]);
  wire [4:0] t_h1 = inc10(t_h[7:4]);

  // The record. "held" is the time the Pocket is being told: it is taken from
  // the count at the first word the Pocket asks for and stands for a second or
  // two, so every word of one pass through the record shows the same time,
  // whatever order the words come in. On the way in, "held" keeps the time of
  // the file until its copy has been seen.
  wire       here    = bridge_addr[31:28] == REGION;
  wire [1:0] word_at = bridge_addr[3:2];
  reg [25:0] held = 26'd0;
  reg [1:0]  age  = 2'd0;        // seconds for which "held" still answers reads
  reg        ld_magic = 1'b0;    // the file begins with MAGIC
  reg        ld_digits = 1'b0;   // its time is made of decimal digits

  function automatic [31:0] as_word(input [25:0] t);
    as_word = {4'd0, t[25:14], 1'b0, t[13:7], 1'b0, t[6:0]};
  endfunction
  function automatic digits(input [31:0] w);
    digits = w[31:28] == 4'd0 && w[27:24] <= 4'd9 && w[23:20] <= 4'd9 && w[19:16] <= 4'd9 &&
             w[15:12] <= 4'd5 && w[11:8] <= 4'd9 && w[7:4] <= 4'd5 && w[3:0] <= 4'd9;
  endfunction
  wire [31:0] rd_word = as_word(age == 2'd0 ? {t_h, t_m, t_s} : held);

  always @(posedge clk) begin
    if (tick && running && !t_full) begin
      t_s <= inc60(t_s);
      if (t_s == 7'h59) begin
        t_m <= inc60(t_m);
        if (t_m == 7'h59)
          t_h <= {t_h[11:8] + {3'd0, t_h0[4] & t_h1[4]}, t_h0[4] ? t_h1[3:0] : t_h[7:4], t_h0[3:0]};
      end
    end

    if (tick && age != 2'd0) age <= age - 2'd1;

    // The bridge hands out the word latched at the read strobe before.
    if (bridge_rd && here) begin
      if (age == 2'd0) held <= {t_h, t_m, t_s};
      age <= 2'd2;
      case (word_at)
        2'd0:    bridge_rd_data <= MAGIC;
        2'd1:    bridge_rd_data <= rd_word;
        2'd2:    bridge_rd_data <= ~rd_word;
        default: bridge_rd_data <= 32'd0;
      endcase
    end

    if (bridge_wr && here) begin
      age <= 2'd0;
      case (word_at)
        2'd0: ld_magic <= bridge_wr_data == MAGIC;
        2'd1: begin
          held      <= {bridge_wr_data[27:16], bridge_wr_data[14:8], bridge_wr_data[6:0]};
          ld_digits <= digits(bridge_wr_data);
        end
        2'd2: begin
          // the copy decides: the time of the file, or none
          if (ld_magic && ld_digits && bridge_wr_data == ~as_word(held)) begin
            t_h <= held[25:14];
            t_m <= held[13:7];
            t_s <= held[6:0];
          end else begin
            t_h <= 12'd0;
            t_m <= 7'd0;
            t_s <= 7'd0;
          end
          ld_magic <= 1'b0;
        end
        default: ;
      endcase
    end
  end

  // ---- the text ----
  // Six places: hundreds, tens and ones of the hours, a colon, the minutes.
  // Leading zeros of the hours are dropped, except that the time of day keeps
  // two digits: "08:05", "1:23", "12:34", "123:45".
  reg [11:0] h;
  reg [6:0]  m;
  always @* begin
    case (mode)
      2'd1:    begin h = {4'd0, 2'd0, w_h}; m = w_m; end
      2'd2:    begin h = {4'd0, s_h};       m = s_m; end
      default: begin h = t_h;               m = t_m; end
    endcase
  end
  wire [23:0] full = {h, 4'd10, 1'b0, m};
  wire [1:0]  skip = h[11:8] != 4'd0 ? 2'd0 : (h[7:4] != 4'd0 || mode == 2'd1) ? 2'd1 : 2'd2;
  always @(posedge clk) begin
    disp_len <= (mode == 2'd0 || (mode == 2'd1 && !w_valid)) ? 3'd0 : 3'd6 - {1'b0, skip};
    disp_txt <= skip == 2'd0 ? full : skip == 2'd1 ? {full[19:0], 4'd0} : {full[15:0], 8'd0};
  end

endmodule

`default_nettype wire
