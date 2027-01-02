//
// GBA core top-level for Analogue Pocket
//
// Wraps MiSTer gba_top.vhd with Pocket APF bridge, SDRAM, PSRAM,
// video adapter, audio I2S, and input mapping.
//

`default_nettype none

module core_top (

//
// physical connections
//

///////////////////////////////////////////////////
// clock inputs 74.25mhz. not phase aligned, so treat these domains as asynchronous

input   wire            clk_74a, // mainclk1
input   wire            clk_74b, // mainclk1

///////////////////////////////////////////////////
// cartridge interface
// switches between 3.3v and 5v mechanically
// output enable for multibit translators controlled by pic32

// GBA AD[15:8]
inout   wire    [7:0]   cart_tran_bank2,
output  wire            cart_tran_bank2_dir,

// GBA AD[7:0]
inout   wire    [7:0]   cart_tran_bank3,
output  wire            cart_tran_bank3_dir,

// GBA A[23:16]
inout   wire    [7:0]   cart_tran_bank1,
output  wire            cart_tran_bank1_dir,

// GBA [7] PHI#
// GBA [6] WR#
// GBA [5] RD#
// GBA [4] CS1#/CS#
//     [3:0] unwired
inout   wire    [7:4]   cart_tran_bank0,
output  wire            cart_tran_bank0_dir,

// GBA CS2#/RES#
inout   wire            cart_tran_pin30,
output  wire            cart_tran_pin30_dir,
output  wire            cart_pin30_pwroff_reset,

// GBA IRQ/DRQ
inout   wire            cart_tran_pin31,
output  wire            cart_tran_pin31_dir,

// infrared
input   wire            port_ir_rx,
output  wire            port_ir_tx,
output  wire            port_ir_rx_disable,

// GBA link port
inout   wire            port_tran_si,
output  wire            port_tran_si_dir,
inout   wire            port_tran_so,
output  wire            port_tran_so_dir,
inout   wire            port_tran_sck,
output  wire            port_tran_sck_dir,
inout   wire            port_tran_sd,
output  wire            port_tran_sd_dir,

///////////////////////////////////////////////////
// cellular psram 0 and 1, two chips (64mbit x2 dual die per chip)

output  wire    [21:16] cram0_a,
inout   wire    [15:0]  cram0_dq,
input   wire            cram0_wait,
output  wire            cram0_clk,
output  wire            cram0_adv_n,
output  wire            cram0_cre,
output  wire            cram0_ce0_n,
output  wire            cram0_ce1_n,
output  wire            cram0_oe_n,
output  wire            cram0_we_n,
output  wire            cram0_ub_n,
output  wire            cram0_lb_n,

output  wire    [21:16] cram1_a,
inout   wire    [15:0]  cram1_dq,
input   wire            cram1_wait,
output  wire            cram1_clk,
output  wire            cram1_adv_n,
output  wire            cram1_cre,
output  wire            cram1_ce0_n,
output  wire            cram1_ce1_n,
output  wire            cram1_oe_n,
output  wire            cram1_we_n,
output  wire            cram1_ub_n,
output  wire            cram1_lb_n,

///////////////////////////////////////////////////
// sdram, 512mbit 16bit

output  wire    [12:0]  dram_a,
output  wire    [1:0]   dram_ba,
inout   wire    [15:0]  dram_dq,
output  wire    [1:0]   dram_dqm,
output  wire            dram_clk,
output  wire            dram_cke,
output  wire            dram_ras_n,
output  wire            dram_cas_n,
output  wire            dram_we_n,

///////////////////////////////////////////////////
// sram, 1mbit 16bit

output  wire    [16:0]  sram_a,
inout   wire    [15:0]  sram_dq,
output  wire            sram_oe_n,
output  wire            sram_we_n,
output  wire            sram_ub_n,
output  wire            sram_lb_n,

///////////////////////////////////////////////////
// vblank driven by dock for sync in a certain mode

input   wire            vblank,

///////////////////////////////////////////////////
// i/o to 6515D breakout usb uart

output  wire            dbg_tx,
input   wire            dbg_rx,

///////////////////////////////////////////////////
// i/o pads near jtag connector user can solder to

output  wire            user1,
input   wire            user2,

///////////////////////////////////////////////////
// RFU internal i2c bus

inout   wire            aux_sda,
output  wire            aux_scl,

///////////////////////////////////////////////////
// RFU, do not use
output  wire            vpll_feed,


//
// logical connections
//

///////////////////////////////////////////////////
// video, audio output to scaler
output  wire    [23:0]  video_rgb,
output  wire            video_rgb_clock,
output  wire            video_rgb_clock_90,
output  wire            video_de,
output  wire            video_skip,
output  wire            video_vs,
output  wire            video_hs,

output  wire            audio_mclk,
input   wire            audio_adc,
output  wire            audio_dac,
output  wire            audio_lrck,

///////////////////////////////////////////////////
// bridge bus connection
// synchronous to clk_74a
output  wire            bridge_endian_little,
input   wire    [31:0]  bridge_addr,
input   wire            bridge_rd,
output  reg     [31:0]  bridge_rd_data,
input   wire            bridge_wr,
input   wire    [31:0]  bridge_wr_data,

///////////////////////////////////////////////////
// controller data
//
// key bitmap:
//   [0]    dpad_up
//   [1]    dpad_down
//   [2]    dpad_left
//   [3]    dpad_right
//   [4]    face_a
//   [5]    face_b
//   [6]    face_x
//   [7]    face_y
//   [8]    trig_l1
//   [9]    trig_r1
//   [10]   trig_l2
//   [11]   trig_r2
//   [12]   trig_l3
//   [13]   trig_r3
//   [14]   face_select
//   [15]   face_start
//   [31:28] type
// joy values - unsigned
//   [ 7: 0] lstick_x
//   [15: 8] lstick_y
//   [23:16] rstick_x
//   [31:24] rstick_y
// trigger values - unsigned
//   [ 7: 0] ltrig
//   [15: 8] rtrig
//
input   wire    [31:0]  cont1_key,
input   wire    [31:0]  cont2_key,
input   wire    [31:0]  cont3_key,
input   wire    [31:0]  cont4_key,
input   wire    [31:0]  cont1_joy,
input   wire    [31:0]  cont2_joy,
input   wire    [31:0]  cont3_joy,
input   wire    [31:0]  cont4_joy,
input   wire    [15:0]  cont1_trig,
input   wire    [15:0]  cont2_trig,
input   wire    [15:0]  cont3_trig,
input   wire    [15:0]  cont4_trig

);

// not using the IR port, so turn off both the LED, and
// disable the receive circuit to save power
assign port_ir_tx = 0;
assign port_ir_rx_disable = 1;

// bridge endianness
assign bridge_endian_little = 0;

// ---- Game Pak slot ----
// Idle (ROM file chosen): everything as in the APF template, bus released.
// Play Cartridge: cart_bus drives the Game Pak. Directions are 0:IN, 1:OUT.
//   bank3 = AD[7:0], bank2 = AD[15:8], bank1 = A[23:16]
//   bank0 = {PHI, /WR, /RD, /CS}, pin30 = /CS2, pin31 = IRQ (unused)
// Rumble (ROM file chosen, and the game has switched its motor on): rumble_pak
// writes to a DS Rumble Pak or a rumble Game Pak in the slot. It never runs
// together with Play Cartridge.
wire        cart_pins_on;
wire [15:0] cart_ad_out;
wire        cart_ad_oe;
wire [7:0]  cart_ah_out;
wire        cart_ah_oe;
wire        cart_cs_n, cart_cs2_n, cart_rd_n, cart_wr_n;
wire        rumble_drive;
wire [15:0] rumble_ad;
wire        rumble_cs_n, rumble_wr_n;

assign cart_tran_bank3 = rumble_drive ? rumble_ad[7:0] : cart_ad_oe ? cart_ad_out[7:0] : 8'hzz;
assign cart_tran_bank3_dir = rumble_drive | cart_ad_oe;
assign cart_tran_bank2 = rumble_drive ? rumble_ad[15:8] : cart_ad_oe ? cart_ad_out[15:8] : 8'hzz;
assign cart_tran_bank2_dir = rumble_drive | cart_ad_oe;
assign cart_tran_bank1 = rumble_drive ? 8'h00 : cart_ah_oe ? cart_ah_out : 8'hzz;
assign cart_tran_bank1_dir = rumble_drive | cart_ah_oe;
assign cart_tran_bank0 = rumble_drive ? {1'b0, rumble_wr_n, 1'b1, rumble_cs_n}
                                      : {~cart_pins_on, cart_wr_n, cart_rd_n, cart_cs_n};
assign cart_tran_bank0_dir = 1'b1;
assign cart_tran_pin30 = cart_pins_on ? cart_cs2_n : 1'b0;
assign cart_tran_pin30_dir = cart_pins_on ? 1'b1 : 1'bz;
assign cart_pin30_pwroff_reset = cart_pins_on;
assign cart_tran_pin31 = 1'bz;
assign cart_tran_pin31_dir = 1'b0;

// ---- Link Cable ----
// Supported: 2-player multi-player mode on SD/SC with SO/SI terminal detect.
// Unsupported normal serial modes remain stubbed inside gba_serial.
wire serial_data_out;   // SO terminal-chain output
wire serial_clk_out;    // SC/SCK idle level
wire serial_int_clock;  // kept low while normal serial is unsupported
wire serial_sd_out;     // SD data output
wire serial_sd_dir;     // SD direction
wire serial_sc_out;     // SC handshake output
wire serial_sc_dir;     // SC direction

// SO pin: terminal-chain output for multi-player mode
assign port_tran_so     = serial_data_out;
assign port_tran_so_dir = 1'b1;

// SI pin: always input
assign port_tran_si     = 1'bz;
assign port_tran_si_dir = 1'b0;

// SCK/SC pin: driven only by supported multi-player handshaking
assign port_tran_sck     = serial_sc_dir  ? serial_sc_out  :
                           serial_int_clock ? serial_clk_out : 1'bz;
assign port_tran_sck_dir = serial_sc_dir | serial_int_clock;

// SD pin: driven by multi-player mode UART
assign port_tran_sd     = serial_sd_dir ? serial_sd_out : 1'bz;
assign port_tran_sd_dir = serial_sd_dir;

// ---- PSRAM Controller (EWRAM die 0 + Cart Saves die 1) ----
// Memory map on cram0:
//   Die 0 (ce0_n): EWRAM — 256 KB at offset 0x00000 - 0x3FFFF
//   Die 1 (ce1_n): Cart saves — 128 KB at offset 0x00000 - 0x1FFFF

// Game Pak save backup, driven further down.
wire        imp_wr;
wire [15:0] imp_wr_addr, imp_wr_data;
wire [1:0]  imp_size;           // 0 512 bytes, 1 8K, 2 64K, 3 128K
wire        backup_phase;       // the save is imported; snapshot and file write run
wire        backup_sized;       // the same a few clocks early: imp_size is valid
wire [31:0] bk_bridge_rd_data;

wire        psram_busy;
wire        psram_read_avail;
wire [15:0] psram_data_out;

reg         psram_write_en;
reg         psram_read_en;
reg         psram_bank_sel;   // 0=die0 (EWRAM), 1=die1 (saves)
reg  [21:0] psram_addr;
reg  [15:0] psram_data_in;
reg         psram_write_high;
reg         psram_write_low;

psram #(
    .CLOCK_SPEED ( 100.66 )       // clk_sys ≈ 100.663296 MHz
) psram_cram0 (
    .clk            ( clk_sys ),

    .bank_sel       ( psram_bank_sel ),
    .addr           ( psram_addr ),

    .write_en       ( psram_write_en ),
    .data_in        ( psram_data_in ),
    .write_high_byte( psram_write_high ),
    .write_low_byte ( psram_write_low ),

    .read_en        ( psram_read_en ),
    .read_avail     ( psram_read_avail ),
    .data_out       ( psram_data_out ),

    .busy           ( psram_busy ),

    // Physical cram0 pins
    .cram_a         ( cram0_a ),
    .cram_dq        ( cram0_dq ),
    .cram_wait      ( cram0_wait ),
    .cram_clk       ( cram0_clk ),
    .cram_adv_n     ( cram0_adv_n ),
    .cram_cre       ( cram0_cre ),
    .cram_ce0_n     ( cram0_ce0_n ),
    .cram_ce1_n     ( cram0_ce1_n ),
    .cram_oe_n      ( cram0_oe_n ),
    .cram_we_n      ( cram0_we_n ),
    .cram_ub_n      ( cram0_ub_n ),
    .cram_lb_n      ( cram0_lb_n )
);

assign cram1_a = 'h0;
assign cram1_dq = {16{1'bZ}};
assign cram1_clk = 0;
assign cram1_adv_n = 1;
assign cram1_cre = 0;
assign cram1_ce0_n = 1;
assign cram1_ce1_n = 1;
assign cram1_oe_n = 1;
assign cram1_we_n = 1;
assign cram1_ub_n = 1;
assign cram1_lb_n = 1;

// ---- Save Data Loader/Unloader (→ PSRAM cram0 die 1) ----
// Save data loads from SD card to PSRAM die 1 at boot.
// Save data unloads from PSRAM die 1 to SD card on request.
// During gameplay, bus_out arbitration handles save read/write via PSRAM.
//
// PSRAM access priority (only one active at a time due to Pocket OS sequencing):
//   1. save_loader — during boot (before dataslot_allcomplete)
//   2. save_unloader — during save writeback (core paused by OS)
//   3. bus_out — during gameplay

localparam [1:0] LOADER_DEST_ROM  = 2'd1;
localparam [1:0] LOADER_DEST_SAVE = 2'd2;
localparam [1:0] LOADER_DEST_BIOS = 2'd3;

wire        ingress_valid;
wire [1:0]  ingress_dest;
wire [27:0] ingress_addr;
wire [15:0] ingress_data;
wire        ingress_busy;
wire        ingress_ready;
wire        ingress_accept = ingress_valid && ingress_ready;

wire        save_loader_ready;
wire        save_loader_wr = ingress_valid && ingress_dest == LOADER_DEST_SAVE;
wire        save_loader_accept = ingress_accept && ingress_dest == LOADER_DEST_SAVE;
wire [27:0] save_loader_addr = ingress_addr;
wire [15:0] save_loader_data = ingress_data;
wire        save_loader_busy = ingress_busy;
// ROM words come from the SD card, or from the Game Pak copy (Play Cartridge).
wire        cart_copy_wr;
wire [24:0] cart_copy_addr;
wire [15:0] cart_copy_data;
wire        rom_loader_wr = (ingress_accept && ingress_dest == LOADER_DEST_ROM) | cart_copy_wr;
wire [27:0] rom_loader_addr = cart_copy_wr ? {3'd0, cart_copy_addr} : ingress_addr;
wire [15:0] rom_loader_data = cart_copy_wr ? cart_copy_data : ingress_data;
wire        bios_loader_wr = ingress_accept && ingress_dest == LOADER_DEST_BIOS;
wire [27:0] bios_loader_addr = ingress_addr;
wire [15:0] bios_loader_data = ingress_data;

wire        save_loader_is_cart = save_loader_addr[27:24] == 4'h0;
wire        save_loader_is_rtc  = save_loader_addr[27:24] == 4'h1;
wire        save_loader_known_slot = save_loader_is_cart | save_loader_is_rtc;
assign ingress_ready = ingress_dest == LOADER_DEST_SAVE ? save_loader_ready :
                       ingress_dest == LOADER_DEST_ROM  ? 1'b1 :
                       ingress_dest == LOADER_DEST_BIOS ? 1'b1 : 1'b0;

reg         save_loader_grant;
reg  [21:0] save_loader_grant_addr;
reg  [15:0] save_loader_grant_data;

// Register the accepted loader request before it reaches the PSRAM controller.
// Besides making ownership explicit for the following cycle, this removes a
// same-cycle path from the GBA memory-mux idle decoder to the physical CRAM
// output registers. The loader holds address/data until ready is sampled.
always @(posedge clk_sys) begin
    save_loader_grant <= 1'b0;
    if (~pll_core_locked) begin
        save_loader_grant_addr <= 22'd0;
        save_loader_grant_data <= 16'd0;
    end else if (save_loader_accept && save_loader_is_cart &&
                 save_loader_addr[23:0] < save_size_sys) begin
        save_loader_grant      <= 1'b1;
        save_loader_grant_addr <= save_loader_addr[21:1];
        save_loader_grant_data <= save_loader_data;
    end
end

// Shared APF write ingress. One whole normalized bridge word crosses the CDC
// FIFO atomically, then the clk_sys dispatcher emits its A/A+2 halfwords.
apf_write_ingress #(
    .ROM_WRITE_DELAY  ( 20 ),
    .SAVE_WRITE_DELAY ( 20 ),
    .BIOS_WRITE_DELAY ( 4 )
) write_ingress (
    .clk_74a            ( clk_74a ),
    .clk_memory         ( clk_sys ),
    .bridge_wr          ( bridge_wr ),
    .bridge_endian_little ( bridge_endian_little ),
    .bridge_addr        ( bridge_addr ),
    .bridge_wr_data     ( bridge_wr_data ),
    .write_valid        ( ingress_valid ),
    .write_dest         ( ingress_dest ),
    .write_addr         ( ingress_addr ),
    .write_data         ( ingress_data ),
    .write_ready        ( ingress_ready ),
    .write_busy         ( ingress_busy )
);

// Save data_unloader — serves bridge reads at 0x2xxxxxxx from PSRAM die 1
// The unloader expects fixed-latency reads. We use a small FSM to bridge
// the unloader's read_en/read_data interface to the PSRAM's busy/read_avail.
wire [31:0] save_read_bridge_data;
wire        save_read_bridge_valid;
wire [31:0] rtc_read_bridge_data;
wire        rtc_read_bridge_valid;
wire [31:0] snapshot_bridge_data;
wire        snapshot_bridge_valid;
wire        save_unloader_rd;
wire [27:0] save_unloader_addr;
reg  [15:0] save_unloader_data;
reg         save_unloader_data_valid;
wire        save_unloader_ready;
wire        gba_save_bus_idle;
wire        bus_client_idle;
wire        reset_drain_pause;     // pause GBA while a host reset waits for the save bus
wire        reset_drain_quiesced;  // save bus drained; host reset may now take effect
wire        rtc_init_done;
wire        reset_n_s;
wire        save_snapshot_start;
wire        save_snapshot_start_74;
wire        save_snapshot_busy_74;
wire        save_snapshot_busy;
wire        save_snapshot_ready_74;
wire        save_snapshot_ready;
wire        save_snapshot_failed_74;
wire        save_snapshot_failed;
wire        snapshot_source_read_74;
wire        snapshot_source_read_sys;
wire [16:0] snapshot_source_addr_74;
reg  [16:0] snapshot_source_addr_sys;
reg         snapshot_source_accepted_sys;
wire        snapshot_source_accepted_74;
wire        snapshot_source_idle_sys;
wire        snapshot_source_idle_74;
wire        snapshot_source_accept;
reg         snapshot_source_seen;
reg         snapshot_source_launch;
reg         snapshot_source_pending;
reg  [15:0] snapshot_source_data_sys;
reg         snapshot_source_data_valid_sys;
wire        snapshot_source_data_valid_74;
reg  [23:0] save_unload_pause_count;
wire        save_unload_pause = |save_unload_pause_count;

// Pause new CPU/DMA work while the Pocket streams save data.  Existing flash
// program/erase work continues through gba_memorymux and must reach its exposed
// idle state before the first unload request is granted.  The timeout keeps an
// isolated diagnostic read from pausing gameplay indefinitely while remaining
// far longer than normal gaps between sequential bridge reads.
always @(posedge clk_sys) begin
    if (~pll_core_locked)
        save_unload_pause_count <= 24'd0;
    else if (save_unloader_rd || snapshot_source_pending || save_snapshot_busy)
        save_unload_pause_count <= 24'hFF_FFFF;
    else if (save_unload_pause_count != 0)
        save_unload_pause_count <= save_unload_pause_count - 1'b1;
end

data_unloader #(
    .ADDRESS_MASK_UPPER_4   ( 4'h2 ),
    .ADDRESS_MASK_SECOND_4  ( 4'h1 ), // RTC only; cart bypasses this CDC path
    .ADDRESS_SIZE           ( 28 ),
    .READ_MEM_CLOCK_DELAY   ( 20 ),         // Must cover PSRAM read latency
    .INPUT_WORD_SIZE        ( 2 )           // 16-bit input
) save_data_unloader (
    .clk_74a            ( clk_74a ),
    .clk_memory         ( clk_sys ),

    .bridge_rd          ( bridge_rd ),
    .bridge_endian_little ( bridge_endian_little ),
    .bridge_addr        ( bridge_addr ),
    .bridge_rd_data     ( rtc_read_bridge_data ),
    .bridge_rd_data_valid ( rtc_read_bridge_valid ),

    .read_en            ( save_unloader_rd ),
    .read_addr          ( save_unloader_addr ),
    .read_ready         ( save_unloader_ready ),
    .read_data          ( save_unloader_data ),
    .read_data_valid    ( save_unloader_data_valid )
);

assign save_read_bridge_data = (bridge_addr[27:24] == 4'h0) ?
    snapshot_bridge_data : rtc_read_bridge_data;
assign save_read_bridge_valid = (bridge_addr[27:24] == 4'h0) ?
    snapshot_bridge_valid : rtc_read_bridge_valid;

// A cart export is authorized only after the complete live PSRAM save has been
// copied into Pocket SRAM, read back with the same CRC32, and word zero has been
// prefetched in clk_74a. The stream then bypasses the legacy unload CDC FIFOs.
synch_3 snapshot_start_to_74 (
    .i ( save_snapshot_start ),
    .o ( save_snapshot_start_74 ),
    .clk ( clk_74a )
);
synch_3 snapshot_busy_to_sys (
    .i ( save_snapshot_busy_74 ),
    .o ( save_snapshot_busy ),
    .clk ( clk_sys )
);
synch_3 snapshot_ready_to_sys (
    .i ( save_snapshot_ready_74 ),
    .o ( save_snapshot_ready ),
    .clk ( clk_sys )
);
synch_3 snapshot_failed_to_sys (
    .i ( save_snapshot_failed_74 ),
    .o ( save_snapshot_failed ),
    .clk ( clk_sys )
);
synch_3 snapshot_request_to_sys (
    .i ( snapshot_source_read_74 ),
    .o ( snapshot_source_read_sys ),
    .clk ( clk_sys )
);
synch_3 snapshot_response_to_74 (
    .i ( snapshot_source_data_valid_sys ),
    .o ( snapshot_source_data_valid_74 ),
    .clk ( clk_74a )
);
synch_3 snapshot_accept_to_74 (
    .i ( snapshot_source_accepted_sys ),
    .o ( snapshot_source_accepted_74 ),
    .clk ( clk_74a )
);
synch_3 snapshot_idle_to_74 (
    .i ( snapshot_source_idle_sys ),
    .o ( snapshot_source_idle_74 ),
    .clk ( clk_74a )
);

// Save-type detection is stable after ROM download. Synchronize the single
// selector bit instead of crossing the derived 17-bit save-size bus.
wire flash_1m_s;
synch_3 flash_1m_sync (
    .i   ( det_flash_1m ),
    .o   ( flash_1m_s ),
    .clk ( clk_74a )
);

// The Game Pak save backup exports what the import read: an EEPROM is 512
// bytes or 8K. The size is across before the snapshot is asked for.
wire       backup_sized_74;
wire [1:0] backup_size_74;
synch_3 #(.WIDTH(3)) backup_size_sync (
    .i   ( {backup_sized, imp_size} ),
    .o   ( {backup_sized_74, backup_size_74} ),
    .clk ( clk_74a )
);
wire [16:0] backup_words_74 = !backup_sized_74       ? (flash_1m_s ? 17'h1_0000 : 17'h0_8000) :
                              backup_size_74 == 2'd0 ? 17'h0_0100 :
                              backup_size_74 == 2'd1 ? 17'h0_1000 :
                              backup_size_74 == 2'd2 ? 17'h0_8000 : 17'h1_0000;
wire [17:0] backup_bytes_74 = {backup_words_74, 1'b0};

save_snapshot #(
    .SRAM_WAIT_CYCLES      ( 8 ),
    .SOURCE_TIMEOUT_CYCLES ( 1024 )
) cart_save_snapshot (
    .clk                  ( clk_74a ),
    .reset_n              ( pll_core_locked_s ),
    .start                ( save_snapshot_start_74 ),
    .word_count           ( backup_words_74 ),
    .busy                 ( save_snapshot_busy_74 ),
    .ready                ( save_snapshot_ready_74 ),
    .failed               ( save_snapshot_failed_74 ),
    .source_read          ( snapshot_source_read_74 ),
    .source_addr          ( snapshot_source_addr_74 ),
    .source_accepted      ( snapshot_source_accepted_74 ),
    .source_idle          ( snapshot_source_idle_74 ),
    .source_data          ( snapshot_source_data_sys ),
    .source_data_valid    ( snapshot_source_data_valid_74 ),
    .bridge_endian_little ( bridge_endian_little ),
    .bridge_addr          ( bridge_addr ),
    .bridge_rd            ( bridge_rd ),
    .bridge_rd_data       ( snapshot_bridge_data ),
    .bridge_rd_data_valid ( snapshot_bridge_valid ),
    .sram_a               ( sram_a ),
    .sram_dq              ( sram_dq ),
    .sram_oe_n            ( sram_oe_n ),
    .sram_we_n            ( sram_we_n ),
    .sram_ub_n            ( sram_ub_n ),
    .sram_lb_n            ( sram_lb_n )
);

// ---- PSRAM Access Mux ----
// Three sources can access PSRAM cram0:
//   1. save_loader_wr  — write save data to die 1 (boot)
//   2. save_unloader_rd — read save data from die 1 (save writeback)
//   3. bus_out FSM      — EWRAM (die 0) + saves (die 1) during gameplay
//
// The Pocket OS sequences these so they don't overlap:
//   - Boot: save_loader active, bus_out inactive (core not running)
//   - Gameplay: bus_out active, loader/unloader inactive
//   - Save writeback: unloader active, bus_out paused (core paused by OS)
//
// We use a simple priority mux. save_loader > save_unloader > bus_out_fsm.

// Internal PSRAM request signals from bus_out FSM
reg         busfsm_psram_write_en;
reg         busfsm_psram_read_en;
reg         busfsm_psram_bank_sel;
reg  [21:0] busfsm_psram_addr;
reg  [15:0] busfsm_psram_data_in;
reg         busfsm_psram_write_high;
reg         busfsm_psram_write_low;

// The RTC unloader is isolated to 0x21xxxxxx; cart save traffic never enters
// its asynchronous request/response FIFOs.
wire save_unload_is_rtc  = save_unloader_addr[27:24] == 4'h1;
wire [15:0] rtc_unload_word;

wire save_unloader_accept = save_unloader_rd && save_unloader_ready;
assign snapshot_source_idle_sys = !snapshot_source_launch &&
    !snapshot_source_pending && !snapshot_source_accepted_sys &&
    !snapshot_source_data_valid_sys;
assign snapshot_source_accept = snapshot_source_launch &&
    !snapshot_source_pending && !psram_busy && save_export_quiescent_sys;

// Four-phase bundled-data CDC. Address is stable before the synchronized request
// is observed; response data remains stable until the request returns low.
always @(posedge clk_sys) begin
    save_unloader_data_valid <= 1'b0;
    if (~pll_core_locked) begin
        snapshot_source_seen           <= 1'b0;
        snapshot_source_launch         <= 1'b0;
        snapshot_source_pending        <= 1'b0;
        snapshot_source_addr_sys       <= 17'd0;
        snapshot_source_accepted_sys   <= 1'b0;
        snapshot_source_data_sys       <= 16'd0;
        snapshot_source_data_valid_sys <= 1'b0;
    end else begin
        if (!snapshot_source_read_sys) begin
            snapshot_source_seen           <= 1'b0;
            snapshot_source_accepted_sys   <= 1'b0;
            snapshot_source_data_valid_sys <= 1'b0;
            if (!snapshot_source_pending)
                snapshot_source_launch <= 1'b0;
        end else if (!snapshot_source_seen && !snapshot_source_pending &&
                     !snapshot_source_data_valid_sys) begin
            snapshot_source_seen     <= 1'b1;
            snapshot_source_addr_sys <= snapshot_source_addr_74;
            snapshot_source_launch   <= 1'b1;
        end

        if (snapshot_source_accept) begin
            snapshot_source_launch       <= 1'b0;
            snapshot_source_pending      <= 1'b1;
            snapshot_source_accepted_sys <= 1'b1;
        end
        if (psram_read_avail && snapshot_source_pending) begin
            snapshot_source_data_sys       <= psram_data_out;
            snapshot_source_data_valid_sys <= 1'b1;
            snapshot_source_pending        <= 1'b0;
        end

        if (save_unloader_accept && save_unload_is_rtc) begin
            save_unloader_data       <= rtc_unload_word;
            save_unloader_data_valid <= 1'b1;
        end
    end
end

// ---- PSRAM die 1 clear (no-save boot) ----
// PSRAM retains data across FPGA reconfiguration. When no save file is
// loaded (first boot of a game), stale data from a previous session could
// appear as a valid save. Clear die 1 to 0xFF after boot if no save arrived.

reg        save_load_seen;
reg        save_load_complete;
reg        save_load_failed;
reg        save_load_finalized;
reg        save_load_sequence_ok;
reg        save_fill_required;
reg [16:0] save_load_body_words;
wire [16:0] save_expected_body_words = det_flash_1m ? 17'd65536 : 17'd32768;
wire save_load_size_supported = det_flash_1m ?
    (save_load_body_words == 17'd65536) :
    ((save_load_body_words == 17'd256)   || // 512-byte EEPROM
     (save_load_body_words == 17'd4096)  || // 8 KiB EEPROM
     (save_load_body_words == 17'd16384) || // 32 KiB SRAM
     (save_load_body_words == 17'd32768));  // 64 KiB Flash
wire        save_finalize_safe;
reg  [4:0]  save_loader_idle_count;
wire        save_loader_settled = &save_loader_idle_count;

// dataslot_allcomplete crosses independently of the loader FIFO write pointer.
// Require 31 consecutive idle clk_sys cycles after allcomplete; any late FIFO
// visibility, target request, or physical PSRAM activity restarts the window.
always @(posedge clk_sys) begin
    if (~pll_core_locked || !dataslot_allcomplete_s || save_loader_busy ||
        save_loader_wr || save_loader_grant || psram_busy)
        save_loader_idle_count <= 5'd0;
    else if (!save_loader_settled)
        save_loader_idle_count <= save_loader_idle_count + 1'b1;
end

always @(posedge clk_sys) begin
    if (~pll_core_locked) begin
        save_load_seen        <= 1'b0;
        save_load_complete    <= 1'b0;
        save_load_failed      <= 1'b0;
        save_load_finalized   <= 1'b0;
        save_load_sequence_ok <= 1'b1;
        save_fill_required    <= 1'b0;
        save_load_body_words  <= 17'd0;
    end else begin
        if (save_loader_accept && save_loader_is_cart &&
            save_loader_addr[23:0] < save_size_sys) begin
            save_load_seen <= 1'b1;
            if (save_loader_addr[23:0] == (save_load_body_words << 1))
                save_load_body_words <= save_load_body_words + 1'b1;
            else
                save_load_sequence_ok <= 1'b0;
        end

        // allcomplete can precede the final CDC FIFO drain. Finalize only
        // after every loader word has either been accepted or remains absent.
        if (!save_load_finalized && dataslot_allcomplete_s && save_finalize_safe) begin
            save_load_finalized <= 1'b1;
            if (save_load_seen) begin
                if (save_load_sequence_ok && save_load_size_supported) begin
                    if (save_load_body_words == save_expected_body_words)
                        save_load_complete <= 1'b1;
                    else
                        // Normalize a legitimate smaller EEPROM/SRAM import by
                        // filling its unused declared tail with erased bytes.
                        save_fill_required <= 1'b1;
                end else
                    // A partial/out-of-order file remains in reset and is
                    // never exposed to the Pocket unload writer.
                    save_load_failed <= 1'b1;
            end
        end
    end
end

localparam CLR_IDLE = 2'd0, CLR_WR = 2'd1, CLR_WAIT = 2'd2;
reg  [1:0]  clr_state;
reg  [16:0] clr_addr;    // [16]=done flag, [15:0]=word addr (128 KB = 64K words)
reg         clr_wr;       // 1-cycle write pulse
reg         clr_guard;    // 1-cycle guard for psram_busy propagation
wire        save_clear_done = clr_addr[16];
wire        save_mem_ready  = save_load_complete | save_clear_done;
wire        clear_client_idle = (clr_state == CLR_IDLE) && !clr_wr;
// Pocket issues 0x0010 before a nonvolatile flush.  Do not authorize that
// flush merely because the boot image exists: the reset must have crossed into
// clk_sys and every PSRAM client must be idle before the first bridge read.
wire        save_export_quiescent_sys = ((!reset_n_s && reset_drain_quiesced) || backup_phase) && save_load_finalized &&
    !save_loader_busy && !save_loader_grant && !psram_busy &&
    !snapshot_source_pending && clear_client_idle && bus_client_idle;
// Keep start stable throughout copy/verify. Individual PSRAM launches remain
// gated by save_export_quiescent_sys; transient busy must not reset the snapshot.
assign save_snapshot_start = save_mem_ready && save_load_finalized &&
    !save_load_failed && (!reset_n_s || backup_phase);
wire        cart_export_ready_sys = save_snapshot_ready &&
    !save_snapshot_failed && save_export_quiescent_sys;
wire        rtc_export_ready_sys = rtc_init_done && save_export_quiescent_sys;
wire        save_unload_common_ready = save_unload_pause &&
    !snapshot_source_pending && bus_client_idle && clear_client_idle &&
    !save_loader_grant;
assign save_finalize_safe = !save_loader_busy && !save_loader_grant && !psram_busy &&
    !snapshot_source_pending && clear_client_idle && save_loader_settled;
assign save_loader_ready = pll_core_locked && save_loader_known_slot &&
    bus_client_idle && clear_client_idle &&
    !save_loader_grant && !psram_busy && !snapshot_source_pending;
assign save_unloader_ready = save_unload_common_ready &&
    // RTC is register-backed and remains exportable even if cart import failed.
    save_unload_is_rtc && rtc_export_ready_sys;

always @(posedge clk_sys) begin
    clr_wr <= 0;
    if (~pll_core_locked) begin
        clr_state <= CLR_IDLE;
        clr_addr  <= 0;
        clr_guard <= 0;
    end else begin
        case (clr_state)
            CLR_IDLE: begin
                if (save_load_finalized && !save_clear_done &&
                    bus_client_idle && !psram_busy && !snapshot_source_pending &&
                    !save_loader_wr && !save_loader_grant) begin
                    if (!save_load_seen) begin
                        clr_addr  <= 17'd0;
                        clr_state <= CLR_WR;
                    end else if (save_fill_required) begin
                        clr_addr  <= save_load_body_words;
                        clr_state <= CLR_WR;
                    end
                end
            end
            CLR_WR: begin
                // Hold ownership intent until no other PSRAM client can have a
                // request in flight.  Only then emit the one-cycle clear write.
                if (bus_client_idle && !psram_busy && !snapshot_source_pending &&
                     !save_loader_wr && !save_loader_grant) begin
                    clr_wr    <= 1;
                    clr_guard <= 1;
                    clr_state <= CLR_WAIT;
                end
            end
            CLR_WAIT: begin
                if (clr_guard) begin
                    clr_guard <= 0;
                end else if (!psram_busy) begin
                    if (clr_addr[15:0] == 16'hFFFF) begin
                        clr_addr  <= clr_addr + 1;  // sets [16] = done
                        clr_state <= CLR_IDLE;
                    end else begin
                        clr_addr  <= clr_addr + 1;
                        clr_state <= CLR_WR;
                    end
                end
            end
            default: clr_state <= CLR_IDLE;
        endcase
    end
end

// PSRAM mux: priority encode loader > clear > snapshot copy > bus_out
always @(*) begin
    if (save_loader_grant) begin
        // Save loader write → die 1
        psram_write_en   = 1;
        psram_read_en    = 0;
        psram_bank_sel   = 1;  // die 1
        psram_addr       = save_loader_grant_addr;
        psram_data_in    = save_loader_grant_data;
        psram_write_high = 1;
        psram_write_low  = 1;
    end else if (clr_wr) begin
        // Save clear write → die 1 (no-save boot)
        psram_write_en   = 1;
        psram_read_en    = 0;
        psram_bank_sel   = 1;  // die 1
        psram_addr       = {6'b0, clr_addr[15:0]}; // word addr
        psram_data_in    = 16'hFFFF;
        psram_write_high = 1;
        psram_write_low  = 1;
    end else if (imp_wr) begin
        // Game Pak save import → die 1
        psram_write_en   = 1;
        psram_read_en    = 0;
        psram_bank_sel   = 1;
        psram_addr       = {6'b0, imp_wr_addr};
        psram_data_in    = imp_wr_data;
        psram_write_high = 1;
        psram_write_low  = 1;
    end else if (snapshot_source_accept) begin
        // Build the immutable export snapshot from live save PSRAM die 1.
        psram_write_en   = 0;
        psram_read_en    = 1;
        psram_bank_sel   = 1;
        psram_addr       = {5'd0, snapshot_source_addr_sys};
        psram_data_in    = 16'd0;
        psram_write_high = 1;
        psram_write_low  = 1;
    end else begin
        // bus_out FSM has PSRAM
        psram_write_en   = busfsm_psram_write_en;
        psram_read_en    = busfsm_psram_read_en;
        psram_bank_sel   = busfsm_psram_bank_sel;
        psram_addr       = busfsm_psram_addr;
        psram_data_in    = busfsm_psram_data_in;
        psram_write_high = busfsm_psram_write_high;
        psram_write_low  = busfsm_psram_write_low;
    end
end

// ---- bus_out Arbitration (EWRAM → PSRAM die 0, Saves → PSRAM die 1) ----
// gba_top bus_out interface for external memory (EWRAM + saves).
//
// bus_out_Adr carries Softmap flat offsets (NOT GBA CPU addresses).
// MiSTer Softmap generics (GBA.sv lines 529-532):
//   Softmap_GBA_FLASH_ADDR  = 0        → saves at offset 0x00000
//   Softmap_GBA_EEPROM_ADDR = 0        → saves at offset 0x00000
//   Softmap_GBA_WRam_ADDR   = 131072   → EWRAM at offset 0x20000
// Bit 17 cleanly separates: set = EWRAM (die 0), clear = saves (die 1).
//
// EWRAM: bus_out_Adr is a true DWORD address. Each DWORD = 2 PSRAM words.
//   Standard two-word access (low + high half).
//
// Saves: GBA core uses each CPU byte address as a DWORD address (1 byte per
//   DWORD, data in bus_out_Din[7:0]). We pack densely in PSRAM die 1:
//   save byte N → PSRAM word N/2, byte position N%2. This avoids 4× space
//   waste and keeps save_size_bytes matching actual save type sizes.
//
// Port directions (from gba_top.vhd):
//   bus_out_Din  (out) — write data FROM gba_top
//   bus_out_Dout (in)  — read data TO gba_top
//   bus_out_Adr  (out) — DWORD address
//   bus_out_rnw  (out) — 1=read, 0=write
//   bus_out_ena  (out) — request strobe
//   bus_out_done (in)  — acknowledgment

wire [31:0] bus_out_Din;    // Write data from gba_top (out from gba_top)
wire [31:0] bus_out_Dout;   // Read data to gba_top (in to gba_top)
wire [25:0] bus_out_Adr;    // Address from gba_top
wire        bus_out_rnw;    // 1=read, 0=write
wire        bus_out_ena;    // Request strobe
wire  [3:0] bus_out_be;     // EWRAM write byte enables
reg         bus_out_done;

// Arbitration state machine
localparam BUS_IDLE       = 3'd0;
localparam BUS_EWRAM_WAIT = 3'd1;  // Wait for SDRAM ch2 to complete EWRAM access
localparam BUS_EWRAM_COW  = 3'd2;  // EWRAM write waits until rewind has copied its page
localparam BUS_DONE       = 3'd5;
localparam BUS_SAVE_REQ   = 3'd6;  // Issue single-byte PSRAM access (saves, packed)
localparam BUS_SAVE_WAIT  = 3'd7;  // Wait for PSRAM to complete (saves, packed)

reg  [2:0]  bus_state;
reg         bus_is_write;
reg  [21:0] bus_word_addr;   // PSRAM word address (for saves)
reg  [31:0] bus_wdata;
reg         bus_req_sent;    // Guard: wait 1 cycle for psram_busy to propagate
reg         bus_byte_sel;    // For packed save: 0=low byte, 1=high byte
assign bus_client_idle = gba_save_bus_idle &&
                         (bus_state == BUS_IDLE) && !bus_out_ena;

// SDRAM ch2 request signals (EWRAM)
reg         sdram_ch2_rd;
reg         sdram_ch2_wr;
reg  [24:0] sdram_ch2_addr;
reg  [31:0] sdram_ch2_din;
reg   [3:0] sdram_ch2_be;
wire [31:0] sdram_ch2_dout;
wire        sdram_ch2_ready;

reg  [31:0] bus_out_rdata;
assign bus_out_Dout = bus_out_rdata;

// Rewind copy-on-write gate (rewind_ctrl, Section 7): an EWRAM write may only
// go out once the page it hits has been copied into the running snapshot.
wire        rw_ew_wr_ok;
wire        rw_ew_wr_req  = (bus_state == BUS_EWRAM_COW);
wire  [8:0] rw_ew_wr_page = sdram_ch2_addr[15:7];

always @(posedge clk_sys) begin
    busfsm_psram_write_en  <= 0;
    busfsm_psram_read_en   <= 0;
    bus_out_done            <= 0;
    sdram_ch2_rd            <= 0;
    sdram_ch2_wr            <= 0;

    case (bus_state)
        BUS_IDLE: begin
            if (bus_out_ena) begin
                bus_is_write <= ~bus_out_rnw;
                bus_wdata    <= bus_out_Din;

                // Address decode via Softmap offset (bit 17 separates EWRAM from saves)
                if (bus_out_Adr[17]) begin
                    // EWRAM -> SDRAM ch2 (was PSRAM die 0, now ~3x faster)
                    // SDRAM DWORD address: 0x800000 + EWRAM offset
                    sdram_ch2_addr <= {1'b0, 1'b1, 7'b0, bus_out_Adr[15:0]};
                    sdram_ch2_din  <= bus_out_Din;
                    sdram_ch2_be   <= bus_out_be;
                    if (bus_out_rnw) begin
                        sdram_ch2_rd <= 1;
                        bus_state    <= BUS_EWRAM_WAIT;
                    end else begin
                        bus_state    <= BUS_EWRAM_COW;
                    end
                end else begin
                    // Save -> die 1: packed byte access via PSRAM
                    // GBA core uses byte addr as DWORD addr (1 byte per DWORD).
                    // We pack densely: save byte N → PSRAM byte N.
                    // PSRAM word = byte_addr / 2, byte_sel = byte_addr[0]
                    bus_word_addr <= {5'b0, bus_out_Adr[16:1]};
                    bus_byte_sel  <= bus_out_Adr[0];
                    bus_state <= BUS_SAVE_REQ;
                end
            end
        end

        // ---- EWRAM write: released by the rewind copy-on-write gate ----
        // (one clock when no snapshot copy is running)
        BUS_EWRAM_COW: begin
            if (rw_ew_wr_ok) begin
                sdram_ch2_wr <= 1;
                bus_state    <= BUS_EWRAM_WAIT;
            end
        end

        // ---- EWRAM path: wait for SDRAM ch2 completion ----
        BUS_EWRAM_WAIT: begin
            if (sdram_ch2_ready) begin
                if (~bus_is_write)
                    bus_out_rdata <= sdram_ch2_dout;
                bus_state <= BUS_DONE;
            end
        end

        // ---- Save path (die 1): single-word packed byte access ----
        // GBA core stores 1 byte per DWORD addr. We pack into PSRAM:
        // save byte N → PSRAM word N/2, byte position N%2.
        // Writes use byte enables to avoid corrupting the adjacent byte.
        // Reads extract the correct byte and return in bus_out_Dout[7:0].
        BUS_SAVE_REQ: begin
            // Hold the request until the shared controller is genuinely idle.
            // The unloader is prevented from accepting while bus_state is not
            // BUS_IDLE, so this pulse is also the arbiter's ownership grant.
            if (!psram_busy && !snapshot_source_pending &&
                !save_loader_accept && !save_loader_grant && clear_client_idle) begin
                busfsm_psram_bank_sel <= 1'b1; // die 1
                busfsm_psram_addr     <= bus_word_addr;

                if (bus_is_write) begin
                    busfsm_psram_write_en <= 1;
                    if (bus_byte_sel) begin
                        // High byte of PSRAM word
                        busfsm_psram_data_in   <= {bus_wdata[7:0], 8'h00};
                        busfsm_psram_write_high <= 1;
                        busfsm_psram_write_low  <= 0;
                    end else begin
                        // Low byte of PSRAM word
                        busfsm_psram_data_in   <= {8'h00, bus_wdata[7:0]};
                        busfsm_psram_write_high <= 0;
                        busfsm_psram_write_low  <= 1;
                    end
                end else begin
                    busfsm_psram_read_en    <= 1;
                    busfsm_psram_write_high <= 1;
                    busfsm_psram_write_low  <= 1;
                end

                bus_req_sent <= 1;
                bus_state <= BUS_SAVE_WAIT;
            end
        end

        BUS_SAVE_WAIT: begin
            if (bus_req_sent) begin
                bus_req_sent <= 0;
            end else if ((bus_is_write && !psram_busy) ||
                         (!bus_is_write && psram_read_avail)) begin
                if (!bus_is_write) begin
                    if (bus_byte_sel)
                        bus_out_rdata <= {24'h0, psram_data_out[15:8]};
                    else
                        bus_out_rdata <= {24'h0, psram_data_out[7:0]};
                end
                bus_state <= BUS_DONE;
            end
        end

        BUS_DONE: begin
            bus_out_done <= 1;
            bus_state    <= BUS_IDLE;
        end

        default: bus_state <= BUS_IDLE;
    endcase

    if (~pll_core_locked) begin
        bus_state    <= BUS_IDLE;
        bus_out_done <= 0;
        bus_req_sent <= 0;
    end
end

// ---- SDRAM Controller (ROM + EWRAM + Save State staging) ----
// Ch1: ROM reads from gba_top (OR save state staging reads during load Phase 2)
//      ROM loading writes from shared ingress (OR staging writes during load Phase 1)
// Ch2: EWRAM reads/writes from bus_out FSM
wire        sdram_rd_ready;
wire [31:0] sdram_rd_data;
wire [31:0] sdram_rd_data_second;

// GBA core ROM read signals (from gba_top)
wire        sdram_read_req_gba;
wire [24:0] sdram_read_addr_gba;

// Write interface — from shared APF ingress (active during boot)

// Save state staging SDRAM signals (from save_state_controller)
wire        ss_sdram_wr_req;
wire [24:0] ss_sdram_wr_addr;
wire [15:0] ss_sdram_wr_data;
wire        ss_sdram_rd_req;
wire [24:0] ss_sdram_rd_addr;
wire        ss_serving_active;

// Mux SDRAM ch1 write port: ROM loader OR save state staging writes
// ROM loading only at boot, staging writes only during gameplay. No overlap.
wire        sdram_wr_req_mux  = rom_loader_wr    | ss_sdram_wr_req;
wire [24:0] sdram_wr_addr_mux = ss_sdram_wr_req  ? ss_sdram_wr_addr : rom_loader_addr[25:1];
wire [15:0] sdram_wr_data_mux = ss_sdram_wr_req  ? ss_sdram_wr_data : rom_loader_data;

// Mux SDRAM ch1 read port: ROM reads OR staging reads
// During Phase 2 core is paused (sleep_savestate), no ROM reads conflict.
wire        sdram_rd_req_mux  = ss_serving_active ? ss_sdram_rd_req     : sdram_read_req_gba;
wire [24:0] sdram_rd_addr_mux = ss_serving_active ? ss_sdram_rd_addr    : sdram_read_addr_gba;

wire sdram_ready;
wire sdram_wr_pending;

// Ch3: rewind snapshot store (rewind_ctrl, Section 7)
wire        sdram_ch3_rd;
wire        sdram_ch3_wr;
wire [24:0] sdram_ch3_addr;
wire [63:0] sdram_ch3_din;
wire [63:0] sdram_ch3_dout;
wire        sdram_ch3_ready;

sdram_pocket sdram (
    .clk            ( clk_sys ),
    .clk_sdram      ( clk_sys_90 ),
    .reset          ( ~pll_core_locked ),

    // Ch1: Read interface — registered mux between ROM and save state staging
    .rd_req         ( sdram_rd_req_mux ),
    .rd_addr        ( sdram_rd_addr_mux ),
    .rd_data        ( sdram_rd_data ),
    .rd_data_second ( sdram_rd_data_second ),
    .rd_ready       ( sdram_rd_ready ),

    // Ch1: Write interface — muxed between ROM loader and staging writes
    .wr_req         ( sdram_wr_req_mux ),
    .wr_addr        ( sdram_wr_addr_mux ),
    .wr_data        ( sdram_wr_data_mux ),

    // Ch2: EWRAM read/write — from bus_out FSM
    .ch2_rd         ( sdram_ch2_rd ),
    .ch2_wr         ( sdram_ch2_wr ),
    .ch2_addr       ( sdram_ch2_addr ),
    .ch2_din        ( sdram_ch2_din ),
    .ch2_be         ( sdram_ch2_be ),
    .ch2_dout       ( sdram_ch2_dout ),
    .ch2_ready      ( sdram_ch2_ready ),

    // Ch3: rewind snapshots
    .ch3_rd         ( sdram_ch3_rd ),
    .ch3_wr         ( sdram_ch3_wr ),
    .ch3_addr       ( sdram_ch3_addr ),
    .ch3_din        ( sdram_ch3_din ),
    .ch3_dout       ( sdram_ch3_dout ),
    .ch3_ready      ( sdram_ch3_ready ),

    // Ready signal — high when SDRAM init complete
    .sdram_ready    ( sdram_ready ),
    .wr_pending     ( sdram_wr_pending ),

    // Physical SDRAM pins
    .dram_a         ( dram_a ),
    .dram_ba        ( dram_ba ),
    .dram_dq        ( dram_dq ),
    .dram_dqm       ( dram_dqm ),
    .dram_clk       ( dram_clk ),
    .dram_cke       ( dram_cke ),
    .dram_ras_n     ( dram_ras_n ),
    .dram_cas_n     ( dram_cas_n ),
    .dram_we_n      ( dram_we_n )
);

// Track ROM size — capture last byte address written during loading.
// MiSTer captures ioctl_addr at falling edge of cart_download; ioctl_addr
// is incremented after each write, so it points past the last byte.
// We emulate this: (last_byte_addr + 2) >> 2 gives past-the-end DWORD index.
reg [25:0] last_rom_byte_addr;
always @(posedge clk_sys) begin
    if (~pll_core_locked)
        last_rom_byte_addr <= 0;
    else if (rom_loader_wr)
        last_rom_byte_addr <= rom_loader_addr[25:0];
end
// No ROM word has arrived at all: nothing to run.
reg rom_any = 1'b0;
always @(posedge clk_sys) begin
    if (~pll_core_locked)   rom_any <= 1'b0;
    else if (rom_loader_wr) rom_any <= 1'b1;
end
// Forward declarations; the Game Pak bus is instantiated with the GBA reset.
wire        cart_play_s;            // Play Cartridge with a powered GBA Game Pak
wire [25:0] cart_rom_end;
// A Game Pak copy reports where the cartridge stopped driving the bus.
wire [24:0] max_rom_addr = cart_play_s ? {1'b0, cart_rom_end[25:2]}
                                       : (last_rom_byte_addr + 26'd2) >> 2;

// ---- Save Type Detection (MiSTer shift register during ROM download) ----
// Watches rom_loader_wr/data/addr during boot — no SDRAM reads needed.
// Detection results are ready by the time dataslot_allcomplete fires.
wire        det_flash_1m;
wire        det_eeprom;
wire [31:0] detected_cart_id;
wire        det_cart_id_valid;

save_type_detector save_det (
    .clk             ( clk_sys ),
    .reset           ( ~pll_core_locked ),

    // ROM download stream from shared APF ingress
    .rom_wr          ( rom_loader_wr ),
    .rom_data        ( rom_loader_data ),
    .rom_addr        ( rom_loader_addr ),

    // Results
    .flash_1m        ( det_flash_1m ),
    .eeprom          ( det_eeprom ),
    .cart_id         ( detected_cart_id ),
    .cart_id_valid   ( det_cart_id_valid )
);

// ---- Cart Quirk Database ----
// After save_type_detector captures cart_id, look up game-specific quirks.
// Quirk outputs feed gba_top ports in Step 5.5.
wire        quirk_sram;
wire        quirk_gpio;       // → specialmodule
wire        quirk_memory_remap; // → memory_remap
wire        quirk_sprite;     // → maxpixels
wire        quirk_tilt;       // the game reads a tilt sensor in the save area
wire        quirk_tilt_pad;   // ... and tilts in both directions

cart_quirks quirks (
    .clk           ( clk_sys ),
    .cart_id       ( detected_cart_id ),
    .valid         ( det_cart_id_valid ),
    .sram_quirk    ( quirk_sram ),
    .gpio_quirk    ( quirk_gpio ),
    .tilt_quirk    ( quirk_tilt ),
    .tilt_pad_quirk( quirk_tilt_pad ),
    .solar_quirk   (),
    .memory_remap  ( quirk_memory_remap ),
    .sprite_quirk  ( quirk_sprite )
);

// ---- RTC Clock Domain Crossing ----
// Pocket OS sends RTC via bridge command 0x0090 (clk_74a domain).
// CDC epoch seconds to clk_sys for gba_top's RTC_timestampIn/RTC_timestampNew.
wire [31:0] rtc_epoch_s;
wire        rtc_new_s;

sync_fifo #(.WIDTH(32)) rtc_sync (
    .clk_write   ( clk_74a ),
    .clk_read    ( clk_sys ),
    .write_en    ( rtc_valid ),
    .data        ( rtc_epoch_seconds ),
    .data_s      ( rtc_epoch_s ),
    .write_en_s  ( rtc_new_s )
);

// CDC for Pocket BCD date/time (used as fallback when no save RTC exists)
wire [63:0] rtc_bcd_s;
wire        rtc_bcd_new_s;

sync_fifo #(.WIDTH(64)) rtc_bcd_sync (
    .clk_write   ( clk_74a ),
    .clk_read    ( clk_sys ),
    .write_en    ( rtc_valid ),
    .data        ( {rtc_date_bcd, rtc_time_bcd} ),
    .data_s      ( rtc_bcd_s ),
    .write_en_s  ( rtc_bcd_new_s )
);

// Command 0x0090 is a one-shot boot notification.  Capture only the first
// complete event in clk_sys so duplicate notifications cannot re-anchor time.
reg [31:0] rtc_host_epoch;
reg [63:0] rtc_host_bcd;
reg        rtc_host_epoch_seen;
reg        rtc_host_bcd_seen;
reg        rtc_host_epoch_pulse;

always @(posedge clk_sys) begin
    rtc_host_epoch_pulse <= 1'b0;
    if (~pll_core_locked) begin
        rtc_host_epoch      <= 32'd0;
        rtc_host_bcd        <= 64'd0;
        rtc_host_epoch_seen <= 1'b0;
        rtc_host_bcd_seen   <= 1'b0;
    end else begin
        if (rtc_new_s && !rtc_host_epoch_seen) begin
            rtc_host_epoch       <= rtc_epoch_s;
            rtc_host_epoch_seen  <= 1'b1;
            rtc_host_epoch_pulse <= 1'b1;
        end
        if (rtc_bcd_new_s && !rtc_host_bcd_seen) begin
            rtc_host_bcd      <= rtc_bcd_s;
            rtc_host_bcd_seen <= 1'b1;
        end
    end
end

// ---- RTC Persistence ----
// Pocket keeps the standard cart save in slot 10 and a 16-byte RTC sidecar in
// slot 11. Legacy appended footers remain readable for one-launch migration.

// RTC outputs from gba_top (active during gameplay)
wire [31:0] rtc_timestamp_out;
wire [41:0] rtc_savedtime_out;
wire        rtc_inuse;

// Save size in clk_sys domain (cart save only, excludes RTC bytes)
// sram_quirk games may still use EEPROM for saves (e.g. Dragon Ball Z titles),
// so use the default 64 KB to ensure EEPROM data is persisted.
wire [23:0] save_size_sys = det_flash_1m  ? 24'h02_0000 :  // 128 KB
                                            24'h01_0000;   // 64 KB

wire [31:0] rtc_loaded_timestamp;
wire [41:0] rtc_loaded_savedtime;
wire        rtc_data_captured;
wire        rtc_record_present_sys;
wire        rtc_sidecar_present_sys;

wire [41:0] rtc_pocket_savedtime = {
    rtc_host_bcd[55:48], rtc_host_bcd[44:40], rtc_host_bcd[37:32],
    rtc_host_bcd[26:24], rtc_host_bcd[21:16], rtc_host_bcd[14:8],
    rtc_host_bcd[6:0]
};
rtc_persistence rtc_store (
    .clk                   ( clk_sys ),
    .reset_n               ( pll_core_locked ),
    .loader_accept         ( save_loader_accept ),
    .loader_addr           ( save_loader_addr ),
    .loader_data           ( save_loader_data ),
    .save_size             ( save_size_sys ),
    .finalize_load         ( dataslot_allcomplete_s && save_load_finalized &&
                             rtc_host_epoch_seen && rtc_host_bcd_seen ),
    .host_epoch            ( rtc_host_epoch ),
    .host_savedtime        ( rtc_pocket_savedtime ),
    .loaded_timestamp      ( rtc_loaded_timestamp ),
    .loaded_savedtime      ( rtc_loaded_savedtime ),
    .load_complete         ( rtc_data_captured ),
    .stored_record_present ( rtc_record_present_sys ),
    .sidecar_present       ( rtc_sidecar_present_sys ),
    .sidecar_record_valid  ( ),
    .legacy_record_valid   ( ),
    .unloader_accept       ( save_unloader_accept ),
    .unloader_addr         ( save_unloader_addr ),
    .live_timestamp        ( rtc_timestamp_out ),
    .live_savedtime        ( rtc_savedtime_out ),
    .unloader_word         ( rtc_unload_word )
);

// Assert rtc_save_loaded after boot completes, RTC data captured, AND epoch received.
// All three are levels (stay high once set), so order of 0x008F vs 0x0090 doesn't matter.
// This ensures RTC_timestamp is valid before gba_gpioRTCSolarGyro computes diffSeconds.
reg rtc_save_loaded;
always @(posedge clk_sys) begin
    if (~pll_core_locked)
        rtc_save_loaded <= 0;
    else if (dataslot_allcomplete_s && rtc_data_captured &&
             rtc_host_epoch_seen && rtc_host_bcd_seen)
        rtc_save_loaded <= 1;
end

// ---- CDC: dataslot_allcomplete → clk_sys ----
wire dataslot_allcomplete_s;
synch_3 s_allcomplete(dataslot_allcomplete, dataslot_allcomplete_s, clk_sys);

// ---- GBA Reset ----
// Core stays in reset until PLL locks AND all data slots finish loading.
// Save detection and quirk lookup complete during download (before allcomplete).
// reset_n is in clk_74a domain — synchronize to clk_sys before use.
synch_3 s_reset_n(reset_n, reset_n_s, clk_sys);

wire core_reset_s;
synch_3 s_core_reset(core_reset, core_reset_s, clk_sys);

// ---- Game Pak bus (Play Cartridge) ----
// The ROM is copied into SDRAM once after the data slots are done, while the
// GBA is still in reset. During play the memory mux sends the game's accesses
// to the save window and to 0x0D... (EEPROM) straight to the cartridge.
wire        osnotify_cart_play;
wire        osnotify_cart_sel;
wire [127:0] cart_hdr_text;     // header 0xA0..0xAF: title, game code
wire        cart_enable = cart_play_s & reset_n_s & pll_core_locked;
wire        cart_copy_done;
wire        cart_copy_ok;
wire        cart_wr_valid;
wire        cart_req, cart_rnw, cart_sram, cart_gpio, cart_done, cart_burst;
wire [13:0] cart_id;
wire        cart_mismatch;
wire [23:0] cart_addr;
wire [15:0] cart_wdata, cart_rdata;
wire        cart_wr_ready = ~sdram_wr_pending & ~ss_sdram_wr_req;
assign      cart_copy_wr  = cart_wr_valid & cart_wr_ready;
// Play Cartridge was picked, but the host reports no powered GBA Game Pak
// (empty slot, Game Boy cartridge, adapter). Nothing is loaded then, so the
// GBA stays in reset and the display shows a yellow bar instead of a BIOS
// that waits for a ROM that never comes.
wire        cart_sel_s;
// The same holds when the host loaded no ROM and did not announce a Game Pak
// either, whatever its notice said.
wire        cart_nopak     = (cart_sel_s | (dataslot_allcomplete_s & ~rom_any)) & ~cart_play_s;
// The game starts once the Game Pak's ROM has been copied, the save chip has
// been read and its contents are in a file on the SD card. A backup that fails
// does not keep the game from starting: the cartridge itself is untouched.
wire        cart_protect_s;     // "Protect Cartridge Save" is on
wire        backup_done_sys;
wire        backup_bad;         // the backup failed: shown for a moment
wire        cart_boot_wait = (cart_play_s & ~(cart_copy_done & cart_copy_ok & backup_done_sys)) | cart_nopak;
wire        imp_req, imp_rnw, imp_sram, imp_burst, imp_finished, imp_blank;
wire [15:0] imp_addr;
wire [7:0]  imp_wdata;
wire        imp_start  = cart_play_s & cart_copy_done & cart_copy_ok & save_mem_ready & reset_n_s;
wire        imp_active = imp_start & ~imp_finished;
// Loading screen while the ROM is copied. The ROM's size is not known before
// the copy ends, so the screen counts the megabytes copied so far, and the
// cartridge fills half of what is left with every doubling: half full at
// 4 MB, three quarters at 8 MB, seven eighths at 16 MB. It never falls back.
// cart_rom_end follows the copy and stops behind the last block the Game Pak
// drove, so the count ends on the ROM's size.
wire        cart_load_on  = cart_boot_wait;
wire        cart_load_save = cart_play_s & cart_copy_done & cart_copy_ok & ~backup_bad;
// 1 the copy failed, 2 no Game Pak, 3 the backup of its save failed
wire [1:0]  cart_load_err = cart_nopak ? 2'd2 : (cart_copy_done & ~cart_copy_ok) ? 2'd1 :
                            backup_bad ? 2'd3 : 2'd0;
wire [7:0]  cart_load_progress = cart_rom_end[25] ? 8'hFF :
                                 cart_rom_end[24] ? {3'b111, cart_rom_end[23:19]} :
                                 cart_rom_end[23] ? {3'b110, cart_rom_end[22:18]} :
                                 cart_rom_end[22] ? {2'b10,  cart_rom_end[21:16]} :
                                                    {1'b0,   cart_rom_end[21:15]};
wire [5:0]  cart_load_mbytes = cart_rom_end[25:20];

synch_3 s_cart_play(osnotify_cart_play, cart_play_s, clk_sys);
synch_3 s_cart_sel(osnotify_cart_sel, cart_sel_s, clk_sys);

cart_bus cart (
    .clk        ( clk_sys ),
    .enable     ( cart_enable ),

    .copy_start ( dataslot_allcomplete_s ),
    .copy_busy  ( ),
    .copy_done  ( cart_copy_done ),
    .copy_ok    ( cart_copy_ok ),
    .cart_id    ( cart_id ),
    .hdr_text   ( cart_hdr_text ),
    .wr_valid   ( cart_wr_valid ),
    .wr_ready   ( cart_wr_ready ),
    .wr_addr    ( cart_copy_addr ),
    .wr_data    ( cart_copy_data ),
    .rom_end    ( cart_rom_end ),

    // the save import owns the bus before the game starts
    .req        ( imp_active ? imp_req : (cart_req & cart_req_q) ),  // one clock late: cart_block is valid
    .rnw        ( imp_active ? imp_rnw : (cart_rnw | cart_block) ),
    .sram       ( imp_active ? imp_sram : cart_sram ),
    .burst      ( imp_active ? imp_burst : cart_burst ),
    .addr       ( !imp_active ? cart_addr : imp_sram ? {8'd0, imp_addr} : 24'hFFFF80 ),  // EEPROM: 0x0DFFFF00
    .wdata      ( imp_active ? {8'd0, imp_wdata} : cart_wdata ),
    .done       ( cart_done ),
    .rdata      ( cart_rdata ),

    .ad_out     ( cart_ad_out ),
    .ad_oe      ( cart_ad_oe ),
    .ad_in      ( {cart_tran_bank2, cart_tran_bank3} ),
    .ah_out     ( cart_ah_out ),
    .ah_oe      ( cart_ah_oe ),
    .ah_in      ( cart_tran_bank1 ),
    .cs_n       ( cart_cs_n ),
    .cs2_n      ( cart_cs2_n ),
    .rd_n       ( cart_rd_n ),
    .wr_n       ( cart_wr_n ),
    .pins_on    ( cart_pins_on )
);

// ---- Game Pak save backup ----
// After the ROM copy the save chip is read into the save RAM, the export path
// takes its verified snapshot, and the Pocket is asked to write that snapshot
// to a file on the SD card. The save RAM is otherwise unused with a Game Pak.
cart_save_import save_import (
    .clk      ( clk_sys ),
    .start    ( imp_start ),
    .flash_1m ( det_flash_1m ),
    .eeprom   ( det_eeprom ),
    .protect  ( cart_protect_s ),
    .req      ( imp_req ),
    .rnw      ( imp_rnw ),
    .sram     ( imp_sram ),
    .burst    ( imp_burst ),
    .addr     ( imp_addr ),
    .wdata    ( imp_wdata ),
    .done     ( cart_done ),
    .rdata    ( cart_rdata[7:0] ),
    .wr       ( imp_wr ),
    .wr_addr  ( imp_wr_addr ),
    .wr_data  ( imp_wr_data ),
    .wr_idle  ( bus_client_idle && clear_client_idle && !psram_busy &&
                !snapshot_source_pending && !save_loader_wr && !save_loader_grant ),
    .finished ( imp_finished ),
    .size     ( imp_size ),
    .blank    ( imp_blank )
);

// A save chip that reads the same byte everywhere is empty, or there is none:
// no file. Whatever happens to the file, the game starts: after 10 s at the
// latest, and a failed backup shows red for 2.7 s first.
wire bk_start_74, bk_finished_74, bk_finished_s, bk_failed_74, bk_failed_s;
wire bk_cmd_open, bk_cmd_write, bk_cmd_done;
wire [2:0] bk_cmd_err;
reg        backup_done_r = 1'b0;
reg        backup_bad_r  = 1'b0;
reg [29:0] backup_timer  = 30'd0;
reg  [7:0] backup_sized_q = 8'd0;
assign backup_done_sys = backup_done_r;
assign backup_bad      = backup_bad_r;
assign backup_sized    = imp_start & imp_finished & ~backup_done_r;
assign backup_phase    = backup_sized & backup_sized_q[7];
always @(posedge clk_sys) begin
    backup_sized_q <= backup_sized ? {backup_sized_q[6:0], 1'b1} : 8'd0;
    if (!imp_start) begin
        backup_done_r <= 1'b0;
        backup_bad_r  <= 1'b0;
        backup_timer  <= 30'd0;
    end else if (!backup_done_r) begin
        backup_timer <= backup_timer + 1'b1;
        if (backup_bad_r) begin
            if (backup_timer[28])
                backup_done_r <= 1'b1;
        end else if (imp_finished & (imp_blank | (bk_finished_s & ~bk_failed_s))) begin
            backup_done_r <= 1'b1;
        end else if ((bk_finished_s & bk_failed_s) | (imp_finished & save_snapshot_failed) | (&backup_timer)) begin
            backup_bad_r <= 1'b1;
            backup_timer <= 30'd0;
        end
    end
end
synch_3 s_bk_start(backup_phase & ~imp_blank & ~backup_bad_r, bk_start_74, clk_74a);
synch_3 s_bk_finished(bk_finished_74, bk_finished_s, clk_sys);
synch_3 s_bk_failed(bk_failed_74, bk_failed_s, clk_sys);

cart_backup backup (
    .clk            ( clk_74a ),
    .start          ( bk_start_74 & save_snapshot_ready_74 ),
    .title          ( cart_hdr_text[31:0] ),
    .checksum       ( {2'b00, cart_id} ),
    .ring           ( rtc_epoch_seconds[18:16] ),
    .long_ring      ( rtc_epoch_seconds[23:21] ),
    .bytes          ( backup_bytes_74 ),
    .finished       ( bk_finished_74 ),
    .failed         ( bk_failed_74 ),
    .bridge_addr    ( bridge_addr ),
    .bridge_rd      ( bridge_rd ),
    .bridge_rd_data ( bk_bridge_rd_data ),
    .cmd_open       ( bk_cmd_open ),
    .cmd_write      ( bk_cmd_write ),
    .cmd_done       ( bk_cmd_done ),
    .cmd_err        ( bk_cmd_err )
);

// The save chip erases and programs in real time, but the game counts its
// timeouts in emulated time. Hold fast-forward off for about 0.67 s after
// each write to the save chip. The same window keeps save states (sleep,
// Memories) and rewind away: a state is never taken or loaded in the middle
// of a Flash or EEPROM command sequence, so a game that wakes up on a chip
// that lost power in between does not continue half a sequence.
reg [25:0] cart_ff_hold_count = 26'd0;
reg        cart_ff_hold = 1'b0;         // registered: it gates save states and rewind
reg        cart_req_q = 1'b0;

// "Protect Cartridge Save": a blocked write goes out as a read, so the
// save chip never sees a write strobe. GPIO (clock) writes still pass.
// A 128K Flash needs command writes to be read at all (chip ID, bank
// switch), so for it only the harmless command shapes pass, and the write
// behind a blocked program or erase command is blocked whatever it is.
// Other cartridges get no write at all; with Flash 64K or EEPROM the game
// then cannot read its save either, with SRAM it can.
wire [7:0] cart_wd8   = cart_wdata[7:0];
wire       cart_a5555 = (cart_addr[15:0] == 16'h5555);
wire       cart_fl_ok = (cart_a5555 && (cart_wd8 == 8'hAA || cart_wd8 == 8'h90 ||
                                        cart_wd8 == 8'hF0 || cart_wd8 == 8'hB0)) ||
                        (cart_addr[15:0] == 16'h2AAA && cart_wd8 == 8'h55) ||
                        (cart_addr[15:0] == 16'h0000 && cart_wd8[7:1] == 7'd0);
wire       cart_fl_kill = cart_a5555 && (cart_wd8 == 8'hA0 || cart_wd8 == 8'h80);
reg        cart_block   = 1'b0;
reg        cart_wp_skip = 1'b0;
always @(posedge clk_sys) begin
    if (cart_req && !cart_req_q) begin
        cart_block <= ~cart_rnw & ~cart_gpio &
                      (cart_mismatch |
                       (cart_protect_s & (~cart_sram | ~det_flash_1m | ~cart_fl_ok | cart_wp_skip)));
        if (cart_sram && !cart_rnw)
            cart_wp_skip <= cart_fl_kill;
    end
end

always @(posedge clk_sys) begin
    cart_req_q <= cart_req;
    cart_ff_hold <= |cart_ff_hold_count;
    if (cart_req && !cart_req_q && !cart_gpio && !cart_rnw) begin
        cart_ff_hold_count <= {26{1'b1}};
        cart_ff_hold       <= 1'b1;
    end else if (|cart_ff_hold_count)
        cart_ff_hold_count <= cart_ff_hold_count - 1'b1;
end


// RTC games known from the quirk list, and games that brought an RTC sidecar
// (a ROM hack detected in an earlier session), wait for the offline catch-up.
// The sidecar arrives with the data slots, so this never changes after the
// GBA has been released. Other games start at once; a ROM hack is detected
// by its first RTC command.
wire rtc_required_sys = quirk_gpio | rtc_sidecar_present_sys;

// RTC games remain reset until offline catch-up has committed its shadow
// calendar atomically. Non-RTC games do not depend on host RTC delivery.
//
// Host resets (Pocket 0x0010 and the core menu reset) are deferred until any
// in-flight flash program/erase burst has drained.  Resetting gba_memorymux
// mid-FLASH_WRITEBLOCK abandons the burst and leaves a half-erased sector that
// the save export would then copy to the SD card.
reset_drain_gate reset_drain (
    .clk        ( clk_sys ),
    .reset_req  ( ~reset_n_s | core_reset_s ),
    .bus_idle   ( bus_client_idle ),
    .pause      ( reset_drain_pause ),
    .quiesced   ( reset_drain_quiesced )
);

wire reset_gba = ~pll_core_locked | ~dataslot_allcomplete_s |
                 ((~reset_n_s | core_reset_s) & reset_drain_quiesced) |
                 ~save_mem_ready | cart_boot_wait |
                 (rtc_required_sys & ~rtc_init_done);

// ---- BIOS Loading via shared APF ingress → gba_top internal BRAM ----
// BIOS (16 KB) loads from data slot 4 at address 0x3xxxxxxx
// BIOS 16→32 converter — gba_top has internal 4096×32-bit BIOS BRAM.
// The ingress outputs 16-bit words; we buffer pairs to write 32-bit.
reg [15:0] bios_buf;
reg [31:0] bios_32_data;
reg [11:0] bios_32_addr;
reg        bios_32_wr;

always @(posedge clk_sys) begin
    bios_32_wr <= 0;
    if (bios_loader_wr) begin
        if (bios_loader_addr[1]) begin  // Second 16-bit word → write 32-bit
            bios_32_data <= {bios_loader_data, bios_buf};
            bios_32_addr <= bios_loader_addr[13:2];
            bios_32_wr   <= 1;
        end else begin
            bios_buf <= bios_loader_data;  // First 16-bit word → buffer
        end
    end
end

// Track whether BIOS was loaded
reg bios_loaded;
always @(posedge clk_sys) begin
    if (~pll_core_locked)
        bios_loaded <= 0;
    else if (bios_loader_wr)
        bios_loaded <= 1;
end

assign dbg_tx = 1'bZ;
assign user1 = 1'bZ;
assign aux_scl = 1'bZ;
assign vpll_feed = 1'bZ;


// ============================================================
// Section 1: PLL & Clock Generation
// ============================================================

wire    clk_sys;            // ~100.66 MHz — GBA core domain
wire    clk_sys_90;         // ~100.66 MHz, ~248 deg (6831 ps) — SDRAM clock (DDR-forwarded to pin)
wire    clk_vid;            // 8.388608 MHz — video pixel clock (2× GBA dot clock)
wire    clk_vid_90;         // 8.388608 MHz, 90 deg — video DDR
wire    pll_core_locked;
wire    pll_core_locked_s;
synch_3 s01(pll_core_locked, pll_core_locked_s, clk_74a);

mf_pllbase mp1 (
    .refclk     ( clk_74a ),
    .rst        ( 0 ),
    .outclk_0   ( clk_sys ),
    .outclk_1   ( clk_sys_90 ),
    .outclk_2   ( clk_vid ),
    .outclk_3   ( clk_vid_90 ),
    .locked     ( pll_core_locked )
);


// ============================================================
// Section 2: Bridge Command Handler
// ============================================================

wire            reset_n;
wire    [31:0]  cmd_bridge_rd_data;

wire            status_boot_done  = pll_core_locked_s;
wire            status_setup_done = pll_core_locked_s;
wire            status_running    = reset_n;

wire            dataslot_requestread;
wire    [15:0]  dataslot_requestread_id;
wire            cart_export_ready_s;
wire            cart_export_failed_s;
wire            rtc_export_ready_s;

// Export authorization crosses as sticky levels.  The bridge handler holds its
// request until acknowledged, so these synchronizers have ample time to settle.
synch_3 cart_export_ready_sync (
    .i    ( cart_export_ready_sys ),
    .o    ( cart_export_ready_s ),
    .clk  ( clk_74a ),
    .rise ( ),
    .fall ( )
);
synch_3 cart_export_failed_sync (
    .i    ( save_load_failed | save_snapshot_failed ),
    .o    ( cart_export_failed_s ),
    .clk  ( clk_74a ),
    .rise ( ),
    .fall ( )
);
synch_3 rtc_export_ready_sync (
    .i    ( rtc_export_ready_sys ),
    .o    ( rtc_export_ready_s ),
    .clk  ( clk_74a ),
    .rise ( ),
    .fall ( )
);

// Feed the registered request level back as ACK.  The first ST_PARSE cycle
// latches the slot ID; the second evaluates the matching result.  A constant
// ACK would sample the previous request's ID and can authorize the wrong slot.
wire            dataslot_requestread_ack = dataslot_requestread;
reg     [1:0]   dataslot_requestread_result;
always @(*) begin
    dataslot_requestread_result = 2'd1; // Unknown slots are never exportable.
    if (!pll_core_locked_s) begin
        dataslot_requestread_result = 2'd2;
    end else begin
        case (dataslot_requestread_id)
        16'd10: begin
            // A terminal import failure must win if the independently
            // synchronized ready level takes an extra cycle to fall.
            if (cart_export_failed_s)
                dataslot_requestread_result = 2'd1;
            else if (cart_export_ready_s)
                dataslot_requestread_result = 2'd0;
            else
                dataslot_requestread_result = 2'd2;
        end
        16'd11: dataslot_requestread_result = rtc_export_ready_s ? 2'd0 : 2'd2;
        // Game Pak save backup: the core itself asks for this file to be
        // written and holds its data ready before it does.
        16'd20: dataslot_requestread_result = 2'd0;
        // Play time: the record is in registers and can be read at any time.
        16'd13: dataslot_requestread_result = 2'd0;
        default: dataslot_requestread_result = 2'd1;
        endcase
    end
end

wire            dataslot_requestwrite;
wire    [15:0]  dataslot_requestwrite_id;
wire    [31:0]  dataslot_requestwrite_size;
wire            dataslot_requestwrite_ack = 1;
wire            dataslot_requestwrite_ok = 1;

wire            dataslot_update;
wire    [15:0]  dataslot_update_id;
wire    [31:0]  dataslot_update_size;

wire            dataslot_allcomplete;

wire    [31:0]  rtc_epoch_seconds;
wire    [31:0]  rtc_date_bcd;
wire    [31:0]  rtc_time_bcd;
wire            rtc_valid;

wire            savestate_supported = 1;
wire    [31:0]  savestate_addr = 32'h40000000;
wire    [31:0]  savestate_size = 32'h60D18;       // 0x18346 addr-units × 4 bytes
wire    [31:0]  savestate_maxloadsize = 32'h60D18;

wire            savestate_start;
wire            savestate_start_ack;
wire            savestate_start_busy;
wire            savestate_start_ok;
wire            savestate_start_err;

wire            savestate_load;
wire            savestate_load_ack;
wire            savestate_load_busy;
wire            savestate_load_ok;
wire            savestate_load_err;

wire            osnotify_inmenu;
wire            osnotify_slot_power;
wire            osnotify_docked;

wire    [9:0]   datatable_addr;
wire            datatable_wren;
wire    [31:0]  datatable_data;
wire    [31:0]  datatable_q;

// Datatable Port A drive registers (one-shot write FSM drives these)
reg  [9:0]  datatable_addr_r;
reg         datatable_wren_r;
reg  [31:0] datatable_data_r;

assign datatable_addr = datatable_addr_r;
assign datatable_wren = datatable_wren_r;
assign datatable_data = datatable_data_r;

core_bridge_cmd icb (

    .clk                    ( clk_74a ),
    .reset_n                ( reset_n ),

    .bridge_endian_little   ( bridge_endian_little ),
    .bridge_addr            ( bridge_addr ),
    .bridge_rd              ( bridge_rd ),
    .bridge_rd_data         ( cmd_bridge_rd_data ),
    .bridge_wr              ( bridge_wr ),
    .bridge_wr_data         ( bridge_wr_data ),

    .status_boot_done       ( status_boot_done ),
    .status_setup_done      ( status_setup_done ),
    .status_running         ( status_running ),

    .dataslot_requestread       ( dataslot_requestread ),
    .dataslot_requestread_id    ( dataslot_requestread_id ),
    .dataslot_requestread_ack   ( dataslot_requestread_ack ),
    .dataslot_requestread_result( dataslot_requestread_result ),

    .dataslot_requestwrite      ( dataslot_requestwrite ),
    .dataslot_requestwrite_id   ( dataslot_requestwrite_id ),
    .dataslot_requestwrite_size ( dataslot_requestwrite_size ),
    .dataslot_requestwrite_ack  ( dataslot_requestwrite_ack ),
    .dataslot_requestwrite_ok   ( dataslot_requestwrite_ok ),

    .dataslot_update            ( dataslot_update ),
    .dataslot_update_id         ( dataslot_update_id ),
    .dataslot_update_size       ( dataslot_update_size ),

    .dataslot_allcomplete   ( dataslot_allcomplete ),

    .rtc_epoch_seconds      ( rtc_epoch_seconds ),
    .rtc_date_bcd           ( rtc_date_bcd ),
    .rtc_time_bcd           ( rtc_time_bcd ),
    .rtc_valid              ( rtc_valid ),

    .savestate_supported    ( savestate_supported ),
    .savestate_addr         ( savestate_addr ),
    .savestate_size         ( savestate_size ),
    .savestate_maxloadsize  ( savestate_maxloadsize ),

    .savestate_start        ( savestate_start ),
    .savestate_start_ack    ( savestate_start_ack ),
    .savestate_start_busy   ( savestate_start_busy ),
    .savestate_start_ok     ( savestate_start_ok ),
    .savestate_start_err    ( savestate_start_err ),

    .savestate_load         ( savestate_load ),
    .savestate_load_ack     ( savestate_load_ack ),
    .savestate_load_busy    ( savestate_load_busy ),
    .savestate_load_ok      ( savestate_load_ok ),
    .savestate_load_err     ( savestate_load_err ),

    .osnotify_inmenu        ( osnotify_inmenu ),
    .osnotify_cart_play     ( osnotify_cart_play ),
    .osnotify_cart_sel      ( osnotify_cart_sel ),
    .osnotify_slot_power    ( osnotify_slot_power ),
    .osnotify_docked        ( osnotify_docked ),

    .datatable_addr         ( datatable_addr ),
    .datatable_wren         ( datatable_wren ),
    .datatable_data         ( datatable_data ),
    .datatable_q            ( datatable_q ),

    .target_openfile        ( bk_cmd_open ),
    .target_write           ( bk_cmd_write ),
    .target_length          ( {14'd0, backup_bytes_74} ),
    .target_done            ( bk_cmd_done ),
    .target_err             ( bk_cmd_err )

);


// ============================================================
// Section 3: Bridge Read Mux
// ============================================================

wire [31:0] ss_bridge_rd_data;
wire [31:0] pt_bridge_rd_data;

always @(*) begin
    casex (bridge_addr)
    32'h2xxxxxxx: bridge_rd_data <= save_read_bridge_data;
    32'h4xxxxxxx: bridge_rd_data <= ss_bridge_rd_data;
    32'h6xxxxxxx: bridge_rd_data <= bk_bridge_rd_data;     // file name of the Game Pak save backup
    32'h7xxxxxxx: bridge_rd_data <= pt_bridge_rd_data;     // play time record (play_clock.sv)
    32'hF8xxxxxx: bridge_rd_data <= cmd_bridge_rd_data;
    default:      bridge_rd_data <= 0;
    endcase
end


// ---- Datatable writes: communicate cart-save, RTC-sidecar and play time sizes ----
// Pocket reads these values on exit. Go round the size words continuously
// so each value is restored if host bookkeeping overwrites it.

// CDC: gpio/RTC selectors from clk_sys → clk_74a (stable after download)
wire gpio_quirk_s;
synch_3 gpio_quirk_sync (
    .i   ( quirk_gpio ),
    .o   ( gpio_quirk_s ),
    .clk ( clk_74a )
);

wire rtc_inuse_s;
synch_3 rtc_inuse_sync (
    .i   ( rtc_inuse ),
    .o   ( rtc_inuse_s ),
    .clk ( clk_74a )
);

wire rtc_record_present_s;
synch_3 rtc_record_present_sync (
    .i   ( rtc_record_present_sys ),
    .o   ( rtc_record_present_s ),
    .clk ( clk_74a )
);

// Save size for datatable (Pocket-specific: must declare size at boot)
// MiSTer determines save_sz at runtime from bus activity; we can't do that.
// Use safe upper bounds based on flash_1m:
//   flash_1m   → 131072 (128K Flash, packed 1:1 in PSRAM die 1)
//   default    → 65536 (covers SRAM 32K, Flash 64K, EEPROM 8K — packed)
// sram_quirk games still get 64 KB: the quirk only disables SRAM/Flash at 0xE,
// but many (e.g. Dragon Ball Z titles) use EEPROM at 0xD for actual saves.
// bus_out FSM packs save bytes densely (1 byte per PSRAM byte), so these
// sizes match the actual save type sizes. No 4× DWORD expansion.
// Cart save stays canonical; RTC gets an independent 16-byte size entry.
// RTC detected during play (ROM hacks outside the quirk list) also enables
// the RTC record. This relies on Pocket reading the slot size again when it
// writes the save; if it only reads it at boot, such a game simply starts
// from the Pocket clock next time, which is the correct time anyway.
wire        rtc_active = gpio_quirk_s | rtc_inuse_s;
wire [31:0] save_size_bytes = flash_1m_s ? 32'h0002_0000 : 32'h0001_0000;
wire [31:0] rtc_size_bytes = (rtc_active | rtc_record_present_s) ? 32'd16 : 32'd0;

// The play time record is 16 bytes. Without a size the Pocket writes no file
// for a game that has none yet. A game from a cartridge has no ROM file to
// name the record after, so the slot stays empty there.
wire [31:0] playtime_size_bytes = osnotify_cart_play ? 32'd0 : 32'd16;

// Continuously go round the size words on datatable port A.
// Writing every cycle is intentional: the Pocket OS may write to the same
// datatable address via port B during bookkeeping, overwriting a one-shot value.
// Continuous writes ensure the core's value is always current when the OS reads
// it on core exit for save writeback. This is just a BRAM write port — no cost.
// Matches the pattern used by the GBC reference core (budude2/openfpga-GBC).
reg [1:0] datatable_select;
always @(posedge clk_74a) begin
    if (~pll_core_locked_s) begin
        datatable_addr_r <= 10'd0;
        datatable_data_r <= 32'd0;
        datatable_wren_r <= 1'b0;
        datatable_select <= 2'd0;
    end else begin
        case (datatable_select)
        2'd0: begin
            datatable_addr_r <= 10'd5;      // Save slot index 2: 2*2+1 = 5
            datatable_data_r <= save_size_bytes;
        end
        2'd1: begin
            datatable_addr_r <= 10'd7;      // RTC slot index 3: 3*2+1 = 7
            datatable_data_r <= rtc_size_bytes;
        end
        default: begin
            datatable_addr_r <= 10'd13;     // Play Time slot index 6: 6*2+1 = 13
            datatable_data_r <= playtime_size_bytes;
        end
        endcase
        datatable_wren_r <= 1'b1;
        datatable_select <= datatable_select == 2'd2 ? 2'd0 : datatable_select + 2'd1;
    end
end


// ---- Interact menu config registers (clk_74a domain) ----
// The menu is kept short on purpose. Fixed instead of selectable: fast-forward
// rendering waits for complete lines ("Stable"), rewind is always on with a
// snapshot every 0.25 s (15 s back) and there is no button turbo. Color
// correction was removed for the macro player; the Pocket's GBA display
// modes correct the colors instead.
reg ff_toggle = 0;          // 0 = Hold, 1 = Toggle
// Every list in interact.json numbers its options 0, 1, 2 in menu order, so
// an option's value equals its position and it does not matter which of the
// two the Pocket takes "defaultval" (or a stored setting) to be.
reg [1:0] ff_speed = 2'd1;  // 0 = 0.5x (slow motion), 1 = 2x, 2 = 3x
reg cart_protect = 0;       // 1 = never write to the cartridge's save chip
reg [2:0] brightness = 3'd0; // 0 = 100 %, 1 = 50 %, 2 = 25 %, 3 = 10 %, 4 = 5 % (picture_dim.sv)
reg cpu_turbo = 0;          // "Reduce Slowdown": 1 = the CPU runs as fast as it can, picture and sound keep their speed
reg [2:0] solar_level = 3'd4; // "Boktai Sunlight": light on the solar sensor of Boktai: 0 = dark .. 7 = full sun
reg fill_screen = 0;        // "Fill Screen": 1 = the picture is stretched over the whole screen (Pocket or TV)
reg [1:0] time_mode = 2'd0; // "Show Time", text in the corner: 0 = none, 1 = clock, 2 = this session, 3 = total play time


reg [13:0] reset_counter = 0;
wire       core_reset = (reset_counter != 0);

always @(posedge clk_74a) begin
    if (reset_counter != 0)
        reset_counter <= reset_counter - 1;

    if (bridge_wr) begin
        casex (bridge_addr)
        32'hF0000000: reset_counter <= 14'd8000;  // ~108 us at 74.25 MHz
        // Values a Pocket may still hold from the longer v0.2.0 lists fall
        // back to a remaining option: Mode "Disabled" (2) -> Hold. Fast
        // Forward Speed has a new interact id, so its
        // stored value is dropped and the default (2x) applies.
        32'h80: ff_toggle      <= (bridge_wr_data[1:0] == 2'd1);
        32'h94: brightness     <= bridge_wr_data[2:0];
        32'h9C: cart_protect   <= bridge_wr_data[0];
        32'h90: ff_speed       <= bridge_wr_data[1:0];
        32'hA0: cpu_turbo      <= bridge_wr_data[0];
        32'hA4: solar_level    <= bridge_wr_data[2:0];
        32'hA8: fill_screen    <= bridge_wr_data[0];
        32'hB0: time_mode      <= bridge_wr_data[1:0];
        endcase
    end
end

// "Fill Screen": the entries of video.json "scaler_modes" are the same picture
// in the GBA's own 3:2, stretched over the Pocket's 10:9 screen and stretched
// to 16:9 for a TV. The Pocket tells whether it sits in the Dock (0x00B2), so
// one setting fills whichever screen is in use. scripts/validate_project.py
// checks these numbers against video.json.
localparam [2:0] SLOT_ORIGINAL    = 3'd0;   // 3:2
localparam [2:0] SLOT_FILL_POCKET = 3'd1;   // 10:9
localparam [2:0] SLOT_FILL_DOCK   = 3'd2;   // 16:9
reg [2:0] scaler_slot = SLOT_ORIGINAL;
always @(posedge clk_74a)
    scaler_slot <= !fill_screen    ? SLOT_ORIGINAL  :
                   osnotify_docked ? SLOT_FILL_DOCK : SLOT_FILL_POCKET;
wire [2:0] scaler_slot_v;
synch_3 #(.WIDTH(3)) scaler_slot_sync(scaler_slot, scaler_slot_v, clk_vid);

// ---- Clock and play time (menu "Show Time") ----
// Play time runs while the GBA is out of reset and the Pocket's menu is closed.
reg  gba_running = 1'b0;
always @(posedge clk_sys) gba_running <= ~reset_gba;

// ---- Rumble (rumble_pak.sv) ----
// The game's motor line goes to the cartridge slot when the game comes from a
// file and the Pocket gives the slot power. A reset drops the line, so a
// motor that was on is switched off.
wire gba_rumble;
wire slot_power_s;
synch_3 slot_power_sync(osnotify_slot_power, slot_power_s, clk_sys);
rumble_pak rumble (
    .clk    ( clk_sys ),
    .enable ( slot_power_s & ~cart_play_s ),
    .motor  ( gba_rumble & gba_running ),
    .drive  ( rumble_drive ),
    .ad     ( rumble_ad ),
    .cs_n   ( rumble_cs_n ),
    .wr_n   ( rumble_wr_n )
);
wire gba_running_74;
synch_3 gba_running_sync(gba_running, gba_running_74, clk_74a);

// The text changes once a minute at most and the overlay takes it once per
// frame, so it crosses to the video clock without a synchronizer.
wire [2:0]  time_len;
wire [23:0] time_txt;
play_clock play_time (
    .clk            ( clk_74a ),
    .mode           ( time_mode ),
    .rtc_valid      ( rtc_valid ),
    .rtc_time_bcd   ( rtc_time_bcd[23:0] ),
    .running        ( gba_running_74 & ~osnotify_inmenu ),
    .bridge_wr      ( bridge_wr ),
    .bridge_rd      ( bridge_rd ),
    .bridge_addr    ( bridge_addr ),
    .bridge_wr_data ( bridge_wr_data ),
    .bridge_rd_data ( pt_bridge_rd_data ),
    .disp_len       ( time_len ),
    .disp_txt       ( time_txt )
);

// ---- CDC: menu config → clk_sys ----
wire ff_toggle_s;
synch_3 ff_toggle_sync(ff_toggle, ff_toggle_s, clk_sys);

synch_3 cart_protect_sync(cart_protect, cart_protect_s, clk_sys);

wire [1:0] ff_speed_s;
synch_3 #(.WIDTH(2)) ff_speed_sync(ff_speed, ff_speed_s, clk_sys);

wire cpu_turbo_s;
synch_3 cpu_turbo_sync(cpu_turbo, cpu_turbo_s, clk_sys);

wire [2:0] solar_level_s;
synch_3 #(.WIDTH(3)) solar_level_sync(solar_level, solar_level_s, clk_sys);

wire [2:0] brightness_v;
synch_3 #(.WIDTH(3)) brightness_sync(brightness, brightness_v, clk_vid);

// ============================================================
// Section 4: Video Output — framebuffer + raster scan
// ============================================================

// Video clock: clk_vid (8.388608 MHz = 2× GBA dot clock) with DDR 90° phase
assign video_rgb_clock    = clk_vid;
assign video_rgb_clock_90 = clk_vid_90;

// Pixel interface — driven by gba_top
wire [15:0] pixel_out_addr;
wire [14:0] pixel_out_data;
wire        pixel_out_we;
wire        video_lock_en;   // raster phase lock, off during fast-forward (assigned in Section 6)
reg  [2:0]  ind_state = 3'd0; // icon in the picture: 0 none, 1 2x, 2 3x, 3 0.5x, 4 rewind, 5 macro, 6 blocked (Section 6)
wire [2:0]  rewind_level;     // snapshots left, for the rewind icon (Section 7)
// Signature: when a game from a file starts. A Game Pak has shown the core's
// name on its loading screen.
reg         sign_go = 1'b0;
always @(posedge clk_sys) sign_go <= gba_running & ~cart_play_s;

video_adapter video_out (
    .clk_sys    ( clk_sys ),
    .clk_vid    ( clk_vid ),
    .reset      ( ~pll_core_locked ),

    .pixel_addr ( pixel_out_addr ),
    .pixel_data ( pixel_out_data ),
    .pixel_we   ( pixel_out_we ),
    .lock_enable( video_lock_en ),

    .ind_state       ( ind_state ),
    .rew_level       ( rewind_level ),
    .sign_go         ( sign_go ),
    .load_on         ( cart_load_on ),
    .load_save       ( cart_load_save ),
    .load_err        ( cart_load_err ),
    .load_progress   ( cart_load_progress ),
    .load_mbytes     ( cart_load_mbytes ),
    .load_title      ( cart_hdr_text[127:32] ),
    .brightness      ( brightness_v ),
    .time_len        ( time_len ),
    .time_txt        ( time_txt ),
    .time_blink      ( time_mode == 2'd1 ),
    .scaler_slot     ( scaler_slot_v ),

    .video_rgb  ( video_rgb ),
    .video_de   ( video_de ),
    .video_vs   ( video_vs ),
    .video_hs   ( video_hs ),
    .video_skip ( video_skip )
);


// ============================================================
// Section 5: Audio Output — audio_mixer with IIR filter + DC blocker
// GBA outputs 16-bit signed PCM stereo; audio_mixer handles
// filtering, clock-domain crossing, and I2S encoding.
// ============================================================

// Audio outputs — driven by gba_top
wire [15:0] sound_out_left;
wire [15:0] sound_out_right;
wire [15:0] ff_audio_l;     // core audio, muted in fast-forward and rewind (Section 6)
wire [15:0] ff_audio_r;

audio_mixer #(
    .DW     ( 16 ),
    .STEREO ( 1 )
) audio_out (
    .clk_74b    ( clk_74a ),
    .clk_audio  ( clk_sys ),
    .reset      ( reset_gba ),
    .vol_att    ( 4'd0 ),
    .mix        ( 2'd0 ),
    .is_signed  ( 1'b1 ),
    .core_l     ( ff_audio_l ),
    .core_r     ( ff_audio_r ),
    .audio_mclk ( audio_mclk ),
    .audio_lrck ( audio_lrck ),
    .audio_dac  ( audio_dac )
);


// ============================================================
// Section 6: Input Mapping
// Pocket cont1_key → GBA buttons (active-high for gba_top KeyX ports)
// ============================================================

// Synchronize cont1_key from clk_74a into clk_sys domain
wire [31:0] cont1_key_s;
synch_3 #(.WIDTH(32)) cont1_sync (
    .i   ( cont1_key ),
    .o   ( cont1_key_s ),
    .clk ( clk_sys )
);

// GBA buttons — active-high (1 = pressed), matching gba_top.vhd Key* ports
// Pocket cont1_key is also active-high, so no inversion needed
// Pocket bitmap: [0]=up [1]=down [2]=left [3]=right [4]=A [5]=B [6]=X [7]=Y [8]=L1 [9]=R1 [14]=sel [15]=start

// X button (bit 6) — Rewind, not a GBA button. Always on, a snapshot every
// 0.25 s (rate 3), 15 s back.
wire [1:0] rewind_rate_eff = 2'd3;
wire rewind_active;          // stepping back: pad ignored, audio muted

`ifndef NO_MACRO_PLAYER
// Macro player (prototype): Select + X starts or stops the button sequence
// from the data slot "Macro" (macro_player.sv). With Select held, X is not
// rewind. While the macro runs it owns the GBA buttons.
wire       gba_vblank;
wire       macro_active;
wire [9:0] macro_keys;
wire rewind_button = cont1_key_s[6] & ~cont1_key_s[14];

