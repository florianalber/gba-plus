// ff_audio_ola.sv - Fast-forward audio at normal pitch (granular overlap-add)
//
// During throttled fast-forward the GBA sound engine runs synchronously at
// 1.5x, 2x or 3x, so its output plays faster and higher. This block keeps
// the pitch by playing the stream in grains at the normal rate and skipping
// the material in between:
//
//   - The input is sampled at speed x 48 kHz into a 1024-entry stereo ring
//     (10 bits per channel: bits [15:6] of the mixer output, whose low 4
//     bits are zero anyway; FF audio is a preview, 10 bits is plenty).
//   - The output is read at 48 kHz. Each grain starts DELAY samples behind
//     the write pointer (the newest audio) and plays GRAIN samples.
//   - At every grain boundary the old grain keeps playing for XFADE samples
//     and is crossfaded linearly into the new one, which hides the jump.
//   - The new grain is not simply taken at the newest audio: a crossfade
//     between two unrelated phases partly cancels, which is heard as a
//     buzz at the grain rate (measured on a Pocket: 18 % level dip every
//     16 ms at 2x). Instead the start is searched over the newest SEARCH
//     samples for the place whose preceding MATCH samples look most like
//     the end of the old grain (WSOLA, sum of absolute differences on
//     every 4th sample, both channels). The search starts LEAD output
//     samples before the grain ends and shares the ring's read port with
//     the output sequencer.
//
// Grain lengths: 1.5x 21 ms, 2x 10.7 ms, 3x 5 ms; crossfade 2.7 ms (3x:
// 1.3 ms); search range 6.7 ms. Worst-case reader lag behind the write
// pointer is LEAD*speed + SEARCH + (speed-1)*(GRAIN+XFADE), at most 992 of
// the 1024 entries (2x), so the fading grain is never overwritten. The ring
// fits in 2 M10K blocks (1024 x 20), the same as the MiSTer turbosound FIFO
// it replaces.
//
// Outside fast-forward (enable = 0) the input passes straight through. The
// ring is written all the time so a grain is available as soon as
// fast-forward starts. Clocked entirely on clk_sys (~100.66 MHz).

