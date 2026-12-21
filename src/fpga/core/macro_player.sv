//
// macro_player.sv — plays a button sequence from a text file (prototype)
//
// The file comes in through the data slot "Macro" (bridge window 0x5xxxxxxx,
// at most 1 KiB) and is kept as plain text in one M10K. Select + X starts the
// sequence, Select + X again, rewind or a core reset stop it. While it runs,
// the macro owns all ten GBA buttons and the real pad is ignored.
//
// File format, one step per line (';' also ends a step):
//   A B L R          the GBA buttons of that name
//   S  E             Start, sElect
//   ^  V  <  >       D-pad up, down, left, right
//   number           frames to wait after the step, up to 4095 (GBA frames,
//                    so the sequence keeps its timing at 0.5x, 2x and 3x)
//   ?number          random wait: number AND a free running LFSR, so ?63
//                    waits 0..63 frames (up to 255; use 2^n-1 for an even
//                    spread)
//   *                hold the buttons for "number" frames instead of tapping
//   # ...            comment up to the end of the line
// Everything else (spaces, '+', ',', CR) is ignored; letters are case-blind.
// A tap holds the buttons for HOLD frames, then releases them for the wait
// plus one frame. A line with only a number just waits that many frames.
//
// Example (Kyogre):
//   ABSE 200   # soft reset, wait for the intro
//   A 120      # skip the intro to the title
//   A 90       # title -> continue menu
//   A 240      # load the save
//   ^ 30       # walk up / talk to Kyogre
//   A 60
//   A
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
// 256 x 32 bit = 1 KiB of text. Byte k of the file sits in word k/4,
// bits 8*(k%4) +: 8 (same normalization as apf_write_ingress).
reg [31:0] text [0:255];
reg  [7:0] len_w = 8'd0;                    // words loaded (0 = no file)
reg        len_full = 1'b0;                 // all 256 words loaded

wire       slot_wr  = bridge_wr && bridge_addr[31:28] == 4'h5;
wire [7:0] slot_w   = bridge_addr[9:2];
wire [31:0] wr_norm = bridge_endian_little ? bridge_wr_data :
                      {bridge_wr_data[7:0], bridge_wr_data[15:8],
                       bridge_wr_data[23:16], bridge_wr_data[31:24]};

