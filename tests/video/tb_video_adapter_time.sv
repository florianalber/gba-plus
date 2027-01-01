// Screen format and time text on the whole video path (video_adapter with its overlay and
// the picture dimmer):
//
//  - outside the picture the color bits carry "set scaler slot" with the slot asked for, on
//    every clock, also with Picture Brightness at its darkest;
//  - the time text sits at (4,4) in the 3x5 font, white, on a box two pixels wider than the
//    text on each side in which the picture is darkened to 3/8, and nothing else changes;
//  - the text does not show on the loading screen and leaves the icons for fast forward,
//    slow motion and rewind alone, the orange of the rewind icon included.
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
  reg         load = 0;
  reg  [23:0] ttxt = 0;
  wire [23:0] rgb;
  wire        de, vs, hs, skip;

  video_adapter dut(.clk_sys(clk), .clk_vid(clk), .reset(reset),
    .pixel_addr(addr), .pixel_data(data), .pixel_we(we), .lock_enable(1'b0),
    .ind_state(ind), .load_on(load), .load_save(1'b0), .load_err(2'd0), .load_progress(8'd128),
    .load_title("POKEMON RUBY"), .brightness(level),
    .time_len(tlen), .time_txt(ttxt), .scaler_slot(slot),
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
      if (len != 0 && px >= 2 && px < 5 + 4*len && py >= 2 && py < 11) begin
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

  integer same, s, orange;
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

    // with each icon (2x, 3x, 0.5x, rewind): the icon stays as it is without the text. The
    // icon shares its lines with the text, and the rewind icon has a color of its own.
    for (s = 1; s <= 4; s = s + 1) begin
      tlen = 3'd0; ind = s[2:0]; keep(2);
      same = 0; orange = 0;
      for (i = 0; i < W*H; i = i + 1) begin
        if (icon[i] !== plain[i]) same = same + 1;
        if (icon[i] === 24'hFFBD4A) orange = orange + 1;
      end
      if (same < 10) begin $display("no icon drawn in state %0d", s); errors = errors + 1; end
      if ((orange >= 10) != (s == 4)) begin
        $display("state %0d: %0d orange pixels; only the rewind icon is orange", s, orange);
        errors = errors + 1;
      end
      tlen = 3'd5; ttxt = {4'd2, 4'd3, 4'd10, 4'd5, 4'd9, 4'd0};  keep(1);
      $display("icon state %0d:", s);
      compare("23:59 and icon", 5, ttxt, 1); ppm(s == 4 ? "rewind" : "icon");
    end
    ind = 3'd0;

    // darkest picture: the text is dimmed with it, the blanking is not (checked on every clock)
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
