-- Takes and loads states of the whole GBA core while the program in state_program
-- runs. That program depends on everything a Memory or a rewind step has to bring
-- back: the registers of all CPU modes, timers, interrupts, DMA and Halt. Checks:
--   * round trip: state A is taken in an interrupt handler, state B some rounds later
--     on a mark of the program. A is loaded, the program reaches the mark again, and
--     the state taken there equals B in every bit (registers and memories)
--   * every bit: a state with made-up values in all CPU, DMA and timer registers
--     reads back unchanged after it was loaded and taken again
--   * Reset Core while a state is loaded: the game starts again and the program
--     writes the same sums as after the first start
-- SPEED selects 1x or one of the fast forward speeds; the results must not depend on it.
-- The states are taken as rewind takes them: the large WRam is not written by the
-- core. The bench keeps it and puts it into the state, as rewind_ctrl serves it.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all; use std.textio.all;
entity tb_state_roundtrip is
  generic (ROMFILE : string := "rom.hex";
           SPEED   : integer := 1;        -- 1 = 1x, 0 = 0.5x, 2 = 2x, 3 = 3x (as FF Speed in the menu)
           DUMP    : string := "");       -- prefix for files with the states, to compare two versions of the core
end;
architecture sim of tb_state_roundtrip is
  type words is array(natural range <>) of std_logic_vector(31 downto 0);
  impure function load_rom return words is
    file f : text open read_mode is ROMFILE;
    variable l : line;
    variable r : words(0 to 1023) := (others => x"00000000");
    variable i : integer := 0;
  begin
    while not endfile(f) loop
      readline(f, l);
      hread(l, r(i));
      i := i + 1;
    end loop;
    return r;
  end;
  constant ROM : words(0 to 1023) := load_rom;
  constant IDLE_PC : std_logic_vector(31 downto 0) := x"08000004";  -- idle_loop in start.s

  -- a state in 64 bit entries: header, 68 internal registers, IO registers, large WRam,
  -- small WRam, palette, VRAM, OAM
  constant E_INT : integer := 1;
  constant E_EW  : integer := 163;
  constant E_END : integer := 49571;
  type state_t is array(0 to E_END - 1) of std_logic_vector(63 downto 0);
  shared variable ss : state_t := (others => (others => '0'));

  constant A_MARK  : integer := 16#FFC0#;  -- DWORD addresses in the large WRam
  constant A_SUM   : integer := 16#FFC1#;
  constant A_MARK2 : integer := 16#FFC3#;
  constant ROUNDS  : integer := 12;        -- rounds between A and B, and rounds compared after a restart
  type ram_t is array(0 to 65535) of std_logic_vector(31 downto 0);
  shared variable ew : ram_t := (others => x"DEADBEEF");

  signal clk : std_logic := '0';
  signal on_i, load, save, busy : std_logic := '0';
  signal lock : std_logic;
  signal ff_speed : std_logic_vector(1 downto 0);
  signal forget_sums : boolean := false;
  signal done : boolean := false;
  signal rd_ena, rd_done : std_logic := '0';
  signal rd_addr : std_logic_vector(24 downto 0);
  signal rd_data, rd_second : std_logic_vector(31 downto 0) := (others => '0');
  signal rd_cnt : integer := 0;
  signal b_din, b_dout : std_logic_vector(31 downto 0) := (others => '0');
  signal b_adr : std_logic_vector(25 downto 0);
  signal b_rnw, b_ena, b_done : std_logic := '0';
  signal b_be : std_logic_vector(3 downto 0);
  signal ss_din, ss_dout : std_logic_vector(63 downto 0) := (others => '0');
  signal ss_adr : std_logic_vector(25 downto 0);
  signal ss_be : std_logic_vector(7 downto 0);
  signal ss_rnw, ss_ena, ss_done : std_logic := '0';
  signal mark, mark2 : integer := 0;
  signal mark_wr, mark2_wr : std_logic := '0';
  signal sums : words(1 to ROUNDS) := (others => x"00000000");
