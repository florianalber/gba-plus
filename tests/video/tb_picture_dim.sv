`timescale 1ns/1ps
// picture_dim.sv: every value at every level against light^(1/2.2), order and greys kept,
// blanking untouched. The same file is used in GBA Plus and GBC Plus.
module tb_picture_dim;
  reg  [2:0]  level;
  reg         de;
  reg  [23:0] rgb_in;
  wire [23:0] rgb_out;
  picture_dim dut(.level(level), .de(de), .rgb_in(rgb_in), .rgb_out(rgb_out));

  integer l, x, bad = 0, prev;
  real light, want;
  initial begin
    for (l = 0; l < 8; l = l + 1) begin
      case (l) 1: light = 0.50; 2: light = 0.25; 3: light = 0.10; 4: light = 0.05; default: light = 1.0; endcase
      prev = -1;
      for (x = 0; x < 256; x = x + 1) begin
        level = l; de = 1; rgb_in = {3{x[7:0]}}; #1;
        want = x * (light ** (1.0 / 2.2));
        if (rgb_out[7:0] > want + 0.5 || rgb_out[7:0] < want - 1.5) bad = bad + 1;
        if (light == 1.0 && rgb_out !== rgb_in) bad = bad + 1;
        if (rgb_out[23:16] !== rgb_out[7:0] || rgb_out[15:8] !== rgb_out[7:0]) bad = bad + 1;
        if ($signed({1'b0, rgb_out[7:0]}) < prev) bad = bad + 1;
        prev = rgb_out[7:0];
        // channels do not mix
        rgb_in = {x[7:0], 8'd0, ~x[7:0]}; #1;
        if (rgb_out[23:16] !== prev[7:0] || rgb_out[15:8] !== 8'd0) bad = bad + 1;
        // blanking carries the scaler slot in GBC Plus
        de = 0; rgb_in = {x[7:0], 8'h2A, ~x[7:0]}; #1;
        if (rgb_out !== rgb_in) bad = bad + 1;
      end
      $display("level %0d: white becomes %0d", l, prev);
    end
    if (bad != 0) $fatal(1, "picture_dim FAILED: %0d", bad);
    $display("PASS");
    $finish;
  end
endmodule
