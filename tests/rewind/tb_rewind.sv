// Rewind regression: sdram_pocket channel 3 + rewind_ctrl against an SDRAM
// model, a save state bus stub that behaves like gba_savestates, and a game
// stub that keeps reading ROM and reading/writing EWRAM while the snapshot's
// EWRAM part is copied in the background.
//
// Checks
//   - SDRAM protocol (in sdram_model)
//   - every captured slot equals the machine state at the moment the core was
//     stopped: non-EWRAM entries as delivered on the bus, EWRAM as it was then,
//     although the game went on writing EWRAM during the copy
//   - rewinding returns the slots newest first with the right content
//   - ROM and EWRAM accesses of the running game still return the right data
// Reports
//   - core stop time per capture, background copy time, worst EWRAM write stall
//
// SPDX-License-Identifier: GPL-3.0-or-later

`timescale 1ns/1ps

// DDR clock forwarder is irrelevant for the functional model
module altddio_out #(
    parameter extend_oe_disable = "", intended_device_family = "", invert_output = "",
    parameter lpm_hint = "", lpm_type = "", oe_reg = "", power_up_high = "", width = 1
) (
    input wire datain_h, datain_l, outclock, aclr, aset, oe, outclocken, sclr, sset,
    output wire dataout
);
    assign dataout = outclock;
endmodule

module tb_rewind;
    // Stub timing: clocks gba_savestates needs to fetch one 64-bit entry
    // (two DWORD reads through gba_memorymux). Measured in the GHDL run of the
    // real core; the default is the slow end.
    parameter int ENTRY_FETCH   = 10;
    parameter int CAPTURES      = 3;
    parameter int EW_WRITE_GAP  = 40;   // idle clocks between game EWRAM accesses
    parameter int ROM_READ_GAP  = 14;   // idle clocks between game ROM reads
    parameter int SEED          = 1;
    parameter int RATE          = 1;     // rewind setting 1..3
    parameter int FRAME_CLOCKS  = 50000; // clocks between frame_end pulses, 0 = display off

    localparam int NON_EWRAM_ENTRIES = (68 + 256 + 8192 + 256 + 24576 + 256) / 2;
    localparam int EWRAM_FIRST_ADDR  = 2 + 68 + 256;
    localparam int EWRAM_DWORDS      = 65536;

    reg clk = 0;
    always #4.967 clk = ~clk;

    integer errors = 0;
    task automatic fail(input string msg);
        begin
            $display("ERROR @%0t: %s", $time, msg);
            errors = errors + 1;
        end
    endtask

    // ---------------- SDRAM + controller ----------------
    wire [12:0] dram_a;
    wire  [1:0] dram_ba;
    wire [15:0] dram_dq;
    wire  [1:0] dram_dqm;
    wire        dram_clk, dram_cke, dram_ras_n, dram_cas_n, dram_we_n;

    reg         reset = 1;
    reg         rd_req = 0;
    reg  [24:0] rd_addr = 0;
    wire [31:0] rd_data, rd_data_second;
    wire        rd_ready;
    reg         ch2_rd = 0, ch2_wr = 0;
    reg  [24:0] ch2_addr = 0;
    reg  [31:0] ch2_din = 0;
    reg   [3:0] ch2_be = 4'hf;
    wire [31:0] ch2_dout;
    wire        ch2_ready;
    wire        ch3_rd, ch3_wr;
    wire [24:0] ch3_addr;
    wire [63:0] ch3_din, ch3_dout;
    wire        ch3_ready;
    wire        sdram_ready;

    sdram_pocket dut_sdram (
        .clk(clk), .clk_sdram(clk), .reset(reset),
        .rd_req(rd_req), .rd_addr(rd_addr), .rd_data(rd_data),
        .rd_data_second(rd_data_second), .rd_ready(rd_ready),
        .wr_req(1'b0), .wr_addr(25'd0), .wr_data(16'd0),
        .ch2_rd(ch2_rd), .ch2_wr(ch2_wr), .ch2_addr(ch2_addr), .ch2_din(ch2_din), .ch2_be(ch2_be),
        .ch2_dout(ch2_dout), .ch2_ready(ch2_ready),
        .ch3_rd(ch3_rd), .ch3_wr(ch3_wr), .ch3_addr(ch3_addr), .ch3_din(ch3_din),
        .ch3_dout(ch3_dout), .ch3_ready(ch3_ready),
        .sdram_ready(sdram_ready), .wr_pending(),
        .dram_a(dram_a), .dram_ba(dram_ba), .dram_dq_pin(dram_dq), .dram_dqm(dram_dqm),
        .dram_clk(dram_clk), .dram_cke(dram_cke),
        .dram_ras_n(dram_ras_n), .dram_cas_n(dram_cas_n), .dram_we_n(dram_we_n)
    );

    sdram_model ram (
        .clk(clk), .a(dram_a), .ba(dram_ba), .dq(dram_dq), .dqm(dram_dqm),
        .ras_n(dram_ras_n), .cas_n(dram_cas_n), .we_n(dram_we_n)
    );

    // ---------------- rewind controller ----------------
    reg         enable = 0, button = 0;
    reg         frame_end = 0;
    integer     frame_cnt = 0;
    always @(posedge clk) begin
        frame_end <= 0;
        if (FRAME_CLOCKS != 0) begin
            frame_cnt <= frame_cnt + 1;
            if (frame_cnt == FRAME_CLOCKS - 1) begin frame_cnt <= 0; frame_end <= 1; end
        end
    end
    wire        rw_save, rw_load, rewind_mode, owner;
    reg         ss_busy = 0, ss_req = 0, ss_rnw = 0;
    reg  [25:0] ss_addr = 0;
    reg  [63:0] ss_din = 0;
    wire        ss_ack;
    wire [63:0] ss_dout;
    reg   [8:0] ew_wr_page = 0;
    reg         ew_wr_req = 0;
    wire        ew_wr_ok, rw_pause, rw_active;
    reg         core_sleep = 0;      // stub of sleep_savestate

    rewind_ctrl #(
        .SLOT_COUNT(6'd4), .CAPTURE_BITS(19), .STEP_BITS(20), .SHOW_BITS(20)
    ) dut (
        .clk(clk), .reset(reset), .rate(enable ? RATE[1:0] : 2'd0), .frame_end(frame_end), .button(button),
        .ctrl_idle(1'b1), .core_paused(1'b0),
        .rw_save(rw_save), .rw_load(rw_load), .rewind_mode(rewind_mode), .owner(owner),
        .ss_busy(ss_busy), .ss_req(ss_req), .ss_rnw(ss_rnw), .ss_addr(ss_addr),
        .ss_din(ss_din), .ss_ack(ss_ack), .ss_dout(ss_dout),
        .ch3_rd(ch3_rd), .ch3_wr(ch3_wr), .ch3_addr(ch3_addr), .ch3_din(ch3_din),
        .ch3_dout(ch3_dout), .ch3_ready(ch3_ready),
        .ew_wr_page(ew_wr_page), .ew_wr_req(ew_wr_req), .ew_wr_ok(ew_wr_ok),
        .pause(rw_pause), .active(rw_active)
    );

    // ---------------- reference state ----------------
    reg [31:0] ew_now  [0:EWRAM_DWORDS-1];            // what the game expects in EWRAM
    reg [31:0] ew_snap [0:3][0:EWRAM_DWORDS-1];       // EWRAM at each capture
    integer    snap_gen [0:3];                        // capture number stored in each slot
    integer    capture_no = 0;
    integer    slot_of_capture;

    function automatic [63:0] entry_data(input integer gen, input [25:0] addr);
        entry_data = {gen[7:0], 6'd0, addr, 8'hA5, ~addr[15:0]} ^ 64'h0123_4567_89AB_CDEF;
    endfunction

    function automatic [31:0] ram_dword(input [24:0] dword);
        ram_dword = {ram.mem[{dword[22:0], 1'b1}], ram.mem[{dword[22:0], 1'b0}]};
    endfunction

    // ---------------- save state bus stub (gba_savestates) ----------------
    integer t_sleep, t_wake, t0;
    integer stop_cycles_max = 0;
    integer n;
    reg [25:0] a;

    task automatic bus_write(input [25:0] addr, input [63:0] data);
        begin
            repeat (ENTRY_FETCH) @(posedge clk);
            ss_addr <= addr; ss_din <= data; ss_req <= 1;
            @(posedge clk);
            ss_req <= 0;
            while (!ss_ack) @(posedge clk);
            @(posedge clk);
        end
    endtask

    task automatic bus_read(input [25:0] addr, output [63:0] data);
        begin
            ss_addr <= addr; ss_req <= 1;
            @(posedge clk);
            ss_req <= 0;
            while (!ss_ack) @(posedge clk);
            data = ss_dout;
            @(posedge clk);
        end
    endtask

    integer i, j;
    reg [63:0] got;

    // save: wait for a CPU jump, stop the core, settle, dump, wake
    always @(posedge clk) if (rw_save && !ss_busy) begin : save_proc
        integer gen;
        ss_busy <= 1;
        repeat (30) @(posedge clk);          // SAVE_WAITJUMP
        core_sleep <= 1;
        repeat (120) @(posedge clk);         // SAVE_WAITSETTLE (game stub finishes its access)
        t_sleep = $time;
        if (!rewind_mode) fail("save without rewind_mode");
        gen = capture_no;
        slot_of_capture = dut.slot;
        snap_gen[dut.slot] = gen;
        for (i = 0; i < EWRAM_DWORDS; i = i + 1) ew_snap[dut.slot][i] = ew_now[i];
        ss_rnw <= 0;
        a = 2;
        for (n = 0; n < NON_EWRAM_ENTRIES; n = n + 1) begin
            if (a == EWRAM_FIRST_ADDR) a = a + EWRAM_DWORDS;
            bus_write(a, entry_data(gen, a));
            a = a + 2;
        end
        bus_write(0, entry_data(gen, 0));    // header last
        core_sleep <= 0;
        ss_busy <= 0;
        t_wake = $time;
        if ((t_wake - t_sleep) > stop_cycles_max) stop_cycles_max = t_wake - t_sleep;
        $display("capture %0d -> slot %0d: core stopped %0.3f ms (%0d entries, %0.1f clocks each)",
                 gen, dut.slot, (t_wake - t_sleep) / 1.0e6, NON_EWRAM_ENTRIES + 1,
                 (t_wake - t_sleep) / 9.934 / (NON_EWRAM_ENTRIES + 1));
        capture_no = capture_no + 1;
    end

    // load: read everything back the way gba_savestates does and compare
    integer loads = 0;
    integer last_loaded_gen = -1;
    always @(posedge clk) if (rw_load && !ss_busy) begin : load_proc
        integer gen, s;
        ss_busy <= 1;
        core_sleep <= 1;
        repeat (110) @(posedge clk);
        s = dut.slot;
        gen = snap_gen[s];
        ss_rnw <= 1;
        bus_read(0, got);
        if (got !== entry_data(gen, 0)) fail("rewind load: header mismatch");
        a = 2;
        for (n = 0; n < NON_EWRAM_ENTRIES + EWRAM_DWORDS / 2; n = n + 1) begin
            bus_read(a, got);
            if (a >= EWRAM_FIRST_ADDR && a < EWRAM_FIRST_ADDR + EWRAM_DWORDS) begin
                j = a - EWRAM_FIRST_ADDR;
                if (got !== {ew_snap[s][j+1], ew_snap[s][j]}) begin
                    if (errors < 20) $display("  EWRAM dword %0d: got %h want %h", j, got, {ew_snap[s][j+1], ew_snap[s][j]});
                    fail("rewind load: EWRAM content differs from the capture");
                end
                // the real FSM writes it back into EWRAM here
                ew_now[j] = got[31:0]; ew_now[j+1] = got[63:32];
                ram.mem[{1'b0, 6'd0, j[15:0], 1'b0}]     = got[15:0];
                ram.mem[{1'b0, 6'd0, j[15:0], 1'b1}]     = got[31:16];
                ram.mem[{1'b0, 6'd0, j[15:0]+16'd1, 1'b0}] = got[47:32];
                ram.mem[{1'b0, 6'd0, j[15:0]+16'd1, 1'b1}] = got[63:48];
            end else if (got !== entry_data(gen, a)) begin
                fail("rewind load: entry mismatch");
            end
            a = a + 2;
        end
        last_loaded_gen = gen;
        loads = loads + 1;
        $display("rewind step %0d: loaded slot %0d (capture %0d)", loads, s, gen);
        core_sleep <= 0;
        ss_busy <= 0;
    end

    // ---------------- game stub ----------------
    // EWRAM accesses go through the same gate the bus FSM in core_top uses.
    integer rng;
    integer stall, stall_max = 0, stalled_writes = 0, ew_writes = 0, ew_reads = 0, rom_reads = 0;
    reg [15:0] ew_idx;
    reg [31:0] ew_data;
    reg  [3:0] ew_be;
    integer    ew_partial = 0;
    reg        ew_inflight = 0;   // ew_now[ew_idx] is newer than the SDRAM content
    wire game_runs = !core_sleep && !rw_pause && sdram_ready && enable;

    initial begin : ewram_proc
        rng = SEED;
        forever begin
            repeat (EW_WRITE_GAP) @(posedge clk);
            while (!game_runs) @(posedge clk);
            // games write in runs: mostly near a moving pointer, sometimes anywhere
            if ($urandom(rng) % 8 == 0) ew_idx = $urandom(rng);
            else                        ew_idx = ew_idx + ($urandom(rng) % 5);
            if ($urandom(rng) % 3 == 0) begin
                ch2_addr <= {1'b0, 1'b1, 7'b0, ew_idx}; ch2_rd <= 1;
                @(posedge clk); ch2_rd <= 0;
                while (!ch2_ready) @(posedge clk);
                if (ch2_dout !== ew_now[ew_idx]) fail("game EWRAM read returned wrong data");
                ew_reads = ew_reads + 1;
            end else begin
                ew_data = $urandom(rng);
                ew_wr_page <= ew_idx[15:7]; ew_wr_req <= 1;
                @(posedge clk);
                stall = 0;
                while (!ew_wr_ok) begin stall = stall + 1; @(posedge clk); end
                ew_wr_req <= 0;
                if (stall > 0) stalled_writes = stalled_writes + 1;
                if (stall > stall_max) stall_max = stall;
                // like the GBA bus: dword, halfword and byte writes
                case ($urandom(rng) % 4)
                    0, 1:    ew_be = 4'b1111;
                    2:       ew_be = ($urandom(rng) % 2) ? 4'b1100 : 4'b0011;
                    default: ew_be = 4'b0001 << ($urandom(rng) % 4);
                endcase
                if (ew_be != 4'b1111) ew_partial = ew_partial + 1;
                ch2_addr <= {1'b0, 1'b1, 7'b0, ew_idx}; ch2_din <= ew_data; ch2_be <= ew_be; ch2_wr <= 1;
                if (ew_be[0]) ew_now[ew_idx][7:0]   = ew_data[7:0];
                if (ew_be[1]) ew_now[ew_idx][15:8]  = ew_data[15:8];
                if (ew_be[2]) ew_now[ew_idx][23:16] = ew_data[23:16];
                if (ew_be[3]) ew_now[ew_idx][31:24] = ew_data[31:24];
                ew_inflight = 1;
                @(posedge clk); ch2_wr <= 0;
                while (!ch2_ready) @(posedge clk);
                @(posedge clk);
                ew_inflight = 0;
                ew_writes = ew_writes + 1;
            end
        end
    end

    reg [24:0] rom_a;
    initial begin : rom_proc
        forever begin
            repeat (ROM_READ_GAP) @(posedge clk);
            while (!game_runs) @(posedge clk);
            rom_a = $urandom & 25'h7FFFFE;
            rd_addr <= rom_a; rd_req <= 1;
            @(posedge clk); rd_req <= 0;
            while (!rd_ready) @(posedge clk);
            @(posedge clk);
            if (rd_data !== {ram.rom_word({rom_a[23:0], 1'b1}), ram.rom_word({rom_a[23:0], 1'b0})} ||
                rd_data_second !== {ram.rom_word({rom_a[23:0], 1'b0} + 25'd3), ram.rom_word({rom_a[23:0], 1'b0} + 25'd2)})
                fail("game ROM read returned wrong data");
            rom_reads = rom_reads + 1;
        end
    end

    // ---------------- slot check after each background copy ----------------
    integer t_copy0;
    integer copy_ms_max_ns = 0;
    integer checked = 0;
    always @(posedge dut.cow_active) t_copy0 = $time;
    always @(negedge dut.cow_active) if (!reset) begin : check_proc
        integer s, gen, base;
        reg [25:0] ca;
        s = slot_of_capture;
        gen = snap_gen[s];
        base = 25'h840000 + s * 25'h20000;
        if (($time - t_wake) > copy_ms_max_ns) copy_ms_max_ns = $time - t_wake;
        $display("capture %0d: background EWRAM copy took %0.3f ms after wake", gen, ($time - t_wake) / 1.0e6);
        // header + non-EWRAM entries
        if ({ram_dword(base + 1), ram_dword(base)} !== entry_data(gen, 0))
            fail("slot: header entry wrong");
        ca = 2;
        for (i = 0; i < NON_EWRAM_ENTRIES; i = i + 1) begin
            if (ca == EWRAM_FIRST_ADDR) ca = ca + EWRAM_DWORDS;
            if ({ram_dword(base + ca + 1), ram_dword(base + ca)} !== entry_data(gen, ca)) begin
                if (errors < 20) $display("  entry addr %0d wrong", ca);
                fail("slot: entry wrong");
            end
            ca = ca + 2;
        end
        // EWRAM as it was when the core stopped
        for (i = 0; i < EWRAM_DWORDS; i = i + 1) begin
            if (ram_dword(base + 326 + i) !== ew_snap[s][i]) begin
                if (errors < 20) $display("  slot EWRAM dword %0d: got %h want %h", i, ram_dword(base + 326 + i), ew_snap[s][i]);
                fail("slot: EWRAM differs from the state at capture time");
            end
        end
        // live EWRAM untouched by the copy
        for (i = 0; i < EWRAM_DWORDS; i = i + 1) begin
            if (ram_dword(25'h800000 + i) !== ew_now[i] && !(ew_inflight && i == ew_idx))
                fail("live EWRAM corrupted by the copy");
        end
        checked = checked + 1;
    end

    // ---------------- sequence ----------------
    integer want;
    initial begin
        for (i = 0; i < EWRAM_DWORDS; i = i + 1) begin
            ew_now[i] = $urandom;
            ram.mem[{1'b0, 6'd0, i[15:0], 1'b0}] = ew_now[i][15:0];
            ram.mem[{1'b0, 6'd0, i[15:0], 1'b1}] = ew_now[i][31:16];
        end
        ew_idx = 0;
        repeat (20) @(posedge clk);
        reset <= 0;
        while (!sdram_ready) @(posedge clk);
        enable <= 1;

        // Press the button while the last capture's EWRAM copy is still
        // running: rewinding has to wait for it and then start with that capture.
        while (capture_no < CAPTURES) @(posedge clk);
        if (!dut.cow_active) fail("expected the background copy to be running");
        button <= 1;
        while (checked < CAPTURES) @(posedge clk);
        if (dut.count != (CAPTURES > 4 ? 4 : CAPTURES)) fail("ring count wrong after captures");

        // expect newest first, one older per step
        want = (CAPTURES > 4 ? 4 : CAPTURES);
        while (loads < want) @(posedge clk);
        if (last_loaded_gen != CAPTURES - want) fail("oldest rewind step is not the oldest capture");
        // keep holding: nothing older is left, no further load may happen
        repeat (1200000) @(posedge clk);
        if (loads != want) fail("rewind stepped past the oldest snapshot");
        if (!rw_pause) fail("core not held while the button is down");
        button <= 0;
        repeat (10) @(posedge clk);
        if (rw_pause || rw_active) fail("rewind did not release the core");
        // the game goes on from the loaded state and capturing resumes
        want = checked + 1;
        while (checked < want) @(posedge clk);
        if (dut.count != 2) fail("ring count wrong after rewind and a new capture");

        $display("game stub: %0d EWRAM writes (%0d byte/halfword, %0d waited for a page, worst %0d clocks = %0.1f us), %0d EWRAM reads, %0d ROM reads",
                 ew_writes, ew_partial, stalled_writes, stall_max, stall_max * 9.934e-3, ew_reads, rom_reads);
        if (ew_partial == 0) fail("no byte/halfword EWRAM writes were exercised");
        $display("worst core stop %0.3f ms, worst background copy %0.3f ms", stop_cycles_max / 1.0e6, copy_ms_max_ns / 1.0e6);
        if (errors + ram.errors == 0) $display("PASS tb_rewind");
        else $display("FAIL tb_rewind: %0d errors, %0d SDRAM protocol errors", errors, ram.errors);
        $finish;
    end

    // rewind order check: each step must be exactly one capture older
    integer prev_gen = -1;
    always @(loads) if (loads > 0) begin
        if (loads == 1) begin
            if (last_loaded_gen != CAPTURES - 1) fail("first rewind step is not the newest capture");
        end else if (last_loaded_gen != prev_gen - 1) fail("rewind step skipped a capture");
        prev_gen = last_loaded_gen;
    end

    initial begin
        #3_000_000_000;
        $display("FAIL tb_rewind: timeout");
        $finish;
    end
endmodule
