// Save import against behavioural save chips: cart_save_import drives
// cart_bus, a chip model answers, a small memory stands in for the save RAM.
//
// CHIP 0  32 KiB SRAM, mirrored through the 64 KiB window
//      1  128 KiB Flash with the bank command (5555=AA, 2AAA=55, 5555=B0,
//         0000=bank); the import must leave it on bank 0
//      2  nothing on the save bus
//      3  EEPROM, 512 bytes (addresses of 6 bits)
//      4  EEPROM, 8 KiB (addresses of 14 bits, the lower 10 count)
//      5  64 KiB RAM in a cartridge whose ROM names a 128 KiB Flash: it
//         keeps every byte written to it, the bank command too. The import
//         must notice, put the bytes back and read it as a RAM.
//
// FILL 0  a save: every byte differs from its neighbours
//      1  empty (all FF)
//      2  EEPROM: the same four blocks over and over
//      3  EEPROM: empty but for the last block
//      4  EEPROM, 8 KiB: blocks 0, 256, 512, 768 alike, a save elsewhere
//      5  RAM (CHIP 5): it already holds the bytes of the bank command
//
// PROTECT 1: "Protect Cartridge Save" is on. Nothing may be sent to the save
// chip: an SRAM is read as ever, a 128 KiB Flash and an EEPROM are left alone
// and reported as blank, so that no file is written.
//
// REFUSE 1: the EEPROM answers with ones where a chip may refuse a request:
// the large one when upper address bits are set, the small one when the bit
// behind its address is 1.
//
// The EEPROM model forgets an unfinished request when /CS rises, keeps a
// finished read request until its 68 bits are out, and counts what must never
// happen: a write command, and for a small chip any 1 behind its request
// ("stray").
//
// SPDX-License-Identifier: GPL-3.0-or-later

`timescale 1ns/1ps
`default_nettype none

