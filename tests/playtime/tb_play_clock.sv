// play_clock: time of day, session time, total time and the 16 byte record of the total.
// A second is 16 clocks here. A plain seconds counter in the test bench says what each
// clock must show.
`timescale 1ns/1ps

module tb_play_clock;
  localparam HZ = 16;
  localparam [31:0] MAGIC = "PLAY";

  reg clk = 0; always #5 clk = ~clk;
  reg  [1:0]  mode = 0;
  reg         rtc_valid = 0, running = 0, wr = 0, rd = 0;
  reg  [23:0] rtc = 0;
  reg  [31:0] addr = 0, wdata = 0;
  wire [31:0] rdata;
  wire [2:0]  len;
  wire [23:0] txt;

  play_clock #(.CLK_HZ(HZ)) dut(.clk(clk), .mode(mode), .rtc_valid(rtc_valid), .rtc_time_bcd(rtc),
    .running(running), .bridge_wr(wr), .bridge_rd(rd), .bridge_addr(addr), .bridge_wr_data(wdata),
    .bridge_rd_data(rdata), .disp_len(len), .disp_txt(txt));

  integer errors = 0;
  task check(input ok, input [8*64-1:0] what);
    begin
      if (!ok) begin errors = errors + 1; $display("FAIL: %0s", what); end
      else $display("ok:   %0s", what);
    end
  endtask

  // the text as characters, "" if nothing is shown
  function [8*6-1:0] shown(input dummy);
    integer k; reg [3:0] c;
    begin
      shown = 0;
      for (k = 0; k < len; k = k + 1) begin
        c = txt[4*(5 - k) +: 4];
        shown = {shown[8*5-1:0], c == 4'd10 ? 8'h3A : {4'h3, c}};
      end
    end
  endfunction

  task secs(input integer n); begin repeat (n * HZ) @(negedge clk); end endtask

  task bus_write(input [31:0] a, input [31:0] d);
    begin @(negedge clk) addr = a; wdata = d; wr = 1; @(negedge clk) wr = 0; end
  endtask
  // as the bridge does it: the word of a read strobe comes with the next strobe
  task bus_read(input [31:0] a, output [31:0] d);
    begin
      @(negedge clk) addr = a; rd = 1; @(negedge clk) rd = 0;
      @(negedge clk) d = rdata;
    end
  endtask
  task load(input [31:0] base, input [31:0] magic, input [31:0] t, input [31:0] copy);
    begin
      bus_write(base + 0, magic); bus_write(base + 4, t); bus_write(base + 8, copy); bus_write(base + 12, 0);
    end
  endtask

  function [31:0] bcd_time(input integer s);   // seconds -> 0HHHMMSS
    integer h, m, x;
    begin
      h = s / 3600; m = (s / 60) % 60; x = s % 60;
      bcd_time = {4'd0, 4'(h / 100), 4'((h / 10) % 10), 4'(h % 10), 4'(m / 10), 4'(m % 10), 4'(x / 10), 4'(x % 10)};
    end
  endfunction
  function integer total_now(input dummy);
    total_now = ((dut.t_h[11:8] * 100 + dut.t_h[7:4] * 10 + dut.t_h[3:0]) * 60
                 + dut.t_m[6:4] * 10 + dut.t_m[3:0]) * 60 + dut.t_s[6:4] * 10 + dut.t_s[3:0];
  endfunction

  reg [31:0] w0, w1, w2, w3;
  integer i, t0, ran, told;
  integer seed = 7;

  // One pass of the Pocket through the record, with g clocks between the words. A word
  // arrives with the strobe after its own. "first_twice" asks for the first address twice
  // and does not repeat the last one.
  task read_record(input first_twice, input integer g1, input integer g2, input integer g3);
    begin
      @(negedge clk) addr = 32'h7000_0000; rd = 1; t0 = total_now(0);   // the count at the first strobe
      @(negedge clk) rd = 0;
      if (first_twice) begin
        @(negedge clk) rd = 1;
        @(negedge clk) rd = 0;
      end
      repeat (g1) @(negedge clk);
      addr = 32'h7000_0004; rd = 1; w0 = rdata;
      @(negedge clk) rd = 0; repeat (g2) @(negedge clk);
      addr = 32'h7000_0008; rd = 1; w1 = rdata;
      @(negedge clk) rd = 0; repeat (g3) @(negedge clk);
      addr = 32'h7000_000C; rd = 1; w2 = rdata;
      @(negedge clk) rd = 0;
      if (!first_twice) begin
        @(negedge clk) rd = 1;
        @(negedge clk) rd = 0;
      end
      @(negedge clk) w3 = rdata;
    end
  endtask
  function integer seconds_of(input [31:0] w);
    seconds_of = ((w[27:24] * 100 + w[23:20] * 10 + w[19:16]) * 60 + w[15:12] * 10 + w[11:8]) * 60
                 + w[7:4] * 10 + w[3:0];
  endfunction

  // seconds of play time that came due, counted beside the module
  integer ticks = 0;
  always @(posedge clk) if (dut.tick && running) ticks = ticks + 1;

  initial begin
    // ---- nothing to show ----
    secs(3);
    check(len == 0, "off: no text");
    mode = 1; secs(1);
    check(len == 0, "clock: no text before the Pocket has told the time");

    // ---- time of day ----
    @(negedge clk) rtc = 24'h235958; rtc_valid = 1; @(negedge clk) rtc_valid = 0;
    repeat (2) @(negedge clk);          // the text follows the count by a clock
    secs(1);
    check(shown(0) == "23:59", "clock 23:59");
    secs(1);
    check(shown(0) == "00:00", "clock rolls over to 00:00");
    @(negedge clk) rtc = 24'h095930; rtc_valid = 1; @(negedge clk) rtc_valid = 0;
    repeat (2) @(negedge clk);          // the text follows the count by a clock
    secs(1);
    check(shown(0) == "09:59", "clock keeps two digits: 09:59");
    secs(30);
    check(shown(0) == "10:00", "clock 10:00");
    @(negedge clk) rtc = 24'h195959; rtc_valid = 1; @(negedge clk) rtc_valid = 0;
    repeat (2) @(negedge clk);          // the text follows the count by a clock
    secs(2);
    check(shown(0) == "20:00", "clock 19:59 -> 20:00");

    // ---- session time ----
    mode = 2; secs(1);
    check(shown(0) == "0:00", "session starts at 0:00");
    running = 1; secs(59);
    check(shown(0) == "0:00", "session 0:00 after 59 s");
    secs(2);
    check(shown(0) == "0:01", "session 0:01 after 61 s");
    running = 0; secs(120);
    check(shown(0) == "0:01", "session stands still while the game does not run");
    running = 1; secs(9 * 60);
    check(shown(0) == "0:10", "session 0:10");
    secs(50 * 60);
    check(shown(0) == "1:00", "session 1:00");
    secs(9 * 3600);
    check(shown(0) == "10:00", "session 10:00");
    secs(90 * 3600);
    check(shown(0) == "99:59", "session stops at 99:59");

    // ---- total time: it ran along from zero, as nothing was loaded ----
    mode = 3; secs(1);
    check(shown(0) == "100:00" && total_now(0) == ticks && ticks > 360000,
          "total counted along with the session: 100:00");
    running = 0; secs(1);

    // ---- the record ----
    load(32'h7000_0000, MAGIC, 32'h0012_3456, ~32'h0012_3456);
    secs(1);
    check(shown(0) == "12:34", "record loaded: 12:34");
    running = 1; secs(5);
    check(total_now(0) == 12*3600 + 34*60 + 56 + 5, "total counts on from the record");
    running = 0;
    read_record(0, 1, 2, 3);
    check(w0 == MAGIC && w1 == 32'h0012_3501 && w2 == ~32'h0012_3501 && w3 == 0,
          "record read back: PLAY, 0012:35:01, its inverse, zero");
    secs(3);
    read_record(1, 3, 0, 1);
    check(w0 == MAGIC && w1 == 32'h0012_3501 && w2 == ~32'h0012_3501 && w3 == 0,
          "the same with the first address asked for twice");
    // the record answers anywhere in its region
    load(32'h7000_0100, MAGIC, 32'h0999_5958, ~32'h0999_5958);
    running = 1; secs(1);
    check(shown(0) == "999:59" && total_now(0) == 999*3600 + 59*60 + 59, "total 999:59:59");
    secs(5);
    check(total_now(0) == 999*3600 + 59*60 + 59, "total stops at 999:59:59");
    running = 0;
    load(32'h7000_0000, MAGIC, 32'h0099_5959, ~32'h0099_5959);
    running = 1; secs(1); running = 0; secs(1);
    check(shown(0) == "100:00", "total carries into the hundreds: 100:00");
    load(32'h7000_0000, MAGIC, 32'h0009_5959, ~32'h0009_5959);
    running = 1; secs(1); running = 0; secs(1);
    check(shown(0) == "10:00", "total carries into the tens: 10:00");

    // files that are not a record
    load(32'h7000_0000, "PLAX", 32'h0012_3456, ~32'h0012_3456); secs(1);
    check(total_now(0) == 0, "wrong first word: total is zero");
    load(32'h7000_0000, MAGIC, 32'h0012_3456, ~32'h0012_3457); secs(1);
    check(total_now(0) == 0, "copy does not match: total is zero");
    load(32'h7000_0000, MAGIC, 32'h1012_3456, ~32'h1012_3456); secs(1);
    check(total_now(0) == 0, "unused bits set: total is zero");
    load(32'h7000_0000, 32'd0, 32'd0, 32'd0); secs(1);
    check(total_now(0) == 0, "empty file: total is zero");
    load(32'h7000_0000, 32'hFFFF_FFFF, 32'hFFFF_FFFF, 32'hFFFF_FFFF); secs(1);
    check(total_now(0) == 0, "file of ones: total is zero");
    // a record at another address is not taken
    load(32'h6000_0000, MAGIC, 32'h0012_3456, ~32'h0012_3456); secs(1);
    check(total_now(0) == 0, "writes to other regions are ignored");

    load(32'h7000_0000, MAGIC, 32'h000A_0000, ~32'h000A_0000); secs(1);
    check(total_now(0) == 0, "a digit above 9: total is zero");
    load(32'h7000_0000, MAGIC, 32'h0000_6000, ~32'h0000_6000); secs(1);
    check(total_now(0) == 0, "60 minutes: total is zero");

    // ---- the two copies agree although seconds pass while the Pocket reads ----
    // The passes fall on every phase of the second, with up to 13 clocks between the
    // words (a pass takes up to 2.7 s), in the order of the bridge model of
    // tests/integration (each word once, the last address twice) and with the first
    // address twice.
    load(32'h7000_0000, MAGIC, 32'h0000_5958, ~32'h0000_5958);
    @(negedge clk) rtc_valid = 1; @(negedge clk) rtc_valid = 0;   // start of a second
    ticks = 0;
    running = 1;
    told = 0;
    for (i = 0; i < 3000; i = i + 1) begin
      ran = {$random(seed)} % 80;               // the pause before this pass, in clocks
      repeat (ran) @(negedge clk);
      read_record(i[0], {$random(seed)} % 14, {$random(seed)} % 14, {$random(seed)} % 14);
      if (w0 != MAGIC || w2 != ~w1 || w3 != 0 || w1[31:28] != 0 || w1[15] || w1[7]) begin
        errors = errors + 1; $display("FAIL: read %0d: %08x %08x %08x %08x", i, w0, w1, w2, w3);
      end
      // after more than two seconds without a read the record tells the time of now,
      // sooner than that it may still tell the time of the pass before
      if (ran >= 2 * HZ + 2 ? seconds_of(w1) != t0 : (seconds_of(w1) < told || seconds_of(w1) > t0)) begin
        errors = errors + 1;
        $display("FAIL: read %0d after %0d clocks tells %0d s, count %0d s, told before %0d s",
                 i, ran, seconds_of(w1), t0, told);
      end
      told = seconds_of(w1);
    end
    running = 0;
    check(ticks > 3000, "3000 passes through the record while it counts: copies agree");
    if (total_now(0) != 59 * 60 + 58 + ticks) $display("      %0d s counted, %0d s passed", total_now(0) - 3598, ticks);
    check(total_now(0) == 59 * 60 + 58 + ticks, "no second lost or counted twice by them");

    // a pass shortly after another tells the time of the first
    secs(3);
    running = 1; secs(7);
    read_record(0, 0, 0, 0);
    check(seconds_of(w1) == t0, "a read after a pause tells the time of now");
    told = t0;
    secs(1);
    read_record(0, 0, 0, 0);
    check(seconds_of(w1) == told && t0 == told + 1, "a read a second later tells the time of the first");
    secs(3);
    read_record(0, 0, 0, 0);
    check(seconds_of(w1) == t0, "three seconds later it tells the time of now again");
    running = 0;

    // a read that never reaches the last word changes nothing
    load(32'h7000_0000, MAGIC, 32'h0000_0000, ~32'h0000_0000);
    @(negedge clk) rtc_valid = 1; @(negedge clk) rtc_valid = 0;
    bus_read(32'h7000_0000, w0);
    running = 1; secs(10); running = 0; secs(1);
    check(total_now(0) == 10, "unfinished read: the count goes on");
    // a file that ends after its first two words leaves the count alone
    bus_write(32'h7000_0000, MAGIC); bus_write(32'h7000_0004, 32'h0123_4567);
    secs(1);
    check(total_now(0) == 10, "unfinished file: the count stays");

    // ---- a run against a plain counter: load, count, pause ----
    for (i = 0; i < 200; i = i + 1) begin
      t0 = {$random(seed)} % (999 * 3600);
      load(32'h7000_0000, MAGIC, bcd_time(t0), ~bcd_time(t0));
      @(negedge clk) rtc_valid = 1; @(negedge clk) rtc_valid = 0;
      ran = {$random(seed)} % 3000;
      running = 1; secs(ran); running = 0;
      if (total_now(0) != t0 + ran) begin
        errors = errors + 1;
        $display("FAIL: %0d s + %0d s gives %0d s", t0, ran, total_now(0));
      end
      bus_read(32'h7000_0004, w0); bus_read(32'h7000_0004, w0); bus_read(32'h7000_000C, w1);
      if (w0 != bcd_time(t0 + ran)) begin
        errors = errors + 1; $display("FAIL: record %08x, expected %08x", w0, bcd_time(t0 + ran));
      end
    end
    check(1, "200 random totals against a plain counter");

    if (errors == 0) $display("PASS"); else $display("FAILED (%0d)", errors);
    $finish;
  end
endmodule
