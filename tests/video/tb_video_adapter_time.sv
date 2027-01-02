// Screen format and time text on the whole video path (video_adapter with its overlay and
// the picture dimmer):
//
//  - outside the picture the color bits carry "set scaler slot" with the slot asked for, on
//    every clock, also with Picture Brightness at its darkest;
//  - the time text sits at (4,4) in the 3x5 font, white, on a box two pixels wider than the
//    text on each side in which the picture is darkened to 3/8, without the box's four corner
//    pixels, and nothing else changes;
//  - the text does not show on the loading screen and stays as it is beside every icon (fast
//    forward, slow motion, rewind, macro, lock); the icons keep their colours on the lines they
//    share with it;
//  - while rewinding, every other line of the game is at 3/4 and whole bands are at 3/8, and
//    nothing else of the game changes;
//  - the signature stands where it should on this path, whose pixels take two clocks.
//
// The glyphs are read from the font ROM, so this checks where and which, not the drawing of
// a digit. Pictures of the corner go to the log; with +ppm=<prefix> whole frames are written.
`timescale 1ns/1ps

module tb_video_adapter_time;
  localparam W = 240, H = 160;

  reg clk = 0; always #5 clk = ~clk;
  reg reset = 1;

  reg  [15:0] addr = 0;
  reg  [14:0] data = 0;
  reg         we = 0;
  reg  [2:0]  ind = 0, level = 0, tlen = 0, slot = 0;
  reg         load = 0, sgo = 0;
  reg  [23:0] ttxt = 0;
  wire [23:0] rgb;
  wire        de, vs, hs, skip;

  video_adapter dut(.clk_sys(clk), .clk_vid(clk), .reset(reset),
    .pixel_addr(addr), .pixel_data(data), .pixel_we(we), .lock_enable(1'b0),
    .ind_state(ind), .rew_level(3'd7), .sign_go(sgo),
    .load_on(load), .load_save(1'b0), .load_err(2'd0), .load_progress(8'd128), .load_mbytes(6'd8),
    .load_title("POKEMON RUBY"), .brightness(level),
    .time_len(tlen), .time_txt(ttxt), .time_blink(1'b0), .scaler_slot(slot),
    .video_rgb(rgb), .video_de(de), .video_vs(vs), .video_hs(hs), .video_skip(skip));

  // ---- the font, for the expected picture ----
  reg  [5:0] fch = 0;
  reg  [2:0] frow = 0;
  wire [2:0] fbits;
  overlay_font_small font(.clk(clk), .ch(fch), .row(frow), .bits(fbits));
  reg [2:0] glyph [0:10][0:4];       // 0-9 and ":"

  // ---- capture: one frame as the scaler sees it ----
  reg [23:0] cap [0:W*H-1];
  integer cx = 0, cy = 0, frames = 0, blank_bad = 0, blank_n = 0, size_bad = 0;
  reg de_q = 0;
  reg [2:0] slot_q = 0;               // the slot the color bits of this clock were made from
  always @(posedge clk) if (!reset) begin
    de_q   <= de;
    slot_q <= slot;
    if (vs) begin
      if (frames > 1 && cy != H) size_bad = size_bad + 1;
      cy = 0; cx = 0; frames = frames + 1;
    end
    if (de && !skip) begin
      if (cx < W && cy < H) cap[cy*W + cx] = rgb;
      cx = cx + 1;
    end
    if (de_q && !de) begin
      if (cx != W) size_bad = size_bad + 1;
      cy = cy + 1; cx = 0;
    end
    if (!de) begin
      blank_n = blank_n + 1;
      if (rgb !== {8'd0, slot_q, 13'd0}) blank_bad = blank_bad + 1;
    end
  end

  // returns on a falling clock edge, so that inputs never change together with the clock
  task wait_frames(input integer n);
    integer f0;
    begin f0 = frames; while (frames < f0 + n) @(posedge clk); @(negedge clk); end
  endtask

  reg [23:0] plain [0:W*H-1], shot [0:W*H-1], icon [0:W*H-1];
  integer i, x, y, errors = 0;

  task keep(input integer which);     // 0 plain, 1 shot, 2 icon
    begin
      // one frame for the overlay to take the inputs, one to draw, then a whole one captured
      wait_frames(3);
      for (i = 0; i < W*H; i = i + 1)
        case (which) 0: plain[i] = cap[i]; 1: shot[i] = cap[i]; default: icon[i] = cap[i]; endcase
    end
  endtask

  function [23:0] dimmed(input [23:0] o);
    dimmed = {2'b0, o[23:18], 2'b0, o[15:10], 2'b0, o[7:2]} + {3'b0, o[23:19], 3'b0, o[15:11], 3'b0, o[7:3]};
  endfunction

  // what the pixel must be with the time text on, given the picture without it
  function [23:0] expected(input integer px, input integer py, input [23:0] base, input integer len, input [23:0] txt);
    integer ci, col, code;
    begin
      expected = base;
      if (len != 0 && px >= 2 && px < 5 + 4*len && py >= 2 && py < 11 &&
          !((px == 2 || px == 4 + 4*len) && (py == 2 || py == 10))) begin
        expected = dimmed(base);
        if (px >= 4 && py >= 4 && py < 9) begin
          ci  = (px - 4) / 4;
          col = (px - 4) % 4;
          if (ci < len && col < 3) begin
            code = txt[4*(5 - ci) +: 4];
            if (glyph[code][py - 4][2 - col]) expected = 24'hFFFFFF;
          end
        end
      end
    end
  endfunction

  task compare(input [8*24-1:0] what, input integer len, input [23:0] txt, input integer base_is_icon);
    integer bad, lit;
    reg [23:0] want;
    begin
      bad = 0; lit = 0;
      for (y = 0; y < H; y = y + 1)
        for (x = 0; x < W; x = x + 1) begin
          want = expected(x, y, base_is_icon ? icon[y*W + x] : plain[y*W + x], len, txt);
          if (shot[y*W + x] !== want) begin
            bad = bad + 1;
            if (bad < 6) $display("  (%0d,%0d) is %06x, expected %06x", x, y, shot[y*W + x], want);
          end
          if (shot[y*W + x] === 24'hFFFFFF && y < 12 && x < 32) lit = lit + 1;
        end
      $display("%0s: %0d pixels differ, %0d text pixels", what, bad, lit);
      if (bad != 0 || (len != 0 && lit < 20)) errors = errors + 1;
      // the corner, as text
      for (y = 1; y < 12; y = y + 1) begin
        $write("    ");
        for (x = 1; x < 31; x = x + 1)
          $write("%s", shot[y*W + x] === 24'hFFFFFF ? "#" :
                       shot[y*W + x] !== (base_is_icon ? icon[y*W + x] : plain[y*W + x]) ? "." : " ");
        $write("|\n");
      end
    end
  endtask

  task ppm(input [8*16-1:0] name);
    reg [8*128-1:0] prefix;
    integer f;
    begin
      if ($value$plusargs("ppm=%s", prefix)) begin
        f = $fopen({prefix, name, ".ppm"}, "w");
        $fwrite(f, "P3\n%0d %0d\n255\n", W, H);
        for (i = 0; i < W*H; i = i + 1)
          $fwrite(f, "%0d %0d %0d\n", shot[i][23:16], shot[i][15:8], shot[i][7:0]);
        $fclose(f);
      end
    end
  endtask

  integer same, s, orange, white, accent, grey, bad, nbands, row0, row1;
  reg [23:0] base;
  function [23:0] quarter(input [23:0] o);
    quarter = {2'b0, o[23:18], 2'b0, o[15:10], 2'b0, o[7:2]};
  endfunction
  // A pixel of the game with the text 23:59 on, outside the icon's corner. The text and its
  // box sit on the untouched game (3/8 wins); elsewhere rewind puts every other line at 3/4
  // and a band at 3/8.
  function [23:0] model(input integer mx, input integer my, input integer st, input band);
    reg [23:0] g;
    begin
      g     = plain[my*W + mx];
      model = expected(mx, my, g, 5, ttxt);
      if (model === g && st == 4)
        model = band ? dimmed(g) : (my % 2 == 1) ? g - quarter(g) : g;
    end
  endfunction
  initial begin
    // the font
    for (i = 0; i < 11; i = i + 1)
      for (y = 0; y < 5; y = y + 1) begin
        fch = 6'h10 + i[5:0]; frow = y[2:0];
        @(posedge clk); @(posedge clk); #1 glyph[i][y] = fbits;
      end
    // a picture with detail in the corner: bright, with stripes
    for (i = 0; i < W*H; i = i + 1) begin
      @(posedge clk);
      addr <= i[15:0];
      data <= {5'd20 + {3'd0, i[1:0]}, 5'd24, i % W < 120 ? 5'd31 : 5'd9};
      we   <= 1;
    end
    @(posedge clk); we <= 0;
    repeat (4) @(posedge clk);
    @(negedge clk) reset = 0;

    keep(0);
    if (plain[5*W + 5] === 24'd0) begin $display("the picture is empty"); errors = errors + 1; end

    tlen = 3'd5; ttxt = {4'd1, 4'd2, 4'd10, 4'd3, 4'd4, 4'd0};  keep(1);
    compare("12:34", 5, ttxt, 0); ppm("clock");
    tlen = 3'd6; ttxt = {4'd9, 4'd8, 4'd7, 4'd10, 4'd6, 4'd5};  keep(1);
    compare("987:65", 6, ttxt, 0); ppm("total");
    tlen = 3'd4; ttxt = {4'd0, 4'd10, 4'd0, 4'd7, 4'd0, 4'd0};  keep(1);
    compare("0:07", 4, ttxt, 0);

    // With each icon (2x, 3x, 0.5x, rewind, macro, lock). The icons move, so two frames are
    // not alike: the icon's corner is counted by colour, everything else is compared pixel
    // by pixel. While rewinding, every other line of the game is at 3/4 and bands of two
    // lines are at 3/8; the box of the text is at 3/8 of the game as always.
    tlen = 3'd5; ttxt = {4'd2, 4'd3, 4'd10, 4'd5, 4'd9, 4'd0};
    for (s = 1; s <= 6; s = s + 1) begin
      ind = s[2:0];
      wait_frames(6);                          // it has slid in
      for (i = 0; i < W*H; i = i + 1) shot[i] = cap[i];
      bad = 0; nbands = 0;
      for (y = 0; y < H; y = y + 1) begin
        row0 = 0; row1 = 0;                    // pixels that differ, without and with a band here
        for (x = 0; x < W; x = x + 1)
          if (!(x >= W - 20 && y < 14)) begin
            if (shot[y*W + x] !== model(x, y, s, 1'b0)) row0 = row0 + 1;
            if (shot[y*W + x] !== model(x, y, s, 1'b1)) row1 = row1 + 1;
          end
        if (row0 != 0) begin
          if (s == 4 && row1 == 0) nbands = nbands + 1;
          else begin bad = bad + 1; if (bad < 4) $display("  icon state %0d: line %0d differs in %0d pixels", s, y, row0); end
        end
      end
      white = 0; orange = 0; accent = 0; grey = 0;
      for (y = 0; y < 14; y = y + 1)
        for (x = W - 20; x < W; x = x + 1)
          case (shot[y*W + x])
            24'hFFFFFF: white  = white + 1;
            24'hFFBD4A: orange = orange + 1;
            24'hBD8CFF: accent = accent + 1;
            24'h7B7B84: grey   = grey + 1;
            default: ;
          endcase
      case (s)
        1:       same = white + accent == 32 && orange == 0 && grey == 0;
        2:       same = white + accent == 48 && orange == 0 && grey == 0;
        3:       same = (white == 12 && accent == 0) || (white == 0 && accent == 16);
        4:       same = orange + white == 32 && orange >= 16 && accent == 0 && nbands >= 4 && nbands <= 6;
        5:       same = white == 18 && accent + grey == 16 && orange == 0;
        default: same = grey == 16 && orange == 25 && white == 0;
      endcase
      $display("icon state %0d: %0d lines differ; icon %0d white, %0d orange, %0d violet, %0d grey; %0d band lines",
               s, bad, white, orange, accent, grey, nbands);
      if (bad != 0 || !same || (s != 4 && nbands != 0)) errors = errors + 1;
      ppm(s == 4 ? "rewind" : s == 5 ? "macro" : s == 6 ? "lock" : "icon");
    end
    ind = 3'd0; tlen = 3'd0;
    wait_frames(9);                            // the icon's shadow has gone
    for (i = 0; i < W*H; i = i + 1) shot[i] = cap[i];
    same = 0;
    for (i = 0; i < W*H; i = i + 1) if (shot[i] !== plain[i]) same = same + 1;
    $display("after the icons: %0d pixels differ from the game", same);
    if (same != 0) errors = errors + 1;

    // the signature: "GBA+" in the bottom right corner, its last column where the icons end
    sgo = 1; wait_frames(3);
    for (i = 0; i < W*H; i = i + 1) shot[i] = cap[i];
    ppm("sign");
    same = 0; white = 0; accent = 0;
    for (y = 0; y < H; y = y + 1)
      for (x = 0; x < W; x = x + 1) begin
        if (shot[y*W + x] !== plain[y*W + x]) begin
          same = same + 1;
          if (x < W - 30 || x > W - 6 || y < H - 13 || y > H - 5) same = same + 1000;   // outside its box
        end
        if (shot[y*W + x] === 24'hFFFFFF) white = white + 1;
        if (shot[y*W + x] === 24'hBD8CFF) accent = accent + 1;
      end
    $display("signature: %0d pixels changed, %0d white, %0d violet", same, white, accent);
    if (same < 100 || same >= 1000 || accent != 9 || white < 40 ||
        shot[(H - 9)*W + W - 9] !== 24'hBD8CFF || shot[(H - 9)*W + W - 7] !== 24'hBD8CFF ||
        shot[(H - 9)*W + W - 6] !== dimmed(plain[(H - 9)*W + W - 6]) ||
        shot[(H - 12)*W + W - 28] !== 24'hFFFFFF ||
        shot[(H - 12)*W + W - 29] !== dimmed(plain[(H - 12)*W + W - 29])) begin
      $display("the signature is not where it should be"); errors = errors + 1;
    end
    sgo = 0; wait_frames(3);
    same = 0;
    for (i = 0; i < W*H; i = i + 1) if (cap[i] !== plain[i]) same = same + 1;
    if (same != 0) begin $display("the signature stays after the game stopped (%0d pixels)", same); errors = errors + 1; end

    // darkest picture: the text is dimmed with it, the blanking is not (checked on every clock)
    ttxt = {4'd2, 4'd3, 4'd10, 4'd5, 4'd9, 4'd0};
    level = 3'd4; tlen = 3'd0; keep(2);
    tlen = 3'd5; keep(1);
    same = 0;
    for (y = 0; y < H; y = y + 1)
      for (x = 0; x < W; x = x + 1)
        if ((shot[y*W + x] !== icon[y*W + x]) != (expected(x, y, 24'h808080, 5, ttxt) !== 24'h808080)) same = same + 1;
    $display("at 5 %% brightness: %0d pixels in the wrong group", same);
    if (same != 0) errors = errors + 1;
    level = 3'd0;

    // every slot, at full and at lowest brightness
    for (s = 0; s < 8; s = s + 1) begin
      slot = s[2:0]; level = s[0] ? 3'd4 : 3'd0;
      wait_frames(1);
    end
    slot = 3'd0; level = 3'd0;

    // loading screen: no time text. Only the top of the picture is compared: the cartridge in
    // the middle has a moving light on it.
    load = 1; tlen = 3'd0; keep(2);
    tlen = 3'd5; keep(1);
    same = 0;
    for (i = 0; i < W*16; i = i + 1) if (shot[i] !== icon[i] || shot[i] !== 24'd0) same = same + 1;
    $display("loading screen: %0d pixels in the top 16 lines changed by the time text or not black", same);
    if (same != 0) errors = errors + 1;

    $display("blanking: %0d clocks, %0d without the slot command; %0d wrong line or frame sizes",
             blank_n, blank_bad, size_bad);
    if (blank_bad != 0 || size_bad != 0 || blank_n < 100000) errors = errors + 1;

    if (errors == 0) $display("PASS"); else $display("FAIL (%0d)", errors);
    $finish;
  end
endmodule
