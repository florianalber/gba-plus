// Unit test of macro_player.sv: loads words converted by tools/macro/macro.js
// through the bridge (big-endian, as the Pocket sends them by default),
// starts the macro and logs every change of the buttons with the frame number.
`timescale 1ns/1ps
module tb;
reg clk_74a = 0, clk_sys = 0;
always #6.7 clk_74a = ~clk_74a;
always #5   clk_sys = ~clk_sys;

reg bridge_wr = 0; reg [31:0] bridge_addr = 0, bridge_wr_data = 0;
reg frame = 0, trigger = 0, abort = 0, reset = 0;
wire active; wire [9:0] keys;

macro_player dut (
    .clk_74a(clk_74a), .bridge_wr(bridge_wr), .bridge_endian_little(1'b0),
    .bridge_addr(bridge_addr), .bridge_wr_data(bridge_wr_data),
    .clk_sys(clk_sys), .reset(reset), .frame(frame), .trigger(trigger),
    .abort(abort), .active(active), .keys(keys));

integer fno = 0;
always begin repeat (39) @(posedge clk_sys); frame <= 1; @(posedge clk_sys); frame <= 0; fno = fno + 1; end

reg [9:0] last = 0; reg last_act = 0;
always @(posedge clk_sys) begin
    if (keys !== last || active !== last_act)
        $display("F%0d keys=%b active=%b", fno, keys, active);
    last <= keys; last_act <= active;
end

reg [31:0] words [0:255];
integer n, i;
initial begin
    for (i = 0; i < 256; i = i + 1) words[i] = 32'hxxxxxxxx;
    $readmemh("words.hex", words);
    n = 0; while (n < 256 && words[n] !== 32'hxxxxxxxx) n = n + 1;
    for (i = 0; i < n; i = i + 1) begin
        @(posedge clk_74a); bridge_wr <= 1; bridge_addr <= 32'h5000_0000 + 4*i;
        // big-endian on the bridge: byte 0 of the file in [31:24]
        bridge_wr_data <= {words[i][7:0], words[i][15:8], words[i][23:16], words[i][31:24]};
        @(posedge clk_74a); bridge_wr <= 0;
    end
    repeat (20) @(posedge clk_sys);
    trigger <= 1; repeat (100) @(posedge clk_sys); trigger <= 0;
    wait (!active);
    $display("done at F%0d", fno);
    repeat (100) @(posedge clk_sys);
    trigger <= 1; repeat (10) @(posedge clk_sys); trigger <= 0;
    repeat (200) @(posedge clk_sys); abort <= 1; @(posedge clk_sys); abort <= 0;
    repeat (10) @(posedge clk_sys);
    $display("after abort active=%b keys=%b", active, keys);
    $finish;
end
endmodule
