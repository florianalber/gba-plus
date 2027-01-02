`timescale 1ns/1ps
// Raster phase-lock regression for video_adapter.sv.
// A GPU model writes frame IDs into the framebuffer at an arbitrary phase
// against the free-running raster. The test fails on torn frames, frame
// lengths outside 227..229 lines, or if line 0 is not read 0.1..0.5 ms after
// the GPU wrote it once the lock has settled.

module tb_video_adapter_lock;
  parameter integer START_LINE = 20;    // GPU phase offset at start, in lines (raster vs GPU)
  parameter integer FRAMES     = 28;
  parameter integer STALL_AT   = -1;    // frame index at which GPU stalls (save state); -1 = none
  parameter integer STALL_LINES= 265;   // ~19.5 ms pause, measured save-state duration
  parameter integer DRAW_DELAY = 40;    // GPU writes pixel x at dot x + DRAW_DELAY of its line

  reg clk_sys = 0;
  always #4.967 clk_sys = ~clk_sys;
  reg [3:0] div = 0;
  reg clk_vid = 0;
  always @(posedge clk_sys) begin
    div <= (div == 5) ? 0 : div + 1;
    if (div == 5) clk_vid <= ~clk_vid;   // clk_vid = clk_sys / 12, phase-locked like the PLL outputs
  end

  reg reset = 1;
  reg lock_enable = 1;
  reg [15:0] pixel_addr = 0;
  reg [14:0] pixel_data = 0;
  reg pixel_we = 0;
  wire [23:0] video_rgb; wire video_de, video_vs, video_hs, video_skip;

  video_adapter dut(.clk_sys(clk_sys), .clk_vid(clk_vid), .reset(reset),
    .pixel_addr(pixel_addr), .pixel_data(pixel_data), .pixel_we(pixel_we), .lock_enable(lock_enable),
    .ind_state(3'd0), .load_on(1'b0), .load_save(1'b0), .load_err(2'd0), .rew_level(3'd7), .sign_go(1'b0), .load_mbytes(6'd0), .time_blink(1'b0), .load_progress(8'd0), .load_title(96'd0), .brightness(3'd0),
    .time_len(3'd0), .time_txt(24'd0), .scaler_slot(3'd0),
    .video_rgb(video_rgb), .video_de(video_de), .video_vs(video_vs), .video_hs(video_hs), .video_skip(video_skip));

  // ---- GPU model (clk_sys domain, dot every 24 clk_sys) ----
  integer gce = 0, gdot = 0, gline = 0, gframe = 0, stall = 0;
  real    t_wr0 [0:1023];
  always @(posedge clk_sys) begin
    pixel_we <= 0;
    if (!reset) begin
      if (gce == 23) begin
        gce <= 0;
        if (stall > 0) stall <= stall - 1;
        else begin
          if (gline < 160 && gdot >= DRAW_DELAY && gdot < DRAW_DELAY + 240) begin
            pixel_we   <= 1;
            pixel_addr <= gline * 240 + (gdot - DRAW_DELAY);
            pixel_data <= gframe[14:0];
            if (gline == 0 && gdot == DRAW_DELAY) t_wr0[gframe % 1024] = $realtime;
          end
          if (gdot == 307) begin
            gdot <= 0;
            if (gline == 227) begin
              gline <= 0; gframe <= gframe + 1;
              if (gframe + 1 == STALL_AT) stall <= STALL_LINES * 308;
            end else gline <= gline + 1;
          end else gdot <= gdot + 1;
        end
      end else gce <= gce + 1;
    end
  end

  // ---- Raster checker (clk_vid domain) ----
  integer rx = 0, ry = 0, cur_id = -1, tears = 0, frame_out = 0, vs_clks = 0, bad_len = 0;
  real    last_lag = -1.0;
  integer rid;
  reg de_d = 0;
  always @(posedge clk_vid) begin
    vs_clks <= vs_clks + 1;
    if (video_vs) begin
      if (frame_out > 1 && (vs_clks < 2*308*227 || vs_clks > 2*308*229)) begin
        $display("BAD frame length %0d clks", vs_clks);
        bad_len = bad_len + 1;
      end
      vs_clks <= 1;
    end
    if (video_de && !video_skip) begin
      rid = {video_rgb[23:19], video_rgb[15:11], video_rgb[7:3]};
      if (rx == 0 && ry == 0) begin
        cur_id = rid;
        last_lag = ($realtime - t_wr0[rid % 1024]) / 1e6;
        $display("out frame %0d shows gpu frame %0d, lag line0 = %0.3f ms", frame_out, rid, last_lag);
      end else if (rid != cur_id) begin
        if (frame_out > 0) tears = tears + 1;
      end
      rx = rx + 1;
      if (rx == 240) begin rx = 0; ry = ry + 1; if (ry == 160) begin ry = 0; frame_out = frame_out + 1; end end
    end
  end

  initial begin
    // start raster now, release GPU START_LINE lines later (positive = raster ahead)
    #100 reset = 0;
    gframe = 0;
    force tb_video_adapter_lock.gce = 0;
    #( (START_LINE < 0 ? 228 + START_LINE : START_LINE) * 308 * 24 * 9.934 );
    release tb_video_adapter_lock.gce;
    #( FRAMES * 70224.0 * 24 * 9.934 );
    $display("tear pixels after first frame: %0d, bad frame lengths: %0d, final lag %0.3f ms",
             tears, bad_len, last_lag);
    if (tears != 0 || bad_len != 0 || last_lag < 0.1 || last_lag > 0.5)
      $fatal(1, "raster phase lock FAILED");
    $display("PASS");
    $finish;
  end
endmodule
