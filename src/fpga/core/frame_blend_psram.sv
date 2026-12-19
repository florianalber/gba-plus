//
// frame_blend_psram.sv — previous video frame in the Pocket's second PSRAM
//
// Frame blending shows every dot as the mean of this frame and the one
// before. The frame before does not fit into block RAM (57 M10K, 56 free),
// so it lives in cram1, which the core does not use otherwise.
//
// The raster (video_adapter, clk_vid) shows one dot every 24 clocks of clk.
// For each dot this module reads the word the previous frame left at that
// position and then stores the dot shown before it, so every position holds
// the last frame until the raster has passed it. Both accesses follow a fixed
// schedule; the PSRAM is used in its asynchronous mode with the address
// latched by ADV#, as psram.sv does for cram0.
//
//   clock  0      address of the read on DQ, CE# and ADV# low
//          2      ADV# high
//          3      DQ released
//          4      OE# low
//          9      data taken (89 ns after ADV# fell), OE# and CE# high
//         11      address of the write on DQ, CE#, ADV# and WE# low
//         13      ADV# high
//         14      data on DQ
//         20      WE# high (low for 89 ns, data set up for 60 ns)
//         21      CE# high
//         22      DQ released
//
// Clock 0 is six clocks after video_adapter changed its outputs, which is the
// middle of the twelve clocks for which all of them hold still. The answer is
// ready eight clocks before video_adapter takes it. clk and clk_vid come from
// the same PLL, so this spacing is fixed.
//
// SPDX-License-Identifier: GPL-3.0-or-later
//

`default_nettype none

module frame_blend_psram (
    input  wire        clk,           // clk_sys, 12 x clk_vid from the same PLL

    // from video_adapter (clk_vid domain)
    input  wire        tgl,           // toggles once per dot
    input  wire [15:0] addr,          // position of the dot that is read now
    input  wire        act,           // that position is on screen and blending is on
    input  wire [14:0] cur,           // color shown at the position before it
    output reg  [14:0] prev,          // previous frame at addr

    output wire [21:16] cram_a,
    inout  wire [15:0] cram_dq,
    output wire        cram_clk,
    output reg         cram_adv_n,
    output wire        cram_cre,
    output reg         cram_ce0_n,
    output wire        cram_ce1_n,
    output reg         cram_oe_n,
    output reg         cram_we_n,
    output wire        cram_ub_n,
    output wire        cram_lb_n
);

    assign cram_a     = 6'd0;
    assign cram_clk   = 1'b0;
    assign cram_cre   = 1'b0;
    assign cram_ce1_n = 1'b1;
    assign cram_ub_n  = 1'b0;
    assign cram_lb_n  = 1'b0;

    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [5:0] tgl_s;
    wire      tick = tgl_s[5] ^ tgl_s[4];

    localparam [4:0] IDLE = 5'd31;

    reg [4:0]  step;
    reg [15:0] rd_a, wr_a;
    reg        rd_act, wr_act;
    reg [14:0] wr_d;

    reg [15:0] dq_out;
    reg        dq_oe;
    assign cram_dq = dq_oe ? dq_out : 16'hzzzz;

    initial begin
        prev       = 15'd0;
        cram_adv_n = 1'b1;
        cram_ce0_n = 1'b1;
        cram_oe_n  = 1'b1;
        cram_we_n  = 1'b1;
        tgl_s      = 6'd0;
        step       = IDLE;
        rd_a       = 16'd0;
        wr_a       = 16'd0;
        rd_act     = 1'b0;
        wr_act     = 1'b0;
        wr_d       = 15'd0;
        dq_out     = 16'd0;
        dq_oe      = 1'b0;
    end

    always @(posedge clk) begin
        tgl_s <= {tgl_s[4:0], tgl};

        if (step != IDLE)
            step <= step + 1'b1;

        if (tick) begin
            // the dot shown until now goes to the position it was read from
            wr_a   <= rd_a;
            wr_act <= rd_act;
            wr_d   <= cur;
            rd_a   <= addr;
            rd_act <= act;
            step   <= 5'd0;
        end

        case (step)
            5'd0: if (rd_act) begin
                dq_out     <= rd_a;
                dq_oe      <= 1'b1;
                cram_ce0_n <= 1'b0;
                cram_adv_n <= 1'b0;
            end
            5'd2:  cram_adv_n <= 1'b1;
            5'd3:  dq_oe <= 1'b0;
            5'd4:  cram_oe_n <= ~rd_act;
            5'd9: begin
                if (rd_act)
                    prev <= cram_dq[14:0];
                cram_oe_n  <= 1'b1;
                cram_ce0_n <= 1'b1;
            end
            5'd11: if (wr_act) begin
                dq_out     <= wr_a;
                dq_oe      <= 1'b1;
                cram_ce0_n <= 1'b0;
                cram_adv_n <= 1'b0;
                cram_we_n  <= 1'b0;
            end
            5'd13: cram_adv_n <= 1'b1;
            5'd14: dq_out <= {1'b0, wr_d};
            5'd20: cram_we_n  <= 1'b1;
            5'd21: cram_ce0_n <= 1'b1;
            5'd22: dq_oe <= 1'b0;
            default: ;
        endcase
    end

endmodule

`default_nettype wire
