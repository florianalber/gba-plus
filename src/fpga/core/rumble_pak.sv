// Rumble for a game that comes from a file, through what sits in the cartridge slot.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Two things in the slot can shake, and both are served without telling them
// apart:
//
//   DS Rumble Pak   a weight that moves once each time data line AD1 changes
//                   between two writes. It looks at nothing but AD1 at the end
//                   of a write strobe. While the game's motor line is high,
//                   AD1 changes every FLIP_CLOCKS clocks (2.54 ms).
//   GBA Game Pak    with a motor on GPIO 3 (Drill Dozer, WarioWare: Twisted!):
//                   GPIO 3 is made an output (0x080000C6) and follows the
//                   game's motor line (0x080000C4).
//
// Every change of the motor line or of AD1 goes out as two ordinary writes to
// the Game Pak's ROM area: direction, then data, both with the current AD1.
// A[23:16] is zero throughout, so nothing here can reach a save chip.
//
// The slot is left alone (drive low, pins released by the caller) until the
// game switches its motor on for the first time: a game without rumble never
// sends anything to a cartridge that happens to sit in the slot. From then on
// the pins stay driven, so the last level written holds.
//
// The approach, the write timing and the 2.54 ms follow the Pocket port this
// core descends from (see NOTICE); the module is written for this core's clock.

`default_nettype none

module rumble_pak #(
    parameter integer FLIP_CLOCKS  = 255_685,   // 2.54 ms at 100.66 MHz
    parameter integer PHASE_CLOCKS = 27         // one step of a write: 268 ns
) (
    input  wire        clk,
    input  wire        enable,       // a file game is loaded and the slot has power
    input  wire        motor,        // the game's motor line

    output wire        drive,        // this module owns the slot's pins
    output reg  [15:0] ad   = 16'd0, // AD[15:0]: address while /CS falls, then data
    output reg         cs_n = 1'b1,
    output reg         wr_n = 1'b1
);

  localparam [15:0] GPIO_DATA = 16'h0062;      // 0x080000C4 / 2
  localparam [15:0] GPIO_DIR  = 16'h0063;      // 0x080000C6 / 2

  // ---- AD1: one change per FLIP_CLOCKS while the motor line is high ----
  // The first change comes at once, so the shortest pulse of the game moves
  // the weight once. The count runs out after the line has dropped, so pulses
  // in quick succession cannot drive the weight faster than it can follow.
  reg [17:0] flip_count = 18'd0;
  reg        ad1 = 1'b0;
  always @(posedge clk) begin
    if (flip_count != 18'd0)
      flip_count <= flip_count - 18'd1;
    else if (motor && enable) begin
      ad1        <= ~ad1;
      flip_count <= 18'(FLIP_CLOCKS - 1);
    end
  end

  // ---- the two writes ----
  // Six steps of PHASE_CLOCKS each:
  //   0 address on AD      1 /CS low: address latched   2 data on AD
  //   3 /WR low            4 /WR high: data latched     5 /CS high
  reg        armed = 1'b0;           // the game has used its motor
  reg        busy = 1'b0;
  reg        second = 1'b0;          // 0 direction, 1 data
  reg [2:0]  step = 3'd0;
  reg [4:0]  phase = 5'd0;
  reg        sent_ad1 = 1'b0, sent_motor = 1'b0;
  wire       phase_end = phase == 5'(PHASE_CLOCKS - 1);

  assign drive = armed;

  // Without "enable" the motor counts as off: the last thing the slot hears
  // before the pins are let go is "motor off".
  wire motor_e = motor && enable;

  always @(posedge clk) begin
    if (motor_e) armed <= 1'b1;

    if (!busy) begin
      cs_n  <= 1'b1;
      wr_n  <= 1'b1;
      phase <= 5'd0;
      step  <= 3'd0;
      if (armed && (sent_ad1 != ad1 || sent_motor != motor_e)) begin
        sent_ad1   <= ad1;
        sent_motor <= motor_e;
        second     <= 1'b0;
        busy       <= 1'b1;
        ad         <= GPIO_DIR;
      end else if (!enable)
        armed <= 1'b0;
    end else begin
      phase <= phase_end ? 5'd0 : phase + 5'd1;
      if (phase_end) begin
        step <= step == 3'd5 ? 3'd0 : step + 3'd1;
        case (step)
          3'd0: cs_n <= 1'b0;
          3'd1: ad   <= second ? {12'd0, sent_motor, 1'b0, sent_ad1, 1'b0}
                               : {12'd0, 1'b1,       1'b0, sent_ad1, 1'b0};
          3'd2: wr_n <= 1'b0;
          3'd3: wr_n <= 1'b1;
          3'd4: cs_n <= 1'b1;
          default: begin
            if (second) busy <= 1'b0;
            else        ad   <= GPIO_DATA;
            second <= 1'b1;
          end
        endcase
      end
    end
  end

endmodule

`default_nettype wire
