// screen_overlay over a test picture, one pixel per clock: what it draws where, frame by frame.
// Frames also go into PPM files for a look by eye. Run with the script beside this file.
//
//  - the icon slides in, its runner moves, it leaves its shadow for a moment;
//  - the rewind arrows are a gauge, blink when nothing is left, and the picture gets its lines
//    and moving bands;
//  - the macro icon and the lock;
//  - the time text's box has its corners cut and the colon blinks on request;
//  - the signature comes with a game's start, stays 128 frames and goes;
//  - the loading screen: colour by title, the line below the title in words and numbers,
//    and the gleam that keeps the screen after the copy.
//
// The letters are read from the font ROMs of the overlay, so this checks which text stands
// where in which colour, not the drawing of a letter.
`timescale 1ns/1ps
module tb;
  parameter W = 160, H = 144, GBA = 0, TN = 11, SIGN = 0, MBYTES = 0;
  parameter FIX = 0;                           // 1: the overlay is told the size instead of measuring it
  parameter ONLY_SIGN = 0;                     // 1: the signature alone (for the second core of a pair)
  localparam CW = GBA ? 44 : 32, CH = GBA ? 30 : 36;
  localparam SGT = SIGN == 2 ? 17 : 23;        // width of the signature's letters
  localparam OX = (W - CW) / 2, OY = H / 2 - CH / 2 - 10;   // the cartridge
  localparam SY = OY + CH + 20;                // the line below the title
  localparam HOLD = (CW + CH + 4) / 3 + 1;     // frames of the gleam

  reg clk = 0; always #5 clk = ~clk;
  reg de = 0, vs = 0;
  reg load_on = 0, save_phase = 0; reg [1:0] err = 0; reg [2:0] state = 0; reg [7:0] prog = 0;
  reg [5:0] mb = 0; reg [2:0] level = 7; reg sign_go = 0;
  reg [2:0] tlen = 0; reg [23:0] ttxt = 0; reg tblink = 0;
  reg [8*TN-1:0] title;
  wire px, dim, dim2, lscr; wire [23:0] rgb;
  screen_overlay #(.TITLE_N(TN), .GBA(GBA), .CLOCK(1), .SIGN(SIGN), .MBYTES(MBYTES),
                   .W(FIX ? W : 0), .H(FIX ? H : 0)) dut (
    .clk(clk), .ce(1'b1), .de(de), .vs(vs), .load_on(load_on), .save_phase(save_phase), .load_err(err),
    .progress(prog), .mbytes(mb), .title(title), .state(state), .rew_level(level), .sign_go(sign_go),
    .time_len(tlen), .time_txt(ttxt), .time_blink(tblink),
    .ovl_px(px), .ovl_rgb(rgb), .ovl_dim(dim), .ovl_dim2(dim2), .ovl_load(lscr));

  // the overlay's own tables, for the expected picture
  wire [14:0] fill_rom [0:63];
  genvar gi;
  generate for (gi = 0; gi < 64; gi = gi + 1) begin : g_fill
    if (GBA) assign fill_rom[gi] = dut.g_gba.fc.rom[gi];
    else     assign fill_rom[gi] = dut.g_gbc.fc.rom[gi];
  end endgenerate

  function [23:0] c24(input [4:0] r, input [4:0] g, input [4:0] b);
    c24 = {r, r[4:2], g, g[4:2], b, b[4:2]};
  endfunction
  function [23:0] c15to24(input [14:0] c);
    c15to24 = c24(c[14:10], c[9:5], c[4:0]);
  endfunction
  reg [23:0] WHITE, ACC, ORANGE, GREY, DARK, RED, YELLOW, TGREY;

  // picture: sky gradient top, green bottom
  function [23:0] pic(input integer x, input integer y);
    begin reg [7:0] yy; yy = y; pic = y < H*2/3 ? {8'(8'd64 + yy), 8'(8'd120 + (yy >> 1)), 8'd216} : {8'd48, 8'd128, 8'd64}; end
  endfunction

  // ---- one frame: what the overlay said for every pixel ----
  reg        fpx [0:W*H-1], fdim [0:W*H-1], fdim2 [0:W*H-1];
  reg [23:0] frgb [0:W*H-1];
  reg        fload;
  integer f, errors = 0;
  integer npx, ndim, ndim2, nwhite, nacc, norange, ngrey, ndark, minx;
  task frame(input [255:0] name, input dump);
    integer xx, yy, i;
    reg [23:0] o;
    begin
      vs = 1; @(posedge clk); #1 vs = 0; repeat (20) @(posedge clk);
      if (dump) begin f = $fopen(name, "w"); $fwrite(f, "P3\n%0d %0d\n255\n", W, H); end
      npx = 0; ndim = 0; ndim2 = 0; nwhite = 0; nacc = 0; norange = 0; ngrey = 0; ndark = 0; minx = W;
      for (yy = 0; yy < H; yy = yy + 1) begin
        for (xx = 0; xx < W + 3; xx = xx + 1) begin
          #1 de = xx < W;
          @(posedge clk);
          // the overlay answers 3 clocks later: pixel xx-3 of the stream is shown now
          if (xx >= 3) begin
            i = yy * W + xx - 3;
            fpx[i] = px; fdim[i] = dim; fdim2[i] = dim2; frgb[i] = rgb;
            if (dim)  ndim  = ndim + 1;
            if (dim2) ndim2 = ndim2 + 1;
            if (px) begin
              npx = npx + 1;
              if (xx - 3 < minx) minx = xx - 3;
              if (rgb == WHITE)  nwhite  = nwhite + 1;
              if (rgb == ACC)    nacc    = nacc + 1;
              if (rgb == ORANGE) norange = norange + 1;
              if (rgb == GREY)   ngrey   = ngrey + 1;
              if (rgb == DARK)   ndark   = ndark + 1;
            end
            if (dump) begin           // as the cores mix it
              o = pic(xx - 3, yy);
              if (lscr) o = 0;
              else if (dim)  o = {2'b0, o[23:18], 2'b0, o[15:10], 2'b0, o[7:2]} + {3'b0, o[23:19], 3'b0, o[15:11], 3'b0, o[7:3]};
              else if (dim2) o = o - {2'b0, o[23:18], 2'b0, o[15:10], 2'b0, o[7:2]};
              if (px) o = rgb;
              $fwrite(f, "%0d %0d %0d\n", o[23:16], o[15:8], o[7:0]);
            end
          end
        end
        #1 de = 0; repeat (8) @(posedge clk);
      end
      fload = lscr;
      if (dump) $fclose(f);
    end
  endtask
  // The slow blinks hang on the overlay's frame counter. Setting it saves hundreds of frames:
  // the next frame is number v + 1.
  task set_frame(input [7:0] v);
    begin @(negedge clk); dut.frame = v; end
  endtask
  task check(input ok, input [511:0] what);
    begin if (!ok) begin errors = errors + 1; $display("FAIL: %0s", what); end else $display("ok:   %0s", what); end
  endtask
  function isp(input integer x, input integer y);  isp = fpx[y*W + x]; endfunction
  function isd(input integer x, input integer y);  isd = fdim[y*W + x] && !fpx[y*W + x]; endfunction
  function [23:0] col(input integer x, input integer y); col = fpx[y*W + x] ? frgb[y*W + x] : 24'hx; endfunction

  // lines that are darkened as a whole (the bands while rewinding): how many, and the first
  integer nband, band0;
  task bands;
    integer yy;
    begin
      nband = 0; band0 = -1;
      for (yy = 0; yy < H; yy = yy + 1)
        if (fdim[yy*W + W/2] && fdim[yy*W + W/4]) begin
          if (nband == 0) band0 = yy;
          nband = nband + 1;
        end
    end
  endtask

  // the line below the title reads str (n characters) in this colour, and nothing else
  task text_is(input [8*16-1:0] str, input integer n, input [23:0] colour, input [511:0] what);
    integer i, r, c, sx, bad, lit;
    reg [7:0] ch; reg [2:0] bits; reg want;
    begin
      sx = (W - 4*n + 1) / 2; bad = 0; lit = 0;
      for (r = 0; r < 5; r = r + 1)
        for (c = 0; c < W; c = c + 1) begin
          want = 0;
          if (c >= sx && c < sx + 4*n && (c - sx) % 4 < 3) begin
            i    = (c - sx) / 4;
            ch   = str[8*(n - 1 - i) +: 8];
            bits = dut.fonts.rom[{ch[5:0] - 6'h20, r[2:0]}];
            want = bits[2 - (c - sx) % 4];
          end
          if (want) lit = lit + 1;
          if (frgb[(SY + r)*W + c] !== (want ? colour : 24'd0)) bad = bad + 1;
        end
      if (bad != 0 || lit < 8) begin errors = errors + 1; $display("FAIL: %0s (%0d pixels differ)", what, bad); end
      else $display("ok:   %0s", what);
    end
  endtask

  // the colour a title gives the cartridge: all its characters XORed, modulo 6
  function [14:0] tinted(input [14:0] c, input [8*TN-1:0] t);
    integer i; reg [7:0] h; reg [4:0] r, g, b;
    begin
      h = 0;
      for (i = 0; i < TN; i = i + 1) h = h ^ t[8*i +: 8];
      r = c[14:10]; g = c[9:5]; b = c[4:0];
      case (h % 6)
        1:       tinted = {b, r, g};
        2:       tinted = {g, b, r};
        3:       tinted = {r, b, g};
        4:       tinted = {g, r, b};
        5:       tinted = {b, g, r};
        default: tinted = c;
      endcase
    end
  endfunction
  function [14:0] lighter(input [14:0] c);       // halfway to white
    integer i; reg [4:0] v;
    begin
      for (i = 0; i < 3; i = i + 1) begin v = c[5*i +: 5]; lighter[5*i +: 5] = v + ((5'd31 - v) >> 1); end
    end
  endfunction
  // a pixel of the cartridge's body near its bottom, and its colour when filled
  localparam BX = OX + CW / 2, BY = OY + CH - 5;
  localparam FP = ((CH - 5) * (GBA ? 17 : 14)) >> 3;
  function [23:0] body(input [8*TN-1:0] t); body = c15to24(tinted(fill_rom[FP], t)); endfunction

  integer n, m, tot, ok, a, b, last, x0, y0, seen;
  reg [8*TN-1:0] titles [0:5];
  reg [5:0] tints;
  initial begin
    WHITE = 24'hFFFFFF; ORANGE = c24(31, 23, 9); GREY = c24(15, 15, 16); DARK = c24(15, 11, 4);
    ACC = GBA ? c24(23, 17, 31) : c24(17, 30, 25);
    RED = c24(29, 6, 6); YELLOW = c24(30, 26, 4); TGREY = c24(13, 13, 15);
    title = GBA ? "POKEMON EMER" : "PM_CRYSTAL\0";
    $display("picture of %0d x %0d, %0s", W, H, GBA ? "GBA" : SIGN == 2 ? "GB" : "GBC");
    frame("", 0); frame("", 0);
    check(npx == 0 && ndim == 0 && ndim2 == 0, "nothing drawn in the game without an indicator");
    if (!ONLY_SIGN) begin

    // ---- 2x: slides in, the runner goes through it, the shadow stays for a moment ----
    state = 1; ok = 1;
    for (n = 0; n < 6; n = n + 1) begin
      frame("", 0);
      if (minx != W - 14 + (n < 4 ? 8 - 2*n : 0)) ok = 0;
    end
    check(ok, "the icon slides in from the right, two pixels a frame");
    ok = 1; tot = 0;
    for (n = 0; n < 24; n = n + 1) begin
      frame("ind_2x.ppm", n == 0);
      if (npx != 32 || nwhite + nacc != 32 || (nacc != 0 && nacc != 16)) ok = 0;
      tot = tot + nacc;
    end
    check(ok && tot == 16 * 16, "2x: one triangle at a time in the core's colour, then a pause");
    a = ndim; b = npx;
    state = 0; ok = 1;
    for (n = 0; n < 7; n = n + 1) begin
      frame("ind_ghost.ppm", n == 0);
      if (npx != 0 || ndim != a + b) ok = 0;
    end
    frame("", 0);
    check(ok && npx == 0 && ndim == 0, "released: its shadow stays for 7 frames, then nothing");

    // ---- 3x ----
    state = 2; frame("", 0); state = 2; ok = 1; tot = 0;
    repeat (5) frame("", 0);
    for (n = 0; n < 16; n = n + 1) begin
      frame("ind_3x.ppm", n == 0);
      if (npx != 48 || minx != W - 18 || nwhite + nacc != 48 || (nacc != 0 && nacc != 16)) ok = 0;
      tot = tot + nacc;
    end
    check(ok && tot == 12 * 16, "3x: the runner goes through three triangles, twice as fast");

    // ---- 0.5x: changes straight from 3x, no slide; hollow and white, then full in the core's colour ----
    state = 3; ok = 1;
    set_frame(8'd29);
    repeat (2) begin frame("ind_05x.ppm", 1);      if (npx != 12 || nwhite != 12) ok = 0; end   // frames 30, 31
    repeat (2) begin frame("ind_05x_full.ppm", 1); if (npx != 16 || nacc != 16) ok = 0; end     // frames 32, 33
    set_frame(8'd62);
    frame("", 0); if (npx != 16 || nacc != 16) ok = 0;                                            // frame 63
    frame("", 0); if (npx != 12 || nwhite != 12) ok = 0;                                          // frame 64
    check(ok, "0.5x: hollow and white for 32 frames, then full in the core's colour for 32");

    // ---- rewind: the arrows are a gauge, the picture gets lines and bands ----
    state = 4; level = 7; ok = 1; tot = 0; last = -1;
    for (n = 0; n < 24; n = n + 1) begin
      frame("ind_rw.ppm", n == 0);
      bands;
      if (npx != 32 || norange + nwhite != 32 || (nwhite != 0 && nwhite != 16) || ndark != 0) ok = 0;
      if (ndim2 != W * (H / 2)) ok = 0;
      if (nband < 2 * (H / 64) || nband > 2 * (H / 64) + 2 || band0 % 2 != 0) ok = 0;
      if (last >= 0 && band0 != (last + 62) % 64) ok = 0;
      last = band0; tot = tot + nwhite;
    end
    check(ok && tot == 16 * 16, "rewind: full arrows in orange with a white runner, every other line darker, bands move up");
    level = 3; frame("", 0); frame("ind_rw_3.ppm", 1);
    check(npx == 32 && ndark == 20 && norange + nwhite == 12, "rewind: with 3 of 7 left the upper four rows are empty");
    level = 1; frame("", 0); frame("", 0);
    check(npx == 32 && ndark == 30 && norange + nwhite == 2, "rewind: with 1 of 7 left only the tips are filled");
    level = 0; ok = 1;
    set_frame(8'd13);
    for (n = 14; n < 18; n = n + 1) begin           // frames 14 to 17: full, full, empty, empty
      frame(n == 15 ? "ind_rw_0.ppm" : "ind_rw_0b.ppm", n == 15 || n == 16);
      bands;
      if (npx != 32 || ndark != (n < 16 ? 0 : 32)) ok = 0;
      if (nband != 0 || ndim2 != W * (H / 2)) ok = 0;
    end
    check(ok, "rewind: with nothing left the arrows blink, 16 frames each, and no band moves");
    state = 0; level = 7; frame("", 0);
    check(ndim2 == 0 && npx == 0, "rewind released: the lines are gone at once");
    repeat (8) frame("", 0);

    // ---- a macro plays; the lock ----
    state = 5; ok = 1;
    repeat (5) frame("", 0);
    set_frame(8'd13);
    for (n = 14; n < 18; n = n + 1) begin           // frames 14 to 17
      frame(n == 15 ? "ind_macro.ppm" : "ind_macro_b.ppm", n == 15 || n == 16);
      if (npx != 34 || nwhite != 18) ok = 0;
      if (nacc != (n < 16 ? 16 : 0) || ngrey != (n < 16 ? 0 : 16)) ok = 0;
    end
    check(ok, "macro: a white M, its triangle changes between the core's colour and grey every 16 frames");
    state = 6; frame("", 0); frame("ind_lock.ppm", 1);
    check(npx == 41 && ngrey == 16 && norange == 25, "blocked: a grey triangle and an orange lock");
    state = 0; repeat (9) frame("", 0);

    // ---- time text: corners cut, the colon blinks for the time of day ----
    tlen = 3'd5; ttxt = {4'd1, 4'd2, 4'd10, 4'd3, 4'd4, 4'd0};
    frame("", 0); frame("time.ppm", 1);
    check(!fdim[2*W + 2] && !fdim[2*W + 24] && !fdim[10*W + 2] && !fdim[10*W + 24] &&
          fdim[2*W + 3] && fdim[3*W + 2] && fdim[10*W + 23] && fdim[9*W + 24] &&
          ndim == 23 * 9 - 4 && nwhite == npx && npx > 20,
          "time text: white on a darkened box whose four corner pixels stay clear");
    a = 0;
    for (n = 0; n < 8; n = n + 1) begin frame("", 0); if (isp(13, 5) && isp(13, 7)) a = a + 1; end
    check(a == 8, "time text: the colon stands still without time_blink");
    tblink = 1; b = npx; ok = 1;
    set_frame(8'd29);
    for (n = 30; n < 34; n = n + 1) begin           // frames 30 to 33: on, on, off, off
      frame("time_blink.ppm", n == 32);
      if (n < 32 ? !(isp(13, 5) && isp(13, 7) && npx == b) : !(!isp(13, 5) && !isp(13, 7) && npx == b - 2)) ok = 0;
    end
    check(ok, "time text: with time_blink the colon is off for every other 32 frames, nothing else moves");
    tblink = 0; tlen = 0; frame("", 0);
    end

    // ---- signature ----
    x0 = W - 7 - SGT + 1; y0 = H - 12;
    sign_go = 1; frame("", 0); frame("sign.ppm", 1);
    check(col(x0 + SGT - 3, y0 + 3) === ACC && col(x0 + SGT - 1, y0 + 3) === ACC && !isp(x0 + SGT - 1, y0 + 2) &&
          col(x0 + 1, y0) === WHITE && isd(x0, y0) && isd(x0 + 1, y0 - 1) && !fdim[(y0 - 1)*W + x0 - 1] &&
          nwhite + nacc == npx && nacc == 9 && !isp(W - 6, y0 + 3) && isd(W - 6, y0 + 3),
          "signature: the core's name in white with its plus in the core's colour, ending where the icons end");
    // it counts its frames down: 135 in all, and the last 7 are its shadow alone
    ok = dut.sg_cnt == 8'd134;
    @(negedge clk); dut.sg_cnt = 8'd10;
    a = 0; b = 0;
    while (npx != 0 && a < 20) begin frame("", 0); if (npx != 0) a = a + 1; end
    while (ndim != 0 && b < 20) begin b = b + 1; frame("", 0); end
    check(ok && a == 2 && b == 7, "signature: 128 frames, then its shadow for 7, then nothing");
    repeat (3) frame("", 0);
    check(npx == 0 && ndim == 0, "signature: it does not come back while the game runs");
    sign_go = 0; frame("", 0); sign_go = 1; frame("", 0);
    check(npx != 0, "signature: it comes again with the next start");
    sign_go = 0; frame("", 0);
    check(npx == 0 && ndim == 0, "signature: gone when the game stops");

    if (!ONLY_SIGN) begin
    // ---- loading screen ----
    load_on = 1; prog = 40; frame("", 0); frame("load_15.ppm", 1);
    check(npx == W * H && fload, "loading screen covers the picture");
    if (MBYTES) begin
      mb = 7;  frame("", 0); frame("", 0); text_is("7 MB", 4, TGREY, "megabytes copied: 7 MB");
      mb = 16; frame("", 0); frame("load_mb.ppm", 1); text_is("16 MB", 5, TGREY, "megabytes copied: 16 MB");
      mb = 32; frame("", 0); frame("", 0); text_is("32 MB", 5, TGREY, "megabytes copied: 32 MB");
    end else begin
      text_is("15%", 3, TGREY, "percentage: 15%");
      prog = 5;   frame("", 0); frame("load_1.ppm", 1); text_is("1%", 2, TGREY, "percentage: 1%");
      prog = 255; frame("", 0); frame("", 0); text_is("100%", 4, TGREY, "percentage: 100%");
    end
    prog = 218; frame("", 0); frame("load_85.ppm", 1);

    // a colour for every title: the same title, the same colour
    if (GBA) begin
      titles[0] = "POKEMON EMER"; titles[1] = {"METROID4USA", 8'h00}; titles[2] = {"KIRBY NIGHT", 8'h00};
      titles[3] = {"MARIOKART", 24'h0}; titles[4] = {"ZELDA", 56'h0}; titles[5] = {"FZERO", 56'h0};
    end else begin
      titles[0] = {"PM_CRYSTAL", 8'h00}; titles[1] = {"ZELDA DX", 24'h0}; titles[2] = {"TETRIS DX", 16'h0};
      titles[3] = {"SHANTAE", 32'h0}; titles[4] = "POKEMON RED"; titles[5] = {"WARIOLAND3", 8'h00};
    end
    prog = 255; ok = 1; tints = 0;
    for (n = 0; n < 6; n = n + 1) begin
      title = titles[n];
      frame("", 0);
      frame(n == 1 ? "load_tint1.ppm" : n == 2 ? "load_tint2.ppm" : "load_tint.ppm", 1);
      if (col(BX, BY) !== body(title)) begin ok = 0; $display("  title %0d: body is %06x, expected %06x", n, col(BX, BY), body(title)); end
      for (m = 0; m < 6; m = m + 1) if (body(title) == c15to24(tinted(fill_rom[FP], 8'(m)))) tints[m] = 1;
    end
    seen = 0; for (m = 0; m < 6; m = m + 1) seen = seen + tints[m];
    check(ok && seen >= 4, "the fill takes one of six colours from the title");
    title = titles[0];

    // words instead of a number
    save_phase = 1; frame("", 0); frame("load_save.ppm", 1);
    text_is("SAVE > SD", 9, TGREY, "while the save is written: SAVE > SD");
    save_phase = 0; err = 1; frame("", 0); frame("load_err.ppm", 1);
    text_is("COPY FAILED", 11, RED, "error 1: COPY FAILED in red");
    check(col(BX, BY) === c24(25, 5, 5), "error 1: the cartridge is red");
    err = 2; frame("", 0); frame("load_warn.ppm", 1);
    text_is("NO CARTRIDGE", 12, YELLOW, "error 2: NO CARTRIDGE in yellow");
    check(col(BX, BY) === c24(30, 26, 4), "error 2: the cartridge is yellow");
    err = 3; frame("", 0); frame("load_backup.ppm", 1);
    text_is("BACKUP FAILED", 13, RED, "error 3: BACKUP FAILED in red");
    check(col(BX, BY) === c24(25, 5, 5), "error 3: the cartridge is red");
    load_on = 0; frame("", 0);
    check(!fload && npx == 0, "after an error the loading screen ends at once");

    // the gleam: the copy ends well at 78 %, the screen stays full for the gleam's frames
    err = 0; load_on = 1; prog = 200; mb = 15; frame("", 0); frame("", 0);
    check(col(BX, OY + 6) === c24(3, 3, 4), "before the end the top of the cartridge is empty");
    load_on = 0; mb = 16; a = 0; b = 0; ok = 1;
    for (n = 0; n < HOLD + 3; n = n + 1) begin
      frame(n == HOLD / 2 ? "load_gleam.ppm" : n == HOLD - 4 ? "load_gleam_b.ppm" : "load_gleam_x.ppm",
            n == HOLD / 2 || n == HOLD - 4 || n == HOLD + 1);
      if (fload) begin
        a = a + 1;
        if (npx != W * H) ok = 0;
        if (col(BX, OY + 6) === c24(3, 3, 4)) ok = 0;                       // full to the top
        if (col(BX, BY) === c15to24(lighter(tinted(fill_rom[FP], title)))) b = b + 1;
        else if (col(BX, BY) !== body(title)) ok = 0;
        if (n == 0) begin
          if (MBYTES) text_is("16 MB", 5, TGREY, "copy done: the final size stands below the title");
          else        text_is("100%", 4, TGREY, "copy done: 100% stands below the title");
        end
      end else if (npx != 0 || ndim != 0) ok = 0;
    end
    check(ok && a == HOLD && b >= 1 && b <= 2,
          "copy done: the full cartridge stays while a gleam crosses it, then the game shows");
    end

    if (errors == 0) $display("PASS"); else $display("FAILED (%0d)", errors);
    $finish;
  end
endmodule
