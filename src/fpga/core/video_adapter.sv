// video_adapter.sv - GBA framebuffer + raster scan generator for Analogue Pocket
//
// The GBA GPU writes pixels at arbitrary addresses into a 240x160 framebuffer.
// This module stores those writes in BRAM and reads them out in raster scan order
// with proper sync timing for the Pocket's scaler (Aristotle).
//
// Clocking:
//   clk_sys (~100.66 MHz) - GPU framebuffer writes
//   clk_vid (~8.39 MHz)   - Raster scan, video output (= video_rgb_clock)
//
// The raster scan advances on vid_ce pulses (clk_vid/2 = 4.194304 MHz = exact
// GBA dot clock). video_skip gates the scaler to only process vid_ce cycles,
// so it sees exactly 240 active pixels per line.
//
// Timing:  308 dots/line (240 active + 68 blank)
//          228 lines/frame (160 active + 68 blank)
//          Frame rate: 4,194,304 / (308 x 228) = 59.7275 Hz
//
// Phase lock (input lag): the raster scan used to free-run from PLL lock, so
// its phase against the GPU was arbitrary and added 0..1 frame of latency
// (re-randomised after every pause, save state or fast-forward). Now the
// first framebuffer write of each GPU frame (pixel_addr == 0) is compared
// with the raster position. The raster is steered by adding or dropping one
// line of vertical back porch per frame (V_TOTAL 227..229) until line 0 is
// read about LOCK_LINES lines after the GPU starts writing it. Both clocks come
// from the same PLL (clk_sys = 12 x clk_vid), so once locked the phase only
// moves with pacer jitter and the steering stays idle.

