// picture_dim.sv - makes the picture darker than the Pocket's lowest backlight step.
//
// A core cannot reach the backlight, so this scales the color values. The menu names the light
// that is left (100, 50, 25, 10, 5 %); a display of gamma 2.2 needs the value times
// light^(1/2.2) for that. One factor for all three channels keeps greys grey, which the Pocket's
// Game Boy display modes rely on.
//
// Combinational. The three products go into one DSP block: GBA Plus has no ALMs to spare.
// The same file is used in GBA Plus and GBC Plus.

module picture_dim (
    input  wire [2:0]  level,    // 0 = 100 %, 1 = 50 %, 2 = 25 %, 3 = 10 %, 4 = 5 %, others = 100 %
    input  wire        de,       // 0 = not a pixel (blanking, scaler commands): passed through
    input  wire [23:0] rgb_in,
    output wire [23:0] rgb_out
);

    reg [8:0] factor;            // of 256
    always @(*) begin
        case (de ? level : 3'd0)
            3'd1:    factor = 9'd187;
            3'd2:    factor = 9'd136;
            3'd3:    factor = 9'd90;
            3'd4:    factor = 9'd66;
            default: factor = 9'd256;
        endcase
    end

    (* multstyle = "dsp" *) wire [16:0] r = rgb_in[23:16] * factor;
    (* multstyle = "dsp" *) wire [16:0] g = rgb_in[15:8]  * factor;
    (* multstyle = "dsp" *) wire [16:0] b = rgb_in[7:0]   * factor;

    assign rgb_out = {r[15:8], g[15:8], b[15:8]};

endmodule
