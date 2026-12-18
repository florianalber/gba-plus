//
// frame_blend_psram.sv — previous video frame in the Pocket's second PSRAM
//
// MEASUREMENT PROTOTYPE: built to learn what frame blending costs. It has
// not run on a Pocket.
//
// The raster (video_adapter, clk_vid) shows one dot every 24 clocks of clk.
// For each dot this module reads the word the previous frame left at that
// position and then stores the dot shown before it, so every position holds
// the last frame until the raster has passed it. Both accesses follow a fixed
// schedule counted from the dot tick; the PSRAM is used in its asynchronous
// mode with the address latched by ADV#, as psram.sv does for cram0.
//
//   clock  0      address of the read on DQ, CE# and ADV# low
//          2      ADV# high
//          3      DQ released, OE# low
//          9      data taken (89 ns after ADV# fell), OE# and CE# high
//         10      address of the write on DQ, CE#, ADV# and WE# low
//         12      ADV# high
//         13      data on DQ
//         19      WE# and CE# high (WE# low for 89 ns)
//         20      DQ released
//
// SPDX-License-Identifier: GPL-3.0-or-later
//

`default_nettype none

module frame_blend_psram (
    input  wire        clk,           // clk_sys, 12 x clk_vid from the same PLL

    // from video_adapter (clk_vid domain, stable around each toggle)
    input  wire        tgl,
    input  wire [15:0] addr,
    input  wire        act,
    input  wire [14:0] cur,
    output reg  [14:0] prev = 15'd0,

    output reg  [21:16] cram_a = 6'd0,
    inout  wire [15:0] cram_dq,
    output wire        cram_clk,
    output reg         cram_adv_n = 1'b1,
    output wire        cram_cre,
    output reg         cram_ce0_n = 1'b1,
    output wire        cram_ce1_n,
    output reg         cram_oe_n = 1'b1,
    output reg         cram_we_n = 1'b1,
    output wire        cram_ub_n,
    output wire        cram_lb_n
);

    assign cram_clk   = 1'b0;
    assign cram_cre   = 1'b0;
    assign cram_ce1_n = 1'b1;
    assign cram_ub_n  = 1'b0;
    assign cram_lb_n  = 1'b0;

    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [2:0] tgl_s = 3'd0;
    wire      tick  = tgl_s[2] ^ tgl_s[1];

    reg [4:0]  step   = 5'd31;
    reg [15:0] rd_a   = 16'd0, wr_a = 16'd0;
    reg        rd_act = 1'b0,  wr_act = 1'b0;
    reg [14:0] wr_d   = 15'd0;

    reg [15:0] dq_out = 16'd0;
    reg        dq_oe  = 1'b0;
    assign cram_dq = dq_oe ? dq_out : 16'hzzzz;

    always @(posedge clk) begin
        tgl_s <= {tgl_s[1:0], tgl};

        if (step != 5'd31)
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
            5'd3: begin
                dq_oe     <= 1'b0;
                cram_oe_n <= ~rd_act;
            end
            5'd9: begin
                if (rd_act)
                    prev <= cram_dq[14:0];
                cram_oe_n  <= 1'b1;
                cram_ce0_n <= 1'b1;
            end
            5'd10: if (wr_act) begin
                dq_out     <= wr_a;
                dq_oe      <= 1'b1;
                cram_ce0_n <= 1'b0;
                cram_adv_n <= 1'b0;
                cram_we_n  <= 1'b0;
            end
            5'd12: cram_adv_n <= 1'b1;
            5'd13: dq_out <= {1'b0, wr_d};
            5'd19: begin
                cram_we_n  <= 1'b1;
                cram_ce0_n <= 1'b1;
            end
            5'd20: dq_oe <= 1'b0;
            default: ;
        endcase
    end

endmodule

`default_nettype wire
