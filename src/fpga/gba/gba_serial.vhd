library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

use work.pProc_bus_gba.all;
use work.pReg_gba_serial.all;

-- GBA Plus: link-cable logic removed to free ALMs.
--
-- This stub presents the serial port permanently as "no cable attached". The
-- CPU-visible register behaviour matches what the previous K3V implementation
-- reported while no peer was present on the bus:
--   * SIODATA32 / SIOMULTI0..3 read back as all ones,
--   * SIOCNT reads back the written value with bit 7 (start/busy) = 0 and
--     bit 6 = 1, in normal and multi-player mode alike,
--   * RCNT, IR and the JOY bus registers are plain read/write registers,
--   * no serial interrupt is ever raised,
--   * all link-port pins stay idle (outputs high, never driven).
-- 0x12A (SIODATA8 / SIOMLT_SEND) reads back the last value written.
entity gba_serial is
   port
   (
      clk100            : in    std_logic;
      gb_bus            : inout proc_bus_gb_type := ((others => 'Z'), (others => 'Z'), (others => 'Z'), 'Z', 'Z', 'Z', "ZZ", "ZZZZ", 'Z');

      new_cycles        : in  unsigned(7 downto 0);
      new_cycles_valid  : in  std_logic;
      new_exact_cycle   : in  std_logic;

      IRP_Serial        : out std_logic := '0';

      serial_data_out   : out std_logic := '1';
      serial_data_in    : in  std_logic;
      serial_clk_out    : out std_logic := '1';
      serial_clk_in     : in  std_logic;
      serial_int_clock  : out std_logic := '0';

      serial_sd_out     : out std_logic := '1';
      serial_sd_in      : in  std_logic;
      serial_sd_dir     : out std_logic := '0';
      serial_sc_out     : out std_logic := '1';
      serial_sc_in      : in  std_logic;
      serial_sc_dir     : out std_logic := '0'
   );
end entity;

architecture arch of gba_serial is

   signal REG_SIOCNT      : std_logic_vector(SIOCNT     .upper downto SIOCNT     .lower) := (others => '0');
   signal REG_SIOCNT_SEND : std_logic_vector(SIOCNT_SEND.upper downto SIOCNT_SEND.lower) := (others => '0');
   signal SIOCNT_SEND_written : std_logic;
   signal SIOCNT_SEND_bEna    : std_logic_vector(3 downto 0);
   signal SIOCNT_READBACK : std_logic_vector(15 downto 0);
   signal SIOCNT_SEND_READBACK : std_logic_vector(31 downto 0);

   signal REG_SIO12A_BUS  : std_logic_vector(SIODATA8   .upper downto SIODATA8   .lower) := (others => '0');
   signal SIO12A_written  : std_logic;
   signal REG_SIO12A      : std_logic_vector(15 downto 0) := (others => '0');

   signal REG_RCNT        : std_logic_vector(RCNT       .upper downto RCNT       .lower) := (others => '0');
   signal REG_IR          : std_logic_vector(IR         .upper downto IR         .lower) := (others => '0');
   signal REG_JOYCNT      : std_logic_vector(JOYCNT     .upper downto JOYCNT     .lower) := (others => '0');
   signal REG_JOY_RECV    : std_logic_vector(JOY_RECV   .upper downto JOY_RECV   .lower) := (others => '0');
   signal REG_JOY_TRANS   : std_logic_vector(JOY_TRANS  .upper downto JOY_TRANS  .lower) := (others => '0');
   signal REG_JOYSTAT     : std_logic_vector(JOYSTAT    .upper downto JOYSTAT    .lower) := (others => '0');

begin

   -- Receive slots: no peer, so every slot reads as disconnected.
   iSIODATA32   : entity work.eProcReg_gba generic map (SIODATA32  ) port map (clk100, gb_bus, x"FFFFFFFF", open);
   iSIOMULTI0   : entity work.eProcReg_gba generic map (SIOMULTI0  ) port map (clk100, gb_bus, x"FFFF"    , open);
   iSIOMULTI1   : entity work.eProcReg_gba generic map (SIOMULTI1  ) port map (clk100, gb_bus, x"FFFF"    , open);
   iSIOMULTI23  : entity work.eProcReg_gba generic map (SIOMULTI23 ) port map (clk100, gb_bus, x"FFFFFFFF", open);
   iSIOMULTI3   : entity work.eProcReg_gba generic map (SIOMULTI3  ) port map (clk100, gb_bus, x"FFFF"    , open);

   iSIOCNT      : entity work.eProcReg_gba generic map (SIOCNT     ) port map (clk100, gb_bus, SIOCNT_READBACK     , REG_SIOCNT);
   iSIOCNT_SEND : entity work.eProcReg_gba generic map (SIOCNT_SEND) port map (clk100, gb_bus, SIOCNT_SEND_READBACK, REG_SIOCNT_SEND, SIOCNT_SEND_written, SIOCNT_SEND_bEna);
   iSIODATA8    : entity work.eProcReg_gba generic map (SIODATA8   ) port map (clk100, gb_bus, REG_SIO12A          , REG_SIO12A_BUS, SIO12A_written);

   iRCNT        : entity work.eProcReg_gba generic map (RCNT       ) port map (clk100, gb_bus, REG_RCNT     , REG_RCNT     );
   iIR          : entity work.eProcReg_gba generic map (IR         ) port map (clk100, gb_bus, REG_IR       , REG_IR       );
   iJOYCNT      : entity work.eProcReg_gba generic map (JOYCNT     ) port map (clk100, gb_bus, REG_JOYCNT   , REG_JOYCNT   );
   iJOY_RECV    : entity work.eProcReg_gba generic map (JOY_RECV   ) port map (clk100, gb_bus, REG_JOY_RECV , REG_JOY_RECV );
   iJOY_TRANS   : entity work.eProcReg_gba generic map (JOY_TRANS  ) port map (clk100, gb_bus, REG_JOY_TRANS, REG_JOY_TRANS);
   iJOYSTAT     : entity work.eProcReg_gba generic map (JOYSTAT    ) port map (clk100, gb_bus, REG_JOYSTAT  , REG_JOYSTAT  );

   -- Never busy, SI/ready reported idle as before.
   SIOCNT_READBACK      <= REG_SIOCNT(15 downto 8) & '0' & '1' & REG_SIOCNT(5 downto 0);
   SIOCNT_SEND_READBACK <= REG_SIO12A & SIOCNT_READBACK;

   process (clk100)
   begin
      if rising_edge(clk100) then
         if (SIO12A_written = '1') then
            REG_SIO12A <= REG_SIO12A_BUS;
         end if;
         -- A 32-bit access at 0x128 also carries the 0x12A half.
         if (SIOCNT_SEND_written = '1' and (SIOCNT_SEND_bEna(2) = '1' or SIOCNT_SEND_bEna(3) = '1')) then
            REG_SIO12A <= REG_SIOCNT_SEND(31 downto 16);
         end if;
      end if;
   end process;

   IRP_Serial       <= '0';
   serial_data_out  <= '1';
   serial_clk_out   <= '1';
   serial_int_clock <= '0';
   serial_sd_out    <= '1';
   serial_sd_dir    <= '0';
   serial_sc_out    <= '1';
   serial_sc_dir    <= '0';

end architecture;