macro_player macro (
    .clk_74a              ( clk_74a ),
    .bridge_wr            ( bridge_wr ),
    .bridge_endian_little ( bridge_endian_little ),
    .bridge_addr          ( bridge_addr ),
    .bridge_wr_data       ( bridge_wr_data ),
    .clk_sys              ( clk_sys ),
    .reset                ( reset_gba ),
    .frame                ( gba_vblank ),
    .trigger              ( cont1_key_s[6] & cont1_key_s[14] ),
    .abort                ( rewind_active ),
    .active               ( macro_active ),
    .keys                 ( macro_keys )
);
wire pad_on = ~rewind_active & ~macro_active;
`else
wire       gba_vblank;
wire       macro_active = 1'b0;
wire [9:0] macro_keys = 10'd0;
wire rewind_button = cont1_key_s[6];
wire pad_on = ~rewind_active;
`endif

wire key_a      = (cont1_key_s[4]  & pad_on) | macro_keys[0];
wire key_b      = (cont1_key_s[5]  & pad_on) | macro_keys[1];
wire key_select = (cont1_key_s[14] & pad_on) | macro_keys[2];
wire key_start  = (cont1_key_s[15] & pad_on) | macro_keys[3];
wire key_right  = (cont1_key_s[3]  & pad_on) | macro_keys[4];
wire key_left   = (cont1_key_s[2]  & pad_on) | macro_keys[5];
wire key_up     = (cont1_key_s[0]  & pad_on) | macro_keys[6];
wire key_down   = (cont1_key_s[1]  & pad_on) | macro_keys[7];
wire key_r      = (cont1_key_s[9]  & pad_on) | macro_keys[8];
wire key_l      = (cont1_key_s[8]  & pad_on) | macro_keys[9];

