`timescale 1ns/1ps
// Regression for pocket/ff_audio_ola.sv (fast-forward audio at normal pitch).
// The input is a 440 Hz game-time tone played SPEED times faster, as the GBA
// sound engine produces it in throttled fast-forward. The output must:
//   - pass the input straight through while disabled,
//   - come back at 440 Hz (median zero-crossing period within 1 %; seams
//     between grains shift single periods, so the median is used),
//   - have no clicks (largest sample step <= 1.2 x that of a pure sine),
//   - not dip during crossfades: the splice search aligns the grains, so the
//     short-window peak stays >= 0.9 x amplitude,
//   - finish every splice search before its grain ends, and never read a ring
//     entry that the writer has already lapped (reader lag < 1024).
module tb_ff_audio_ola;
  parameter integer SPEED = 2;      // 1 = 1.5x, 2 = 2x, 3 = 3x
  localparam real   TONE  = 440.0;
  localparam real   AMP   = 12000.0;
  localparam real   SIM_S = 0.1;
  localparam real   PI    = 3.14159265358979;

  real k;
  reg clk = 0; always #4.967 clk = ~clk;
  reg reset = 1, enable = 0;
  reg signed [15:0] in_l = 0, in_r = 0;
  wire signed [15:0] out_l, out_r;
  ff_audio_ola dut(.clk(clk), .reset(reset), .enable(enable), .speed(SPEED[1:0]),
                   .in_l(in_l), .in_r(in_r), .out_l(out_l), .out_r(out_r));

  integer n = 0, samples = 0, crossings = 0, win_n = 0, errors = 0;
  integer prev = 0, step, max_step = 0, win_max = 0, env_min = 1 << 20;
  integer last_x = -1, hist [0:511], acc, med, i;
  real    frac, period;
  initial for (i = 0; i < 512; i = i + 1) hist[i] = 0;
  always @(posedge clk) begin
    n <= n + 1;
    if (n % 32 == 0) begin
      // Multiples of 16 like the GBA mixer output (soundmix * 16)
      in_l <=  ($rtoi(AMP * $sin(2.0 * PI * TONE * k * $realtime * 1e-9)) / 16) * 16;
      in_r <= -($rtoi(AMP * $sin(2.0 * PI * TONE * k * $realtime * 1e-9)) / 16) * 16;
    end
    if (!enable && !reset && n > 4 && (out_l !== in_l || out_r !== in_r) && n % 32 == 2) begin
      // out is registered: compare one cycle after an input update settles
      errors = errors + 1;
    end
    if (enable && dut.out_tick) begin
      samples = samples + 1;
      if (samples > 50) begin
        step = (out_l > prev) ? out_l - prev : prev - out_l;
        if (step > max_step) max_step = step;
        if (prev < 0 && out_l >= 0) begin
          // interpolated crossing position, in 1/4 sample units
          frac = (0.0 - prev) / (out_l - prev);
          acc  = $rtoi(((samples - 1) + frac) * 4.0);
          if (last_x >= 0 && acc - last_x < 512) hist[acc - last_x] = hist[acc - last_x] + 1;
          last_x = acc;
          crossings = crossings + 1;
        end
        // ring safety: distance from each reader back to the writer. The lag
        // moves by at most 2 per sample, so a wrap would pass through > 1000.
        lag = (dut.wr_ptr - dut.rd_new) & 1023;
        if (lag > max_lag) max_lag = lag;
        lag = (dut.wr_ptr - dut.rd_old) & 1023;
        if (dut.xf_active && lag > max_lag) max_lag = lag;
        // L = -R up to the 10-bit ring quantisation (two 10-bit steps)
        if (out_l + out_r > 128 || out_l + out_r < -128) errors = errors + 1;
        win_max = ((out_l < 0 ? -out_l : out_l) > win_max) ? (out_l < 0 ? -out_l : out_l) : win_max;
        win_n = win_n + 1;
        if (win_n == 110) begin   // one 440 Hz period
          if (win_max < env_min) env_min = win_max;
          win_n = 0; win_max = 0;
        end
      end
      prev = out_l;
    end
  end

  integer max_lag = 0, lag = 0, late = 0;
  always @(posedge clk) begin
    // a search still running when its grain ends would splice unaligned
    if (enable && dut.out_tick && dut.state == 0 && dut.running &&
        dut.grain_pos == dut.grain_len - 1 && (dut.s_busy || !dut.s_valid)) late = late + 1;
  end

  real rate, sine_step;
  initial begin
    k = (SPEED == 1) ? 1.5 : (SPEED == 3) ? 3.0 : 2.0;
    #200 reset = 0;
    #(1e6) enable = 1;
    #(SIM_S * 1e9);
    acc = 0; med = 0;
    for (i = 0; i < 512; i = i + 1) begin
      acc = acc + hist[i];
      if (med == 0 && acc * 2 >= crossings - 1) med = i;
    end
    period = med / 4.0;
    rate = 48004.0 / period;
    sine_step = AMP * 2.0 * PI * TONE / 48004.0;
    $display("speed %0.1fx: tone %0.1f Hz, max step %0d (sine %0.0f), envelope min %0.2f, max lag %0d, late searches %0d, errors %0d",
             k, rate, max_step, sine_step, env_min / AMP, max_lag, late, errors);
    if (errors != 0 || rate < 0.99 * TONE || rate > 1.01 * TONE ||
        max_step > 1.2 * sine_step || env_min < 0.9 * AMP || max_lag > 1000 || late != 0)
      $fatal(1, "ff_audio_ola FAILED");
    $display("PASS");
    $finish;
  end
endmodule