`default_nettype none

module ff_audio_ola (
    input  wire               clk,        // clk_sys, 100.663296 MHz
    input  wire               reset,
    input  wire               enable,     // 1 = throttled fast-forward active
    input  wire        [1:0]  speed,      // 1 = 1.5x, 2 = 2x, 3 = 3x (0 = treat as 2x)
    input  wire signed [15:0] in_l,
    input  wire signed [15:0] in_r,
    output reg  signed [15:0] out_l,
    output reg  signed [15:0] out_r
);

    localparam int OUT_DIV   = 2097;   // 100.663296 MHz / 2097 = 48.004 kHz
    localparam int AW        = 10;     // 1024-entry ring
    localparam int DELAY     = 32;     // grain start behind write pointer
    localparam int XFADE_LOG = 7;      // 128-sample crossfade
    localparam int XFADE     = 1 << XFADE_LOG;
    localparam int SEARCH    = 320;    // candidate starts: newest SEARCH samples, step 2
    localparam int MATCH     = 128;    // compared window before the splice, every 4th sample
    localparam int LEAD      = 20;     // search starts LEAD output samples before grain end

    // Input sample period (clk cycles) and grain length (output samples)
    reg [11:0] in_div;
    wire       short_xf = (speed == 2'd3);   // 3x: 64-sample (1.3 ms) crossfade
    reg [10:0] grain_len;
    always @(*) begin
        case (speed)
            2'd1:    begin in_div = 12'd1398; grain_len = 11'd1024; end // 1.5x, 21 ms
            2'd3:    begin in_div = 12'd699;  grain_len = 11'd240;  end // 3x, 5 ms
            default: begin in_div = 12'd1049; grain_len = 11'd512;  end // 2x, 10.7 ms
        endcase
    end

    // ---- Ring buffer (simple dual-port M10K) ----
    reg [19:0] ring [0:(1 << AW) - 1];
    reg [AW-1:0] wr_ptr = '0;
    reg [AW-1:0] rd_addr;
    reg [19:0]   rd_q;

    reg [11:0] in_cnt = '0;
    always @(posedge clk) begin
        if (in_cnt >= in_div - 12'd1) begin
            in_cnt          <= '0;
            ring[wr_ptr]    <= {in_l[15:6], in_r[15:6]};
            wr_ptr          <= wr_ptr + 1'b1;
        end else begin
            in_cnt <= in_cnt + 1'b1;
        end
        rd_q <= ring[rd_addr];
    end

    // ---- Output sequencer: one stereo sample every OUT_DIV clocks ----
    reg [11:0] out_cnt = '0;
    wire       out_tick = (out_cnt == OUT_DIV - 1);
    always @(posedge clk) out_cnt <= out_tick ? 12'd0 : out_cnt + 1'b1;

    typedef enum logic [3:0] { S_IDLE, S_RD_NEW, S_WAIT_NEW, S_RD_OLD, S_WAIT_OLD, S_LOAD_OLD, S_DIFF, S_MUL, S_OUT } state_t;
    state_t state = S_IDLE;

    reg [AW-1:0]        rd_new;            // current grain read pointer
    reg [AW-1:0]        rd_old;            // fading previous grain
    reg [10:0]          grain_pos;
    reg [XFADE_LOG-1:0] xf_pos;
    reg                 xf_active;
    reg                 running;           // a grain is playing
    reg signed [15:0]   new_l, new_r, old_l, old_r;

    // ---- Splice search (runs while the output sequencer is idle) ----
    // Template: the MATCH samples before the old grain's end. Candidate k:
    // the MATCH samples before (newest - k). Six clocks per compared pair;
    // every stage is registered so no path is longer than one adder.
    reg                 s_busy  = 1'b0;
    reg                 s_valid = 1'b0;    // best_ptr holds a finished search
    reg [2:0]           s_step;
    reg                 s_cmp = 1'b0;      // a candidate's sum is complete
    reg [AW-1:0]        s_tmpl0;           // template window start
    reg [AW-1:0]        s_cand0;           // current candidate window start
    reg [4:0]           s_term;            // 0..MATCH/4-1
    reg [8:0]           s_k;               // candidate offset
    reg [19:0]          s_tq, s_cq;        // template / candidate sample
    reg [10:0]          s_al, s_ar;        // |difference| per channel
    reg [16:0]          s_acc, s_best;
    reg [AW-1:0]        best_ptr;
    wire signed [10:0]  s_dl = $signed(s_tq[19:10]) - $signed(s_cq[19:10]);
    wire signed [10:0]  s_dr = $signed(s_tq[9:0])   - $signed(s_cq[9:0]);
    wire [10:0]         grain_left = grain_len - 11'd1 - grain_pos;

    // Crossfade: old + (new - old) * xf_pos / XFADE  (xf_pos = 0..XFADE-1).
    // Pipelined over S_DIFF / S_MUL / S_OUT so each stage is one short path
    // at 100 MHz; there are ~2000 idle clocks between output samples.
    reg signed [16:0] diff_l, diff_r;
    wire [XFADE_LOG-1:0] xf_alpha = short_xf ? {xf_pos[XFADE_LOG-2:0], 1'b0} : xf_pos;
    reg signed [24:0] prod_l, prod_r;
    wire signed [16:0] mix_l = old_l + 17'(prod_l >>> XFADE_LOG);
    wire signed [16:0] mix_r = old_r + 17'(prod_r >>> XFADE_LOG);

    always @(posedge clk) begin
        if (reset) begin
            state   <= S_IDLE;
            running <= 1'b0;
            out_l   <= '0;
            out_r   <= '0;
        end else if (!enable) begin
            state   <= S_IDLE;
            running <= 1'b0;
            s_busy  <= 1'b0;
            s_valid <= 1'b0;
            s_cmp   <= 1'b0;
            out_l   <= in_l;
            out_r   <= in_r;
        end else begin
            // Splice search micro-sequence. It only advances while the output
            // sequencer is idle; an interrupted pair is simply read again.
            if (s_cmp) begin
                s_cmp <= 1'b0;
                if (!s_valid || s_acc < s_best) begin
                    s_best   <= s_acc;
                    best_ptr <= s_cand0 + AW'(MATCH);
                    s_valid  <= 1'b1;
                end
                s_acc   <= '0;
                s_cand0 <= s_cand0 - AW'(2);
                s_k     <= s_k + 9'd2;
                if (s_k == 9'(SEARCH - 2)) s_busy <= 1'b0;
            end
            if (s_busy && !s_cmp) begin
                if (state != S_IDLE || out_tick) begin
                    s_step <= 3'd0;
                end else begin
                    s_step <= (s_step == 3'd5) ? 3'd0 : s_step + 3'd1;
                    case (s_step)
                        3'd0: rd_addr <= s_tmpl0 + {s_term, 2'b00};
                        3'd1: rd_addr <= s_cand0 + {s_term, 2'b00};
                        3'd2: s_tq    <= rd_q;
                        3'd3: s_cq    <= rd_q;
                        3'd4: begin
                            s_al <= s_dl[10] ? -s_dl : s_dl;
                            s_ar <= s_dr[10] ? -s_dr : s_dr;
                        end
                        3'd5: begin
                            s_acc  <= s_acc + s_al + s_ar;
                            s_term <= s_term + 5'd1;
                            if (s_term == 5'(MATCH / 4 - 1)) s_cmp <= 1'b1;
                        end
                        default: ;
                    endcase
                end
            end
            case (state)
                S_IDLE: if (out_tick) begin
                    if (!running || grain_pos == grain_len - 11'd1) begin
                        // Start a new grain at the best match (or at the newest
                        // audio for the first grain). Fade out the
                        // old one unless this is the first grain.
                        rd_old    <= rd_new;
                        xf_active <= running;
                        xf_pos    <= '0;
                        rd_new    <= (running && s_valid) ? best_ptr : wr_ptr - AW'(DELAY);
                        grain_pos <= '0;
                        running   <= 1'b1;
                        s_busy    <= 1'b0;
                        s_valid   <= 1'b0;
                        s_cmp     <= 1'b0;
                    end else begin
                        grain_pos <= grain_pos + 1'b1;
                        if (grain_left == 11'(LEAD)) begin
                            // rd_new + grain_left is where the old grain will
                            // be when the new one starts.
                            s_tmpl0 <= rd_new + AW'(LEAD) - AW'(MATCH);
                            s_cand0 <= wr_ptr - AW'(MATCH);
                            s_k     <= '0;
                            s_term  <= '0;
                            s_acc   <= '0;
                            s_step  <= 3'd0;
                            s_valid <= 1'b0;
                            s_busy  <= 1'b1;
                        end
                    end
                    state <= S_RD_NEW;
                end
                S_RD_NEW:   begin rd_addr <= rd_new; state <= S_WAIT_NEW; end
                S_WAIT_NEW: state <= S_RD_OLD;          // ring output registered
                S_RD_OLD:   begin
                    new_l <= {rd_q[19:10], 6'd0};
                    new_r <= {rd_q[9:0],   6'd0};
                    rd_addr <= rd_old;
                    state   <= S_WAIT_OLD;
                end
                S_WAIT_OLD: state <= S_LOAD_OLD;
                S_LOAD_OLD: begin
                    old_l <= {rd_q[19:10], 6'd0};
                    old_r <= {rd_q[9:0],   6'd0};
                    state <= S_DIFF;
                end
                S_DIFF: begin
                    diff_l <= new_l - old_l;
                    diff_r <= new_r - old_r;
                    state  <= S_MUL;
                end
                S_MUL: begin
                    prod_l <= diff_l * $signed({1'b0, xf_alpha});
                    prod_r <= diff_r * $signed({1'b0, xf_alpha});
                    state  <= S_OUT;
                end
                S_OUT: begin
                    if (xf_active) begin
                        out_l <= mix_l[15:0];
                        out_r <= mix_r[15:0];
                        if (xf_pos == (short_xf ? XFADE_LOG'(XFADE / 2 - 1) : XFADE_LOG'(XFADE - 1)))
                            xf_active <= 1'b0;
                        xf_pos <= xf_pos + 1'b1;
                    end else begin
                        out_l <= new_l;
                        out_r <= new_r;
                    end
                    rd_new <= rd_new + 1'b1;
                    rd_old <= rd_old + 1'b1;
                    state  <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
