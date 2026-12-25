-- Saves and loads states of the whole GBA core while sound channels 1 and 2 play. Checks:
--   * a state taken with the Game Pak in the slot does not raise cart_mismatch
--   * a state taken with another Game Pak does
--   * a state taken with a ROM file does not
--   * the sound channels and the Game Pak id come back unchanged
-- The states are taken as rewind takes them (without the large WRam), which is quicker.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all;
entity tb_cart_state is end;
architecture sim of tb_cart_state is
  type words is array(natural range <>) of std_logic_vector(31 downto 0);
  constant ROM : words(0 to 15) := (
    x"E3A00402",  -- mov  r0, #0x02000000
    x"E3A03301",  -- mov  r3, #0x04000000
    x"E3A01080",  -- mov  r1, #0x80
    x"E1C318B4",  -- strh r1, [r3, #0x84]   (sound on)
    x"E3A01A0F",  -- mov  r1, #0xF000
    x"E3811080",  -- orr  r1, r1, #0x80
    x"E1C316B2",  -- strh r1, [r3, #0x62]   (channel 1: full volume)
    x"E1C316B8",  -- strh r1, [r3, #0x68]   (channel 2: full volume)
    x"E3A01B21",  -- mov  r1, #0x8400
    x"E1C316B4",  -- strh r1, [r3, #0x64]   (channel 1: start)
    x"E1C316BC",  -- strh r1, [r3, #0x6C]   (channel 2: start)
    x"E5801000",  -- str  r1, [r0]
    x"EAFFFFFE",  -- b    .
    others => x"00000000");
  constant PAK_A : std_logic_vector(13 downto 0) := "01001000110000";  -- its low bits are 0
  constant PAK_B : std_logic_vector(13 downto 0) := "01001000110100";
  signal clk : std_logic := '0';
  signal on_i, load, save, busy, live, mismatch : std_logic := '0';
  signal id : std_logic_vector(13 downto 0) := PAK_A;
  signal done, playing : boolean := false;
  signal rd_ena, rd_done : std_logic := '0';
  signal rd_addr : std_logic_vector(24 downto 0);
  signal rd_data, rd_second : std_logic_vector(31 downto 0) := (others => '0');
  signal rd_cnt : integer := 0;
  signal b_din : std_logic_vector(31 downto 0) := (others => '0');
  signal b_adr : std_logic_vector(25 downto 0);
  signal b_rnw, b_ena, b_done : std_logic := '0';
  signal ss_din, ss_dout : std_logic_vector(63 downto 0) := (others => '0');
  signal ss_adr : std_logic_vector(25 downto 0);
  signal ss_rnw, ss_ena, ss_done : std_logic := '0';
  type state_t is array(0 to 65535) of std_logic_vector(63 downto 0);
  shared variable ss : state_t := (others => (others => '0'));
begin
  clk <= not clk after 5 ns when not done;
  dut : entity work.gba_top
    generic map (0, 131072, 0, 0, 0, '0', '0')
    port map (
      clk100 => clk, GBA_on => on_i, GBA_lockspeed => '1', GBA_stable_ff_video => '1', GBA_cputurbo => '0',
      GBA_flash_1m => '0', CyclePrecalc => x"0064", Underclock => "00", MaxPakAddr => (others => '1'),
      SramFlashEnable => '1', memory_remap => '0', increaseSSHeaderCount => '0', save_state => save,
      load_state => load, rewind_mode => '1', maxpixels => '0', specialmodule => '0', savestate_number => 0,
      cart_live => live, cart_id => id, cart_mismatch => mismatch,
      RTC_timestampNew => '0', RTC_timestampIn => (others => '0'), RTC_timestampSaved => (others => '0'),
      RTC_savedtimeIn => (others => '0'), RTC_saveLoaded => '0',
      sdram_read_ena => rd_ena, sdram_read_done => rd_done, sdram_read_addr => rd_addr,
      sdram_read_data => rd_data, sdram_second_dword => rd_second,
      bus_out_Din => b_din, bus_out_Dout => (others => '0'), bus_out_Adr => b_adr, bus_out_rnw => b_rnw,
      bus_out_ena => b_ena, bus_out_done => b_done,
      SAVE_out_Din => ss_din, SAVE_out_Dout => ss_dout, SAVE_out_Adr => ss_adr, SAVE_out_rnw => ss_rnw,
      SAVE_out_ena => ss_ena, SAVE_out_done => ss_done, savestate_busy => busy,
      KeyA => '0', KeyB => '0', KeySelect => '0', KeyStart => '0', KeyRight => '0', KeyLeft => '0',
      KeyUp => '0', KeyDown => '0', KeyR => '0', KeyL => '0',
      serial_data_in => '1', serial_clk_in => '1', serial_sd_in => '1', serial_sc_in => '1',
      GBA_BusAddr => (others => '0'), GBA_BusRnW => '0', GBA_BusACC => "00",
      GBA_BusWriteData => (others => '0'), GBA_Bus_written => '0');

  -- ROM in SDRAM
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

  -- large WRam: only the write that ends the program matters
  process (clk)
  begin
    if rising_edge(clk) then
      b_done <= b_ena;
      if b_ena = '1' and b_rnw = '0' and b_din = x"00008400" then playing <= true; end if;
    end if;
  end process;

  -- state memory. Two registers that drive the same bit read as their OR on the FPGA
  -- (seen in a Memory from a Pocket); a bit that nobody drives reads 0.
  process (clk)
    variable a : integer;
  begin
    if rising_edge(clk) then
      ss_done <= ss_ena;
      if ss_ena = '1' then
        a := to_integer(unsigned(ss_adr)) / 2;
        if ss_rnw = '1' then
          ss_dout <= ss(a);
        else
          for i in 0 to 63 loop
            if ss_din(i) = '1' or ss_din(i) = 'X' then ss(a)(i) := '1'; else ss(a)(i) := '0'; end if;
          end loop;
        end if;
      end if;
    end if;
  end process;

  process
    -- register words follow two header words
    impure function reg(n : integer) return std_logic_vector is
      variable word : std_logic_vector(31 downto 0);
    begin
      if n mod 2 = 0 then word := ss(n / 2 + 1)(31 downto 0); else word := ss(n / 2 + 1)(63 downto 32); end if;
      return word;
    end;
    procedure transfer(signal request : out std_logic) is
    begin
      request <= '1';
      wait until busy = '1' for 2 ms;
      assert busy = '1' report "FAIL: state request not taken" severity failure;
      request <= '0';
      wait until busy = '0' for 20 ms;
      assert busy = '0' report "FAIL: state transfer hangs" severity failure;
      wait for 5 us;
    end;
    procedure check_state(what : string; pak : std_logic_vector(14 downto 0)) is
    begin
      report what & ": word 46 = " & to_hstring(reg(46)) & ", word 49 = " & to_hstring(reg(49)) & " at " & time'image(now);
      assert reg(49)(20 downto 17) = "0011" report "FAIL: sound channels in the state" severity failure;
      assert reg(46)(31 downto 17) = pak report "FAIL: Game Pak id in the state" severity failure;
    end;
  begin
    live <= '1';
    wait for 1 us;
    on_i <= '1';
    wait until playing for 40 ms;
    assert playing report "FAIL: program did not run" severity failure;
    wait for 5 us;

    transfer(save);
    transfer(load);
    assert mismatch = '0' report "FAIL: own Game Pak taken for another one" severity failure;
    check_state("Game Pak A", PAK_A & '1');

    id <= PAK_B;
    transfer(load);
    assert mismatch = '1' report "FAIL: state of another Game Pak accepted" severity failure;

    live <= '0';
    transfer(save);
    check_state("ROM file", (14 downto 0 => '0'));
    live <= '1';
    transfer(load);
    assert mismatch = '0' report "FAIL: state of a ROM file taken for another Game Pak" severity failure;

    report "PASS cart state";
    done <= true;
    wait;
  end process;
end;
