//
// rewind_ctrl.sv - Rewind for the GBA core on Analogue Pocket
//
// Keeps a ring of save states in the unused upper SDRAM and steps back through
// them while the rewind button is held.
//
// A plain save state stops the core for 14..19 ms because it moves ~99,000
// DWORDs one at a time, most of them EWRAM. Rewind avoids that in two ways:
//
//   1. EWRAM already lives in SDRAM. It is not copied while the core is
//      stopped. gba_savestates skips it (rewind_mode) and this module copies
//      it afterwards, SDRAM to SDRAM, while the game keeps running.
//      Copy-on-write keeps that copy consistent: EWRAM is split into 512
//      pages, and a game write to a page that is not copied yet waits until
//      that page has been copied first (ew_wr_ok).
//   2. The rest (CPU/IO state, IWRAM, palette, VRAM, OAM) is written through
//      SDRAM channel 3 as 64-bit bursts with a posted acknowledge, so
//      gba_savestates reads the next entry while the previous one is stored.
//
// A slot is addressed with the gba_savestates bus address (header at 0,
// entries from 2), and data is stored as gba_savestates delivers it.
//
// Rewinding loads the slots newest to oldest through the normal
// gba_savestates load path, one step every 2**STEP_BITS clocks. After each
// load the core runs until 2**SHOW_BITS clocks after the request so the picture is redrawn, then
// it is held until the next step or until the button is released.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//

