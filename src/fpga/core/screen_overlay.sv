// Pictures the core draws by itself, on top of the outgoing video:
//
// 1. Loading screen while a physical cartridge is copied (load_on): a pixel
//    cartridge that fills up from the bottom with the copy's progress, a light
//    wave running along the fill line; below it the game's title and the
//    percentage (or, with MBYTES, the megabytes copied so far). The fill has one
//    of six colours, chosen by the title, so a game always fills in its colour.
//    While the save is written to the SD card (save_phase) the cartridge is full
//    and "SAVE > SD" replaces the number. On an error the cartridge turns red or
//    yellow and the line says what happened. When the copy is done, a gleam runs
//    once over the full cartridge: the screen stays for those frames although
//    load_on is low (ovl_load tells the caller). A small credit line in dim grey
//    sits in the bottom right corner.
// 2. Indicator in the game (state != 0): a small icon in the top right corner on
//    a dark shadow. It slides in from the right and leaves its shadow for a
//    moment when it goes. 2x and 3x Fast Forward with a triangle in the core's
//    colour running through them, 0.5x slow motion filling and emptying, an
//    orange one for rewind, one for a playing macro and a lock.
//    The rewind arrows are a gauge: they are filled from the bottom as far as
//    snapshots are left (rew_level) and blink when none is. While rewinding,
//    every other line of the picture is darkened a little (ovl_dim2) and dark
//    bands two lines high move up, like a tape being wound back.
// 3. With CLOCK, a short text in the top left corner of the game (time_len != 0):
//    the time of day or a play time, in the small font, white on a darkened box
//    with its corners cut. With time_blink the colon blinks.
// 4. Signature: when sign_go rises (a game has started), the core's short name
//    stands in the bottom right corner for about two seconds.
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
// caller to darken the pixel it shows at that clock to 3/8 (shadows, the box of
// the time text, the bands), ovl_dim2 to 3/4 (the lines while rewinding).
// The design was drawn first: tools/gen_screen_overlay_rom.py makes the fonts,
// the cartridge, the colours, the icons and the signature (screen_overlay_rom.sv).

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
    parameter LEAN = 0,           // 1: fill line and label edge in fixed colours (no colour arithmetic, no gleam)
    parameter CLOCK = 0,          // 1: time text in the game (time_len, time_txt)
    parameter SIGN = 0,           // signature: 0 "GBC+", 1 "GBA+", 2 "GB+"
    parameter MBYTES = 0,         // 1: the line below the title counts megabytes (mbytes), not per cent
    parameter [14:0] ACCENT = GBA ? {5'd23, 5'd17, 5'd31} : {5'd17, 5'd30, 5'd25}  // the core's colour, 5:5:5
) (
    input  wire                   clk,      // video clock
    input  wire                   ce,       // one pixel per clock with ce high (tie high if every clock is one)
    input  wire                   de,
    input  wire                   vs,       // high once per frame, outside of de

    input  wire                   load_on,
    input  wire                   save_phase,
    input  wire [1:0]             load_err,    // 0 fine, 1 copy failed (red), 2 no cartridge (yellow), 3 backup failed (red)
    input  wire [7:0]             progress,    // copy progress, 0..255
    input  wire [5:0]             mbytes,      // with MBYTES: megabytes copied so far
    input  wire [8*TITLE_N-1:0]   title,       // first character in the top byte

    input  wire [2:0]             state,       // indicator: 0 none, 1 2x, 2 3x, 3 0.5x, 4 rewind, 5 macro, 6 blocked
    input  wire [2:0]             rew_level,   // rewind: snapshots left, 0 (none) .. 7 (all)
    input  wire                   sign_go,     // a game runs: its rising edge shows the signature

    input  wire [2:0]             time_len,    // time text: characters, 0 = none (up to 6)
    input  wire [23:0]            time_txt,    // 4 bits each, first in the top bits: 0-9, 10 = ":"
    input  wire                   time_blink,  // the colon blinks

    output reg                    ovl_px   = 0, // show ovl_rgb instead of the picture
    output reg  [23:0]            ovl_rgb  = 0,
    output reg                    ovl_dim  = 0, // darken the picture to 3/8
    output reg                    ovl_dim2 = 0, // darken the picture to 3/4 (where ovl_dim and ovl_px are low)
    output reg                    ovl_load = 0  // the loading screen stands: black where ovl_px is low
);

  localparam CW = GBA ? 44 : 32;               // cartridge size
  localparam CH = GBA ? 30 : 36;
  localparam SGW = SIGN == 2 ? 19 : 25;        // width of the signature with its shadow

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
  reg        f_loadin = 0;                     // load_on of the frame before
  reg        f_load = 0, f_save = 0;           // f_load: the loading screen stands, also during the gleam
  reg        sh_on = 0;                        // the gleam runs
  reg [6:0]  sh_pos = 0;                       // how far it has come along the diagonal
  reg [2:0]  f_state = 0;                      // the state of this frame
  reg [2:0]  i_state = 0;                      // the icon that is drawn: the last state that was not 0
  reg [2:0]  i_off = 0;                        // it slides in: steps of two pixels left to go
  reg [2:0]  i_ghost = 0;                      // frames left in which only its shadow stands
  reg [2:0]  f_rlev = 0;
  reg [1:0]  r3 = 0;                           // 0, 1, 2, a step every 8 frames: the runner of 2x and rewind
  reg [1:0]  f_err = 0;
  reg [3:0]  f_tlen = 0;
  reg [2:0]  f_perm = 0;                       // colour of the fill: which channel goes where
  reg [5:0]  f_fill = 0;                       // first filled row of the cartridge
  reg [6:0]  pct = 0;                          // the number of the line below the title
  reg [3:0]  d_t = 0, d_o = 0;                 // its digits below 100
  reg [1:0]  nd = 0;                           // how many digits it has
  reg [8:0]  ox = 0, oy = 0, tx0 = 0, ty0 = 0, sx0 = 0, sy0 = 0, cx0 = 0, cy0 = 0, ix0 = 0, gx0 = 0, gy0 = 0;
  reg [3:0]  slen = 0;                         // characters of the line below the title
  reg [2:0]  f_klen = 0;                       // time text
  reg [23:0] f_ktxt = 0;
  reg        f_kblink = 0;
  reg        f_sgo = 0;
  reg [7:0]  sg_cnt = 0;                       // frames the signature has left; the last 7 show its shadow only

  localparam [6:0] SH_END = 7'(CW + CH + 4);   // the gleam has left the cartridge

  integer k;
  reg [3:0] len;
  reg [7:0] hash;                              // all characters of the title, XORed
  always @* begin
    len  = 0;
    hash = 0;
    for (k = 0; k < TITLE_N; k = k + 1) begin
      if (title[8*(TITLE_N-1-k) +: 8] != 8'h00 && title[8*(TITLE_N-1-k) +: 8] != 8'h20) len = 4'(k + 1);
      hash = hash ^ title[8*(TITLE_N-1-k) +: 8];
    end
  end
  // hash mod 6, as (hash / 2) mod 3 and the lowest bit: 4 is 1 mod 3, so the pairs of bits add up
  wire [3:0] hsum = {2'b0, hash[2:1]} + {2'b0, hash[4:3]} + {2'b0, hash[6:5]} + {3'b0, hash[7]};
  wire [3:0] hred = hsum >= 4'd9 ? hsum - 4'd9 : hsum >= 4'd6 ? hsum - 4'd6 : hsum >= 4'd3 ? hsum - 4'd3 : hsum;
  wire [2:0] perm = {hred[1:0], hash[0]};

  // the copy has just ended well: one more sample with the cartridge full, then the gleam
  wire        fin      = !load_on && f_loadin && f_err == 0 && LEAN == 0;
  wire [7:0]  prog_eff = (save_phase || load_err != 0 || fin) ? 8'd255 : progress;
  wire [13:0] fill_mul = prog_eff * 6'(CH);
  wire [14:0] pct_mul  = prog_eff * 7'd100;
  always @(posedge clk) begin
    if (vs) begin
      f_loadin <= load_on;
      if (load_on || fin) begin
        f_save <= save_phase && !fin;
        f_fill <= prog_eff == 8'd255 ? 6'd0 : 6'(CH) - fill_mul[13:8];
        pct    <= MBYTES != 0 ? {1'b0, mbytes} : prog_eff == 8'd255 ? 7'd100 : pct_mul[14:8];
      end
      if (load_on) begin
        f_load <= 1'b1;
        sh_on  <= 1'b0;
        f_err  <= load_err;
        f_tlen <= len;
        f_perm <= perm;
      end else if (fin) begin
        sh_on  <= 1'b1;
        sh_pos <= 7'd0;
      end else if (sh_on && sh_pos < SH_END) begin
        sh_pos <= sh_pos + 7'd3;
      end else begin
        sh_on  <= 1'b0;
        f_load <= 1'b0;
      end

      // the icon: it slides in when it appears and leaves its shadow for 7 frames
      f_state <= state;
      f_rlev  <= rew_level;
      if (state != 0) begin
        i_state <= state;
        i_ghost <= 3'd0;
        i_off   <= f_state == 0 ? 3'd4 : i_off != 0 ? i_off - 3'd1 : 3'd0;
      end else begin
        i_off   <= 3'd0;
        i_ghost <= f_state != 0 ? 3'd7 : i_ghost != 0 ? i_ghost - 3'd1 : 3'd0;
      end
      if (frame[2:0] == 3'd7) r3 <= r3 == 2'd2 ? 2'd0 : r3 + 2'd1;

      // the signature: 128 frames, then 7 frames of its shadow
      f_sgo <= sign_go;
      if (!sign_go)        sg_cnt <= 8'd0;
      else if (!f_sgo)     sg_cnt <= 8'd135;
      else if (sg_cnt != 0) sg_cnt <= sg_cnt - 8'd1;

      f_klen   <= CLOCK != 0 ? time_len : 3'd0;
      f_ktxt   <= time_txt;
      f_kblink <= time_blink;
    end
    // derived, settles within a few clocks after vs
    d_t  <= 4'(pct / 7'd10);
    d_o  <= 4'(pct % 7'd10);
    nd   <= pct >= 7'd100 ? 2'd3 : pct >= 7'd10 ? 2'd2 : 2'd1;
    slen <= f_err == 2'd1 ? 4'd11 : f_err == 2'd2 ? 4'd12 : f_err == 2'd3 ? 4'd13 :
            f_save ? 4'd9 : {2'b0, nd} + (MBYTES != 0 ? 4'd3 : 4'd1);
    ox   <= (width - 9'(CW)) >> 1;
    oy   <= (height >> 1) - 9'(CH / 2) - (TEXT != 0 ? 9'd10 : 9'd0);
    ty0  <= (height >> 1) - 9'(CH / 2) - 9'd10 + 9'(CH) + 9'd9;
    tx0  <= (width - 9'd1) / 2 - f_tlen * 3 + 9'd1;        // (width - (6 * len - 1)) / 2
    sy0  <= (height >> 1) - 9'(CH / 2) - 9'd10 + 9'(CH) + 9'd20;
    sx0  <= (width - {3'd0, slen, 2'b00} + 9'd1) >> 1;
    cx0  <= width - 9'(CRED_LEN * 4 - 1) - 9'd3;
    cy0  <= height - 9'd8;
    ix0  <= width - 9'd19 + {5'd0, i_off, 1'b0};
    gx0  <= width - 9'(SGW + 5);                           // its last letter ends where the icons end
    gy0  <= height - 9'd13;
  end

  // ---- the icon's colours and movement, settled after vs like the layout ----
  localparam [2:0] P_WHITE = 3'd0, P_ACC = 3'd1, P_ORANGE = 3'd2, P_GREY = 3'd3, P_DARK = 3'd4;
  reg [2:0] pal2 = 0, pal3 = 0, palh = 0;      // first colour, second colour, the runner
  reg       c3on = 0;                          // the second colour is drawn (else it is shadow)
  reg [1:0] hot_j = 0;                         // the triangle the runner is on (3: none)
  reg [3:0] g_top = 0;                         // rewind gauge: rows above this one are empty
  reg [4:0] bandp = 0;                         // where the bands are
  wire      icon_on = f_state != 0 || i_ghost != 0;
  wire      tape_on = !f_load && f_state == 3'd4;
  always @(posedge clk) begin
    case (i_state)
      3'd3:    begin pal2 <= frame[5] ? P_ACC : P_WHITE; pal3 <= P_ACC;    c3on <= frame[5]; end
      3'd4:    begin pal2 <= P_ORANGE;                    pal3 <= P_WHITE;  c3on <= 1'b1;     end
      3'd5:    begin pal2 <= frame[4] ? P_GREY : P_ACC;   pal3 <= P_WHITE;  c3on <= 1'b1;     end
      3'd6:    begin pal2 <= P_GREY;                      pal3 <= P_ORANGE; c3on <= 1'b1;     end
      default: begin pal2 <= P_WHITE;                     pal3 <= P_WHITE;  c3on <= 1'b1;     end
    endcase
    palh  <= i_state == 3'd4 ? P_WHITE : P_ACC;
    // 2x: second, third, none. 3x: first, second, third, none. Rewind: third, second, none.
    hot_j <= i_state == 3'd1 ? r3 + 2'd1 : i_state == 3'd2 ? frame[3:2] :
             i_state == 3'd4 ? 2'd2 - r3 : 2'd3;
    g_top <= i_state != 3'd4 ? 4'd0 :
             f_rlev == 0     ? (frame[4] ? 4'd8 : 4'd0) : 4'd8 - {1'b0, f_rlev};
    bandp <= 5'd0 - frame[4:0];                // two lines up with every frame, 64 lines apart
  end

  // ---- text: three lines, counters along the line instead of a division ----
  // Title (5x7, pitch 6); number, "SAVE > SD" or a message (3x5, pitch 4); credit (3x5, pitch 4).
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
                        in_title ? {1'b0, f_tlen} : in_sub ? {1'b0, slen} :
                        in_cred  ? 5'(CRED_LEN) : 5'd0;
  wire [8:0] trow     = y - (in_time ? 9'(KY) : in_title ? ty0 : in_sub ? sy0 : cy0);
  // the box behind the time text: two pixels around it, without its four corner pixels
  wire [8:0] k_xr     = 9'(KX) + {4'd0, f_klen, 2'b00};          // its last column
  wire       k_corner = (x == 9'(KX - 2) || x == k_xr) && (y == 9'(KY - 2) || y == 9'(KY + 6));
  wire       in_kbox  = !f_load && f_klen != 0 && y >= 9'(KY - 2) && y < 9'(KY + 7) &&
                        x >= 9'(KX - 2) && x <= k_xr && !k_corner;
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
  localparam [127:0] MSG_SAVE = "SAVE > SD       ";
  localparam [127:0] MSG_COPY = "COPY FAILED     ";
  localparam [127:0] MSG_NONE = "NO CARTRIDGE    ";
  localparam [127:0] MSG_BACK = "BACKUP FAILED   ";
  wire [127:0] msg    = f_err == 2'd1 ? MSG_COPY : f_err == 2'd2 ? MSG_NONE :
                        f_err == 2'd3 ? MSG_BACK : MSG_SAVE;
  wire [7:0] msg_ch   = msg[8*(4'd15 - cidx[3:0]) +: 8];
  // the number: its digits, then "%" or " MB"
  wire [4:0] suf      = cidx - {3'b0, nd};
  wire [3:0] dig      = nd == 2'd3 ? (cidx == 0 ? 4'd1 : 4'd0)
                      : nd == 2'd2 ? (cidx == 0 ? d_t : d_o) : d_o;
  wire [7:0] num_ch   = cidx < {3'b0, nd} ? {4'h3, dig} :
                        MBYTES == 0 ? "%" : suf == 5'd0 ? " " : suf == 5'd1 ? "M" : "B";
  wire [7:0] sub_ch   = (f_err != 0 || f_save) ? msg_ch : num_ch;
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
  wire       k_hide = in_time && kch == 4'd10 && f_kblink && frame[5];  // the colon is off for half a second
  wire [7:0] cch  = in_time  ? {4'h3, kch} :                    // "0".."9", ":"
                    in_title ? title[8*(TITLE_N-1) - 8*cidx +: 8] :
                    in_sub   ? sub_ch : CREDIT[8*(CRED_N-1) - 8*cidx +: 8];
  wire [5:0] cfont = (cch >= 8'h20 && cch < 8'h60) ? cch[5:0] - 6'h20 :
                     (cch >= 8'h60 && cch < 8'h80) ? cch[5:0] :              // lower case as upper case
                     6'd0;

  // ---- stage 1: where is this pixel ----
  wire [8:0]  cxr = x - ox, cyr = y - oy;
  wire [8:0]  irx = x - ix0, iry = y - 9'd4;
  wire [8:0]  sxr = x - gx0, syr = y - gy0;
  wire        in_cart = cxr < 9'(CW) && cyr < 9'(CH);
  wire        in_icon = icon_on && irx < 9'd14 && iry < 9'd9;
  wire        in_sign = !f_load && sg_cnt != 0 && sxr < 9'(SGW) && syr < 9'd9;
  wire [10:0] caddr = GBA ? {cyr[4:0], cxr[5:0]} : {cyr[5:0], cxr[4:0]};
  wire [8:0]  fmul  = GBA ? cyr[5:0] * 5'd17 : cyr[5:0] * 5'd14;
  wire [5:0]  fpos  = GBA ? fmul[8:3] : fmul[8:3];                 // row -> 0..63
  wire [3:0]  irj   = irx[3:0] - 4'd1;                             // its top bits: which triangle, from the left
  // the gleam: a band five pixels wide along the diagonal, three pixels further with every frame
  wire [7:0]  sdg   = {2'b0, cxr[5:0]} + {2'b0, cyr[5:0]} + 8'd6 - {1'b0, sh_pos};

  reg       s1_de = 0, s1_cart = 0, s1_filled = 0, s1_line = 0, s1_wave = 0, s1_shine = 0;
  reg       s1_text = 0, s1_small = 0, s1_title = 0, s1_cred = 0, s1_time = 0, s1_kbox = 0;
  reg       s1_icon = 0, s1_hot = 0, s1_empty = 0, s1_sign = 0, s1_tline = 0, s1_band = 0;
  reg [2:0] s1_cpos = 0;
  reg [10:0] s1_caddr = 0;     // addresses for the lookups, so that their results line up with stage 2
  reg [11:0] s1_gaddr = 0;
  reg [5:0]  s1_cfont = 0, s1_fpos = 0;
  reg [2:0]  s1_trow = 0;
  wire [3:0] wv = cxr[3:0] + frame[5:2];
  always @(posedge clk) begin
    s1_de     <= de;
    s1_cart   <= in_cart;
    s1_filled <= cyr[5:0] >= f_fill;
    s1_line   <= cyr[5:0] == f_fill && f_err == 0;
    s1_wave   <= wv[1:0] == 2'd0;
    s1_shine  <= sh_on && sdg < 8'd5;
    s1_text   <= (TEXT != 0 || in_time) && cgo && cidx < tlen && trow < (smallf ? 9'd5 : 9'd7) &&
                 ccol < (smallf ? 3'd3 : 3'd5) && !k_hide;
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
    s1_icon   <= in_icon;
    s1_hot    <= irj[3:2] == hot_j;
    s1_empty  <= iry[3:0] < g_top;
    s1_sign   <= in_sign;
    s1_gaddr  <= in_sign ? {3'b100, syr[3:0], sxr[4:0]} : {1'b0, i_state, iry[3:0], irx[3:0]};
    s1_tline  <= tape_on && y[0];
    s1_band   <= tape_on && f_rlev != 0 && y[5:1] == bandp;
  end

  // ---- stage 2: lookups ----
  wire [4:0]  fbig;
  wire [2:0]  fsmall, cls;
  wire [1:0]  gcls;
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
  generate if (SIGN == 1) begin : g_sign_gba
    overlay_glyph_gba glyph (.clk(clk), .addr(s1_gaddr), .cls(gcls));
  end else if (SIGN == 2) begin : g_sign_gb
    overlay_glyph_gb  glyph (.clk(clk), .addr(s1_gaddr), .cls(gcls));
  end else begin : g_sign_gbc
    overlay_glyph_gbc glyph (.clk(clk), .addr(s1_gaddr), .cls(gcls));
  end endgenerate

  reg       s2_de = 0, s2_cart = 0, s2_filled = 0, s2_line = 0, s2_wave = 0, s2_shine = 0;
  reg       s2_text = 0, s2_small = 0, s2_title = 0, s2_cred = 0, s2_time = 0, s2_kbox = 0;
  reg       s2_icon = 0, s2_hot = 0, s2_empty = 0, s2_sign = 0, s2_tline = 0, s2_band = 0;
  reg [2:0] s2_cpos = 0;
  always @(posedge clk) begin
    {s2_de, s2_cart, s2_filled, s2_line, s2_wave, s2_shine} <= {s1_de, s1_cart, s1_filled, s1_line, s1_wave, s1_shine};
    {s2_text, s2_small, s2_title, s2_cred, s2_cpos} <= {s1_text, s1_small, s1_title, s1_cred, s1_cpos};
    {s2_time, s2_kbox} <= {s1_time, s1_kbox};
    {s2_icon, s2_hot, s2_empty, s2_sign, s2_tline, s2_band} <= {s1_icon, s1_hot, s1_empty, s1_sign, s1_tline, s1_band};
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
  function [14:0] permute(input [14:0] c, input [2:0] p);    // the six orders of red, green and blue
    reg [4:0] r, g, b;
    begin
      r = c[14:10]; g = c[9:5]; b = c[4:0];
      case (p)
        3'd1:    permute = {b, r, g};
        3'd2:    permute = {g, b, r};
        3'd3:    permute = {r, b, g};
        3'd4:    permute = {g, r, b};
        3'd5:    permute = {b, g, r};
        default: permute = c;
      endcase
    end
  endfunction
  function [14:0] pal15(input [2:0] p);
    begin
      case (p)
        P_ACC:    pal15 = ACCENT;
        P_ORANGE: pal15 = {5'd31, 5'd23, 5'd9};
        P_GREY:   pal15 = {5'd15, 5'd15, 5'd16};
        P_DARK:   pal15 = {5'd15, 5'd11, 5'd4};                   // the emptied part of the rewind arrows
        default:  pal15 = 15'h7FFF;
      endcase
    end
  endfunction

  wire        fbit   = s2_small ? fsmall[3'd2 - s2_cpos[1:0]] : fbig[3'd4 - s2_cpos];
  wire [14:0] fillp  = permute(fill, f_perm);
  wire        lit    = s2_line || s2_shine;                       // the fill line and the gleam are lighter
  wire [14:0] body_c = f_err[0]      ? {5'd25, 5'd5, 5'd5} :
                       f_err == 2'd2 ? {5'd30, 5'd26, 5'd4} :
                       !s2_filled    ? {5'd3, 5'd3, 5'd4} :
                       LEAN          ? (s2_line ? 15'h7FFF : fillp) :
                       lit           ? mix_white(fillp, s2_shine || s2_wave) : fillp;

  // in the game: the icon (or its shadow alone), the signature, the time text
  wire [1:0]  icls   = s2_icon ? gcls : 2'd0;
  wire [1:0]  scls   = s2_sign ? gcls : 2'd0;
  wire        ic_px  = f_state != 0 && (icls == 2'd2 || (icls == 2'd3 && c3on));
  wire        ic_dim = icls != 0 && !ic_px;
  wire        sg_px  = scls[1] && sg_cnt[7:3] != 0;
  wire        sg_dim = scls != 0 && !sg_px;
  wire        tx_px  = s2_time && s2_text && fbit;
  wire [2:0]  pal    = !ic_px       ? ((sg_px && scls[0]) ? P_ACC : P_WHITE) :
                       icls == 2'd3 ? pal3 :
                       s2_empty     ? P_DARK :
                       s2_hot       ? palh : pal2;

  reg  [14:0] c15;
  reg         on;
  always @* begin
    on  = 1'b1;
    c15 = 15'h0000;
    if (f_load) begin
      if (s2_text && fbit)
        c15 = s2_title ? {5'd25, 5'd25, 5'd26} : s2_cred ? {5'd6, 5'd6, 5'd7} :
              f_err[0] ? {5'd29, 5'd6, 5'd6} : f_err == 2'd2 ? {5'd30, 5'd26, 5'd4} : {5'd13, 5'd13, 5'd15};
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
      on  = ic_px || sg_px || tx_px;
      c15 = pal15(pal);
    end
  end

  always @(posedge clk) begin
    ovl_px   <= s2_de && (f_load || on);
    ovl_rgb  <= {c15[14:10], c15[14:12], c15[9:5], c15[9:7], c15[4:0], c15[4:2]};
    ovl_dim  <= s2_de && !f_load && (ic_dim || sg_dim || s2_kbox || s2_band);
    ovl_dim2 <= s2_de && s2_tline;
    ovl_load <= f_load;
  end

endmodule

`default_nettype wire
