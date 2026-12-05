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
//
// Grain lengths: 1.5x 32 ms, 2x 16 ms, 3x 8.7 ms; crossfade 2.7 ms (3x: 1.3 ms).
// Worst-case reader lag (3x) is DELAY + 2*GRAIN + 2*XFADE = 992 < 1024, so
// the fading grain is never overwritten. The ring fits in 2 M10K blocks
// (1024 x 20), the same as the MiSTer turbosound FIFO it replaces.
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

    // Input sample period (clk cycles) and grain length (output samples)
    reg [11:0] in_div;
    wire       short_xf = (speed == 2'd3);   // 3x: 64-sample (1.3 ms) crossfade
    reg [10:0] grain_len;
    always @(*) begin
        case (speed)
            2'd1:    begin in_div = 12'd1398; grain_len = 11'd1536; end // 1.5x, 32 ms
            2'd3:    begin in_div = 12'd699;  grain_len = 11'd416;  end // 3x, 8.7 ms
            default: begin in_div = 12'd1049; grain_len = 11'd768;  end // 2x, 16 ms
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
            out_l   <= in_l;
            out_r   <= in_r;
        end else begin
            case (state)
                S_IDLE: if (out_tick) begin
                    if (!running || grain_pos == grain_len - 11'd1) begin
                        // Start a new grain at the newest audio. Fade out the
                        // old one unless this is the first grain.
                        rd_old    <= rd_new;
                        xf_active <= running;
                        xf_pos    <= '0;
                        rd_new    <= wr_ptr - AW'(DELAY);
                        grain_pos <= '0;
                        running   <= 1'b1;
                    end else begin
                        grain_pos <= grain_pos + 1'b1;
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
