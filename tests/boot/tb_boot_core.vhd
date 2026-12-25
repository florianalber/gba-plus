-- Starts the whole GBA core on a small ARM program, with random data in the large
-- WRam and nothing set up before GBA_on rises. Checks:
--   * the boot sequence does nothing before GBA_on rises (the clock is not stable yet)
--   * the game starts at 0x08000000 with cleared RAM, RCNT = 8000h and its stack set
--   * a second start (Reset Core) clears the RAM again
--   * a Memory requested while the core is off is loaded after the start, not dropped
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all;
entity tb_boot_core is end;
architecture sim of tb_boot_core is
  type words is array(natural range <>) of std_logic_vector(31 downto 0);
  constant ROM : words(0 to 15) := (
    x"E3A00402",  -- mov  r0, #0x02000000
    x"E5901100",  -- ldr  r1, [r0, #0x100]
    x"E2802701",  -- add  r2, r0, #0x40000
    x"E5122004",  -- ldr  r2, [r2, #-4]
    x"E3A03301",  -- mov  r3, #0x04000000
    x"E2833C01",  -- add  r3, r3, #0x100
    x"E1D333B4",  -- ldrh r3, [r3, #0x34]   (RCNT)
    x"E5801000",  -- str  r1, [r0, #0]
    x"E5802004",  -- str  r2, [r0, #4]
    x"E5803008",  -- str  r3, [r0, #8]
    x"E580D00C",  -- str  sp, [r0, #12]
    x"EAFFFFFE",  -- b    .
    others => x"00000000");
  signal clk : std_logic := '0';
  signal on_i, load, busy : std_logic := '0';
  signal done : boolean := false;
  signal rd_ena, rd_done : std_logic := '0';
  signal rd_addr : std_logic_vector(24 downto 0);
  signal rd_data, rd_second : std_logic_vector(31 downto 0) := (others => '0');
  signal rd_cnt : integer := 0;
  signal b_din, b_dout : std_logic_vector(31 downto 0) := (others => '0');
  signal b_adr : std_logic_vector(25 downto 0);
  signal b_rnw, b_ena, b_done : std_logic := '0';
  signal b_be : std_logic_vector(3 downto 0);
  signal ss_ena : std_logic;
  signal ss_seen : boolean := false;
  signal ew_writes : integer := 0;
  signal scramble : boolean := false;
  type ram_t is array(0 to 65535) of std_logic_vector(31 downto 0);
  shared variable ram : ram_t := (others => x"DEADBEEF");
begin
  clk <= not clk after 5 ns when not done;
  dut : entity work.gba_top
    generic map (0, 131072, 0, 0, 0, '0', '0')
    port map (
      clk100 => clk, GBA_on => on_i, GBA_lockspeed => '1', GBA_stable_ff_video => '1', GBA_cputurbo => '0',
      GBA_flash_1m => '0', CyclePrecalc => x"0064", Underclock => "00", MaxPakAddr => (others => '1'),
      SramFlashEnable => '1', memory_remap => '0', increaseSSHeaderCount => '0', save_state => '0',
      load_state => load, maxpixels => '0', specialmodule => '0', savestate_number => 0,
      RTC_timestampNew => '0', RTC_timestampIn => (others => '0'), RTC_timestampSaved => (others => '0'),
      RTC_savedtimeIn => (others => '0'), RTC_saveLoaded => '0',
      sdram_read_ena => rd_ena, sdram_read_done => rd_done, sdram_read_addr => rd_addr,
      sdram_read_data => rd_data, sdram_second_dword => rd_second,
      bus_out_Din => b_din, bus_out_Dout => b_dout, bus_out_Adr => b_adr, bus_out_rnw => b_rnw,
      bus_out_ena => b_ena, bus_out_be => b_be, bus_out_done => b_done,
      SAVE_out_Dout => (others => '0'), SAVE_out_ena => ss_ena, SAVE_out_done => '0', savestate_busy => busy,
      KeyA => '0', KeyB => '0', KeySelect => '0', KeyStart => '0', KeyRight => '0', KeyLeft => '0',
      KeyUp => '0', KeyDown => '0', KeyR => '0', KeyL => '0',
      serial_data_in => '1', serial_clk_in => '1', serial_sd_in => '1', serial_sc_in => '1',
      GBA_BusAddr => (others => '0'), GBA_BusRnW => '0', GBA_BusACC => "00",
      GBA_BusWriteData => (others => '0'), GBA_Bus_written => '0');

  -- ROM in SDRAM: fixed latency, the other DWORD of the pair one clock later
  process (clk)
    function word(a : integer) return std_logic_vector is
    begin
      if a < 16 then return ROM(a); else return x"00000000"; end if;
    end;
    variable a : integer;
  begin
    if rising_edge(clk) then
      rd_done <= '0';
      if rd_ena = '1' then rd_cnt <= 8; elsif rd_cnt > 0 then rd_cnt <= rd_cnt - 1; end if;
      if rd_cnt = 1 then
        a := to_integer(unsigned(rd_addr));
        rd_done   <= '1';
        rd_data   <= word(a);
        if a mod 2 = 0 then rd_second <= word(a + 1); else rd_second <= word(a - 1); end if;
      end if;
    end if;
  end process;

  -- large WRam
  process (clk)
    variable a : integer;
  begin
    if rising_edge(clk) then
      b_done <= b_ena;
      if b_ena = '1' then
        assert b_adr(17) = '1' report "FAIL: save memory touched" severity failure;
        a := to_integer(unsigned(b_adr(15 downto 0)));
        if b_rnw = '1' then
          b_dout <= ram(a);
        else
          ew_writes <= ew_writes + 1;
          for i in 0 to 3 loop
            if b_be(i) = '1' then ram(a)(8*i+7 downto 8*i) := b_din(8*i+7 downto 8*i); end if;
          end loop;
        end if;
      end if;
      if scramble then ram := (others => x"DEADBEEF"); end if;
      if ss_ena = '1' then ss_seen <= true; end if;
    end if;
  end process;

  process
    procedure start_and_check(what : string) is
      variable first : integer;
    begin
      first := ew_writes;
      on_i  <= '1';
      -- 65536 DWORDs are cleared, then the program stores four
      for i in 0 to 1200 loop
        wait for 10 us;
        exit when ew_writes - first >= 65540;
      end loop;
      wait for 1 us;
      report what & ": writes=" & integer'image(ew_writes - first) & " " & to_hstring(ram(0)) & " " &
             to_hstring(ram(1)) & " " & to_hstring(ram(2)) & " " & to_hstring(ram(3)) & " at " & time'image(now);
      assert ew_writes - first = 65540 report "FAIL: wrong number of writes to the large WRam" severity failure;
      assert ram(0) = x"00000000" and ram(1) = x"00000000" report "FAIL: the game saw old RAM contents" severity failure;
      assert ram(2) = x"00008000" report "FAIL: RCNT" severity failure;
      assert ram(3) = x"03007F00" report "FAIL: stack pointer" severity failure;
      for i in 4 to 65535 loop
        assert ram(i) = x"00000000" report "FAIL: RAM not cleared" severity failure;
      end loop;
    end;
  begin
    wait for 20 us;
    assert ew_writes = 0 report "FAIL: work before the core was switched on" severity failure;
    start_and_check("first start");

    on_i <= '0'; scramble <= true; wait for 1 us; scramble <= false;
    load <= '1';            -- the core holds a request until busy rises
    wait for 100 us;
    assert not ss_seen and busy = '0' report "FAIL: Memory taken while the core is off" severity failure;
    on_i <= '1';
    for i in 0 to 1200 loop
      wait for 10 us;
      exit when busy = '1';
    end loop;
    load <= '0';
    wait for 5 us;
    assert busy = '1' and ss_seen report "FAIL: Memory request dropped" severity failure;
    assert ew_writes >= 2 * 65536 report "FAIL: Memory taken before the start" severity failure;
    report "PASS core";
    done <= true;
    wait;
  end process;
end;
