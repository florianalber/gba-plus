// Pictures the core draws by itself, on top of the outgoing video:
//
// 1. Loading screen while a physical cartridge is copied (load_on): a pixel
//    cartridge that fills up from the bottom with the copy's progress, a light
//    wave running along the fill line; below it the game's title and the
//    percentage. While the save is written to the SD card (save_phase) the
//    cartridge is full and "SAVE > SD" replaces the percentage. On an error the
//    cartridge turns red, on a warning yellow. A small credit line in dim grey
//    sits in the bottom right corner.
// 2. Indicator in the game (state != 0): a small icon in the top right corner,
//    white on a dark outline. 2x and 3x Fast Forward, 0.5x slow motion, and an
//    orange one for rewind.
// 3. With CLOCK, a short text in the top left corner of the game (time_len != 0):
//    the time of day or a play time, in the small font, white on a darkened box.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Works on the outgoing video only: it measures the picture (clocks with de and
// ce high per line, lines per frame), so it follows any resolution, or takes a
// fixed size (W, H). Slow inputs (from other clock domains) are sampled once per
// frame; a torn sample shows for one frame at most. The title is read directly
// and must hold still while it is shown.
//
// The result comes 3 clocks after the pixel it was computed for, so the whole
// drawing sits 3 pixels to the right of its nominal place. ovl_dim asks the
// caller to darken the pixel it shows at that clock (outline of the icon).
// The design was drawn first: tools/gen_screen_overlay_rom.py makes the fonts,
// the cartridge, the colours and the icons (screen_overlay_rom.sv).

