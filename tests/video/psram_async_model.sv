`timescale 1ns/1ps
// Behavioral model of one die of the Pocket's cellular PSRAM in asynchronous
// mode with a multiplexed, ADV#-latched address (AS1C8M16PL-70).
// Read data is X until 70 ns after ADV# fell and 20 ns after OE# fell, and
// is released 8 ns after OE# rises. A write is checked for WE# low time,
// data setup, address setup to ADV# and bus contention.
module psram_async_model #(
    parameter integer WORDS = 65536
) (
    inout  wire [15:0] dq,
    input  wire        adv_n,
    input  wire        ce_n,
    input  wire        oe_n,
    input  wire        we_n
);
    reg [15:0] mem [0:WORDS - 1];
    integer    i, errors = 0, reads = 0, writes = 0;
    initial for (i = 0; i < WORDS; i = i + 1) mem[i] = 16'h7C1F ^ i[15:0];   // loud stale content

    reg [15:0] a = 0;
    realtime   t_adv_fall = 0, t_oe_fall = 0, t_we_fall = 0, t_dq = 0, t_ce_rise = 0, t_oe_rise = -100;
    reg        driving = 0;
    reg [15:0] q = 16'hxxxx;

    assign dq = (driving && !ce_n && !oe_n && we_n) ? q : 16'hzzzz;

    always @(dq) t_dq = $realtime;

    always @(negedge adv_n) if (!ce_n) t_adv_fall = $realtime;
    always @(negedge ce_n) begin
        if ($realtime - t_ce_rise < 5.0 && $realtime > 100) begin
            $display("%m: CE# high for only %0.1f ns", $realtime - t_ce_rise); errors = errors + 1;
        end
        if (!adv_n) t_adv_fall = $realtime;
    end
    always @(posedge ce_n) t_ce_rise = $realtime;

    always @(posedge adv_n) if (!ce_n) begin
        if ($realtime - t_dq < 5.0 || $realtime - t_adv_fall < 7.0) begin
            $display("%m: address setup to ADV# violated at %0t", $realtime); errors = errors + 1;
        end
        if (^dq === 1'bx) begin
            $display("%m: address is X at %0t", $realtime); errors = errors + 1;
        end
        a = dq;
    end

    // read
    always @(negedge oe_n) if (!ce_n) begin
        t_oe_fall = $realtime;
        if (^dq !== 1'bx) begin   // somebody still drives the bus
            $display("%m: bus still driven when OE# falls at %0t", $realtime); errors = errors + 1;
        end
        driving = 1; q = 16'hxxxx;
        reads = reads + 1;
    end
    always @(posedge oe_n) begin
        t_oe_rise = $realtime;
        #8 driving = 0;
    end
    always @(*) if (driving && !oe_n) begin
        // data becomes valid at the later of the two access times
        q = 16'hxxxx;
    end
    realtime t_valid;
    always @(negedge oe_n) if (!ce_n) begin : rd
        t_valid = (t_adv_fall + 70.0 > $realtime + 20.0) ? t_adv_fall + 70.0 : $realtime + 20.0;
        #(t_valid - $realtime);
        if (!oe_n && !ce_n) q = mem[a];
    end

    // write
    always @(negedge we_n) t_we_fall = $realtime;
    always @(posedge we_n) if (!ce_n) begin
        if ($realtime - t_we_fall < 45.0) begin
            $display("%m: WE# low for only %0.1f ns", $realtime - t_we_fall); errors = errors + 1;
        end
        if ($realtime - t_adv_fall < 70.0) begin
            $display("%m: write shorter than 70 ns from ADV#"); errors = errors + 1;
        end
        if ($realtime - t_dq < 20.0) begin
            $display("%m: write data set up for only %0.1f ns", $realtime - t_dq); errors = errors + 1;
        end
        if (^dq === 1'bx) begin
            $display("%m: write data is X at %0t", $realtime); errors = errors + 1;
        end
        if (driving || $realtime - t_oe_rise < 8.0) begin
            $display("%m: write while the read still drives the bus"); errors = errors + 1;
        end
        mem[a] = dq;
        writes = writes + 1;
    end
    // the FPGA must not drive the address while the PSRAM still holds the bus
    always @(negedge adv_n) if ($realtime - t_oe_rise < 8.0) begin
        $display("%m: address driven %0.1f ns after OE# rose", $realtime - t_oe_rise); errors = errors + 1;
    end
endmodule