always @(posedge clk_74a) begin
    if (slot_wr && bridge_addr[27:10] == 18'd0) begin
        text[slot_w] <= wr_norm;
        // A new file starts at word 0; the length is the highest word + 1.
        if (slot_w == 8'd0) begin
            len_w    <= 8'd1;
            len_full <= 1'b0;
        end else if (slot_w >= len_w) begin
            len_w    <= slot_w + 8'd1;
            len_full <= (slot_w == 8'd255);
        end
    end
end

// The length is static while a macro plays; three flops are enough.
wire [7:0] len_s;
wire       full_s;
synch_3 #(.WIDTH(9)) len_sync (.i({len_full, len_w}), .o({full_s, len_s}), .clk(clk_sys), .rise(), .fall());

// ---------------------------------------------------------------- player
localparam ST_IDLE  = 3'd0,
           ST_READ  = 3'd1,                 // BRAM address set, data next clock
           ST_PARSE = 3'd2,
           ST_PRESS = 3'd3,
           ST_GAP   = 3'd4;

reg  [2:0] st      = ST_IDLE;
reg  [9:0] ptr     = 10'd0;                 // byte position in the file
reg  [9:0] btn     = 10'd0;                 // buttons of the current step
reg [11:0] num     = 12'd0;                 // number of the current step
reg        f_hold  = 1'b0;                  // '*' seen
reg        f_rnd   = 1'b0;                  // '?' seen
reg        f_cmt   = 1'b0;                  // inside a comment
reg        f_last  = 1'b0;                  // end of file reached
reg [11:0] cnt     = 12'd0;                 // frames left in PRESS / GAP
reg  [9:0] out     = 10'd0;
reg        trig_q  = 1'b0;
reg  [7:0] lfsr    = 8'hE1;
reg [31:0] word_q  = 32'd0;

assign active = (st != ST_IDLE);
assign keys   = out;

always @(posedge clk_sys) word_q <= text[ptr[9:2]];

wire [7:0] ch = word_q[{ptr[1:0], 3'b000} +: 8];
// Bit 5 is dropped, which folds lower case onto upper case. The case labels
// below are the characters in this 7-bit form, {ch[7:6], ch[4:0]}.
wire [6:0] uc = {ch[7:6], ch[4:0]};
wire       is_digit = (ch >= "0" && ch <= "9");
wire       at_end   = (!full_s && ptr[9:2] >= len_s) || ch == 8'd0 || (&ptr);
wire       step_end = at_end || ch == 8'h0A || ch == ";";

reg  [9:0] ch_btn;
always @* begin
    case (uc)
    7'h21: ch_btn = 10'b00_0000_0001;   // A
    7'h22: ch_btn = 10'b00_0000_0010;   // B
    7'h25: ch_btn = 10'b00_0000_0100;   // E = Select
    7'h33: ch_btn = 10'b00_0000_1000;   // S = Start
    7'h1E: ch_btn = 10'b00_0001_0000;   // >
    7'h1C: ch_btn = 10'b00_0010_0000;   // <
    7'h3E: ch_btn = 10'b00_0100_0000;   // ^
    7'h36: ch_btn = 10'b00_1000_0000;   // V
    7'h32: ch_btn = 10'b01_0000_0000;   // R
    7'h2C: ch_btn = 10'b10_0000_0000;   // L
    default: ch_btn = 10'd0;
    endcase
end

wire trig_rise = trigger && !trig_q;
wire [11:0] wait_frames = f_rnd ? {4'd0, num[7:0] & lfsr} : num;

always @(posedge clk_sys) begin
    trig_q <= trigger;
    lfsr   <= {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3]};

    if (frame && cnt != 12'd0 && (st == ST_PRESS || st == ST_GAP))
        cnt <= cnt - 12'd1;

    case (st)
    ST_IDLE: begin
        out <= 10'd0;
        if (trig_rise && len_s != 8'd0) begin
            ptr <= 10'd0;
            {btn, num, f_hold, f_rnd, f_cmt, f_last} <= 0;
            st  <= ST_READ;
        end
    end

    ST_READ: st <= ST_PARSE;

    ST_PARSE: begin
        st  <= ST_READ;
        ptr <= ptr + 10'd1;
        if (step_end) begin
            f_cmt  <= 1'b0;
            f_last <= at_end;
            if (btn == 10'd0 && num != 12'd0) begin
                cnt <= wait_frames;             // a line with only a wait
                st  <= ST_GAP;
            end else if (btn != 10'd0) begin
                out <= btn;
                cnt <= f_hold ? (num == 12'd0 ? 12'd1 : num) : HOLD;
                // number now only matters for the gap after a tap
                if (f_hold) num <= 12'd0;
                st  <= ST_PRESS;
            end else if (at_end) begin
                st  <= ST_IDLE;
            end
        end else if (!f_cmt) begin
            if (ch == "#")       f_cmt  <= 1'b1;
            else if (ch == "*")  f_hold <= 1'b1;
            else if (ch == "?")  f_rnd  <= 1'b1;
            else if (is_digit)   num    <= {num[8:0], 3'b000} + {num[10:0], 1'b0} + {8'd0, ch[3:0]};
            else                 btn    <= btn | ch_btn;
        end
    end

    // Buttons down until the frame count runs out.
    ST_PRESS: if (cnt == 12'd0 || (frame && cnt == 12'd1)) begin
        out <= 10'd0;
        cnt <= wait_frames + 12'd1;     // at least one frame released
        st  <= ST_GAP;
    end

    ST_GAP: if (cnt == 12'd0 || (frame && cnt == 12'd1)) begin
        {btn, num, f_hold, f_rnd} <= 0;
        st <= f_last ? ST_IDLE : ST_READ;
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