begin
  clk <= not clk after 5 ns when not done;
  lock     <= '1' when SPEED = 1 else '0';
  ff_speed <= "00" when SPEED = 0 else "01" when SPEED = 2 else "10";
  dut : entity work.gba_top
    generic map (0, 131072, 0, 0, 0, '0', '0')
    port map (
      clk100 => clk, GBA_on => on_i, GBA_lockspeed => lock, GBA_ff_speed => ff_speed,
      GBA_stable_ff_video => '1', GBA_cputurbo => '0', GBA_flash_1m => '0', CyclePrecalc => x"0064", Underclock => "00", MaxPakAddr => (others => '1'),
      SramFlashEnable => '1', memory_remap => '0', increaseSSHeaderCount => '0', save_state => save,
      load_state => load, rewind_mode => '1', maxpixels => '0', specialmodule => '0', savestate_number => 0,
      RTC_timestampNew => '0', RTC_timestampIn => (others => '0'), RTC_timestampSaved => (others => '0'),
      RTC_savedtimeIn => (others => '0'), RTC_saveLoaded => '0',
      sdram_read_ena => rd_ena, sdram_read_done => rd_done, sdram_read_addr => rd_addr,
      sdram_read_data => rd_data, sdram_second_dword => rd_second,
      bus_out_Din => b_din, bus_out_Dout => b_dout, bus_out_Adr => b_adr, bus_out_rnw => b_rnw,
      bus_out_ena => b_ena, bus_out_be => b_be, bus_out_done => b_done,
      SAVE_out_Din => ss_din, SAVE_out_Dout => ss_dout, SAVE_out_Adr => ss_adr, SAVE_out_rnw => ss_rnw,
      SAVE_out_ena => ss_ena, SAVE_out_be => ss_be, SAVE_out_done => ss_done, savestate_busy => busy,
      KeyA => '0', KeyB => '0', KeySelect => '0', KeyStart => '0', KeyRight => '0', KeyLeft => '0',
      KeyUp => '0', KeyDown => '0', KeyR => '0', KeyL => '0',
      serial_data_in => '1', serial_clk_in => '1', serial_sd_in => '1', serial_sc_in => '1',
      GBA_BusAddr => (others => '0'), GBA_BusRnW => '0', GBA_BusACC => "00",
      GBA_BusWriteData => (others => '0'), GBA_Bus_written => '0');

  -- ROM in SDRAM
  process (clk)
    function word(a : integer) return std_logic_vector is
    begin
      if a < ROM'length then return ROM(a); else return x"00000000"; end if;
    end;
    variable a : integer;
  begin
    if rising_edge(clk) then
      rd_done <= '0';
      if rd_ena = '1' then rd_cnt <= 8; elsif rd_cnt > 0 then rd_cnt <= rd_cnt - 1; end if;
      if rd_cnt = 1 then
        a := to_integer(unsigned(rd_addr));
        rd_done <= '1';
        rd_data <= word(a);
        if a mod 2 = 0 then rd_second <= word(a + 1); else rd_second <= word(a - 1); end if;
      end if;
    end if;
  end process;

  -- large WRam, and what the program reports there while it runs
  process (clk)
    variable a : integer;
  begin
    if rising_edge(clk) then
      b_done   <= b_ena;
      mark_wr  <= '0';
      mark2_wr <= '0';
      if forget_sums then sums <= (others => x"00000000"); end if;
      if b_ena = '1' then
        assert b_adr(17) = '1' report "FAIL: save memory touched" severity failure;
        a := to_integer(unsigned(b_adr(15 downto 0)));
        if b_rnw = '1' then
          b_dout <= ew(a);
        else
          for i in 0 to 3 loop
            if b_be(i) = '1' then ew(a)(8*i+7 downto 8*i) := b_din(8*i+7 downto 8*i); end if;
          end loop;
          if busy = '0' and a = A_MARK then
            mark <= to_integer(unsigned(b_din(30 downto 0))); mark_wr <= '1';
          elsif busy = '0' and a = A_MARK2 then
            mark2 <= to_integer(unsigned(b_din(30 downto 0))); mark2_wr <= '1';
          elsif busy = '0' and a = A_SUM and mark >= 1 and mark <= ROUNDS then
            sums(mark) <= b_din;
          end if;
        end if;
      end if;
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
            if ss_be(i / 8) = '1' then
              if ss_din(i) = '1' or ss_din(i) = 'X' then ss(a)(i) := '1'; else ss(a)(i) := '0'; end if;
            end if;
          end loop;
        end if;
      end if;
    end if;
  end process;

  process
    variable sa, sb, sc, sd : state_t;
    variable seed : unsigned(31 downto 0) := x"2545F491";
    variable n_a, bad : integer;
    variable v, m : std_logic_vector(31 downto 0);
    variable first_sums : words(1 to ROUNDS);
    file f : text;

    impure function rnd return std_logic_vector is
    begin
      seed := seed xor shift_left(seed, 13);
      seed := seed xor shift_right(seed, 17);
      seed := seed xor shift_left(seed, 5);
      return std_logic_vector(seed);
    end;
    -- internal register n of a state
    function get(s : state_t; n : integer) return std_logic_vector is
    begin
      if n mod 2 = 0 then return s(E_INT + n / 2)(31 downto 0); else return s(E_INT + n / 2)(63 downto 32); end if;
    end;
    procedure put(variable s : inout state_t; n : integer; value : std_logic_vector(31 downto 0)) is
    begin
      if n mod 2 = 0 then s(E_INT + n / 2)(31 downto 0) := value; else s(E_INT + n / 2)(63 downto 32) := value; end if;
    end;
    -- the bits of internal register n that a state keeps
    function kept(n : integer) return std_logic_vector is
    begin
      if n >= 50 and n <= 57 then return x"0FFFFFFF";      -- DMA source and target
      elsif n >= 58 and n <= 61 then return x"5FFFFFFF";   -- DMA: count, flags, modes
      elsif n >= 62 and n <= 65 then return x"3FFFFFFF";   -- timer: flags, counter, prescaler
      else return x"FFFFFFFF";
      end if;
    end;
    procedure transfer(signal request : out std_logic; what : string) is
    begin
      request <= '1';
      wait until busy = '1' for 2 ms;
      assert busy = '1' report "FAIL: request not taken: " & what severity failure;
      request <= '0';
      wait until busy = '0' for 40 ms;
      assert busy = '0' report "FAIL: transfer hangs: " & what severity failure;
    end;
    procedure take(what : string) is
    begin
      transfer(save, what);
      for i in 0 to 32767 loop
        ss(E_EW + i) := ew(2 * i + 1) & ew(2 * i);
      end loop;
      report what & " taken at " & time'image(now) & ": PC " & to_hstring(get(ss, 0)) & ", CPU " &
             to_hstring(get(ss, 46)(11 downto 0)) & ", round " & integer'image(mark);
    end;
    procedure wait_mark(n : integer) is
    begin
      wait until rising_edge(clk) and mark_wr = '1' and mark = n for 60 ms;
      assert mark_wr = '1' and mark = n report "FAIL: program did not reach round " & integer'image(n) severity failure;
    end;
    -- switch the core off and on as Reset Core does; the program must give the sums of the first start
    procedure restart(what : string) is
    begin
      on_i <= '0';
      forget_sums <= true;
      wait for 100 us;
      forget_sums <= false;
      on_i <= '1';
      wait_mark(ROUNDS + 1);
      for i in 1 to ROUNDS loop
        assert sums(i) = first_sums(i)
          report "FAIL: " & what & ": round " & integer'image(i) & " gives " & to_hstring(sums(i)) &
                 ", after the first start " & to_hstring(first_sums(i)) severity failure;
      end loop;
      report what & ": same sums as after the first start, at " & time'image(now);
    end;
    procedure write_state(name : string; s : state_t) is
      variable l : line;
    begin
      if DUMP'length > 0 then
        file_open(f, DUMP & name, write_mode);
        for i in 1 to E_END - 1 loop
          hwrite(l, s(i));
          writeline(f, l);
        end loop;
        file_close(f);
      end if;
    end;
  begin
    wait for 1 us;
    on_i <= '1';
    wait_mark(ROUNDS + 1);
    first_sums := sums;
    report "first start: round " & integer'image(ROUNDS) & " sum " & to_hstring(sums(ROUNDS)) & " at " & time'image(now);
    assert first_sums(ROUNDS) /= x"00000000" report "FAIL: the program wrote no sums" severity failure;


    -- round trip
    wait until rising_edge(clk) and mark2_wr = '1' and mark2 > 3 for 20 ms;
    assert mark2_wr = '1' report "FAIL: no timer 1 interrupts" severity failure;
    take("A");
    sa  := ss;
    n_a := mark;
    assert get(sa, 46)(9 downto 6) = "0010" report "FAIL: state A was not taken in the interrupt handler" severity failure;
    wait_mark(n_a + ROUNDS);
    take("B");
    sb := ss;
    assert get(sb, 46)(9 downto 5) = "11111" report "FAIL: state B was not taken in the program" severity failure;

    ss := sa;
    transfer(load, "A");
    wait until rising_edge(clk) and mark_wr = '1' for 20 ms;
    assert mark_wr = '1' and mark = n_a + 1
      report "FAIL: after loading A the program went on with round " & integer'image(mark) severity failure;
    wait_mark(n_a + ROUNDS);
    take("B again");
    sc := ss;
    write_state("a.txt", sa); write_state("b.txt", sb); write_state("c.txt", sc);
    bad := 0;
    for i in 1 to E_END - 1 loop
      if sc(i) /= sb(i) then
        bad := bad + 1;
        if bad <= 8 then
          report "entry " & integer'image(i) & ": " & to_hstring(sb(i)) & " became " & to_hstring(sc(i));
        end if;
      end if;
    end loop;
    assert bad = 0 report "FAIL: " & integer'image(bad) & " entries differ after the round trip" severity failure;

    -- every bit. The CPU waits in idle_loop in system mode with interrupts off, DMA
    -- and timers stand still: nothing changes the made-up values before they are read.
    sd := sb;
    for n in 0 to 65 loop
      v := rnd;
      if n = 0 then v := IDLE_PC;
      elsif n >= 16 and n <= 18 then v := get(sb, n);                 -- PC view, CPSR and SPSR views follow the mode
      elsif n = 46 then v := get(sb, 46)(31 downto 12) & "111111" & '0' & v(4 downto 1) & '0';
      elsif n >= 47 and n <= 49 then v := get(sb, n);                 -- interrupt flags, sound, save chips: not CPU, DMA, timer
      elsif n >= 58 and n <= 61 then v := v and x"BFF1FFFF";          -- DMA off: not enabled, running, waiting or on
      elsif n >= 62 and n <= 65 then v := v and x"FFFFFFFC";          -- timer off
      end if;
      put(sd, n, v);
    end loop;
    ss := sd;
    transfer(load, "made-up state");
    take("made-up state");
    write_state("d.txt", ss);
    bad := 0;
    for n in 0 to 65 loop
      next when (n >= 16 and n <= 18) or (n >= 47 and n <= 49);
      m := kept(n);
      if n = 46 then m := x"00000FFF"; end if;
      if (get(ss, n) and m) /= (get(sd, n) and m) then
        bad := bad + 1;
        report "internal register " & integer'image(n) & ": loaded " & to_hstring(get(sd, n) and m) &
               ", read back " & to_hstring(get(ss, n) and m);
      end if;
    end loop;
    assert bad = 0 report "FAIL: " & integer'image(bad) & " internal registers did not keep their value" severity failure;

    -- Reset Core in the middle of a load. The entry with the first internal registers
    -- is read when the reset is already held for the register writes.
    ss := sa;
    load <= '1';
    wait until busy = '1' for 2 ms;
    load <= '0';
    wait until rising_edge(clk) and ss_ena = '1' and ss_rnw = '1' and unsigned(ss_adr) = 2 for 40 ms;
    assert ss_ena = '1' and unsigned(ss_adr) = 2 report "FAIL: load did not read the internal registers" severity failure;
    for i in 1 to 9 loop
      wait until rising_edge(clk);
    end loop;
    restart("reset during a load");

    report "PASS state round trip";
    done <= true;
    wait;
  end process;
end;