// Y button (bit 7) — Fast Forward, not a GBA button
// Hold mode: active while button pressed
// Toggle mode: press toggles on/off
// The same button and modes serve the 0.5x slow motion speed.
wire ff_button = cont1_key_s[7];

reg ff_button_prev = 0;
reg ff_toggle_state = 0;

always @(posedge clk_sys) begin
    ff_button_prev <= ff_button;
    // Rising edge of button press toggles the state
    if (ff_button && !ff_button_prev)
        ff_toggle_state <= ~ff_toggle_state;
end

// Link cable: the two consoles exchange bits on the emulated clock, so both
// must run at 1x without stops. While a partner is there, and for about a
// second after, Fast Forward, slow motion and CPU turbo are off and rewind
// neither takes snapshots (each stops the core for 2.5 ms) nor steps back.
wire       link_active;
reg  [5:0] link_hold_count = 6'd0;
reg        link_hold = 1'b0;
always @(posedge clk_sys) begin
    link_hold <= link_active | (|link_hold_count);
    if (reset_gba)
        link_hold_count <= 6'd0;
    else if (link_active)
        link_hold_count <= 6'd63;
    else if (gba_vblank && |link_hold_count)
        link_hold_count <= link_hold_count - 1'b1;
end

// Sensors of Game Paks, for games that come from a file. Tilt (Yoshi
// Topsy-Turvy, Koro Koro Puzzle) and the turn rate of WarioWare Twisted
// come from buttons: L leans or turns left, R right; Koro Koro Puzzle tilts
// both ways and takes the D-pad as well. The value ramps, 8 per frame
// towards the full 127 and 16 per frame back, so a tap is a small tilt.
function automatic signed [7:0] sensor_step(input signed [7:0] v, input minus, input plus);
    reg signed [8:0] target, diff, step;
    begin
        target = (plus & ~minus) ? 9'sd127 : (minus & ~plus) ? -9'sd127 : 9'sd0;
        step   = (plus ^ minus) ? 9'sd8 : 9'sd16;
        diff   = target - v;
        if (diff > step)       sensor_step = v + step[7:0];
        else if (diff < -step) sensor_step = v - step[7:0];
        else                   sensor_step = target[7:0];
    end