module video_adapter (
    input  wire        clk_sys,       // ~100.66 MHz - GPU write domain
    input  wire        clk_vid,       // ~8.39 MHz - video output domain
    input  wire        reset,         // Active high - hold until PLL locked

    // GBA GPU framebuffer write interface (clk_sys domain)
    input  wire [15:0] pixel_addr,    // 0-38399 (linear: row*240 + col)
    input  wire [14:0] pixel_data,    // raw 15-bit GBA color {R[4:0], G[4:0], B[4:0]} as the GPU emits it
    input  wire        pixel_we,
    input  wire        lock_enable,   // clk_sys domain: 1 = steer raster to GPU (off during fast-forward)

    // Pictures the core draws itself (screen_overlay.sv), any clock domain, sampled once per frame:
    // the icon (Fast Forward, rewind, macro, lock), the signature at a game's start and the
    // loading screen for a physical cartridge.
    input  wire [2:0]  ind_state,     // 0 none, 1 2x, 2 3x, 3 0.5x, 4 rewind, 5 macro, 6 blocked
    input  wire [2:0]  rew_level,     // rewind: snapshots left, 0 (none) .. 7 (all)
    input  wire        sign_go,       // a game from a file runs: its rising edge shows the signature
    input  wire        load_on,
    input  wire        load_save,     // the save is being written to the SD card
    input  wire [1:0]  load_err,      // 0 fine, 1 copy failed (red), 2 no cartridge (yellow), 3 backup failed (red)
    input  wire [7:0]  load_progress, // copy progress, 0..255
    input  wire [5:0]  load_mbytes,   // megabytes copied so far
    input  wire [95:0] load_title,    // header 0xA0..0xAB, first character in the top byte

    input  wire [2:0]  brightness,    // clk_vid domain: menu "Picture Brightness" (picture_dim.sv)

    // Text in the top left corner of the game (time of day or play time), any clock domain,
    // sampled once per frame.
    input  wire [2:0]  time_len,      // characters, 0 = none
    input  wire [23:0] time_txt,      // 4 bits each, first in the top bits: 0-9, 10 = ":"
    input  wire        time_blink,    // the colon blinks (time of day)

    // clk_vid domain: which entry of video.json "scaler_modes" the Pocket scales the picture
    // with (menu "Fill Screen"). All entries are 240x160; they differ in
    // the shape the picture is stretched to.
    input  wire [2:0]  scaler_slot,

    // Video output to APF scaler (clk_vid domain)
    output reg  [23:0] video_rgb,
    output reg         video_de,
    output reg         video_vs,
    output reg         video_hs,
    output reg         video_skip
);

    // === Raster Scan Timing Parameters ===
    localparam int unsigned H_ACTIVE = 240;
    localparam int unsigned H_FP     = 10;
    localparam int unsigned H_SYNC   = 20;
    localparam int unsigned H_BP     = 38;
    localparam int unsigned H_TOTAL  = H_ACTIVE + H_FP + H_SYNC + H_BP;

    localparam int unsigned V_ACTIVE = 160;
    localparam int unsigned V_FP     = 5;
    localparam int unsigned V_SYNC   = 5;
    localparam int unsigned V_BP     = 58;
    localparam int unsigned V_TOTAL  = V_ACTIVE + V_FP + V_SYNC + V_BP;

    localparam int unsigned FB_PIXELS = H_ACTIVE * V_ACTIVE;

    // Phase lock target: raster reads line 0 LOCK_LINES lines after the GPU
    // writes pixel 0, i.e. the raster is on line LOCK_LINE when the GPU frame
    // starts. Deadband +/- 1 line, compared on v_count only (no dot counter,
    // to keep the ALM cost minimal), so the lock settles
    // 3..6 lines (~0.2..0.45 ms) behind the GPU, leaving the drawer slack.
    localparam int unsigned LOCK_LINES    = 4;
    localparam int unsigned LOCK_LINE     = V_TOTAL - LOCK_LINES;        // 224
    // Error wrapped to (-V_TOTAL/2, V_TOTAL/2]: raster ahead by 2..114 lines
    // means v_count in [LOCK_LINE + 2, V_TOTAL + 1] or [0, AHEAD_WRAP_MAX].
    localparam int unsigned AHEAD_WRAP_MAX = LOCK_LINE + V_TOTAL / 2 - V_TOTAL;  // 110

    // === Framebuffer (dual-clock BRAM) ===
    // 38,400 x 15-bit raw GBA color.
    // max_depth = 2048 makes Quartus slice the RAM as 2048x5 M10K blocks.
    // Port A (clk_sys): GPU writes at arbitrary addresses
    // Port B (clk_vid): Raster scan reads linearly
    (* max_depth = 2048 *) reg [14:0] framebuffer [0:FB_PIXELS - 1];

    // Port A: GPU write (clk_sys domain)
    always @(posedge clk_sys) begin
        if (pixel_we)
            framebuffer[pixel_addr] <= pixel_data;
    end

    // === GPU frame start marker (clk_sys -> clk_vid toggle CDC) ===
    reg gpu_frame_toggle = 1'b0;
    always @(posedge clk_sys) begin
        if (pixel_we && pixel_addr == 16'd0)
            gpu_frame_toggle <= ~gpu_frame_toggle;
    end

    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [2:0] gpu_frame_sync = 3'b000;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [1:0] lock_en_sync   = 2'b00;
    always @(posedge clk_vid) begin
        gpu_frame_sync <= {gpu_frame_sync[1:0], gpu_frame_toggle};
        lock_en_sync   <= {lock_en_sync[0], lock_enable};
    end
    wire gpu_frame_start = gpu_frame_sync[2] ^ gpu_frame_sync[1];

    // === Video Clock Enable (clk_vid / 2 = GBA dot clock) ===
    reg vid_ce;
    always @(posedge clk_vid) begin
        if (reset)
            vid_ce <= 0;
        else
            vid_ce <= ~vid_ce;
    end

    // === Raster Scan Counters (clk_vid domain, advance on vid_ce) ===
    reg [8:0]  h_count;  // 0 to 307
    reg [7:0]  v_count;  // 0 to 226..228 (V_TOTAL - 1 +/- 1 while steering)

    // Steering request for the current raster frame: 01 = add a line, 10 = drop a line
    reg [1:0]  steer;
    wire [7:0] v_last = steer[0] ? 8'(V_TOTAL) :
                        steer[1] ? 8'(V_TOTAL - 2) : 8'(V_TOTAL - 1);

    // Phase decision at GPU frame start
    wire raster_ahead  = (v_count >= 8'(LOCK_LINE + 2)) || (v_count <= 8'(AHEAD_WRAP_MAX));
    wire raster_behind = (v_count >  8'(AHEAD_WRAP_MAX)) && (v_count <= 8'(LOCK_LINE - 2));

    always @(posedge clk_vid) begin
        if (reset) begin
            h_count <= 0;
            v_count <= 0;
            steer   <= 2'b00;
        end else begin
            if (vid_ce) begin
                if (h_count == H_TOTAL - 1) begin
                    h_count <= 0;
                    if (v_count >= v_last) begin
                        v_count <= 0;
                        steer   <= 2'b00;  // one line per frame at most
                    end else begin
                        v_count <= v_count + 1'b1;
                    end
                end else begin
                    h_count <= h_count + 1'b1;
                end
            end

            // Measure once per GPU frame. The request only moves the frame end
            // (v_last >= 226 lies in the back porch), so active area and sync
            // pulse never change. A request that arrives after line 226 is
            // simply absorbed by the >= compare and re-measured next frame.
            if (gpu_frame_start && lock_en_sync[1] && steer == 2'b00) begin
                if (raster_ahead)
                    steer <= 2'b01;      // raster ahead -> lengthen this frame
                else if (raster_behind)
                    steer <= 2'b10;      // raster behind -> shorten this frame
            end
        end
    end

    // === Active Area & Sync Region Detection ===
    wire active    = (h_count < H_ACTIVE) && (v_count < V_ACTIVE);
    wire hs_region = (h_count >= H_ACTIVE + H_FP) &&
                     (h_count <  H_ACTIVE + H_FP + H_SYNC);
    wire vs_region = (v_count >= V_ACTIVE + V_FP) &&
                     (v_count <  V_ACTIVE + V_FP + V_SYNC);

    // === Port B: Framebuffer Read (clk_vid domain) ===
    wire [15:0] read_addr = v_count * H_ACTIVE + h_count;

    reg [14:0] pixel_read;
    always @(posedge clk_vid) begin
        if (active)
            pixel_read <= framebuffer[read_addr];
    end

    // === Pixel delay (clk_vid domain) ===
    // The color correction that used to sit here was removed to make room
    // for the macro player. Its fixed latency of SHADE_LAT clocks is kept as
    // a plain delay, so sync, overlay and raster lock keep their alignment.
    localparam int unsigned SHADE_LAT = 6;  // even, keeps the vid_ce phase

    reg  [14:0] pixel_pipe [1:SHADE_LAT];
    always @(posedge clk_vid) begin
        pixel_pipe[1] <= pixel_read;
        for (int i = 2; i <= SHADE_LAT; i++)
            pixel_pipe[i] <= pixel_pipe[i - 1];
    end

    wire [14:0] pixel_raw = pixel_pipe[SHADE_LAT];
    wire [17:0] pixel_shaded = {pixel_raw[14:10], pixel_raw[14], pixel_raw[9:5], pixel_raw[9],
                                pixel_raw[4:0], pixel_raw[4]};

    // === Color Expansion: 6-bit -> 8-bit ===
    // Replicate top 2 bits into bottom 2 for full [0..255] range
    wire [7:0] r8 = {pixel_shaded[17:12], pixel_shaded[17:16]};
    wire [7:0] g8 = {pixel_shaded[11:6],  pixel_shaded[11:10]};
    wire [7:0] b8 = {pixel_shaded[5:0],   pixel_shaded[5:4]};

    // === Output Pipeline (2-stage, clk_vid domain) ===

    // Enable and sync are delayed by SHADE_LAT extra clocks so they stay
    // aligned with the color-corrected pixel data.
    reg [SHADE_LAT:0]   active_pipe;
    reg [SHADE_LAT+1:0] hs_pipe;
    reg [SHADE_LAT+1:0] vs_pipe;

    wire active_d1 = active_pipe[SHADE_LAT];

    always @(posedge clk_vid) begin
        if (reset) begin
            active_pipe <= '0;
            hs_pipe     <= '0;
            vs_pipe     <= '0;
        end else begin
            active_pipe <= {active_pipe[SHADE_LAT-1:0], active};
            hs_pipe     <= {hs_pipe[SHADE_LAT:0], hs_region};
            vs_pipe     <= {vs_pipe[SHADE_LAT:0], vs_region};
        end
    end

    // === Overlay (screen_overlay.sv) ===
    // It answers 3 clocks after the pixel it is given, so it gets the active
    // flag 3 clocks before the output stage and lines up with active_d1. It
    // sits behind the color correction, so its colors are exact.
    wire        ovl_px, ovl_dim, ovl_dim2;
    wire [23:0] ovl_rgb;
    screen_overlay #(
        .TITLE_N  ( 12 ),
        .GBA      ( 1 ),
        .CRED_N   ( 25 ),
        .CREDIT   ( "GBA-PLUS BY FLORIAN ALBER" ),
        .W        ( 240 ),       // fixed size: saves the layout logic
        .H        ( 160 ),
        .TEXT     ( 1 ),         // title, megabytes and credit line
        .LEAN     ( 0 ),
        .CLOCK    ( 1 ),         // time of day or play time in the game
        .SIGN     ( 1 ),         // "GBA+"
        .MBYTES   ( 1 )          // the ROM's size is not known before the copy ends
    ) overlay (
        .clk        ( clk_vid ),
        .ce         ( vid_ce ),
        .de         ( active_pipe[SHADE_LAT-3] ),
        .vs         ( vs_pipe[0] & ~vs_pipe[1] ),
        .load_on    ( load_on ),
        .save_phase ( load_save ),
        .load_err   ( load_err ),
        .progress   ( load_progress ),
        .mbytes     ( load_mbytes ),
        .title      ( load_title ),
        .state      ( ind_state ),
        .rew_level  ( rew_level ),
        .sign_go    ( sign_go ),
        .time_len   ( time_len ),
        .time_txt   ( time_txt ),
        .time_blink ( time_blink ),
        .ovl_px     ( ovl_px ),
        .ovl_rgb    ( ovl_rgb ),
        .ovl_dim    ( ovl_dim ),
        .ovl_dim2   ( ovl_dim2 ),
        .ovl_load   ( )              // the loading screen covers every pixel by itself here
    );
    wire [23:0] rgb_shaded = {r8, g8, b8};
    // 3/8 of the picture: shadows, the box of the time text, the bands while rewinding
    wire [23:0] rgb_dim    = {2'b0, rgb_shaded[23:18], 2'b0, rgb_shaded[15:10], 2'b0, rgb_shaded[7:2]}
                           + {3'b0, rgb_shaded[23:19], 3'b0, rgb_shaded[15:11], 3'b0, rgb_shaded[7:3]};
    // 3/4 of the picture: every other line while rewinding
    wire [23:0] rgb_dim2   = rgb_shaded
                           - {2'b0, rgb_shaded[23:18], 2'b0, rgb_shaded[15:10], 2'b0, rgb_shaded[7:2]};

    // === Scaler slot ===
    // Outside the picture the color bits carry a command for the Pocket's scaler: function
    // code 0 in bits 2:0 (set scaler slot), the slot in bits 23:13. It takes effect with the
    // next frame. Slot 0 is all zero, the value this core has always sent.
    wire [23:0] rgb_blank = {8'd0, scaler_slot, 13'd0};

    // === Picture Brightness (picture_dim.sv) ===
    // Last step, so it also covers the icon and the loading screen. It passes the scaler
    // command through unchanged.
    wire [23:0] rgb_full = !active_d1 ? rgb_blank : ovl_px ? ovl_rgb : ovl_dim ? rgb_dim :
                           ovl_dim2 ? rgb_dim2 : rgb_shaded;
    wire [23:0] rgb_out;
    picture_dim dim (
        .level   ( brightness ),
        .de      ( active_d1 ),
        .rgb_in  ( rgb_full ),
        .rgb_out ( rgb_out )
    );

    // Stage 2: output registers with sync edge detection
    always @(posedge clk_vid) begin
        if (reset) begin
            video_rgb  <= 24'd0;
            video_de   <= 1'b0;
            video_hs   <= 1'b0;
            video_vs   <= 1'b0;
            video_skip <= 1'b0;
        end else begin
            video_rgb  <= rgb_out;
            video_de   <= active_d1;
            video_hs   <= hs_pipe[SHADE_LAT] & ~hs_pipe[SHADE_LAT+1];
            video_vs   <= vs_pipe[SHADE_LAT] & ~vs_pipe[SHADE_LAT+1];
            video_skip <= ~vid_ce;
        end
    end

endmodule
