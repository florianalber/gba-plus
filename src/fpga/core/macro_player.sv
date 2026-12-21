//
// macro_player.sv — plays a button sequence from a file
//
// The file comes in through the data slot "Macro" (bridge window 0x5xxxxxxx,
// at most 1 KiB = 256 steps) and sits in one M10K. Select + X starts the
// sequence, Select + X again, rewind or a core reset stop it. While it runs,
// the macro owns all ten GBA buttons and the real pad is ignored.
//
// File format: one little-endian 32-bit word per step, written by the
// converter page (tools/macro/index.html) from a readable text form.
//   [9:0]   buttons {L, R, down, up, left, right, start, select, B, A}
//   [21:10] frames, 0..4095 (GBA frames, so the sequence keeps its timing at
//           0.5x, 2x and 3x)
//   [22]    hold: buttons stay down for "frames", then one frame released
//   [23]    random: the wait is frames[7:0] AND a free running LFSR
//   [31:24] 0
// A step with buttons taps them for HOLD frames, then waits "frames" plus
// one released frame. A step without buttons only waits. A word of 0 or the
// end of the file ends the sequence.
//

module macro_player #(
    parameter HOLD = 4                      // frames a tapped button stays down
) (
    // file in (clk_74a)
    input  wire        clk_74a,
    input  wire        bridge_wr,
    input  wire        bridge_endian_little,
    input  wire [31:0] bridge_addr,
    input  wire [31:0] bridge_wr_data,

    // player (clk_sys)
    input  wire        clk_sys,
    input  wire        reset,               // core reset: stop
    input  wire        frame,               // one pulse per GBA frame (start of vblank)
    input  wire        trigger,             // Select + X held
    input  wire        abort,               // rewind is stepping back
    output wire        active,
    output wire  [9:0] keys                 // {L, R, down, up, left, right, start, select, B, A}
);

// ---------------------------------------------------------------- file store
reg [23:0] steps [0:255];
reg  [7:0] len_w = 8'd0;                    // words loaded (0 = no file)

wire       slot_wr  = bridge_wr && bridge_addr[31:28] == 4'h5 && bridge_addr[27:10] == 18'd0;
wire [7:0] slot_w   = bridge_addr[9:2];
// The bridge sends the file big-endian unless bridge_endian_little is set.
wire [23:0] wr_step = bridge_endian_little ? bridge_wr_data[23:0] :
                      {bridge_wr_data[15:8], bridge_wr_data[23:16], bridge_wr_data[31:24]};

always @(posedge clk_74a) begin
    if (slot_wr) begin
        steps[slot_w] <= wr_step;
        // A new file starts at word 0; the length is the highest word + 1
        // (a full file of 256 steps wraps to 0 and ends on its last word).
        if (slot_w == 8'd0 || slot_w >= len_w)
            len_w <= slot_w + 8'd1;
    end
end

// The length is static while a macro plays; three flops are enough.
wire [7:0] len_s;
synch_3 #(.WIDTH(8)) len_sync (.i(len_w), .o(len_s), .clk(clk_sys), .rise(), .fall());

// ---------------------------------------------------------------- player
localparam ST_IDLE  = 3'd0,
           ST_READ  = 3'd1,                 // BRAM address set, data next clock
           ST_EXEC  = 3'd2,
           ST_PRESS = 3'd3,
           ST_GAP   = 3'd4;

reg  [2:0] st     = ST_IDLE;
reg  [7:0] ptr    = 8'd0;
reg [11:0] cnt    = 12'd0;                  // frames left in PRESS / GAP
reg [11:0] gap    = 12'd0;                  // frames released after PRESS
reg  [9:0] out    = 10'd0;
reg        trig_q = 1'b0;
reg  [7:0] lfsr   = 8'hE1;
reg [23:0] step_q = 24'd0;

assign active = (st != ST_IDLE);
assign keys   = out;

always @(posedge clk_sys) step_q <= steps[ptr];

wire  [9:0] s_btn  = step_q[9:0];
wire [11:0] s_num  = step_q[21:10];
wire        s_hold = step_q[22];
wire [11:0] s_wait = step_q[23] ? {4'd0, s_num[7:0] & lfsr} : s_num;
wire        s_last = (ptr + 8'd1 == len_s);
wire        frame_end = frame && cnt == 12'd1;

wire trig_rise = trigger && !trig_q;

always @(posedge clk_sys) begin
    trig_q <= trigger;
    lfsr   <= {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3]};

    if (frame && cnt != 12'd0)
        cnt <= cnt - 12'd1;

    case (st)
    ST_IDLE:
        if (trig_rise && len_s != 8'd0) begin
            ptr <= 8'd0;
            st  <= ST_READ;
        end

    ST_READ: st <= ST_EXEC;

    ST_EXEC:
        if (step_q == 24'd0) begin
            st <= ST_IDLE;                  // end mark
        end else if (s_btn == 10'd0) begin
            cnt <= s_wait;                  // a step that only waits
            st  <= ST_GAP;
        end else begin
            out <= s_btn;
            cnt <= s_hold ? (s_num == 12'd0 ? 12'd1 : s_num) : HOLD;
            gap <= s_hold ? 12'd1 : s_wait + 12'd1;
            st  <= ST_PRESS;
        end

    ST_PRESS: if (cnt == 12'd0 || frame_end) begin
        out <= 10'd0;
        cnt <= gap;
        st  <= ST_GAP;
    end

    ST_GAP: if (cnt == 12'd0 || frame_end) begin
        ptr <= ptr + 8'd1;
        st  <= s_last ? ST_IDLE : ST_READ;
    end

    default: st <= ST_IDLE;
    endcase

    // Stop on Select + X again, on rewind and on a core reset.
    if (reset || abort || (trig_rise && st != ST_IDLE)) begin
        st  <= ST_IDLE;
        out <= 10'd0;
    end
end

endmodule
