`timescale 1ns/1ps
// Picture Brightness in video_adapter.sv: one adapter at 100 % and one whose level changes with
// every line run in lockstep. Sync, enable and skip must be the same on every clock and every
// pixel must be the scaled one, also under the Fast Forward icon and on the loading screen.
module tb_video_adapter_dim;
  localparam integer LINE = 2 * 308, FRAME = LINE * 228;   // clocks
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  reg [15:0] addr = 0;
  reg we = 0;
  reg [2:0] ind = 0, level = 0;
  reg load = 0;
  wire [14:0] data = {addr[4:0], addr[9:5], addr[14:10] ^ addr[4:0]};

  wire [23:0] rgb [0:1];
  wire [3:0]  ctl [0:1];
  genvar g;
  generate for (g = 0; g < 2; g = g + 1) begin : a
    video_adapter dut(.clk_sys(clk), .clk_vid(clk), .reset(reset),
      .pixel_addr(addr), .pixel_data(data), .pixel_we(we), .lock_enable(1'b0),
      .ind_state(ind), .load_on(load), .load_save(1'b0), .load_err(2'd0), .rew_level(3'd7), .sign_go(1'b0), .load_mbytes(6'd0), .time_blink(1'b0), .load_progress(8'd128),
      .load_title("POKEMON RUBY"), .brightness(g ? level : 3'd0),
      .time_len(3'd0), .time_txt(24'd0), .scaler_slot(3'd0),
      .video_rgb(rgb[g]), .video_de(ctl[g][0]), .video_vs(ctl[g][1]), .video_hs(ctl[g][2]),
      .video_skip(ctl[g][3]));
  end endgenerate

  integer n = 0, bad = 0, lit = 0, icon = 0, frames = 0, k = 256, l;
  integer seen [0:4], phase_lit [0:2], phase_ovl [0:2];
  function [7:0] sc(input [7:0] x, input integer f); sc = (x * f) / 256; endfunction
  always @(negedge clk) if (!reset) begin
    if (ctl[1] !== ctl[0]) bad = bad + 1;
    if (rgb[1] !== {sc(rgb[0][23:16], k), sc(rgb[0][15:8], k), sc(rgb[0][7:0], k)}) bad = bad + 1;
    if (ctl[0][0] && rgb[0] != 0) begin lit = lit + 1; seen[level] = seen[level] + 1; end
    if (a[1].dut.active_d1 && a[1].dut.ovl_px) icon = icon + 1;
    if (ctl[0][1]) frames = frames + 1;
    n = n + 1;
    if (n % LINE == 0) begin
      level = (level == 4) ? 3'd0 : level + 1'b1;
      case (level) 1: k = 187; 2: k = 136; 3: k = 90; 4: k = 66; default: k = 256; endcase
    end
  end

  initial begin
    for (l = 0; l < 5; l = l + 1) seen[l] = 0;
    for (l = 0; l < 38400; l = l + 1) begin @(posedge clk); #1 addr = l; we = 1; end
    @(posedge clk); #1 we = 0; reset = 0;
    for (int p = 0; p < 3; p = p + 1) begin
      ind = (p == 1) ? 3'd2 : 3'd0; load = (p == 2);
      repeat (FRAME) @(posedge clk);      // the overlay takes its inputs once per frame
      lit = 0; icon = 0;
      repeat (FRAME) @(posedge clk);
      phase_lit[p] = lit; phase_ovl[p] = icon;
    end
    $display("lit pixels: picture %0d, loading screen %0d; overlay pixels %0d, %0d, %0d; per level %0d %0d %0d %0d %0d; frames %0d, bad %0d",
             phase_lit[0], phase_lit[2], phase_ovl[0], phase_ovl[1], phase_ovl[2], seen[0], seen[1], seen[2], seen[3], seen[4], frames, bad);
    for (l = 0; l < 5; l = l + 1) if (seen[l] < 10000) bad = bad + 1;
    if (bad != 0 || frames < 5 || phase_lit[0] < 70000 || phase_ovl[0] != 0
        || phase_ovl[1] == 0 || phase_ovl[2] == 0 || phase_lit[2] > 60000) $fatal(1, "picture brightness FAILED");
    $display("PASS");
    $finish;
  end
endmodule
