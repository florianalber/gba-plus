// Save import against a behavioural save chip: cart_save_import drives
// cart_bus, the model answers on the save bus, a small memory stands in for
// the save RAM.
//
// FLASH=0: 32 KiB SRAM, mirrored through the 64 KiB window.
// FLASH=1: 128 KiB Flash with the bank command (5555=AA, 2AAA=55, 5555=B0,
//          0000=bank). The import must leave it on bank 0.
//
// SPDX-License-Identifier: GPL-3.0-or-later

`timescale 1ns/1ps
`default_nettype none

module tb_cart_save_import;
    parameter int FLASH = 0;

    reg clk = 0;
    always #5 clk = ~clk;

    reg         start = 0;
    wire        imp_req, imp_rnw, imp_wr, finished;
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
    wire        chip_oe = !cs2_n && !rd_n;
    reg  [15:0] ad_keep = 16'hFFFF;
    reg  [7:0]  ah_keep = 8'hFF;
    wire [15:0] ad_bus = ad_oe ? ad_out : ad_keep;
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
        .game_code(), .wr_valid(), .wr_ready(1'b1), .wr_addr(), .wr_data(),
        .rom_end(),
        .req(imp_req), .rnw(imp_rnw), .sram(1'b1), .addr({8'd0, imp_addr}),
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
        .clk(clk), .start(start), .flash_1m(FLASH != 0),
        .req(imp_req), .rnw(imp_rnw), .addr(imp_addr), .wdata(imp_wdata),
        .done(done), .rdata(rdata[7:0]),
        .wr(imp_wr), .wr_addr(imp_wr_addr), .wr_data(imp_wr_data),
        .wr_idle(ram_busy == 0), .finished(finished)
    );

    // ---- save chip ----
    reg [7:0] chip [0:131071];
    reg       bank = 0;
    reg [1:0] seq = 0;          // 1: AA seen, 2: 55 seen, 3: B0 seen
    reg       wr_q = 1;
    integer   data_writes = 0;
    wire [16:0] chip_addr = FLASH ? {bank, ad_bus} : {2'b00, ad_bus[14:0]};
    assign chip_q = chip[chip_addr];

    always @(posedge clk) begin
        wr_q <= wr_n;
        // a write ends with the rising edge of /WR
        if (!cs2_n && wr_n && !wr_q) begin
            if (!FLASH) begin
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

    integer i;
    integer words;
    reg [15:0] expect_word;
    initial begin
        for (i = 0; i < 131072; i = i + 1)
            chip[i] = (i * 7 + (i >> 8) * 13 + (i >> 16) * 101 + 3) & 8'hFF;
        for (i = 0; i < 65536; i = i + 1)
            ram[i] = 16'hDEAD;
        words = FLASH ? 65536 : 32768;

        repeat (40) @(posedge clk);
        start = 1;
        wait (finished);
        repeat (20) @(posedge clk);

        if (ram_writes != words) begin
            $display("ERROR: %0d words written, %0d expected", ram_writes, words);
            errors = errors + 1;
        end
        for (i = 0; i < words; i = i + 1) begin
            if (FLASH) expect_word = {chip[2*i + 1], chip[2*i]};
            else       expect_word = {chip[(2*i + 1) & 32767], chip[(2*i) & 32767]};
            if (ram[i] !== expect_word) begin
                if (errors < 10)
                    $display("ERROR: word %0d is %h, expected %h", i, ram[i], expect_word);
                errors = errors + 1;
            end
        end
        if (!FLASH && ram[32768] !== 16'hDEAD) begin
            $display("ERROR: SRAM import wrote past 64 KiB");
            errors = errors + 1;
        end
        if (FLASH && (bank !== 1'b0 || seq != 0)) begin
            $display("ERROR: Flash left on bank %0d, command step %0d", bank, seq);
            errors = errors + 1;
        end
        if (!FLASH && data_writes != 0) begin
            $display("ERROR: %0d writes reached the SRAM", data_writes);
            errors = errors + 1;
        end

        // finished stays up; a new start edge runs the import again
        start = 0;
        repeat (4) @(posedge clk);
        if (finished) begin
            $display("ERROR: finished not cleared with start");
            errors = errors + 1;
        end

        if (errors == 0) $display("SAVE IMPORT PASS");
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
