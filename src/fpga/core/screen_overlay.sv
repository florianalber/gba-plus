// Pictures the core draws by itself, on top of the outgoing video:
//
// 1. Loading screen while a physical cartridge is copied (load_on): the game's
//    title, and below it a grid of blocks, one per piece of the ROM, that light
//    up in reading order with a colour running along the ROM. The block being
//    read blinks. While the save is written to the SD card (save_phase) all
//    blocks are dimmed and a short segment runs along a line below them.
//    A credit line in dim grey sits at the bottom. On an error the blocks turn
//    red (read ones bright, the rest dark), or yellow for a warning.
// 2. Indicator in the game (state != 0): a small icon in the top right corner,
//    white on a dark outline. 2x and 3x Fast Forward, 0.5x slow motion, and an
//    orange one for rewind.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Works on the outgoing video only: it measures the picture (clocks with "de"
// high and ce high per line, lines per frame), so it follows any resolution. All slow inputs (from other clock domains) are sampled
// once per frame; a torn sample shows for one frame at most.
//
// The result comes LAT = 3 clocks after the pixel it was computed for, so the
// whole drawing sits 3 pixels to the right of its nominal place. ovl_dim asks
// the caller to darken the pixel it shows at that clock (outline of the icon).
// The design was drawn first: tools/gen_screen_overlay_rom.py makes the font,
// colours and icons (screen_overlay_rom.sv).

