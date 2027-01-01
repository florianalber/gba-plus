// rumble_pak: what a DS Rumble Pak and a Game Pak with a motor on GPIO 3 see on the slot.
// Both are modelled here from the pins alone: the Rumble Pak takes AD1 at the end of a
// write strobe and moves its weight when it differs from the strobe before; the Game Pak
// latches the address while /CS falls and the data while /WR rises.
`timescale 1ns/1ps

module tb_rumble_pak;
  localparam FLIP  = 2000;       // clocks between two moves (255,685 in the core)
  localparam PHASE = 27;         // as in the core: 268 ns

  reg clk = 0; always #5 clk = ~clk;
  reg enable = 0, motor = 0;
  wire drive, cs_n, wr_n;
  wire [15:0] ad;

  rumble_pak #(.FLIP_CLOCKS(FLIP), .PHASE_CLOCKS(PHASE)) dut(.clk(clk), .enable(enable), .motor(motor),
    .drive(drive), .ad(ad), .cs_n(cs_n), .wr_n(wr_n));

  integer errors = 0;
  task check(input ok, input [8*72-1:0] what);
    begin
      if (!ok) begin errors = errors + 1; $display("FAIL: %0s", what); end
      else $display("ok:   %0s", what);
    end
  endtask

  // ---- the pins as the slot sees them: released while the core does not drive ----
  wire        p_cs_n = drive ? cs_n : 1'b1;
  wire        p_wr_n = drive ? wr_n : 1'b1;
  wire [15:0] p_ad   = drive ? ad : 16'hzzzz;

  // Both devices, looked at once a clock: an edge is a level that differs from the clock before.
  reg        pw_q = 1, pc_q = 1;
  wire       wr_rise = !pw_q && p_wr_n;
  wire       cs_fall = pc_q && !p_cs_n;
  integer    cyc = 0;

  // ---- DS Rumble Pak ----
  reg     pak_ad1 = 0;
  integer moves = 0, last_move = -100000, min_gap = 1000000;

  // ---- Game Pak with GPIO ----
  reg [15:0] gp_addr = 0, gp_data = 0, gp_dir = 0;
  integer    writes = 0, bad_addr = 0, bad_data = 0;
  wire       gp_motor = gp_dir[3] & gp_data[3];

  always @(posedge clk) begin
    pw_q <= p_wr_n; pc_q <= p_cs_n;
    if (cs_fall) gp_addr <= p_ad;
    if (wr_rise) begin
      if (p_ad[1] !== pak_ad1) begin
        moves = moves + 1;
        if (cyc - last_move < min_gap) min_gap = cyc - last_move;
        last_move = cyc;
      end
      pak_ad1 <= p_ad[1];
      writes = writes + 1;
      if (gp_addr == 16'h0062) gp_data <= p_ad;
      else if (gp_addr == 16'h0063) gp_dir <= p_ad;
      else bad_addr = bad_addr + 1;
      if (p_ad[15:4] !== 12'd0 || p_ad[2] !== 1'b0 || p_ad[0] !== 1'b0) bad_data = bad_data + 1;   // only GPIO 3 and AD1
    end
  end

  // ---- the shape of every write ----
  // address and data stand a whole step before and after the edge that takes them;
  // /WR falls and rises inside /CS low; every level lasts a whole step
  integer t_ad = -1000, t_cs = -1000, t_wr = -1000, shape = 0, undriven = 0;
  reg [15:0] ad_q = 0; reg cs_q = 1, wr_q = 1, drive_q = 0;
  always @(posedge clk) begin
    cyc <= cyc + 1;
    ad_q <= ad; cs_q <= cs_n; wr_q <= wr_n; drive_q <= drive;
    if (ad !== ad_q) t_ad <= cyc;
    if (cs_n !== cs_q) begin
      if (cyc - t_ad < PHASE || cyc - t_cs < PHASE || cyc - t_wr < PHASE || !wr_n) shape = shape + 1;
      t_cs <= cyc;
    end
    if (wr_n !== wr_q) begin
      if (cyc - t_ad < PHASE || cyc - t_wr < PHASE || cyc - t_cs < PHASE || cs_n) shape = shape + 1;
      t_wr <= cyc;
    end
    if (ad !== ad_q && cyc - t_cs < PHASE) shape = shape + 1;                 // address held after /CS falls
    if (ad !== ad_q && cyc - t_wr < PHASE) shape = shape + 1;                 // data held after /WR rises
    if (ad !== ad_q && !wr_n) shape = shape + 1;
    // nothing moves while the pins are not the core's, and they are not taken or let go mid-write
    if (!drive && (!cs_n || !wr_n)) undriven = undriven + 1;
    if (drive !== drive_q && (!cs_n || !wr_n || !cs_q || !wr_q)) undriven = undriven + 1;
  end

  task clocks(input integer n); begin repeat (n) @(negedge clk); end endtask
  integer m0, w0, i, seed = 3;

  initial begin
    // ---- a game without rumble: the slot is never touched ----
    enable = 1; clocks(3 * FLIP);
    check(!drive && writes == 0, "no motor: pins never taken, nothing written");
    // ---- a Game Pak game (enable low): the motor line does nothing ----
    enable = 0; motor = 1; clocks(3 * FLIP); motor = 0; clocks(10);
    check(!drive && writes == 0, "not enabled: the motor line does nothing");

    // ---- motor on ----
    enable = 1; clocks(FLIP);
    motor = 1; clocks(12 * PHASE + 8);
    check(drive && writes == 2 && moves == 1 && gp_motor, "motor on: two writes at once, weight moves, GPIO 3 high");
    check(gp_dir == 16'h000A && gp_data == 16'h000A, "direction 0x000A and data 0x000A (GPIO 3 and AD1)");
    clocks(10 * FLIP - (12 * PHASE + 8) - 20);
    check(moves == 10, "ten moves in ten periods");
    clocks(20 + 6 * PHASE);
    if (moves != 11 || min_gap < FLIP - 1 || min_gap > FLIP) $display("      %0d moves, shortest gap %0d clocks", moves, min_gap);
    // the very first write waits one clock for the pins
    check(moves == 11 && min_gap >= FLIP - 1 && min_gap <= FLIP, "one move per period");
    motor = 0; clocks(24 * PHASE + 8);         // the write in progress ends first
    check(!gp_motor && gp_dir[3], "motor off: GPIO 3 low after two writes at most");
    m0 = moves; clocks(5 * FLIP);
    check(moves == m0 && drive, "motor off: no more moves, pins still held");

    // ---- short pulses of the game ----
    min_gap = 1000000;
    clocks(FLIP);
    m0 = moves;
    motor = 1; clocks(1); motor = 0;
    clocks(FLIP / 2);
    check(moves == m0 + 1, "a pulse of one clock moves the weight once");
    for (i = 0; i < 400; i = i + 1) begin
      motor = 1; clocks(1 + {$random(seed)} % 300);
      motor = 0; clocks(1 + {$random(seed)} % 300);
    end
    clocks(2 * FLIP);
    // a move can come one pair of writes late, so two can be that much closer
    check(min_gap >= FLIP - 12 * PHASE - 2, "pulses in quick succession: never faster than one move per period");
    check(!gp_motor && moves > m0 + 20, "after the pulses the motor is off");

    // ---- the motor line changes in the middle of a write ----
    for (i = 0; i < 300; i = i + 1) begin
      motor = {$random(seed)} % 2;
      clocks(1 + {$random(seed)} % (14 * PHASE));
      if ({$random(seed)} % 8 == 0) begin
        clocks(24 * PHASE + 8);
        if (gp_motor !== motor) begin errors = errors + 1; $display("FAIL: motor line %0d, Game Pak %0d", motor, gp_motor); end
      end
    end
    motor = 0; clocks(26 * PHASE);
    check(!gp_motor, "changes during a write are caught up");

    // ---- the game is reset while its motor runs ----
    motor = 1; clocks(3 * FLIP + 100);
    motor = 0; clocks(24 * PHASE + 8);             // core_top drops the line with the reset
    check(!gp_motor && drive, "reset: the motor is switched off");

    // ---- the core lets go of the slot only between writes, and with the motor off ----
    motor = 1; clocks(FLIP + 5 * PHASE);
    check(gp_motor, "motor on again");
    enable = 0;                                    // the motor line stays high
    clocks(40 * PHASE);
    check(!drive && !gp_motor, "enable low: motor switched off, then the pins are released");
    w0 = writes; clocks(2 * FLIP); motor = 0; clocks(10); motor = 1; clocks(FLIP); motor = 0;
    check(writes == w0 && !drive, "and nothing is written any more");

    check(bad_addr == 0 && bad_data == 0, "only 0x0062 and 0x0063 written, only bits 3 and 1 set");
    check(shape == 0, "every level of address, data, /CS and /WR lasts a whole step");
    check(undriven == 0, "pins taken and released only while /CS and /WR are high");
    $display("%0d writes, %0d moves", writes, moves);
    if (errors == 0) $display("PASS"); else $display("FAILED (%0d)", errors);
    $finish;
  end
endmodule