`default_nettype none

module screen_overlay #(
    parameter TITLE_N = 11,       // characters of the title
    parameter GBA     = 0,        // 0: Game Boy cartridge in teal, 1: GBA cartridge in violet
    parameter CRED_N  = 25,       // characters of the credit line
    parameter [8*CRED_N-1:0] CREDIT = "GBC-PLUS BY FLORIAN ALBER",
    parameter CRED_LEN = CRED_N,  // characters of CREDIT that are shown (from the left)
    parameter W = 0,              // size of the picture: 0 = measure it, else fixed
    parameter H = 0,
    parameter TEXT = 1,           // 0: no title, percentage or credit line (saves the text logic)
    parameter LEAN = 0,           // 1: fill line and label edge in fixed colours (no colour arithmetic)
    parameter CLOCK = 0           // 1: time text in the game (time_len, time_txt)
) (
    input  wire                   clk,      // video clock
    input  wire                   ce,       // one pixel per clock with ce high (tie high if every clock is one)
    input  wire                   de,
    input  wire                   vs,       // high once per frame, outside of de

    input  wire                   load_on,
    input  wire                   save_phase,
    input  wire [1:0]             load_err,    // 0 fine, 1 failed (red), 2 warning (yellow)
    input  wire [7:0]             progress,    // copy progress, 0..255
    input  wire [8*TITLE_N-1:0]   title,       // first character in the top byte

    input  wire [2:0]             state,       // indicator: 0 none, 1 2x, 2 3x, 3 0.5x, 4 rewind

    input  wire [2:0]             time_len,    // time text: characters, 0 = none (up to 6)
    input  wire [23:0]            time_txt,    // 4 bits each, first in the top bits: 0-9, 10 = ":"

    output reg                    ovl_px  = 0, // show ovl_rgb instead of the picture
    output reg  [23:0]            ovl_rgb = 0,
    output reg                    ovl_dim = 0  // darken the picture
);

  localparam CW = GBA ? 44 : 32;               // cartridge size
  localparam CH = GBA ? 30 : 36;

  // ---- measuring the picture ----
  reg        de_1 = 0;
  reg [8:0]  x = 0, width_m = 0;
  reg [8:0]  y = 0, height_m = 0;
  reg [7:0]  frame = 0;
  wire [8:0] width  = W != 0 ? 9'(W) : width_m;
  wire [8:0] height = H != 0 ? 9'(H) : height_m;
  wire       line_end = de_1 && !de;
  always @(posedge clk) begin
    de_1 <= de;
    if (de && ce) x <= x + 9'd1;
    if (line_end) begin
      width_m <= x;
      x       <= 0;
      y       <= y + 9'd1;
    end
    if (vs) begin
      if (y != 0) height_m <= y;
      y     <= 0;
      frame <= frame + 8'd1;
    end
  end

  // ---- inputs and layout, once per frame ----
  reg        f_load = 0, f_save = 0;
  reg [2:0]  f_state = 0;
  reg [1:0]  f_err = 0;
  reg [3:0]  f_tlen = 0;
  reg [5:0]  f_fill = 0;                       // first filled row of the cartridge
  reg [6:0]  pct = 0;
  reg [3:0]  d_t = 0, d_o = 0;                 // digits of the percentage below 100
  reg [8:0]  ox = 0, oy = 0, tx0 = 0, ty0 = 0, sx0 = 0, sy0 = 0, cx0 = 0, cy0 = 0, ix0 = 0;
  reg [2:0]  slen = 0;                         // characters of the percentage line
  reg [2:0]  f_klen = 0;                       // time text
  reg [23:0] f_ktxt = 0;

  integer k;
  reg [3:0] len;
  always @* begin
    len = 0;
    for (k = 0; k < TITLE_N; k = k + 1)
      if (title[8*(TITLE_N-1-k) +: 8] != 8'h00 && title[8*(TITLE_N-1-k) +: 8] != 8'h20) len = 4'(k + 1);
  end

  wire [7:0]  prog_eff = (save_phase || load_err != 0) ? 8'd255 : progress;
  wire [13:0] fill_mul = prog_eff * 6'(CH);
  wire [14:0] pct_mul  = prog_eff * 7'd100;
  always @(posedge clk) begin
    if (vs) begin
      f_load  <= load_on;
      f_save  <= save_phase;
      f_err   <= load_err;
      f_tlen  <= len;
      f_state <= state;
      f_klen  <= CLOCK != 0 ? time_len : 3'd0;
      f_ktxt  <= time_txt;
      f_fill  <= prog_eff == 8'd255 ? 6'd0 : 6'(CH) - fill_mul[13:8];
      pct     <= prog_eff == 8'd255 ? 7'd100 : pct_mul[14:8];
    end
    // derived, settles within a few clocks after vs
    d_t  <= 4'(pct / 7'd10);
    d_o  <= 4'(pct % 7'd10);
    slen <= f_save ? 3'd0 : pct >= 7'd100 ? 3'd4 : pct >= 7'd10 ? 3'd3 : 3'd2;
    ox   <= (width - 9'(CW)) >> 1;
    oy   <= (height >> 1) - 9'(CH / 2) - (TEXT != 0 ? 9'd10 : 9'd0);
    ty0  <= (height >> 1) - 9'(CH / 2) - 9'd10 + 9'(CH) + 9'd9;
    tx0  <= (width - 9'd1) / 2 - f_tlen * 3 + 9'd1;        // (width - (6 * len - 1)) / 2
    sy0  <= (height >> 1) - 9'(CH / 2) - 9'd10 + 9'(CH) + 9'd20;
    sx0  <= f_save ? (width - 9'd35) >> 1 : (width - {4'd0, slen, 2'b00} + 9'd1) >> 1;
    cx0  <= width - 9'(CRED_LEN * 4 - 1) - 9'd3;
    cy0  <= height - 9'd8;
    ix0  <= width - 9'd19;
  end

  // ---- text: three lines, counters along the line instead of a division ----
  // Title (5x7, pitch 6); percentage or "SAVE > SD" (3x5, pitch 4); credit (3x5, pitch 4).
  // In the game the same counters draw the time text (3x5, pitch 4) at KX, KY.
  // ccol/cidx belong to the pixel at x.
  localparam KX = 4, KY = 4;
  wire       in_time  = !f_load && f_klen != 0 && y >= 9'(KY) && y < 9'(KY + 5);
  wire       in_title = !in_time && y >= ty0 && y < ty0 + 9'd7;
  wire       in_sub   = !in_time && y >= sy0 && y < sy0 + 9'd5;
  wire       in_cred  = !in_time && y >= cy0 && y < cy0 + 9'd5;
  wire       smallf    = !in_title;
  wire [8:0] txs      = in_time ? 9'(KX) : in_title ? tx0 : in_sub ? sx0 : cx0;
  wire [4:0] tlen     = in_time  ? {2'b0, f_klen} :
                        in_title ? {1'b0, f_tlen} : in_sub ? (f_save ? 5'd9 : {2'b0, slen}) :
                        in_cred  ? 5'(CRED_LEN) : 5'd0;
  wire [8:0] trow     = y - (in_time ? 9'(KY) : in_title ? ty0 : in_sub ? sy0 : cy0);
  // the box behind the time text: two pixels around it
  wire       in_kbox  = !f_load && f_klen != 0 && y >= 9'(KY - 2) && y < 9'(KY + 7) &&
                        x >= 9'(KX - 2) && x < 9'(KX + 1) + {4'd0, f_klen, 2'b00};
  reg  [2:0] ccol = 0;
  reg  [4:0] cidx = 0;
  reg        cgo  = 0;                                       // the text has begun on this line
  always @(posedge clk) begin
    if (line_end) begin
      cgo <= 1'b0; ccol <= 0; cidx <= 0;
    end else if (de && ce) begin
      if (x + 9'd1 == txs) begin
        cgo <= 1'b1; ccol <= 0; cidx <= 0;
      end else if (ccol == (smallf ? 3'd3 : 3'd5)) begin
        ccol <= 0; cidx <= cidx + 5'd1;
        if (cidx + 5'd1 == tlen) cgo <= 1'b0;                // done: no wrap of cidx
      end else
        ccol <= ccol + 3'd1;
    end
  end

  // character of the line at cidx
  localparam [71:0] SAVE_TXT = "SAVE > SD";
  wire [4:0] pct_last = {2'b0, slen} - 5'd1;
  wire [3:0] dig  = slen == 3'd4 ? (cidx == 0 ? 4'd1 : 4'd0)
                  : slen == 3'd3 ? (cidx == 0 ? d_t : d_o) : d_o;
  wire [7:0] sub_ch = f_save ? SAVE_TXT[8*(8 - cidx) +: 8] :
                      cidx == pct_last ? "%" : {4'h3, dig};
  reg  [3:0] kch;                                               // the time text's character
  always @* begin
    case (cidx[2:0])
      3'd0:    kch = f_ktxt[23:20];
      3'd1:    kch = f_ktxt[19:16];
      3'd2:    kch = f_ktxt[15:12];
      3'd3:    kch = f_ktxt[11:8];
      3'd4:    kch = f_ktxt[7:4];
      default: kch = f_ktxt[3:0];
    endcase
  end
  wire [7:0] cch  = in_time  ? {4'h3, kch} :                    // "0".."9", ":"
                    in_title ? title[8*(TITLE_N-1) - 8*cidx +: 8] :
                    in_sub   ? sub_ch : CREDIT[8*(CRED_N-1) - 8*cidx +: 8];
  wire [5:0] cfont = (cch >= 8'h20 && cch < 8'h60) ? cch[5:0] - 6'h20 :
                     (cch >= 8'h60 && cch < 8'h80) ? cch[5:0] :              // lower case as upper case
                     6'd0;

  // ---- stage 1: where is this pixel ----
  wire [8:0]  cxr = x - ox, cyr = y - oy;
  wire [8:0]  irx = x - ix0, iry = y - 9'd4;
  wire        in_cart = cxr < 9'(CW) && cyr < 9'(CH);
  wire [10:0] caddr = GBA ? {cyr[4:0], cxr[5:0]} : {cyr[5:0], cxr[4:0]};
  wire [8:0]  fmul  = GBA ? cyr[5:0] * 5'd17 : cyr[5:0] * 5'd14;
  wire [5:0]  fpos  = GBA ? fmul[8:3] : fmul[8:3];                 // row -> 0..63
  wire [27:0] irow;
  overlay_icon icon (.state(f_state), .row(iry[3:0]), .bits(irow));

  reg       s1_de = 0, s1_cart = 0, s1_filled = 0, s1_line = 0, s1_wave = 0;
  reg       s1_text = 0, s1_small = 0, s1_title = 0, s1_cred = 0, s1_time = 0, s1_kbox = 0;
  reg [2:0] s1_cpos = 0;
  reg [1:0] s1_icon = 0;
  reg [10:0] s1_caddr = 0;     // addresses for the lookups, so that their results line up with stage 2
  reg [5:0]  s1_cfont = 0, s1_fpos = 0;
  reg [2:0]  s1_trow = 0;
  wire [3:0] wv = cxr[3:0] + frame[5:2];
  always @(posedge clk) begin
    s1_de     <= de;
    s1_cart   <= in_cart;
    s1_filled <= cyr[5:0] >= f_fill;
    s1_line   <= cyr[5:0] == f_fill && f_err == 0;
    s1_wave   <= wv[1:0] == 2'd0;
    s1_text   <= (TEXT != 0 || in_time) && cgo && cidx < tlen && trow < (smallf ? 9'd5 : 9'd7) && ccol < (smallf ? 3'd3 : 3'd5);
    s1_time   <= in_time;
    s1_kbox   <= in_kbox;
    s1_small  <= smallf;
    s1_title  <= in_title;
    s1_cred   <= in_cred && !in_sub;
    s1_cpos   <= ccol;
    s1_caddr  <= caddr;
    s1_cfont  <= cfont;
    s1_fpos   <= fpos;
    s1_trow   <= trow[2:0];
    s1_icon   <= (irx < 9'd14 && iry < 9'd9 && f_state != 0) ? irow[2*irx[3:0] +: 2] : 2'd0;
  end

  // ---- stage 2: lookups ----
  wire [4:0]  fbig;
  wire [2:0]  fsmall, cls;
  wire [14:0] fill;
  overlay_font       font  (.clk(clk), .ch(s1_cfont), .row(s1_trow), .bits(fbig));
  overlay_font_small fonts (.clk(clk), .ch(s1_cfont), .row(s1_trow), .bits(fsmall));
  generate if (GBA) begin : g_gba
    overlay_cart_gba cart (.clk(clk), .addr(s1_caddr), .cls(cls));
    overlay_fill_gba fc   (.clk(clk), .pos(s1_fpos), .rgb(fill));
  end else begin : g_gbc
    overlay_cart_gbc cart (.clk(clk), .addr(s1_caddr), .cls(cls));
    overlay_fill_gbc fc   (.clk(clk), .pos(s1_fpos), .rgb(fill));
  end endgenerate

  reg       s2_de = 0, s2_cart = 0, s2_filled = 0, s2_line = 0, s2_wave = 0;
  reg       s2_text = 0, s2_small = 0, s2_title = 0, s2_cred = 0, s2_time = 0, s2_kbox = 0;
  reg [2:0] s2_cpos = 0;
  reg [1:0] s2_icon = 0;
  always @(posedge clk) begin
    {s2_de, s2_cart, s2_filled, s2_line, s2_wave} <= {s1_de, s1_cart, s1_filled, s1_line, s1_wave};
    {s2_text, s2_small, s2_title, s2_cred, s2_cpos, s2_icon} <= {s1_text, s1_small, s1_title, s1_cred, s1_cpos, s1_icon};
    {s2_time, s2_kbox} <= {s1_time, s1_kbox};
  end

  // ---- stage 3: colour ----
  function [14:0] mix_white(input [14:0] c, input more);   // 1/2 or 1/4 of the way to white
    integer i; reg [4:0] v, r;
    begin
      for (i = 0; i < 3; i = i + 1) begin
        v = c[5*i +: 5]; r = ~v;
        mix_white[5*i +: 5] = v + (more ? (r >> 1) : (r >> 2));
      end
    end
  endfunction
  function [14:0] shade(input [14:0] c, input half);         // 1/2 or 3/4
    integer i; reg [4:0] v;
    begin
      for (i = 0; i < 3; i = i + 1) begin
        v = c[5*i +: 5];
        shade[5*i +: 5] = half ? (v >> 1) : v - (v >> 2);
      end
    end
  endfunction

  wire        fbit   = s2_small ? fsmall[3'd2 - s2_cpos[1:0]] : fbig[3'd4 - s2_cpos];
  wire [14:0] body_c = f_err == 2'd1 ? {5'd25, 5'd5, 5'd5} :
                       f_err == 2'd2 ? {5'd30, 5'd26, 5'd4} :
                       !s2_filled    ? {5'd3, 5'd3, 5'd4} :
                       s2_line       ? (LEAN ? 15'h7FFF : mix_white(fill, s2_wave)) : fill;
  reg  [14:0] c15;
  reg         on;
  always @* begin
    on  = 1'b1;
    c15 = 15'h0000;
    if (f_load) begin
      if (s2_text && fbit)
        c15 = s2_title ? {5'd25, 5'd25, 5'd26} : s2_cred ? {5'd6, 5'd6, 5'd7} :
              f_err == 2'd1 ? {5'd29, 5'd6, 5'd6} : {5'd13, 5'd13, 5'd15};
      else if (s2_cart)
        case (cls)
          3'd1:    c15 = {5'd26, 5'd26, 5'd27};                               // outline
          3'd2:    c15 = body_c;
          3'd3:    c15 = LEAN ? {5'd2, 5'd2, 5'd3} : shade(body_c, 1'b1);     // label edge
          3'd4:    c15 = GBA ? (s2_filled ? {5'd25, 5'd22, 5'd12} : {5'd10, 5'd9, 5'd5})  // contacts
                             : LEAN ? {5'd2, 5'd2, 5'd3} : shade(body_c, 1'b0);  // grip ridges
          default: c15 = 15'h0000;
        endcase
    end else begin
      on  = s2_icon == 2'd2 || (s2_time && s2_text && fbit);
      // The rewind icon is orange, the time text white. They share lines, so the
      // color goes by the pixel: s2_time is true for the whole line of the text.
      c15 = (f_state == 3'd4 && s2_icon == 2'd2) ? {5'd31, 5'd23, 5'd9} : 15'h7FFF;
    end
  end

  always @(posedge clk) begin
    ovl_px  <= s2_de && (f_load || on);
    ovl_rgb <= {c15[14:10], c15[14:12], c15[9:5], c15[9:7], c15[4:0], c15[4:2]};
    ovl_dim <= s2_de && !f_load && (s2_icon == 2'd1 || s2_kbox);
  end

endmodule

`default_nettype wire
