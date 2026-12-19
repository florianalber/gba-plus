`timescale 1ns/1ps
// Frame blending regression: video_adapter.sv + frame_blend_psram.sv against
// a timing-checking model of the PSRAM.
//
// The GPU model draws three different pictures in turn (picture = frame mod
// 3, every dot a different color), phase-locked as on the Pocket. With
// blending on, every output frame must be the per-channel rounded mean of
// two pictures that follow each other, the same two over the whole frame,
// and the pair must advance by one each frame. With blending off, every
// frame must be one unchanged picture and the PSRAM must see no access.
// The first frames after switching on must never show stale memory.
module gba_gpu_colorshade(
  input clk100, input [2:0] shade_mode,
  input [31:0] pixel_in_x, pixel_in_2x, pixel_in_y, pixel_in_addr,
  input [14:0] pixel_in_data, input pixel_in_we,
  output [31:0] pixel_out_x, pixel_out_2x, pixel_out_y, pixel_out_addr,
  output [17:0] pixel_out_data, output pixel_out_we);
  reg [14:0] p [1:6];
  integer i;
  always @(posedge clk100) begin
    p[1] <= pixel_in_data;
    for (i = 2; i <= 6; i = i + 1) p[i] <= p[i-1];
  end
  assign pixel_out_data = {p[6][14:10], p[6][14], p[6][9:5], p[6][9], p[6][4:0], p[6][4]};
endmodule

module tb_frame_blend;
  parameter integer OFF_FRAMES = 6;     // frames with blending off at the start
  parameter integer ON_FRAMES  = 12;    // then on
  parameter integer END_FRAMES = 4;     // then off again
  parameter integer STATIC     = 0;     // 1: the GPU draws the same picture every frame

  reg clk_sys = 0;
  always #4.967 clk_sys = ~clk_sys;
  reg [3:0] div = 0;
  reg clk_vid = 0;
  always @(posedge clk_sys) begin
    div <= (div == 5) ? 0 : div + 1;
    if (div == 5) clk_vid <= ~clk_vid;
  end

  reg reset = 1;
  reg blend_en = 0;
  reg [15:0] pixel_addr = 0;
  reg [14:0] pixel_data = 0;
  reg pixel_we = 0;
  wire [23:0] video_rgb; wire video_de, video_vs, video_hs, video_skip;
  wire blend_tgl, blend_act; wire [15:0] blend_addr; wire [14:0] blend_cur, blend_prev;
  wire [15:0] dq; wire adv_n, ce_n, oe_n, we_n;

  video_adapter dut(.clk_sys(clk_sys), .clk_vid(clk_vid), .reset(reset),
    .pixel_addr(pixel_addr), .pixel_data(pixel_data), .pixel_we(pixel_we), .lock_enable(1'b1), .shade_mode(3'd0),
    .blend_en(blend_en), .blend_tgl(blend_tgl), .blend_addr(blend_addr), .blend_act(blend_act),
    .blend_cur(blend_cur), .blend_prev(blend_prev),
    .ind_state(3'd0), .load_on(1'b0), .load_save(1'b0), .load_err(2'd0), .load_cells_log2(3'd0), .load_cells_done(8'd0), .load_title(96'd0),
    .video_rgb(video_rgb), .video_de(video_de), .video_vs(video_vs), .video_hs(video_hs), .video_skip(video_skip));

  frame_blend_psram blend(.clk(clk_sys), .tgl(blend_tgl), .addr(blend_addr), .act(blend_act),
    .cur(blend_cur), .prev(blend_prev),
    .cram_a(), .cram_dq(dq), .cram_clk(), .cram_adv_n(adv_n), .cram_cre(), .cram_ce0_n(ce_n), .cram_ce1_n(),
    .cram_oe_n(oe_n), .cram_we_n(we_n), .cram_ub_n(), .cram_lb_n());

  psram_async_model ram(.dq(dq), .adv_n(adv_n), .ce_n(ce_n), .oe_n(oe_n), .we_n(we_n));

  // picture p at position a
  function automatic [14:0] pic(input integer p, input integer a);
    reg [31:0] h;
    begin
      h = (a * 32'd2654435761) ^ ((STATIC ? 0 : p) * 32'h9E3779B1) ^ (a >> 3);
      h = h ^ (h >> 13);
      pic = h[14:0];
    end
  endfunction
  function automatic [4:0] mean5(input [4:0] a, input [4:0] b);
    reg [5:0] s; begin s = a + b + 1; mean5 = s[5:1]; end
  endfunction
  function automatic [14:0] mix(input [14:0] a, input [14:0] b);
    mix = {mean5(a[14:10], b[14:10]), mean5(a[9:5], b[9:5]), mean5(a[4:0], b[4:0])};
  endfunction

  // ---- GPU model (clk_sys domain, dot every 24 clk_sys) ----
  integer gce = 0, gdot = 0, gline = 0, gframe = 0;
  always @(posedge clk_sys) begin
    pixel_we <= 0;
    if (!reset) begin
      if (gce == 23) begin
        gce <= 0;
        if (gline < 160 && gdot >= 40 && gdot < 280) begin
          pixel_we   <= 1;
          pixel_addr <= gline * 240 + (gdot - 40);
          pixel_data <= pic(gframe % 3, gline * 240 + (gdot - 40));
        end
        if (gdot == 307) begin
          gdot <= 0;
          if (gline == 227) begin gline <= 0; gframe <= gframe + 1; end
          else gline <= gline + 1;
        end else gdot <= gdot + 1;
      end else gce <= gce + 1;
    end
  end

  // ---- Checker (clk_vid domain) ----
  // kind of the running output frame: 0..2 = plain picture, 3..5 = mean of
  // pictures k-3 and k-2 (mod 3), -1 = not decided yet
  integer rx = 0, ry = 0, a, k, kind = -1, last_kind = -1, frame_out = 0, bad = 0;
  integer plain_frames = 0, mixed_frames = 0, order_errors = 0, late_plain = 0;
  integer acc_at_on = 0, acc_at_end = 0, acc_off_start = -1;
  reg [14:0] got;
  reg match;
  always @(posedge clk_vid) begin
    if (video_de && !video_skip) begin
      a   = ry * 240 + rx;
      got = {video_rgb[23:19], video_rgb[15:11], video_rgb[7:3]};
      if (kind < 0) begin
        for (k = 5; k >= 0; k = k - 1)
          if (got == (k < 3 ? pic(k, a) : mix(pic(k - 3, a), pic((k - 2) % 3, a)))) kind = k;
        if (kind < 0 && frame_out >= 2) begin bad = bad + 1; if (bad < 10) $display("frame %0d dot %0d: %h is no picture and no mean", frame_out, a, got); end
      end else begin
        match = got == (kind < 3 ? pic(kind, a) : mix(pic(kind - 3, a), pic((kind - 2) % 3, a)));
        if (!match && frame_out >= 2) begin bad = bad + 1; if (bad < 10) $display("frame %0d dot %0d: %h does not fit kind %0d", frame_out, a, got, kind); end
      end
      rx = rx + 1;
      if (rx == 240) begin
        rx = 0; ry = ry + 1;
        if (ry == 160) begin
          ry = 0;
          if (frame_out >= 3) begin     // phase lock settled
            if (kind >= 3) mixed_frames = mixed_frames + 1; else plain_frames = plain_frames + 1;
            if (!STATIC && last_kind >= 3 && kind >= 3 && kind != 3 + (last_kind - 3 + 1) % 3) order_errors = order_errors + 1;
            if (!STATIC && last_kind >= 0 && last_kind < 3 && kind >= 0 && kind < 3 && kind != (last_kind + 1) % 3) order_errors = order_errors + 1;
          end
          $display("out frame %0d: kind %0d", frame_out, kind);
          last_kind = kind; kind = -1; frame_out = frame_out + 1;
        end
      end
    end
  end

  integer want_mixed;
  initial begin
    #100 reset = 0;
    // GPU and raster start together; the lock pulls the raster 4 lines behind
    #( OFF_FRAMES * 70224.0 * 24 * 9.934 );
    acc_at_on = ram.reads + ram.writes;
    blend_en = 1;
    #( ON_FRAMES * 70224.0 * 24 * 9.934 );
    blend_en = 0;
    #( 2 * 70224.0 * 24 * 9.934 );
    acc_off_start = ram.reads + ram.writes;
    #( (END_FRAMES - 2) * 70224.0 * 24 * 9.934 );
    acc_at_end = ram.reads + ram.writes;
    $display("plain %0d, mixed %0d, bad dots %0d, order errors %0d, psram reads %0d writes %0d errors %0d",
             plain_frames, mixed_frames, bad, order_errors, ram.reads, ram.writes, ram.errors);
    // In the static case a mean equals the picture, so every frame counts as plain.
    want_mixed = STATIC ? 0 : ON_FRAMES - 3;
    if (bad != 0 || order_errors != 0 || ram.errors != 0) $fatal(1, "frame blending FAILED: wrong picture or PSRAM timing");
    if (mixed_frames < want_mixed || mixed_frames > ON_FRAMES) $fatal(1, "frame blending FAILED: %0d mixed frames", mixed_frames);
    if (acc_at_on != 0) $fatal(1, "frame blending FAILED: PSRAM accessed while off");
    if (acc_at_end != acc_off_start) $fatal(1, "frame blending FAILED: PSRAM accessed after switching off");
    if (ram.reads < (ON_FRAMES - 1) * 38400 || ram.writes < (ON_FRAMES - 1) * 38400) $fatal(1, "frame blending FAILED: too few PSRAM accesses");
    $display("PASS");
    $finish;
  end
endmodule
