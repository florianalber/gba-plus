// Measurement aid: records every live ROM-bus strobe that reaches the Game
// Pak (EEPROM and GPIO traffic; ROM reads come from the copy) and, on request,
// writes the record into the save RAM so that the next backup puts it into
// the backup file on the SD card. Only built with CART_EEPROM_LOG.
//
// Entry (32 bits, stored high half first as two save-RAM words):
//   [31] write, [30] strobe followed a new address latch, [29] DMA burst,
//   [28:24] clocks since the previous entry / 1024 (saturates at 31),
//   [23:16] A16-A23, [15:0] AD bus (write data or read data).
// Unused entries read back as FFFF FFFF.
module cart_eeprom_log #(
    parameter int AW = 12                // 4096 entries
) (
    input  wire        clk,
    input  wire        arm,              // the game runs: record
    input  wire        ev,
    input  wire        ev_write,
    input  wire        ev_new,
    input  wire        ev_burst,
    input  wire [7:0]  ev_ah,
    input  wire [15:0] ev_data,

    input  wire        dump,             // pulse: write the record out
    output reg         dumping = 1'b0,   // hold the game in reset
    output reg         wr      = 1'b0,
    output reg  [15:0] wr_addr = 16'd0,
    output reg  [15:0] wr_data = 16'd0,
    input  wire        wr_idle,
    output reg         dumped  = 1'b0    // pulse at the end of a dump
);

    reg [31:0] mem [0:(1<<AW)-1];
    reg [AW:0] count = '0;               // entries recorded
    reg [14:0] gap   = '0;
    reg [31:0] q;
    reg [AW:0] rd_idx = '0;
    reg        guard  = 1'b0;
    reg        half   = 1'b0;
    reg [1:0]  st     = 2'd0;

    reg        settle = 1'b0;            // q follows rd_idx one clock later
    wire [4:0] gap_k = gap[14:10];

    always @(posedge clk) begin
        q <= mem[rd_idx[AW-1:0]];
        if (ev && arm && !dumping && !count[AW]) begin
            mem[count[AW-1:0]] <= {ev_write, ev_new, ev_burst, gap_k, ev_ah, ev_data};
            count <= count + 1'b1;
        end
        if (st == 2'd3)
            count <= '0;              // record the next boot afresh
    end

    always @(posedge clk) begin
        wr     <= 1'b0;
        dumped <= 1'b0;
        settle <= 1'b0;
        if (ev) gap <= '0;
        else if (gap != 15'h7FFF) gap <= gap + 1'b1;

        case (st)
        2'd0: if (dump) begin
            dumping <= 1'b1;
            rd_idx  <= '0;
            half    <= 1'b0;
            wr_addr <= 16'd0;
            settle  <= 1'b1;
            st      <= 2'd1;
        end
        2'd1: if (wr_idle && !settle) begin       // q holds mem[rd_idx]
            if (rd_idx >= count)
                wr_data <= 16'hFFFF;
            else
                wr_data <= half ? q[15:0] : q[31:16];
            wr    <= 1'b1;
            guard <= 1'b1;
            st    <= 2'd2;
        end
        2'd2: begin
            guard <= 1'b0;
            if (!guard && wr_idle) begin
                wr_addr <= wr_addr + 1'b1;
                half    <= ~half;
                settle  <= 1'b1;
                if (half) rd_idx <= rd_idx + 1'b1;
                if (half && rd_idx == (1<<AW) - 1)
                    st <= 2'd3;
                else
                    st <= 2'd1;
            end
        end
        2'd3: begin
            dumping <= 1'b0;
            dumped  <= 1'b1;
            st      <= 2'd0;
        end
        endcase
    end

endmodule