endfunction
reg signed [7:0] sensor_x = 8'sd0;   // right is positive
reg signed [7:0] sensor_y = 8'sd0;   // down is positive
always @(posedge clk_sys) begin
    if (gba_vblank) begin
        sensor_x <= sensor_step(sensor_x, key_l | (quirk_tilt_pad & key_left), key_r | (quirk_tilt_pad & key_right));
        sensor_y <= sensor_step(sensor_y, quirk_tilt_pad & key_up, quirk_tilt_pad & key_down);
    end
end

wire fast_forward = (cart_ff_hold | link_hold) ? 1'b0 : // cartridge is saving, or a link partner is there
                    ff_toggle_s  ? ff_toggle_state : // Toggle
                    ff_button;                       // Hold (default)

// Raster phase lock follows the GPU only at 1x; during fast-forward the GPU
// frame rate differs from the output and steering would just chase it.
assign video_lock_en = ~fast_forward;

// Fast-forward is always silent: the sound engine runs sped up there, and
// neither the raised pitch nor a time-stretched version was good enough.
// Icon in the top right corner while Fast Forward, slow motion or rewind is on (video_adapter.sv).
// It also answers where the picture used to say nothing: a macro that plays (5), and a lock (6)
// while Y or X is held but Fast Forward and rewind rest, because the cartridge is saving or a
// link partner is there.
wire ind_blocked = (ff_button | rewind_button) & (cart_ff_hold | link_hold);
always @(posedge clk_sys)
    ind_state <= rewind_active ? 3'd4 :
                 fast_forward  ? (ff_speed_s == 2'd0 ? 3'd3 : ff_speed_s == 2'd2 ? 3'd2 : 3'd1) :
                 ind_blocked   ? 3'd6 :
                 macro_active  ? 3'd5 : 3'd0;

assign ff_audio_l = (fast_forward || rewind_active) ? 16'h0 : sound_out_left;
assign ff_audio_r = (fast_forward || rewind_active) ? 16'h0 : sound_out_right;


// ============================================================
// Section 7: GBA Core Instantiation
// ============================================================

// ---- Save State Controller ----
// Bridges APF save state protocol to gba_savestates via SAVE_out bus.
// Uses SDRAM staging for load path (389 KB state >> 16 KB FIFO).

wire [63:0] ss_din;          // SAVE_out_Din  (data from gba_savestates during save)
wire [63:0] ss_dout;         // SAVE_out_Dout (data to gba_savestates during load)
wire [25:0] ss_addr;         // SAVE_out_Adr
wire        ss_rnw;          // SAVE_out_rnw
wire        ss_req;          // SAVE_out_ena
wire  [7:0] ss_be;           // SAVE_out_be
wire        ss_ack;          // SAVE_out_done
wire        ss_save;         // save_state trigger from the APF controller (pulse)
wire        ss_load;         // load_state trigger from the APF controller (pulse)
wire [63:0] ss_dout_ctrl;
wire        ss_ack_ctrl;
wire        ss_ctrl_idle;

// ---- Rewind (rewind_ctrl) shares gba_savestates with the APF controller ----
wire        rw_save, rw_load, rw_mode, rw_owner, rw_ack, rw_pause;
wire [63:0] rw_dout;

// APF triggers are single-clock pulses. Keep them until gba_savestates has
// really taken them: it ignores a trigger in a clock with an IO register
// write, and it may be busy with a rewind snapshot.
reg         apf_save_pend = 0;
reg         apf_load_pend = 0;
wire        gba_save = rw_save | (apf_save_pend & ~rw_owner & ~cart_ff_hold);
wire        gba_load = rw_load | (apf_load_pend & ~rw_owner & ~cart_ff_hold);
always @(posedge clk_sys) begin
    if (ss_save) apf_save_pend <= 1;
    else if (ss_busy && !rw_owner) apf_save_pend <= 0;
    if (ss_load) apf_load_pend <= 1;
    else if (ss_busy && !rw_owner) apf_load_pend <= 0;
    // A state load that arrives while the Game Pak is still being copied
    // (wake from sleep) waits for the copy instead of being dropped.
    if (reset_gba && !cart_boot_wait) begin
        apf_save_pend <= 0;
        apf_load_pend <= 0;
    end
end

assign ss_dout = rw_owner ? rw_dout : ss_dout_ctrl;
assign ss_ack  = rw_ack | ss_ack_ctrl;

rewind_ctrl rewind (
    .clk         ( clk_sys ),
    .reset       ( reset_gba ),
    .rate        ( rewind_rate_eff ),
    .frame_end   ( pixel_out_we && pixel_out_addr == 16'd38399 ),
    .button      ( rewind_button ),
    .ctrl_idle   ( ss_ctrl_idle & ~apf_save_pend & ~apf_load_pend & ~cart_ff_hold & ~link_hold ),
    .core_paused ( ss_loading | save_unload_pause | reset_gba ),

    .rw_save     ( rw_save ),
    .rw_load     ( rw_load ),
    .rewind_mode ( rw_mode ),
    .owner       ( rw_owner ),
    .ss_busy     ( ss_busy ),
    .ss_req      ( ss_req ),
    .ss_rnw      ( ss_rnw ),
    .ss_addr     ( ss_addr ),
    .ss_din      ( ss_din ),
    .ss_ack      ( rw_ack ),
    .ss_dout     ( rw_dout ),

    .ch3_rd      ( sdram_ch3_rd ),
    .ch3_wr      ( sdram_ch3_wr ),
    .ch3_addr    ( sdram_ch3_addr ),
    .ch3_din     ( sdram_ch3_din ),
    .ch3_dout    ( sdram_ch3_dout ),
    .ch3_ready   ( sdram_ch3_ready ),

    .ew_wr_page  ( rw_ew_wr_page ),
    .ew_wr_req   ( rw_ew_wr_req ),
    .ew_wr_ok    ( rw_ew_wr_ok ),

    .pause       ( rw_pause ),
    .active      ( rewind_active ),
    .level       ( rewind_level )
);
wire        ss_busy;         // savestate_busy from gba_top
wire        ss_loading;      // Phase 1+2 active — pause core to prevent SDRAM contention
wire        ss_load_done;    // load_done from gba_top

save_state_controller ss_ctrl (
    .clk_74a              ( clk_74a ),
    .clk_sys              ( clk_sys ),
    // APF bridge
    .bridge_wr            ( bridge_wr ),
    .bridge_rd            ( bridge_rd ),
    .bridge_endian_little ( bridge_endian_little ),
    .bridge_addr          ( bridge_addr ),
    .bridge_wr_data       ( bridge_wr_data ),
    .save_state_bridge_read_data ( ss_bridge_rd_data ),
    // APF save state signals
    .savestate_load       ( savestate_load ),
    .savestate_load_ack_s ( savestate_load_ack ),
    .savestate_load_busy_s( savestate_load_busy ),
    .savestate_load_ok_s  ( savestate_load_ok ),
    .savestate_load_err_s ( savestate_load_err ),
    .savestate_start      ( savestate_start ),
    .savestate_start_ack_s( savestate_start_ack ),
    .savestate_start_busy_s( savestate_start_busy ),
    .savestate_start_ok_s ( savestate_start_ok ),
    .savestate_start_err_s( savestate_start_err ),
    // GBA core save state bus
    .ss_save              ( ss_save ),
    .ss_load              ( ss_load ),
    .ss_din               ( ss_din ),
    .ss_dout              ( ss_dout_ctrl ),
    .ss_addr              ( ss_addr ),
    .ss_rnw               ( ss_rnw ),
    .ss_req               ( ss_req & ~rw_owner ),
    .ss_be                ( ss_be ),
    .ss_ack               ( ss_ack_ctrl ),
    .ss_busy              ( ss_busy ),
    .load_done            ( ss_load_done & ~rw_owner ),
    .rw_hold              ( rw_owner ),
    .ctrl_idle            ( ss_ctrl_idle ),
    // SDRAM staging
    .sdram_wr_req         ( ss_sdram_wr_req ),
    .sdram_wr_addr        ( ss_sdram_wr_addr ),
    .sdram_wr_data        ( ss_sdram_wr_data ),
    .sdram_wr_pending     ( sdram_wr_pending ),
    .sdram_rd_req         ( ss_sdram_rd_req ),
    .sdram_rd_addr        ( ss_sdram_rd_addr ),
    .sdram_rd_data        ( sdram_rd_data ),
    .sdram_rd_data_second ( sdram_rd_data_second ),
    .sdram_rd_ready       ( ss_serving_active ? sdram_rd_ready : 1'b0 ),
    // Status
    .ss_serving_active    ( ss_serving_active ),
    .ss_loading           ( ss_loading )
);

gba_top #(
    .Softmap_GBA_FLASH_ADDR  (0),
    .Softmap_GBA_EEPROM_ADDR (0),
    .Softmap_GBA_WRam_ADDR   (131072),
    .Softmap_GBA_Gamerom_ADDR(0),
    .Softmap_SaveState_ADDR  (0),
    .turbosound              (1'b0)   // MiSTer mono FIFO unused: fast-forward is muted in core_top
) gba (
    .clk100              ( clk_sys ),
    // Settings
    .GBA_on              ( ~reset_gba ),
    .GBA_lockspeed       ( ~fast_forward ),
    .GBA_stable_ff_video ( 1'b1 ),
    .GBA_ff_speed        ( ff_speed_s ),
    .GBA_cputurbo        ( cpu_turbo_s & ~cart_ff_hold & ~link_hold ),
    .GBA_flash_1m        ( det_flash_1m ),
    .CyclePrecalc        ( 16'd100 ),
    .Underclock          ( 2'b00 ),
    .MaxPakAddr          ( max_rom_addr ),
    .CyclesMissing       (),
    .CyclesVsyncSpeed    (),
    .SramFlashEnable     ( ~quirk_sram ),
    .memory_remap        ( quirk_memory_remap ),
    .cart_live           ( cart_play_s ),
    .cart_req            ( cart_req ),
    .cart_rnw            ( cart_rnw ),
    .cart_sram           ( cart_sram ),
    .cart_gpio           ( cart_gpio ),
    .cart_burst          ( cart_burst ),
    .cart_id             ( cart_id ),
    .cart_mismatch       ( cart_mismatch ),
    .cart_addr           ( cart_addr ),
    .cart_wdata          ( cart_wdata ),
    .cart_done           ( cart_done ),
    .cart_rdata          ( cart_rdata ),
    .increaseSSHeaderCount(1'b0),
    .save_state          ( gba_save ),
    .load_state          ( gba_load ),
    .rewind_mode         ( rw_mode ),
    .maxpixels           ( quirk_sprite ),
    .specialmodule       ( quirk_gpio ),
    .solar_in            ( solar_level_s ),
    .tilt                ( quirk_tilt ),
    .rumble              ( gba_rumble ),
    .savestate_number    ( 0 ),
    // RTC
    .RTC_timestampNew    ( rtc_host_epoch_pulse ),
    .RTC_timestampIn     ( rtc_host_epoch ),
    .RTC_timestampSaved  ( rtc_loaded_timestamp ),
    .RTC_savedtimeIn     ( rtc_loaded_savedtime ),
    .RTC_saveLoaded      ( rtc_save_loaded ),
    .RTC_timestampOut    ( rtc_timestamp_out ),
    .RTC_savedtimeOut    ( rtc_savedtime_out ),
    .RTC_title_reset     ( ~dataslot_allcomplete_s ),
    .RTC_inuse           ( rtc_inuse ),
    .RTC_initDone        ( rtc_init_done ),
    // SDRAM (ROM reads — muxed with staging in sdram_pocket section)
    .sdram_read_ena      ( sdram_read_req_gba ),
    .sdram_read_done     ( ss_serving_active ? 1'b0 : sdram_rd_ready ),
    .sdram_read_addr     ( sdram_read_addr_gba ),
    .sdram_read_data     ( sdram_rd_data ),
    .sdram_second_dword  ( sdram_rd_data_second ),
    // External memory (EWRAM + saves via PSRAM)
    .bus_out_Din         ( bus_out_Din ),
    .bus_out_Dout        ( bus_out_Dout ),
    .bus_out_Adr         ( bus_out_Adr ),
    .bus_out_rnw         ( bus_out_rnw ),
    .bus_out_ena         ( bus_out_ena ),
    .bus_out_be          ( bus_out_be ),
    .bus_out_done        ( bus_out_done ),
    // Save state — connected to save_state_controller
    .SAVE_out_Din        ( ss_din ),
    .SAVE_out_Dout       ( ss_dout ),
    .SAVE_out_Adr        ( ss_addr ),
    .SAVE_out_rnw        ( ss_rnw ),
    .SAVE_out_ena        ( ss_req ),
    .SAVE_out_active     (),
    .SAVE_out_be         ( ss_be ),
    .SAVE_out_done       ( ss_ack ),
    // BIOS write (from 16→32 converter)
    .bios_wraddr         ( bios_32_addr ),
    .bios_wrdata         ( bios_32_data ),
    .bios_wr             ( bios_32_wr ),
    // Save detection outputs (unused — we detect externally)
    .save_eeprom         (),
    .save_sram           (),
    .save_flash          (),
    .save_bus_idle       ( gba_save_bus_idle ),
    .load_done           ( ss_load_done ),
    .vblank_out          ( gba_vblank ),
    .savestate_busy      ( ss_busy ),
    .sleep_external      ( (ss_loading & ~rw_owner) | save_unload_pause | rw_pause | reset_drain_pause ),
    // Input
    .KeyA                ( key_a ),
    .KeyB                ( key_b ),
    .KeySelect           ( key_select ),
    .KeyStart            ( key_start ),
    .KeyRight            ( key_right ),
    .KeyLeft             ( key_left ),
    .KeyUp               ( key_up ),
    .KeyDown             ( key_down ),
    .KeyR                ( key_r ),
    .KeyL                ( key_l ),
    .AnalogTiltX         ( sensor_x ),
    .AnalogTiltY         ( sensor_y ),
    // Link cable — the pins stay idle in normal serial mode
    .serial_data_out     ( serial_data_out ),
    .serial_data_in      ( port_tran_si ),
    .serial_clk_out      ( serial_clk_out ),
    .serial_clk_in       ( port_tran_sck ),
    .serial_int_clock    ( serial_int_clock ),
    // Link cable — Multi-player mode
    .serial_sd_out       ( serial_sd_out ),
    .serial_sd_in        ( port_tran_sd ),
    .serial_sd_dir       ( serial_sd_dir ),
    .serial_sc_out       ( serial_sc_out ),
    .serial_sc_in        ( port_tran_sck ),
    .serial_sc_dir       ( serial_sc_dir ),
    .link_active         ( link_active ),
    // Debug (unused)
    .GBA_BusAddr         ( 28'd0 ),
    .GBA_BusRnW          ( 1'b0 ),
    .GBA_BusACC          ( 2'b00 ),
    .GBA_BusWriteData    ( 32'd0 ),
    .GBA_BusReadData     (),
    .GBA_Bus_written     ( 1'b0 ),
    // Video
    .pixel_out_x         (),
    .pixel_out_y         (),
    .pixel_out_addr      ( pixel_out_addr ),
    .pixel_out_data      ( pixel_out_data ),
    .pixel_out_we        ( pixel_out_we ),
    // Audio
    .sound_out_left      ( sound_out_left ),
    .sound_out_right     ( sound_out_right ),
    // Debug outputs
    .debug_cpu_pc        (),
    .debug_cpu_mixed     (),
    .debug_irq           (),
    .debug_dma           (),
    .debug_mem           ()
);


endmodule