`default_nettype none

module screen_overlay #(
    parameter TITLE_N = 11,       // characters of the title
    parameter GBA     = 0,        // colours: 0 = teal to light yellow, 1 = blue to violet to peach
    parameter CRED_N  = 25,       // characters of the credit line at the bottom of the loading screen
    parameter [8*CRED_N-1:0] CREDIT = "GBC-PLUS BY FLORIAN ALBER",
    parameter CRED_LEN = CRED_N,  // characters of CREDIT that are shown (from the left)
    // Size of the picture: 0 = measure it (any resolution), else fixed, which saves the layout logic.
    parameter W = 0,
    parameter H = 0,
    // Grid: 8 = 1 << cells_log2 blocks, else always 1 << FIXED_CL (and cells_log2 is ignored).
    parameter FIXED_CL = 8
) (
    input  wire                   clk,      // video clock
    input  wire                   ce,       // one pixel per clock with ce high (tie high if every clock is one)
    input  wire                   de,
    input  wire                   vs,       // high once per frame, outside of de

    input  wire                   load_on,
    input  wire                   save_phase,
    input  wire [1:0]             load_err,    // 0 fine, 1 failed (blocks red), 2 warning (blocks yellow)
    input  wire [2:0]             cells_log2,  // the grid has 1 << cells_log2 blocks (16 per row)
    input  wire [7:0]             cells_done,  // blocks completely read
    input  wire [8*TITLE_N-1:0]   title,       // first character in the top byte; must hold still while shown

    input  wire [2:0]             state,       // indicator: 0 none, 1 2x, 2 3x, 3 0.5x, 4 rewind

    output reg                    ovl_px  = 0, // show ovl_rgb instead of the picture
    output reg  [23:0]            ovl_rgb = 0,
    output reg                    ovl_dim = 0  // darken the picture
);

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
  reg                 f_load = 0, f_save = 0;
  reg [2:0]           f_cl_r = 0, f_state = 0;
  reg [1:0]           f_err = 0;
  reg [7:0]           f_done = 0;
  reg [3:0]           f_tlen = 0;
  reg [8:0]           gx0 = 0, gy0 = 0, gw = 0, gh = 0, tx0 = 0, ty0 = 0, sx0 = 0, sy = 0, ix0 = 0, cx0 = 0, cy0 = 0;
  reg [4:0]           cols = 0;
  reg [3:0]           rows = 0;
  wire [2:0]          f_cl = FIXED_CL < 8 ? 3'(FIXED_CL) : f_cl_r;

  integer k;
  reg [3:0] len;
  always @* begin
    len = 0;
    for (k = 0; k < TITLE_N; k = k + 1)
      if (title[8*(TITLE_N-1-k) +: 8] != 8'h00 && title[8*(TITLE_N-1-k) +: 8] != 8'h20) len = 4'(k + 1);
  end

  always @(posedge clk) begin
    if (vs) begin
      f_load  <= load_on;
      f_save  <= save_phase;
      f_err   <= load_err;
      f_cl_r  <= cells_log2;
      f_done  <= cells_done;
      f_tlen  <= len;
      f_state <= state;
    end
    // derived, settles within a few clocks after vs; constant with W, H and FIXED_CL set
    cols <= f_cl >= 3'd4 ? 5'd16 : (5'd1 << f_cl);
    rows <= f_cl >= 3'd4 ? (4'd1 << (f_cl - 3'd4)) : 4'd1;
    gw   <= {cols, 3'b000} - 9'd2;                 // pitch 8, block 6
    gh   <= {rows, 3'b000} - 9'd2;
    gx0  <= (width - gw) >> 1;
    gy0  <= ((height - gh) >> 1) + 9'd3;
    tx0  <= (width - 9'd1) / 2 - f_tlen * 3 + 9'd1;  // centred: (width - (6 * len - 1)) / 2
    ty0  <= gy0 - 9'd15;
    sx0  <= (width - 9'd48) >> 1;
    sy   <= gy0 + gh + 9'd7;
    ix0  <= width - 9'd19;
    cx0  <= (width - 9'(CRED_LEN * 6 - 1)) >> 1;
    cy0  <= height - 9'd12;
  end

  // ---- text position: counters along the line instead of a division by 6 ----
  // ccol/cidx belong to the pixel at x. They restart one pixel before the line's text begins.
  wire       in_cred  = y >= cy0 && y < cy0 + 9'd7;          // the credit line, else the title
  wire [8:0] txs      = in_cred ? cx0 : tx0;
  wire [4:0] tlen     = in_cred ? 5'(CRED_LEN) : {1'b0, f_tlen};
  reg  [2:0] ccol = 0;
  reg  [4:0] cidx = 0;
  reg        cgo  = 0;                                       // the text has begun on this line
  always @(posedge clk) begin
    if (line_end) begin
      cgo <= txs == 9'd0; ccol <= 0; cidx <= 0;
    end else if (de && ce) begin
      if (x + 9'd1 == txs) begin
        cgo <= 1'b1; ccol <= 0; cidx <= 0;
      end else if (ccol == 3'd5) begin
        ccol <= 0; cidx <= cidx + 5'd1;
        if (cidx + 5'd1 == tlen) cgo <= 1'b0;                // done: no wrap of cidx
      end else
        ccol <= ccol + 3'd1;
    end
  end

  // ---- stage 1: where is this pixel ----
  wire [8:0] gxr = x - gx0, gyr = y - gy0;
  wire [8:0] try_ = y - (in_cred ? cy0 : ty0);
  wire [8:0] srx = x - sx0;
  wire [8:0] irx = x - ix0, iry = y - 9'd4;
  wire [6:0] idx = f_cl >= 3'd4 ? {gyr[5:3], gxr[6:3]} : {3'd0, gxr[6:3]};
  wire [7:0] done_eff = f_save ? 8'd255 : f_done;
  wire [2:0] cpos = ccol;
  wire [7:0] cch  = in_cred ? CREDIT[8*(CRED_N-1) - 8*cidx +: 8] : title[8*(TITLE_N-1) - 8*cidx +: 8];
  wire [5:0] cfont = (cch >= 8'h20 && cch < 8'h60) ? cch[5:0] - 6'h20 :
                     (cch >= 8'h60 && cch < 8'h80) ? cch[5:0] :              // lower case as upper case
                     6'd0;
  wire [27:0] irow;
  overlay_icon icon (.state(f_state), .row(iry[3:0]), .bits(irow));

  reg       s1_de = 0, s1_grid = 0, s1_lit = 0, s1_cur = 0, s1_light = 0, s1_dark = 0;
  reg       s1_text = 0, s1_cred = 0, s1_track = 0, s1_seg = 0;
  reg [2:0] s1_cpos = 0;
  reg [1:0] s1_icon = 0;
  always @(posedge clk) begin
    s1_de    <= de;
    s1_grid  <= gxr < gw && gyr < gh && gxr[2:0] < 3'd6 && gyr[2:0] < 3'd6;
    s1_lit   <= {1'b0, idx} < done_eff;
    s1_cur   <= {1'b0, idx} == f_done && !f_save;
    s1_light <= gxr[2:0] == 3'd0 || gyr[2:0] == 3'd0;
    s1_dark  <= gxr[2:0] == 3'd5 || gyr[2:0] == 3'd5;
    s1_text  <= cgo && cidx < tlen && try_ < 9'd7 && cpos < 3'd5;
    s1_cred  <= in_cred;
    s1_cpos  <= cpos;
    s1_track <= f_save && y == sy && srx < 9'd48;
    s1_seg   <= srx[5:0] - frame[5:0] < 6'd10;
    s1_icon  <= (irx < 9'd14 && iry < 9'd9 && f_state != 0) ? irow[2*irx[3:0] +: 2] : 2'd0;
  end

  // ---- stage 2: font and colour lookups ----
  wire [4:0]  fbits;
  wire [14:0] grad;
  wire [6:0]  gpos7 = idx << (3'd7 - f_cl);
  overlay_font font (.clk(clk), .ch(cfont), .row(try_[2:0]), .bits(fbits));
  generate if (GBA) begin : g_gba
    overlay_grad_gba gr (.clk(clk), .pos(gpos7[6:1]), .rgb(grad));
  end else begin : g_gbc
    overlay_grad_gbc gr (.clk(clk), .pos(gpos7[6:1]), .rgb(grad));
  end endgenerate

  reg       s2_de = 0, s2_grid = 0, s2_lit = 0, s2_cur = 0, s2_light = 0, s2_dark = 0;
  reg       s2_text = 0, s2_cred = 0, s2_track = 0, s2_seg = 0;
  reg [2:0] s2_cpos = 0;
  reg [1:0] s2_icon = 0;
  always @(posedge clk) begin
    {s2_de, s2_grid, s2_lit, s2_cur, s2_light, s2_dark} <= {s1_de, s1_grid, s1_lit, s1_cur, s1_light, s1_dark};
    {s2_text, s2_cred, s2_track, s2_seg, s2_cpos, s2_icon} <= {s1_text, s1_cred, s1_track, s1_seg, s1_cpos, s1_icon};
  end

  // ---- stage 3: colour ----
  function [14:0] lighter(input [14:0] c);   // a quarter of the way to white
    integer i; reg [4:0] v, r;
    begin
      for (i = 0; i < 3; i = i + 1) begin
        v = c[5*i +: 5]; r = ~v;
        lighter[5*i +: 5] = v + (r >> 2);
      end
    end
  endfunction
  function [14:0] darker(input [14:0] c);    // 3/4
    integer i; reg [4:0] v;
    begin
      for (i = 0; i < 3; i = i + 1) begin
        v = c[5*i +: 5];
        darker[5*i +: 5] = v - (v >> 2);
      end
    end
  endfunction

  wire [4:0]  tri5  = frame[4] ? ~frame[3:0] : frame[3:0];   // 0..15..0
  wire [4:0]  blink = 5'd4 + tri5 + (tri5 >> 1);              // 4..26
  wire [14:0] blk_lit = s2_light ? lighter(grad) : s2_dark ? darker(grad) : grad;
  reg  [14:0] c15;
  reg         on;
  always @* begin
    on  = 1'b1;
    c15 = 15'h0000;
    if (f_load) begin
      if (s2_text && fbits[3'd4 - s2_cpos])
        c15 = s2_cred ? {5'd10, 5'd10, 5'd11} : {5'd25, 5'd25, 5'd26};
      else if (s2_grid && f_err != 2'd0)
        c15 = f_err == 2'd1 ? (s2_lit ? {5'd25, 5'd5, 5'd5} : {5'd5, 5'd1, 5'd1})
                            : (s2_lit ? {5'd30, 5'd26, 5'd4} : {5'd6, 5'd5, 5'd1});
      else if (s2_grid && s2_lit)
        c15 = f_save ? {1'b0, blk_lit[14:11], 1'b0, blk_lit[9:6], 1'b0, blk_lit[4:1]} : blk_lit;
      else if (s2_grid && s2_cur)
        c15 = {blink, blink, blink + (blink < 5'd31 ? 5'd1 : 5'd0)};
      else if (s2_grid)
        c15 = {5'd3, 5'd3, 5'd4};
      else if (s2_track)
        c15 = s2_seg ? {5'd12, 5'd25, 5'd31} : {5'd3, 5'd3, 5'd4};
    end else begin
      on  = s2_icon == 2'd2;
      c15 = f_state == 3'd4 ? {5'd31, 5'd23, 5'd9} : 15'h7FFF;
    end
  end

  always @(posedge clk) begin
    ovl_px  <= s2_de && (f_load || on);
    ovl_rgb <= {c15[14:10], c15[14:12], c15[9:5], c15[9:7], c15[4:0], c15[4:2]};
    ovl_dim <= s2_de && !f_load && s2_icon == 2'd1;
  end

endmodule

`default_nettype wire