module rewind_ctrl #(
    parameter [6:0] SLOT_BASE_HI  = 7'h42,   // first slot at DWORD 0x840000 (slot = 0x20000 DWORDs)
    parameter [5:0] SLOT_COUNT    = 6'd62,   // 0x840000..0xFFFFFF
    parameter int   CAPTURE_BITS  = 25,      // capture every 3 * 2**CAPTURE_BITS clocks (1.000 s)
    parameter int   STEP_BITS     = 25,      // one rewind step every 2**STEP_BITS clocks (0.33 s), at most CAPTURE_BITS + 1
    parameter int   SHOW_BITS     = 22       // core is released until 2**SHOW_BITS clocks after the load request (42 ms)
) (
    input  wire        clk,
    input  wire        reset,        // core reset: drop all snapshots
    input  wire  [1:0] rate,         // rewind setting: 0 = off, 1 = one snapshot per capture
                                     // period, 2 = two, 3 = four (stepping speeds up alike)
    input  wire        frame_end,    // pulse when the GPU has drawn the last visible line
    input  wire        button,       // rewind button, held = step back
    input  wire        ctrl_idle,    // APF save state controller has nothing running or queued
    input  wire        core_paused,  // core is stopped for another reason

    // gba_savestates
    output reg         rw_save = 0,  // level until ss_busy
    output reg         rw_load = 0,  // level until ss_busy
    output wire        rewind_mode,  // save without EWRAM
    output reg         owner = 0,    // this module serves the save state bus
    input  wire        ss_busy,
    input  wire        ss_req,
    input  wire        ss_rnw,
    input  wire [25:0] ss_addr,
    input  wire [63:0] ss_din,
    output reg         ss_ack = 0,
    output wire [63:0] ss_dout,

    // SDRAM channel 3
    output reg         ch3_rd = 0,
    output reg         ch3_wr = 0,
    output reg  [24:0] ch3_addr,
    output wire [63:0] ch3_din,
    input  wire [63:0] ch3_dout,
    input  wire        ch3_ready,

    // EWRAM copy-on-write gate for the bus FSM
    input  wire  [8:0] ew_wr_page,   // EWRAM DWORD index [15:7] of the write that wants to go out
    input  wire        ew_wr_req,    // such a write is waiting
    output wire        ew_wr_ok,     // it may be issued

    output wire        pause,        // hold the core (between rewind steps)
    output wire        active,       // rewinding: mute audio, ignore pad
    output reg   [2:0] level = 0     // for the icon: snapshots left to step back to, 0 (none) .. 7 (all)
);

    // Slot DWORD offset = gba_savestates address: 0 = header, 2.. = entries in
    // save order, EWRAM starts at 2 + 68 + 256 = 326.
    localparam [16:0] EWRAM_OFFSET  = 17'd326;

    // ---------------------------------------------------------------
    // Ring bookkeeping
    // ---------------------------------------------------------------
    reg [5:0] head  = 0;   // slot the next capture goes to
    reg [5:0] count = 0;   // valid slots ending at head - 1
    reg       discard = 0; // a reset hit while a capture was in flight

    // The newest snapshot is the picture that stands, so one alone leaves
    // nothing to go back to. The steps fit the ring of 62.
    always @(posedge clk)
        level <= count >= 6'd55 ? 3'd7 : count >= 6'd46 ? 3'd6 : count >= 6'd38 ? 3'd5 :
                 count >= 6'd29 ? 3'd4 : count >= 6'd20 ? 3'd3 : count >= 6'd11 ? 3'd2 :
                 count >= 6'd2  ? 3'd1 : 3'd0;

    wire [5:0] head_next = (head == SLOT_COUNT - 6'd1) ? 6'd0 : head + 6'd1;
    wire [5:0] head_prev = (head == 6'd0) ? SLOT_COUNT - 6'd1 : head - 6'd1;

    reg  [5:0] slot = 0;   // slot of the running save, copy or load
    wire [6:0] slot_hi = SLOT_BASE_HI + {1'b0, slot};

    wire [16:0] ss_offset = ss_addr[16:0];

    // ---------------------------------------------------------------
    // Copy-on-write page map: 1 = page already copied for this snapshot
    // ---------------------------------------------------------------
    // 512 bits as 16 words of 32: two MLABs per read port. (One bit per
    // address costs a whole MLAB per 32 bits and came to 340 ALMs.)
    // A page is marked by writing back its word, held in cword since the page
    // was picked, with the page's bit set.
    (* ramstyle = "MLAB, no_rw_check" *) reg [31:0] page_done [0:15];
    wire        page_copied;      // last block of cpage has just been written
    reg  [31:0] cword = 0;        // map word of cpage, read when the page was picked
    wire        map_we = clearing | page_copied;
    wire  [3:0] map_wa = clearing ? clr_cnt[3:0] : cpage[8:5];
    wire [31:0] map_wd = clearing ? 32'd0 : (cword | (32'd1 << cpage[4:0]));
    // Written in the same clock as the event, so the next clock already sees
    // it: a page must read "done" before the copy FSM picks its next page.
    always @(posedge clk) begin
        if (map_we) page_done[map_wa] <= map_wd;
    end

    reg        cow_active = 0;   // a snapshot's EWRAM copy is not finished
    reg  [9:0] seq_page   = 0;   // next page of the background sweep
    wire [31:0] seq_word  = page_done[seq_page[8:5]];
    wire [31:0] wr_word   = page_done[ew_wr_page[8:5]];
    wire       seq_done_q = seq_word[seq_page[4:0]];
    wire       wr_done_q  = wr_word[ew_wr_page[4:0]];

    assign ew_wr_ok = ~cow_active | wr_done_q;

    // ---------------------------------------------------------------
    // State
    // ---------------------------------------------------------------
    localparam [2:0] M_IDLE      = 3'd0,
                     M_SAVE_REQ  = 3'd1,
                     M_SAVE_RUN  = 3'd2,
                     M_SAVE_END  = 3'd3,
                     M_LOAD_REQ  = 3'd4,
                     M_LOAD_RUN  = 3'd5,
                     M_SHOW      = 3'd6,
                     M_HOLD      = 3'd7;
    reg [2:0] m = M_IDLE;

    localparam [1:0] K_IDLE = 2'd0, K_PICK = 2'd1, K_READ = 2'd2, K_WRITE = 2'd3;
    reg [1:0] k = K_IDLE;
    reg       clearing = 0;
    reg [8:0] cpage = 0;
    reg [5:0] cblk  = 0;
    reg       k_issue = 0;        // request for the current K state not sent yet

    // Write data needs no register here: the SDRAM controller latches it with
    // ch3_wr, and both sources are still stable in that clock.
    assign ch3_din = (k == K_WRITE) ? ch3_dout : ss_din;
    assign ss_dout = ch3_dout;

    assign page_copied = (k == K_WRITE) && ch3_ready && (cblk == 6'd63);

    reg        saving    = 0;
    reg        pend      = 0;     // save state bus request waiting for channel 3
    reg        ch3_busy  = 0;
    reg        cleared   = 0;     // page map was cleared for the running save
    reg  [3:0] clr_cnt   = 0;
    reg        prev_busy = 0;

    // One timer: time since the last capture while playing, time since the
    // load request while rewinding.
    reg [CAPTURE_BITS+1:0] cap_cnt  = 0;

    wire enable = (rate != 2'd0);

    // capture period 3 * 2**CAPTURE_BITS clocks, a half or a quarter of it
    wire cap_due =
        (rate == 2'd3) ? ((|cap_cnt[CAPTURE_BITS+1:CAPTURE_BITS]) | (&cap_cnt[CAPTURE_BITS-1:CAPTURE_BITS-2])) :
        (rate == 2'd2) ? (cap_cnt[CAPTURE_BITS+1] | (&cap_cnt[CAPTURE_BITS:CAPTURE_BITS-1])) :
                         (&cap_cnt[CAPTURE_BITS+1:CAPTURE_BITS]);
    // The stop is placed at the start of vblank. A game with the display off
    // draws nothing, so the capture goes ahead when the timer runs out.
    wire cap_go  = cap_due && (frame_end || (&cap_cnt));

    wire step_due =
        (rate == 2'd3) ? (|cap_cnt[STEP_BITS:STEP_BITS-2]) :
        (rate == 2'd2) ? (|cap_cnt[STEP_BITS:STEP_BITS-1]) :
                         cap_cnt[STEP_BITS];

    assign rewind_mode = saving;
    assign pause       = (m == M_HOLD);
    assign active      = (m == M_LOAD_REQ) || (m == M_LOAD_RUN) || (m == M_SHOW) || (m == M_HOLD);

    wire can_start = enable && ctrl_idle && !ss_busy && !cow_active && !owner && !reset;

    always @(posedge clk) begin
        ch3_rd  <= 0;
        ch3_wr  <= 0;
        ss_ack  <= 0;
        prev_busy <= ss_busy;

        if (ch3_ready) ch3_busy <= 0;

        // -----------------------------------------------------------
        // Save state bus service (only while this module owns the bus)
        // -----------------------------------------------------------
        if (owner) begin
            if ((ss_req || pend) && !ch3_busy) begin
                pend     <= 0;
                ch3_busy <= 1;
                ch3_addr <= {1'b0, slot_hi, ss_offset};
                if (ss_rnw) begin
                    ch3_rd <= 1;                 // load: acknowledge when data is back
                end else begin
                    ch3_wr  <= 1;                // save: posted write, the SDRAM
                    ss_ack  <= 1;                // controller latches ss_din with ch3_wr
                end
            end else if (ss_req) begin
                pend <= 1;
            end
            if (ch3_ready && ss_rnw)
                ss_ack <= 1;                     // ch3_dout holds until the next read
        end

        // -----------------------------------------------------------
        // Page map clear at the start of a capture (core is stopped)
        // -----------------------------------------------------------
        if (clearing) begin
            clr_cnt <= clr_cnt + 1'd1;
            if (clr_cnt == 4'd15) begin
                clearing   <= 0;
                cow_active <= 1;   // from here on EWRAM writes wait for their page
            end
        end

        // -----------------------------------------------------------
        // Background EWRAM copy, page by page
        // -----------------------------------------------------------
        case (k)
            K_PICK: begin
                if (ew_wr_req && !wr_done_q) begin
                    cpage   <= ew_wr_page;       // a game write waits for this page
                    cword   <= wr_word;
                    cblk    <= 0;
                    k_issue <= 1;
                    k       <= K_READ;
                end else if (seq_page[9]) begin
                    // all pages copied: the snapshot is complete
                    cow_active <= 0;
                    k          <= K_IDLE;
                    if (!discard) begin
                        head <= head_next;
                        if (count != SLOT_COUNT) count <= count + 1'd1;
                    end
                end else if (seq_done_q) begin
                    seq_page <= seq_page + 1'd1;
                end else begin
                    cpage   <= seq_page[8:0];
                    cword   <= seq_word;
                    cblk    <= 0;
                    k_issue <= 1;
                    k       <= K_READ;
                end
            end

            K_READ: begin
                if (k_issue) begin
                    k_issue  <= 0;
                    ch3_rd   <= 1;
                    ch3_addr <= {1'b0, 1'b1, 7'b0, cpage, cblk, 1'b0};   // EWRAM at DWORD 0x800000
                end else if (ch3_ready) begin
                    ch3_wr   <= 1;
                    ch3_addr <= {1'b0, slot_hi, EWRAM_OFFSET + {1'b0, cpage, cblk, 1'b0}};
                    k        <= K_WRITE;
                end
            end

            K_WRITE: begin
                if (ch3_ready) begin
                    if (cblk == 6'd63) begin
                        k      <= K_PICK;   // page_copied marks the page
                    end else begin
                        cblk    <= cblk + 1'd1;
                        k_issue <= 1;
                        k       <= K_READ;
                    end
                end
            end

            default: ;
        endcase

        // -----------------------------------------------------------
        // Capture timer: runs while the game runs
        // -----------------------------------------------------------
        if (!(&cap_cnt) && !core_paused && m == M_IDLE)
            cap_cnt <= cap_cnt + 1'd1;

        // -----------------------------------------------------------
        // Main sequence
        // -----------------------------------------------------------
        case (m)
            M_IDLE: begin
                if (can_start && button && count != 0) begin
                    // first step of a hold: back to the newest snapshot
                    slot       <= head_prev;
                    owner      <= 1;
                    rw_load    <= 1;
                    cap_cnt    <= 0;
                    m          <= M_LOAD_REQ;
                end else if (can_start && !button && cap_go && !core_paused) begin
                    slot    <= head;
                    owner   <= 1;
                    saving  <= 1;
                    cleared <= 0;
                    discard <= 0;
                    rw_save <= 1;
                    m       <= M_SAVE_REQ;
                end
            end

            // ---- capture ----
            M_SAVE_REQ: begin
                if (ss_busy) begin
                    rw_save <= 0;
                    m       <= M_SAVE_RUN;
                end
            end

            M_SAVE_RUN: begin
                // first bus request: the core is stopped and settled
                if (ss_req && !cleared) begin
                    cleared  <= 1;
                    clearing <= 1;
                    clr_cnt  <= 0;
                end
                if (prev_busy && !ss_busy)
                    m <= M_SAVE_END;
            end

            M_SAVE_END: begin
                // wait for the last posted write, then hand over to the copy
                if (!pend && !ch3_busy && !clearing) begin
                    owner   <= 0;
                    saving  <= 0;
                    cap_cnt <= 0;
                    m       <= M_IDLE;
                    if (cleared) begin
                        seq_page <= 0;
                        k        <= K_PICK;
                    end
                end
            end

            // ---- rewind ----
            M_LOAD_REQ: begin
                if (ss_busy) begin
                    rw_load <= 0;
                    m       <= M_LOAD_RUN;
                end
            end

            M_LOAD_RUN: begin
                cap_cnt <= cap_cnt + 1'd1;
                if (prev_busy && !ss_busy && !ch3_busy) begin
                    owner    <= 0;
                    m        <= M_SHOW;
                end
            end

            M_SHOW: begin
                // let the core redraw the picture: the load takes up to ~20 ms,
                // the rest of the 2**SHOW_BITS clocks since the request it runs
                cap_cnt <= cap_cnt + 1'd1;
                if (cap_cnt[SHOW_BITS])
                    m <= M_HOLD;
            end

            M_HOLD: begin
                if (!step_due) cap_cnt <= cap_cnt + 1'd1;
                if (!button || !enable) begin
                    cap_cnt <= 0;
                    m       <= M_IDLE;
                end else if (step_due && count > 6'd1 && ctrl_idle && !ss_busy) begin
                    // one snapshot further back; the one just shown is dropped
                    head     <= head_prev;
                    count    <= count - 1'd1;
                    slot     <= (head_prev == 6'd0) ? SLOT_COUNT - 6'd1 : head_prev - 6'd1;
                    owner    <= 1;
                    rw_load  <= 1;
                    cap_cnt  <= 0;
                    m        <= M_LOAD_REQ;
                end
            end
        endcase

        // A reset or switching rewind off drops the ring. A save or load that
        // is already running is served to its end so gba_savestates is never
        // left waiting; its snapshot just does not count.
        if (reset || !enable) begin
            count   <= 0;
            discard <= 1;
        end
    end

endmodule
