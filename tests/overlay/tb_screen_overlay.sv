// Renders frames of screen_overlay over a test picture into PPM files (one pixel per clock),
// for a look by eye and for a few checks. Run with tests/overlay/run.sh.
`timescale 1ns/1ps
module tb;
  parameter W = 240, H = 160, GBA = 1, TN = 12;
  reg clk = 0; always #5 clk = ~clk;
  reg de = 0, vs = 0;
  reg load_on = 0, save_phase = 0; reg [1:0] err = 0; reg [2:0] cl = 0, state = 0; reg [7:0] done = 0;
  reg [8*TN-1:0] title;
  wire px, dim; wire [23:0] rgb;
  screen_overlay #(.TITLE_N(TN), .GBA(GBA), .CREDIT("GBA-PLUS BY FLORIAN ALBER")) dut (.clk(clk), .ce(1'b1), .de(de), .vs(vs), .load_on(load_on), .save_phase(save_phase), .load_err(err),
    .cells_log2(cl), .cells_done(done), .title(title), .state(state), .ovl_px(px), .ovl_rgb(rgb), .ovl_dim(dim));
  // picture: sky gradient top, green bottom
  function [23:0] pic(input integer x, input integer y);
    begin reg [7:0] yy; yy = y; pic = y < H*2/3 ? {8'(8'd64 + yy), 8'(8'd120 + (yy >> 1)), 8'd216} : {8'd48, 8'd128, 8'd64}; end
  endfunction
  integer f, x, y, i, errors = 0, npx;
  reg [23:0] o, line [0:511];
  integer d3x [0:3]; reg [23:0] d3c [0:3]; reg d3de [0:3];
  task frame(input [255:0] name, input dump);
    integer xx;
    begin
      vs = 1; @(posedge clk); #1 vs = 0; repeat (20) @(posedge clk);
      if (dump) begin f = $fopen(name, "w"); $fwrite(f, "P3\n%0d %0d\n255\n", W, H); end
      npx = 0;
      for (y = 0; y < H; y = y + 1) begin
        for (xx = 0; xx < W + 3; xx = xx + 1) begin
          #1 de = xx < W;
          @(posedge clk);
          // the overlay answers 3 clocks later: pixel xx-3 of the stream is shown now
          if (xx >= 3) begin
            o = pic(xx - 3, y);
            if (dim) o = {2'b0, o[23:18], 2'b0, o[15:10], 2'b0, o[7:2]} + {3'b0, o[23:19], 3'b0, o[15:11], 3'b0, o[7:3]};
            if (px) begin o = rgb; npx = npx + 1; end
            if (load_on && !px) o = 0;
            if (dump) $fwrite(f, "%0d %0d %0d\n", o[23:16], o[15:8], o[7:0]);
          end
        end
        #1 de = 0; repeat (40) @(posedge clk);
      end
      if (dump) $fclose(f);
    end
  endtask
  task check(input ok, input [511:0] what);
    begin if (!ok) begin errors = errors + 1; $display("FAIL: %0s", what); end else $display("ok:   %0s", what); end
  endtask
  initial begin
    title = GBA ? "POKEMON EMER" : "PM_CRYSTAL\0";
    state = 0; frame("", 0); frame("", 0);
    check(npx == 0, "nothing drawn in the game without an indicator");
    state = 1; frame("", 0); frame("ind_2x.ppm", 1);
    check(npx > 10 && npx < 40, "small icon for 2x");
    state = 2; frame("", 0); frame("ind_3x.ppm", 1);
    state = 3; frame("", 0); frame("ind_05x.ppm", 1);
    state = 4; frame("", 0); frame("ind_rw.ppm", 1);
    state = 0; load_on = 1; cl = 7; done = 37; frame("", 0); frame("load_37.ppm", 1);
    check(npx == W * H, "loading screen covers the picture");
    done = 100; frame("", 0); frame("load_100.ppm", 1);
    save_phase = 1; frame("", 0); frame("load_save.ppm", 1);
    save_phase = 0; cl = 1; done = 1; frame("", 0); frame("load_small.ppm", 1);
    cl = 5; done = 20; frame("", 0); frame("load_32.ppm", 1);
    err = 1; frame("", 0); frame("load_err.ppm", 1);
    err = 2; frame("", 0); frame("load_warn.ppm", 1);
    if (errors == 0) $display("PASS"); else $display("FAILED (%0d)", errors);
    $finish;
  end
endmodule