module tb_cart_save_import;
    parameter int CHIP   = 0;
    parameter int FILL   = 0;
    parameter int REFUSE = 0;
    parameter int PROTECT = 0;

    localparam bit EE    = (CHIP == 3 || CHIP == 4);
    localparam int ABITS = (CHIP == 3) ? 6 : 14;

    reg clk = 0;
    always #5 clk = ~clk;

    reg         start = 0;
    wire        imp_req, imp_rnw, imp_sram, imp_burst, imp_wr, finished, blank;
    wire [1:0]  size;
    wire [15:0] imp_addr, imp_wr_addr, imp_wr_data;
    wire [7:0]  imp_wdata;
    wire        done;
    wire [15:0] rdata;
    wire [15:0] ad_out;
    wire        ad_oe;
    wire [7:0]  ah_out;
    wire        ah_oe;
    wire        cs_n, cs2_n, rd_n, wr_n;

    wire [7:0]  chip_q;
    wire        chip_oe = (CHIP < 2 || CHIP == 5) && !cs2_n && !rd_n;
    reg         ee_q = 1'b1;
    wire        ee_oe = EE && !cs_n && !rd_n;
    reg  [15:0] ad_keep = 16'hFFFF;
    reg  [7:0]  ah_keep = 8'hFF;
    wire [15:0] ad_bus = ad_oe ? ad_out : ee_oe ? {ad_keep[15:1], ee_q} : ad_keep;
    wire [7:0]  ah_bus = ah_oe ? ah_out : chip_oe ? chip_q : ah_keep;
    always @(posedge clk) begin
        ad_keep <= ad_bus;
        ah_keep <= ah_bus;
    end

    cart_bus #(
        .T_GUARD(3), .T_STROBE(6), .T_STROBE_SLOW(9), .POWER_BITS(4)
    ) bus (
        .clk(clk), .enable(1'b1),
        .copy_start(1'b0), .copy_busy(), .copy_done(), .copy_ok(), .cart_id(),
        .hdr_text(), .wr_valid(), .wr_ready(1'b1), .wr_addr(), .wr_data(),
        .rom_end(),
        .req(imp_req), .rnw(imp_rnw), .sram(imp_sram), .burst(imp_burst),
        .addr(imp_sram ? {8'd0, imp_addr} : 24'hFFFF80),
        .wdata({8'd0, imp_wdata}), .done(done), .rdata(rdata),
        .ad_out(ad_out), .ad_oe(ad_oe), .ad_in(ad_bus),
        .ah_out(ah_out), .ah_oe(ah_oe), .ah_in(ah_bus),
        .cs_n(cs_n), .cs2_n(cs2_n), .rd_n(rd_n), .wr_n(wr_n), .pins_on()
    );

    // ---- save RAM stand-in: busy for a few clocks after each write ----
    reg [15:0] ram [0:65535];
    reg [2:0]  ram_busy = 0;
    integer    ram_writes = 0;
    integer    errors = 0;
    always @(posedge clk) begin
        if (ram_busy != 0) ram_busy <= ram_busy - 1'b1;
        if (imp_wr) begin
            if (ram_busy != 0) begin
                $display("ERROR at %0t: write while the save RAM is busy", $time);
                errors = errors + 1;
            end
            ram[imp_wr_addr] <= imp_wr_data;
            ram_busy   <= 3'd5;
            ram_writes <= ram_writes + 1;
        end
    end

    cart_save_import dut (
        .clk(clk), .start(start), .flash_1m(CHIP == 1 || CHIP == 5), .eeprom(EE),
        .protect(PROTECT != 0),
        .req(imp_req), .rnw(imp_rnw), .sram(imp_sram), .burst(imp_burst),
        .addr(imp_addr), .wdata(imp_wdata),
        .done(done), .rdata(rdata[7:0]),
        .wr(imp_wr), .wr_addr(imp_wr_addr), .wr_data(imp_wr_data),
        .wr_idle(ram_busy == 0), .finished(finished), .size(size), .blank(blank)
    );

    // ---- SRAM / Flash on the save bus ----
    reg [7:0] chip [0:131071];
    reg       bank = 0;
    reg [1:0] seq = 0;          // 1: AA seen, 2: 55 seen, 3: B0 seen
    reg       wr_q = 1, rd_q = 1, cs_q = 1;
    integer   data_writes = 0;
    wire [16:0] chip_addr = (CHIP == 1) ? {bank, ad_bus} : (CHIP == 5) ? {1'b0, ad_bus}
                                        : {2'b00, ad_bus[14:0]};
    assign chip_q = chip[chip_addr];
    reg [7:0] chip_was [0:65535];   // CHIP 5: the RAM before the import
    integer   save_strobes = 0;     // read and write strobes on the save bus

    always @(posedge clk) begin
        wr_q <= wr_n;
        rd_q <= rd_n;
        cs_q <= cs_n;
        if (!cs2_n && ((wr_n && !wr_q) || (rd_n && !rd_q)))
            save_strobes <= save_strobes + 1;
        // a write ends with the rising edge of /WR
        if (!cs2_n && wr_n && !wr_q) begin
            if (CHIP == 5) begin
                chip[chip_addr] <= ah_bus;
                data_writes <= data_writes + 1;
            end else if (CHIP != 1) begin
                data_writes <= data_writes + 1;
            end else if (seq == 0 && ad_bus == 16'h5555 && ah_bus == 8'hAA) seq <= 1;
            else if (seq == 1 && ad_bus == 16'h2AAA && ah_bus == 8'h55)     seq <= 2;
            else if (seq == 2 && ad_bus == 16'h5555 && ah_bus == 8'hB0)     seq <= 3;
            else if (seq == 3 && ad_bus == 16'h0000) begin
                bank <= ah_bus[0];
                seq  <= 0;
            end else begin
                $display("ERROR at %0t: unexpected Flash write %h=%h (step %0d)",
                         $time, ad_bus, ah_bus, seq);
                errors = errors + 1;
                seq <= 0;
            end
        end
    end

    // ---- EEPROM on the ROM bus ----
    reg [7:0]  ee_mem [0:8191];
    integer    ee_nbits = 0;        // bits of the request in this chip select
    reg [16:0] ee_req = 0;
    reg        ee_pending = 0;      // a finished read request waits for its strobes
    reg        ee_refused = 0;
    integer    ee_block = 0;
    integer    ee_out = 0;          // read strobes answered
    integer    ee_requests = 0;
    integer    ee_stray = 0;        // ones behind a small chip's request
    integer    ee_write_cmds = 0;
    integer    ee_bad_addr = 0;
    integer    ee_cut = 0;          // chip select raised inside a request or an answer
    reg [23:0] ee_latched = 0;

    function automatic ee_bit(input integer block, input integer n);
        integer k;
        begin
            k = n - 4;
            ee_bit = (n < 4) ? 1'b0 : ee_mem[block * 8 + k / 8][7 - (k % 8)];
        end
    endfunction

    always @(posedge clk) if (EE) begin
        if (!cs_n && cs_q)
            ee_latched <= {ah_bus, ad_bus};
        if (cs_n && !cs_q) begin
            if (ee_nbits != 0 && ee_nbits < 3 + ABITS) ee_cut <= ee_cut + 1;
            if (ee_pending && ee_out != 0)            ee_cut <= ee_cut + 1;
            ee_nbits <= 0;
        end
        if (!cs_n && !cs_q && ee_latched != 24'hFFFF80 && (!rd_n || !wr_n))
            ee_bad_addr <= ee_bad_addr + 1;

        // a request bit is taken with the rising edge of /WR
        if (!cs_n && wr_n && !wr_q) begin
            ee_nbits <= ee_nbits + 1;
            if (ee_nbits < 3 + ABITS) begin
                ee_req <= {ee_req[15:0], ad_bus[0]};
                if (ee_nbits == 1 && !(ee_req[0] && ad_bus[0]))
                    ee_write_cmds <= ee_write_cmds + 1;      // not "11"
                if (ee_nbits == 2 + ABITS) begin
                    // the bit behind the address ends the request
                    ee_pending <= 1'b1;
                    ee_out     <= 0;
                    ee_requests <= ee_requests + 1;
                    if (ABITS == 6) begin
                        ee_block   <= ee_req[5:0];
                        ee_refused <= (REFUSE != 0) && ad_bus[0];
                    end else begin
                        ee_block   <= ee_req[9:0];
                        ee_refused <= (REFUSE != 0) && (ee_req[13:10] != 4'd0);
                        if (ad_bus[0]) begin
                            $display("ERROR at %0t: request ends with 1", $time);
                            errors = errors + 1;
                        end
                    end
                end
            end else if (ad_bus[0])
                ee_stray <= ee_stray + 1;
        end

        // the answer changes with the falling edge of /RD
        if (!cs_n && !rd_n && rd_q) begin
            if (ee_pending) begin
                ee_q   <= ee_refused ? 1'b1 : ee_bit(ee_block, ee_out);
                ee_out <= ee_out + 1;
                if (ee_out == 67) ee_pending <= 1'b0;
            end else
                ee_q <= 1'b1;
        end
    end

    integer i;
    integer words;
    integer want_size, want_blank, want_requests;
    reg [15:0] expect_word;
    initial begin
        for (i = 0; i < 131072; i = i + 1)
            chip[i] = (FILL == 1) ? 8'hFF : (i * 7 + (i >> 8) * 13 + (i >> 16) * 101 + 3) & 8'hFF;
        for (i = 0; i < 8192; i = i + 1) begin
            case (FILL)
                0:       ee_mem[i] = (i * 7 + (i >> 8) * 13 + (i >> 3) * 29 + 3) & 8'hFF;
                1:       ee_mem[i] = 8'hFF;
                2:       ee_mem[i] = ((i & 31) * 11 + 5) & 8'hFF;
                3:       ee_mem[i] = (i >= (CHIP == 3 ? 504 : 8184)) ? (i & 8'hFF) : 8'hFF;
                default: ee_mem[i] = ((i >> 3) % 256 == 0) ? (i & 7) * 17
                                     : (i * 7 + (i >> 8) * 13 + (i >> 3) * 29 + 3) & 8'hFF;
            endcase
        end
        if (CHIP == 5 && FILL == 5) begin
            chip[16'h5555] = 8'hB0;
            chip[16'h2AAA] = 8'h55;
            chip[16'h0000] = 8'h00;
        end
        for (i = 0; i < 65536; i = i + 1) begin
            ram[i] = 16'hDEAD;
            chip_was[i] = chip[i];
        end

        // what the import should make of each chip
        want_blank = (FILL == 1) || (CHIP == 2);
        case (CHIP)
            0, 2:    want_size = 2;
            1:       want_size = 3;
            3:       want_size = 0;
            // a RAM that holds the command bytes already cannot be told from a
            // Flash: two "banks", and the RAM as it was
            5:       want_size = (FILL == 5) ? 3 : 2;
            // an empty 8 KiB chip does not show its size: 512 bytes, and blank
            default: want_size = (FILL == 1) ? 0 : 1;
        endcase
        if (PROTECT != 0 && CHIP != 0 && CHIP != 2) begin
            want_blank = 1;
            want_size  = 2;
        end
        // requests: pass 0 alone, passes 0 and 1, or all three
        if (CHIP == 3)
            want_requests = (FILL == 0 || FILL == 3) ? 64 : 64 + 1024 + 64;
        else
            want_requests = (FILL == 1) ? 64 + 1024 + 64 : 64 + 1024;

        repeat (40) @(posedge clk);
        start = 1;
        wait (finished);
        repeat (20) @(posedge clk);

        if (PROTECT != 0 && CHIP != 0 && CHIP != 2) begin
            // nothing reached the chip and nothing was imported
            if (save_strobes != 0 || ee_requests != 0 || ee_nbits != 0 || ram_writes != 0 ||
                data_writes != 0 || seq != 0 || size != want_size || !blank) begin
                $display("ERROR: protected chip touched: %0d strobes, %0d requests, %0d words, size %0d, blank %0d",
                         save_strobes, ee_requests, ram_writes, size, blank);
                errors = errors + 1;
            end
            if (errors == 0) $display("SAVE IMPORT PASS (protected, nothing sent)");
            else             $display("SAVE IMPORT FAIL: %0d errors", errors);
            $finish;
        end
        if (CHIP == 5) begin
            // the RAM is as it was, whatever the import made of it
            for (i = 0; i < 65536; i = i + 1)
                if (chip[i] !== chip_was[i]) begin
                    if (errors < 10)
                        $display("ERROR: RAM byte %h is %h, was %h", i, chip[i], chip_was[i]);
                    errors = errors + 1;
                end
            // four bytes of one command and three put back, or three commands
            if (data_writes != ((FILL == 5) ? 12 : 7)) begin
                $display("ERROR: %0d writes reached the RAM", data_writes);
                errors = errors + 1;
            end
        end
        if (size != want_size) begin
            $display("ERROR: size %0d, expected %0d", size, want_size);
            errors = errors + 1;
        end
        if (blank != want_blank) begin
            $display("ERROR: blank %0d, expected %0d", blank, want_blank);
            errors = errors + 1;
        end
        words = (size == 0) ? 256 : (size == 1) ? 4096 : (size == 2) ? 32768 : 65536;
        for (i = 0; i < words; i = i + 1) begin
            if (EE)             expect_word = {ee_mem[2*i + 1], ee_mem[2*i]};
            else if (CHIP == 2) expect_word = ram[0];   // open bus: whatever it is, the same everywhere
            else if (CHIP == 1) expect_word = {chip[2*i + 1], chip[2*i]};
            else if (CHIP == 5) expect_word = {chip_was[(2*i + 1) & 65535],
                                               (i == 32768) ? 8'h01 : chip_was[(2*i) & 65535]};
            else                expect_word = {chip[(2*i + 1) & 32767], chip[(2*i) & 32767]};
            if (ram[i] !== expect_word) begin
                if (errors < 10)
                    $display("ERROR: word %0d is %h, expected %h", i, ram[i], expect_word);
                errors = errors + 1;
            end
        end
        if (!EE && ram_writes != words) begin
            $display("ERROR: %0d words written, %0d expected", ram_writes, words);
            errors = errors + 1;
        end
        if (CHIP != 1 && !(CHIP == 5 && FILL == 5) && !EE && ram[32768] !== 16'hDEAD) begin
            $display("ERROR: import wrote past 64 KiB");
            errors = errors + 1;
        end
        if (CHIP == 1 && (bank !== 1'b0 || seq != 0)) begin
            $display("ERROR: Flash left on bank %0d, command step %0d", bank, seq);
            errors = errors + 1;
        end
        if (CHIP != 1 && CHIP != 5 && data_writes != 0) begin
            $display("ERROR: %0d writes reached the save bus", data_writes);
            errors = errors + 1;
        end
        if (EE) begin
            if (ee_requests != want_requests) begin
                $display("ERROR: %0d read requests, expected %0d", ee_requests, want_requests);
                errors = errors + 1;
            end
            if (ee_write_cmds != 0 || ee_bad_addr != 0 || ee_cut != 0 || ee_pending) begin
                $display("ERROR: EEPROM saw %0d write commands, %0d strobes at a wrong address, %0d cut transfers, pending %0d",
                         ee_write_cmds, ee_bad_addr, ee_cut, ee_pending);
                errors = errors + 1;
            end
            // a small chip with a save never sees a 1 behind its request
            if (CHIP == 3 && want_requests == 64 && ee_stray != 0) begin
                $display("ERROR: %0d stray bits reached a small EEPROM that holds a save", ee_stray);
                errors = errors + 1;
            end
            if (!cs_n) begin
                $display("ERROR: chip select left low");
                errors = errors + 1;
            end
        end else if (ee_requests != 0 || !cs_q) begin
            $display("ERROR: ROM bus used without an EEPROM");
            errors = errors + 1;
        end

        // finished goes with start; a new start runs the import again
        start = 0;
        repeat (4) @(posedge clk);
        if (finished) begin
            $display("ERROR: finished not cleared with start");
            errors = errors + 1;
        end

        if (errors == 0) $display("SAVE IMPORT PASS (size %0d, blank %0d, %0d requests)", size, blank, ee_requests);
        else             $display("SAVE IMPORT FAIL: %0d errors", errors);
        $finish;
    end

    initial begin
        #2_000_000_000;
        $display("SAVE IMPORT FAIL: timeout");
        $finish;
    end
endmodule

`default_nettype wire
