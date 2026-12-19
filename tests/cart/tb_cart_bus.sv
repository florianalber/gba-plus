// Game Pak bus master against a behavioural cartridge.
//
// The model checks the bus protocol itself: the address must be stable when a
// chip select falls, nobody may drive AD or the data lines against the
// cartridge, and strobes must be longer than MIN_STROBE clocks.
//
// SPDX-License-Identifier: GPL-3.0-or-later

`timescale 1ns/1ps
`default_nettype none

module tb_cart_bus;
    parameter int ROM_HALFWORDS = 160;  // 10 blocks of 16
    parameter int MIRROR        = 0;    // 1: ROM repeats through the whole window
    parameter int NO_CART       = 0;    // 1: nothing answers
    parameter int STALL         = 0;    // loader takes a halfword only now and then

    localparam int BLOCK_BITS   = 4;
    localparam int EMPTY_BLOCKS = 3;
    localparam int WINDOW_BITS  = 10;
    localparam int MIN_STROBE   = 5;

    reg clk = 0;
    always #5 clk = ~clk;

    reg         enable = 0;
    reg         copy_start = 0;
    wire        copy_busy, copy_done, copy_ok;
    wire        wr_valid;
    reg         wr_ready = 1;
    wire [24:0] wr_addr;
    wire [15:0] wr_data;
    wire [25:0] rom_end;
    wire [127:0] hdr_text;
    reg         req = 0, rnw = 1, sram = 0, burst = 0;
    integer     cs_falls = 0;
    reg  [23:0] addr = 0;
    reg  [15:0] wdata = 0;
    wire        done;
    wire [15:0] rdata;
    wire [15:0] ad_out;
    wire        ad_oe;
    wire [7:0]  ah_out;
    wire        ah_oe;
    wire        cs_n, cs2_n, rd_n, wr_n, pins_on;

    // ---- shared wires with a keeper, as on the undriven Game Pak bus ----
    wire [15:0] cart_ad;
    wire        cart_ad_oe;
    wire [7:0]  cart_ah;
    wire        cart_ah_oe;
    reg  [15:0] ad_keep = 16'hFFFF;
    reg  [7:0]  ah_keep = 8'hFF;
    wire [15:0] ad_bus = ad_oe ? ad_out : cart_ad_oe ? cart_ad : ad_keep;
    wire [7:0]  ah_bus = ah_oe ? ah_out : cart_ah_oe ? cart_ah : ah_keep;
    always @(posedge clk) begin
        ad_keep <= ad_bus;
        ah_keep <= ah_bus;
    end

    cart_bus #(
        .T_GUARD(3), .T_STROBE(6), .T_STROBE_SLOW(9),
        .BLOCK_BITS(BLOCK_BITS), .EMPTY_BLOCKS(EMPTY_BLOCKS),
        .WINDOW_BITS(WINDOW_BITS), .POWER_BITS(4)
    ) dut (
        .clk(clk), .enable(enable),
        .copy_start(copy_start), .copy_busy(copy_busy), .copy_done(copy_done),
        .copy_ok(copy_ok), .wr_valid(wr_valid), .wr_ready(wr_ready),
        .wr_addr(wr_addr), .wr_data(wr_data), .rom_end(rom_end), .hdr_text(hdr_text),
        .req(req), .rnw(rnw), .sram(sram), .burst(burst), .addr(addr), .wdata(wdata),
        .done(done), .rdata(rdata),
        .ad_out(ad_out), .ad_oe(ad_oe), .ad_in(ad_bus),
        .ah_out(ah_out), .ah_oe(ah_oe), .ah_in(ah_bus),
        .cs_n(cs_n), .cs2_n(cs2_n), .rd_n(rd_n), .wr_n(wr_n), .pins_on(pins_on)
    );

    // ---- cartridge model ----
    reg [15:0] rom [0:ROM_HALFWORDS-1];
    reg [7:0]  save [0:65535];
    reg [23:0] rom_ptr = 0;
    reg [15:0] rom_wr_last = 0;         // last halfword written on the ROM bus
    reg [23:0] rom_wr_addr = 0;
    integer    errors = 0;
    integer    strobe_len = 0;
    reg        cs_q = 1, cs2_q = 1, rd_q = 1, wr_q = 1;
    reg [15:0] ad_q = 0;
    reg [7:0]  ah_q = 0;
    reg        ad_oe_q = 0, ah_oe_q = 0;

    // MIRROR needs a power-of-two ROM_HALFWORDS
    wire [23:0] rom_idx = MIRROR ? (rom_ptr & (ROM_HALFWORDS - 1)) : rom_ptr;
    wire rom_drives = !NO_CART && (MIRROR || rom_ptr < ROM_HALFWORDS);

    wire rom_sel  = !NO_CART && !cs_n && !rd_n;
    wire gpio_sel = rom_sel && rom_ptr == 24'h800000;
    assign cart_ad_oe = gpio_sel || (rom_sel && rom_drives);
    assign cart_ad    = gpio_sel ? rom_wr_last : rom[rom_idx];
    assign cart_ah_oe = !NO_CART && !cs2_n && !rd_n;
    assign cart_ah    = save[ad_bus];

    task automatic fail(input string what);
        begin
            $display("ERROR at %0t: %s", $time, what);
            errors = errors + 1;
        end
    endtask

    always @(posedge clk) begin
        cs_q <= cs_n; cs2_q <= cs2_n; rd_q <= rd_n; wr_q <= wr_n;
        ad_q <= ad_bus; ah_q <= ah_bus; ad_oe_q <= ad_oe; ah_oe_q <= ah_oe;

        if (ad_oe && cart_ad_oe) fail("AD contention");
        if (ah_oe && cart_ah_oe) fail("data line contention");
        if (!cs_n && !cs2_n)     fail("both chip selects low");
        if (!rd_n && !wr_n)      fail("both strobes low");
        if (!pins_on && (!cs_n || !cs2_n || !rd_n || !wr_n || ad_oe || ah_oe))
            fail("pins active while off");

        // address latch on /CS falling; it must have been stable and driven
        if (cs_q && !cs_n) begin
            if (!ad_oe_q || !ah_oe_q || ad_q !== ad_bus || ah_q !== ah_bus)
                fail("address not stable at /CS");
            rom_ptr <= {ah_bus, ad_bus};
            cs_falls = cs_falls + 1;
        end
        if (cs2_q && !cs2_n && (!ad_oe_q || ad_q !== ad_bus))
            fail("address not stable at /CS2");
        if (!cs2_n && ad_q !== ad_bus) fail("save address moved during /CS2");

        if (!rd_n || !wr_n) strobe_len <= strobe_len + 1;
        if ((!rd_q && rd_n) || (!wr_q && wr_n)) begin
            if (strobe_len < MIN_STROBE) fail("strobe too short");
            strobe_len <= 0;
        end

        // /RD rising: next halfword
        if (!rd_q && rd_n && !cs_n) rom_ptr <= rom_ptr + 1'b1;
        // /WR rising: take the data
        if (!wr_q && wr_n) begin
            if (!cs_q) begin
                if (!ad_oe_q) fail("ROM-bus write without data");
                rom_wr_last <= ad_q; rom_wr_addr <= rom_ptr;
            end
            if (!cs2_q) begin
                if (!ah_oe_q) fail("save write without data");
                save[ad_q] <= ah_q;
            end
        end
    end

    // ---- ROM loader side ----
    reg [15:0] got [0:(1<<WINDOW_BITS)-1];
    integer    got_count = 0;
    integer    stall_cnt = 0;
    always @(posedge clk) begin
        if (STALL) begin
            stall_cnt <= stall_cnt + 1;
            wr_ready  <= (stall_cnt % 37) == 0;
        end
        if (wr_valid && wr_ready) begin
            if (wr_addr != {got_count[23:0], 1'b0}) fail("copy address out of order");
            got[got_count] = wr_data;
            got_count = got_count + 1;
        end
    end

    task automatic live(input bit t_rnw, input bit t_sram, input [23:0] t_addr,
                        input [15:0] t_wdata, output [15:0] t_rdata);
        begin
            @(posedge clk);
            rnw <= t_rnw; sram <= t_sram; addr <= t_addr; wdata <= t_wdata; req <= 1;
            @(posedge clk);
            while (!done) @(posedge clk);
            req <= 0;
            t_rdata = rdata;
        end
    endtask

    localparam [127:0] HDR_TEXT = "POKEMON EMERBPEE";
    integer i, j, expect_count, data_count;
    reg [15:0] r;
    initial begin
        for (i = 0; i < ROM_HALFWORDS; i = i + 1) rom[i] = 16'hA000 ^ (i * 16'h0123);
        // a run of padding that equals one block's own address must not end the copy
        for (i = 32; i < 64; i = i + 1) rom[i] = 16'h0020;
        rom[16'h59] = 16'h1296;
        // header text 0xA0..0xAF, little-endian halfwords: "POKEMON EMERBPEE"
        for (i = 0; i < 8; i = i + 1)
            rom[16'h50 + i] = {HDR_TEXT[127 - 16*i - 8 -: 8], HDR_TEXT[127 - 16*i -: 8]};
        for (i = 0; i < 65536; i = i + 1) save[i] = i[7:0] ^ 8'h5A;

        repeat (4) @(posedge clk);
        enable <= 1; copy_start <= 1;

        // a host reset in the middle restarts the copy from the beginning
        repeat (300) @(posedge clk);
        enable <= 0;
        repeat (40) @(posedge clk);
        if (copy_busy) fail("copy still busy after disable");
        got_count = 0;
        enable <= 1;

        i = 0;
        while (!copy_done && i < 2000000) begin @(posedge clk); i = i + 1; end
        if (!copy_done) fail("copy did not finish");
        repeat (4) @(posedge clk);

        if (NO_CART) begin
            if (copy_ok) fail("copy_ok without a cartridge");
            if (rom_end != 0) fail("rom_end without a cartridge");
        end else begin
            if (!copy_ok) fail("header byte not recognised");
            if (hdr_text !== HDR_TEXT) begin
                $display("header text %h, expected %h", hdr_text, HDR_TEXT);
                fail("header text");
            end
            expect_count = MIRROR ? (1 << WINDOW_BITS)
                                  : ROM_HALFWORDS + EMPTY_BLOCKS * (1 << BLOCK_BITS);
            data_count = MIRROR ? (1 << WINDOW_BITS) : ROM_HALFWORDS;
            if (got_count != expect_count) begin
                $display("got %0d halfwords, expected %0d", got_count, expect_count);
                fail("copy length");
            end
            if (rom_end != (MIRROR ? (2 << WINDOW_BITS) : ROM_HALFWORDS * 2)) begin
                $display("rom_end %0d", rom_end);
                fail("rom_end");
            end
            for (i = 0; i < data_count; i = i + 1) begin
                j = MIRROR ? (i & (ROM_HALFWORDS - 1)) : i;
                if (got[i] !== rom[j]) begin
                    $display("halfword %0d: %h", i, got[i]);
                    fail("copy data");
                end
            end

            // save bus: read, write, read back
            live(1, 1, 24'h001234, 16'h0, r);
            if (r !== {8'h00, 8'h34 ^ 8'h5A}) fail("save read");
            live(0, 1, 24'h005555, 16'h00AA, r);
            if (save[16'h5555] !== 8'hAA) fail("save write");
            live(1, 1, 24'h005555, 16'h0, r);
            if (r !== 16'h00AA) fail("save read back");

            // ROM bus (EEPROM window): write a halfword, read it back
            live(0, 0, 24'h800000, 16'hBEEF, r);
            if (rom_wr_last !== 16'hBEEF || rom_wr_addr !== 24'h800000) fail("ROM-bus write");
            live(1, 0, 24'h800000, 16'h0, r);
            if (r !== 16'hBEEF) fail("ROM-bus read");

            // EEPROM: one DMA transfer is one chip select. Three bits written
            // and two read in two bursts; /CS falls once per burst.
            cs_falls = 0;
            burst <= 1;
            live(0, 0, 24'hFFFF80, 16'h0001, r);
            live(0, 0, 24'hFFFF81, 16'h0000, r);
            live(0, 0, 24'hFFFF82, 16'h0001, r);
            if (cs_n) fail("/CS rose inside a burst");
            if (cs_falls != 1) fail("burst write relatched the address");
            if (rom_wr_last !== 16'h0001 || rom_wr_addr !== 24'hFFFF80) fail("burst write data");
            repeat (3) @(posedge clk);
            burst <= 0;
            repeat (10) @(posedge clk);
            if (!cs_n) fail("/CS still low after the burst");
            burst <= 1;
            live(1, 0, 24'h000010, 16'h0, r);
            if (r !== rom[16'h0010]) fail("burst read 1");
            live(1, 0, 24'h000011, 16'h0, r);
            if (r !== rom[16'h0011]) fail("burst read 2");
            // a save access inside a burst closes it and is still served
            live(1, 1, 24'h000042, 16'h0, r);
            if (cs_falls != 2) fail("read burst relatched the address");
            burst <= 0;
            repeat (10) @(posedge clk);
            if (!cs_n || !cs2_n) fail("chip select low after mixed burst");

            // A request withdrawn half way (memory mux reset) gets no answer,
            // and the next request gets its own data, not the stale one.
            @(posedge clk);
            rnw <= 1; sram <= 1; addr <= 24'h001111; req <= 1;
            repeat (6) @(posedge clk);
            req <= 0;
            repeat (2) @(posedge clk);
            addr <= 24'h002222; req <= 1;
            i = 0;
            while (!done && i < 200) begin @(posedge clk); i = i + 1; end
            req <= 0;
            if (!done || rdata !== {8'h00, 8'h22 ^ 8'h5A}) begin
                $display("rdata %h after %0d clocks", rdata, i);
                fail("stale answer after a withdrawn request");
            end
            if (i < 30) fail("answer came from the withdrawn request");

            // a live write that starts just before a host reset still completes
            @(posedge clk);
            rnw <= 0; sram <= 1; addr <= 24'h000042; wdata <= 16'h0077; req <= 1;
            @(posedge clk);
            enable <= 0;
            i = 0;
            while (!done && i < 200) begin @(posedge clk); i = i + 1; end
            req <= 0;
            if (!done || save[16'h0042] !== 8'h77) fail("access cut by host reset");
        end

        repeat (20) @(posedge clk);
        if (errors == 0) $display("CART BUS PASS");
        else             $display("CART BUS FAIL: %0d errors", errors);
        $finish;
    end
endmodule

`default_nettype wire
