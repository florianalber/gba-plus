// Unit test of macro_player.sv: loads a text file through the bridge
// (big-endian words, as the Pocket sends them by default), starts it and
// logs every change of the buttons with the GBA frame number.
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
// one "frame" every 40 sys clocks
always begin repeat (39) @(posedge clk_sys); frame <= 1; @(posedge clk_sys); frame <= 0; fno = fno + 1; end

reg [9:0] last = 0; reg last_act = 0;
always @(posedge clk_sys) begin
    if (keys !== last || active !== last_act)
        $display("F%0d keys=%b active=%b", fno, keys, active);
    last <= keys; last_act <= active;
end

task load(input [8*256-1:0] s, input integer n);
    integer i; reg [31:0] w;
    begin
        for (i = 0; i < n; i = i + 4) begin
            w = 0;
            // big-endian: first byte of the word in [31:24]
            w[31:24] = s[8*(n-1-i) +: 8];
            if (i+1 < n) w[23:16] = s[8*(n-2-i) +: 8];
            if (i+2 < n) w[15:8]  = s[8*(n-3-i) +: 8];
            if (i+3 < n) w[7:0]   = s[8*(n-4-i) +: 8];
            @(posedge clk_74a); bridge_wr <= 1; bridge_addr <= 32'h5000_0000 + i; bridge_wr_data <= w;
            @(posedge clk_74a); bridge_wr <= 0;
        end
    end
endtask

localparam [8*256-1:0] F1 = "# kyogre\nAbse 10\n5\na+b 2 # two\n*^ 6\n?3\n<>;V\n";
initial begin
    load(F1, 44);
    repeat (20) @(posedge clk_sys);
    trigger <= 1; repeat (100) @(posedge clk_sys); trigger <= 0;
    wait (!active);
    $display("done at F%0d", fno);
    // abort test
    repeat (100) @(posedge clk_sys);
    trigger <= 1; repeat (10) @(posedge clk_sys); trigger <= 0;
    repeat (200) @(posedge clk_sys); abort <= 1; @(posedge clk_sys); abort <= 0;
    repeat (10) @(posedge clk_sys);
    $display("after abort active=%b keys=%b", active, keys);
    $finish;
end
endmodule
