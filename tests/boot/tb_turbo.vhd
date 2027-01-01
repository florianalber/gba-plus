-- CPU turbo on the whole GBA core, with the program in state_program. Turbo is
-- switched on while the program runs. Checks:
--   * the program gets through more rounds in the same time
--   * timers and the picture keep their speed: timer 1 still overflows every
--     2495 cycles, with turbo to the cycle, and a line still takes 1232 cycles
--   * time stands still while a state is written, so a snapshot holds one moment
--   * the stop of a rewind snapshot is made up for at double speed, then the
--     timers are back at theirs
--   * a state taken with turbo loads, and the program goes on with the next round
--   * fast forward at 3x with turbo: time runs three times as fast and as exact
--   * slow motion at 0.5x with turbo: time runs half as fast and as exact, and
--     the program gets through more rounds in each period
--   * turbo can be switched off again while the program runs
-- Timer 1 is watched where it overflows, not where the program answers: with
-- turbo the answer comes sooner or later with what the CPU is busy with.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all; use std.textio.all;
entity tb_turbo is
  generic (ROMFILE : string := "rom.hex");
end;
architecture sim of tb_turbo is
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

  constant E_EW  : integer := 163;
  constant E_END : integer := 49571;
  type state_t is array(0 to E_END - 1) of std_logic_vector(63 downto 0);
  shared variable ss : state_t := (others => (others => '0'));
  constant A_MARK  : integer := 16#FFC0#;
  constant A_MARK2 : integer := 16#FFC3#;
  type ram_t is array(0 to 65535) of std_logic_vector(31 downto 0);
  shared variable ew : ram_t := (others => x"DEADBEEF");

  constant CYCLE : time := 60 ns;          -- one emulated cycle at 1x: 6 clocks

  signal clk : std_logic := '0';
  signal on_i, load, save, busy, turbo, snapshot : std_logic := '0';
  signal lockspeed : std_logic := '1';     -- '0': the speed in "ffspeed"
  signal ffspeed : std_logic_vector(1 downto 0) := "10";   -- 3x; "00" is 0.5x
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
  signal vblank : std_logic;
  signal mark, mark2 : integer := 0;
  signal mark_wr, mark2_wr : std_logic := '0';
  signal writing : boolean := false;       -- a state is being written
  signal moved : natural := 0;             -- emulated cycles that passed meanwhile
  signal ov_clear, ov_clear_q : std_logic := '0';
  signal ov_n : natural := 0;              -- periods of timer 1 since the last clear
  signal ov_min, ov_max : time := 0 ns;    -- the shortest and the longest of them
begin
  clk <= not clk after 5 ns when not done;
  dut : entity work.gba_top
    generic map (0, 131072, 0, 0, 0, '0', '0')
    port map (
      clk100 => clk, GBA_on => on_i, GBA_lockspeed => lockspeed, GBA_ff_speed => ffspeed,
      GBA_stable_ff_video => '1', GBA_cputurbo => turbo, GBA_flash_1m => '0', CyclePrecalc => x"0064", Underclock => "00", MaxPakAddr => (others => '1'),
      SramFlashEnable => '1', memory_remap => '0', increaseSSHeaderCount => '0', save_state => save,
      load_state => load, rewind_mode => snapshot, maxpixels => '0', specialmodule => '0', savestate_number => 0,
      RTC_timestampNew => '0', RTC_timestampIn => (others => '0'), RTC_timestampSaved => (others => '0'),
      RTC_savedtimeIn => (others => '0'), RTC_saveLoaded => '0',
      sdram_read_ena => rd_ena, sdram_read_done => rd_done, sdram_read_addr => rd_addr,
      sdram_read_data => rd_data, sdram_second_dword => rd_second,
      bus_out_Din => b_din, bus_out_Dout => b_dout, bus_out_Adr => b_adr, bus_out_rnw => b_rnw,
      bus_out_ena => b_ena, bus_out_be => b_be, bus_out_done => b_done,
      SAVE_out_Din => ss_din, SAVE_out_Dout => ss_dout, SAVE_out_Adr => ss_adr, SAVE_out_rnw => ss_rnw,
      SAVE_out_ena => ss_ena, SAVE_out_be => ss_be, SAVE_out_done => ss_done, savestate_busy => busy,
      vblank_out => vblank,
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
      if b_ena = '1' then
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
          end if;
        end if;
      end if;
    end if;
  end process;

  -- state memory; counts the emulated cycles that pass between the first entry
  -- of a state that is written and its end
  process (clk)
    alias cycle_valid is <<signal .tb_turbo.dut.new_cycles_valid : std_logic>>;
    variable a : integer;
  begin
    if rising_edge(clk) then
      ss_done <= ss_ena;
      if busy = '0' then
        writing <= false;
      elsif ss_ena = '1' and ss_rnw = '0' then
        if not writing then moved <= 0; end if;
        writing <= true;
      end if;
      if writing and busy = '1' and cycle_valid = '1' then moved <= moved + 1; end if;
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

  -- timer 1 where it overflows: the shortest and the longest time between two
  -- overflows since the last clear, and how many there were
  process (clk)
    alias irp_timer is <<signal .tb_turbo.dut.IRP_Timer : std_logic_vector(3 downto 0)>>;
    variable last : time := 0 ns;
    variable seen : std_logic := '0';
  begin
    if rising_edge(clk) then
      if ov_clear /= ov_clear_q then
        ov_clear_q <= ov_clear;
        ov_n <= 0; ov_min <= time'high; ov_max <= 0 ns;
        last := 0 ns;
      elsif irp_timer(1) = '1' and seen = '0' then
        if last /= 0 ns then
          ov_n <= ov_n + 1;
          if now - last < ov_min then ov_min <= now - last; end if;
          if now - last > ov_max then ov_max <= now - last; end if;
        end if;
        last := now;
      end if;
      seen := irp_timer(1);
    end if;
  end process;

  process
    alias lcount is <<signal .tb_turbo.dut.igba_gpu.igba_gpu_timing.linecounter : unsigned(7 downto 0)>>;
    alias debt   is <<signal .tb_turbo.dut.rewind_debt : unsigned(18 downto 0)>>;
    constant PERIOD : time := 2495 * CYCLE;
    variable t0 : time;
    variable l0 : unsigned(7 downto 0);
    variable m0, n, rounds_1x, rounds_turbo, rounds_slow : integer;

    procedure transfer(signal request : out std_logic; what : string) is
    begin
      request <= '1';
      wait until busy = '1' for 2 ms;
      assert busy = '1' report "FAIL: request not taken: " & what severity failure;
      request <= '0';
      wait until busy = '0' for 40 ms;
      assert busy = '0' report "FAIL: transfer hangs: " & what severity failure;
    end;
    -- rounds of the program during ten periods of timer 1, and whether every
    -- one of these periods is within "slack" of its length ("div" clocks a cycle)
    procedure measure(variable rounds : out integer; slack : time; what : string; div : integer := 6) is
      constant PERIOD : time := 2495 * div * (CYCLE / 6);
    begin
      wait until rising_edge(clk) and mark_wr = '1' for 5 ms;
      assert mark_wr = '1' report "FAIL: the program stands still, " & what severity failure;
      m0 := mark;
      ov_clear <= not ov_clear;
      wait until rising_edge(clk) and ov_clear_q = ov_clear;   -- the count is 0 from here
      wait until rising_edge(clk) and ov_n = 10 for 5 ms;
      assert ov_n = 10 report "FAIL: timer 1 stopped, " & what severity failure;
      rounds := mark - m0;
      report what & ": " & integer'image(mark - m0) & " rounds in ten periods of timer 1, which take " &
             time'image(ov_min) & " to " & time'image(ov_max);
      assert ov_min >= PERIOD - slack and ov_max <= PERIOD + slack
        report "FAIL: timer 1 does not keep its speed, " & what severity failure;
    end;
  begin
    wait for 1 us;
    on_i <= '1';
    wait until rising_edge(clk) and mark_wr = '1' and mark = 4 for 60 ms;
    assert mark_wr = '1' report "FAIL: the program did not start" severity failure;
    report "program runs at " & time'image(now);

    -- without turbo time comes from the CPU, which runs up to a hundred cycles ahead
    measure(rounds_1x, 50 * CYCLE, "1x");

    -- with turbo it comes from the pacer: to the cycle
    turbo <= '1';
    wait for 200 us;
    measure(rounds_turbo, CYCLE, "turbo");
    assert rounds_turbo * 10 >= rounds_1x * 13 report "FAIL: turbo does not make the program faster" severity failure;

    -- 16 lines of the picture
    for i in 0 to 16 loop
      l0 := lcount;
      wait until rising_edge(clk) and lcount /= l0 for 1 ms;
      assert lcount /= l0 report "FAIL: the picture stands still" severity failure;
      if i = 0 then t0 := now; end if;
    end loop;
    report "turbo: 16 lines take " & time'image(now - t0);
    assert abs((now - t0) - 16 * 1232 * CYCLE) <= CYCLE report "FAIL: the picture does not keep its speed with turbo" severity failure;

    -- snapshot with turbo, taken as rewind takes it: time stands still while it
    -- is written, and the core makes up for the stop at double speed afterwards
    wait until rising_edge(clk) and mark_wr = '1' for 5 ms;
    n := mark;
    snapshot <= '1';
    transfer(save, "state with turbo");
    snapshot <= '0';
    for i in 0 to 32767 loop
      ss(E_EW + i) := ew(2 * i + 1) & ew(2 * i);
    end loop;
    report "turbo: " & integer'image(moved) & " cycles passed while the state was written";
    assert moved = 0 report "FAIL: time runs on inside a snapshot" severity failure;
    assert debt /= 0 report "FAIL: the stop of the snapshot is not made up for" severity failure;
    wait for 100 us;
    ov_clear <= not ov_clear;
    wait until rising_edge(clk) and ov_clear_q = ov_clear;
    wait until rising_edge(clk) and ov_n = 4 for 2 ms;
    assert ov_n = 4 and ov_max <= PERIOD / 2 + CYCLE and ov_min >= PERIOD / 2 - CYCLE
      report "FAIL: the stop is not made up for at double speed: timer 1 every " & time'image(ov_min) & " to " & time'image(ov_max) severity failure;
    wait until rising_edge(clk) and debt = 0 for 4 ms;
    assert debt = 0 report "FAIL: the core does not stop making up for the snapshot" severity failure;
    wait for 200 us;
    measure(rounds_turbo, CYCLE, "turbo after the snapshot");
    assert mark >= n + 5 report "FAIL: the program stands still after a snapshot with turbo" severity failure;

    transfer(load, "state with turbo");
    wait until rising_edge(clk) and mark_wr = '1' for 20 ms;
    assert mark_wr = '1' and mark = n + 1
      report "FAIL: after loading the state the program went on with round " & integer'image(mark) & ", not " & integer'image(n + 1) severity failure;
    wait for 200 us;
    measure(rounds_turbo, CYCLE, "turbo after the load");
    assert mark >= n + 20 report "FAIL: the program stands still after a load with turbo" severity failure;
    assert rounds_turbo * 10 >= rounds_1x * 13 report "FAIL: turbo is lost with a load" severity failure;

    -- fast forward at 3x with turbo: time runs three times as fast and as exact
    lockspeed <= '0';
    wait for 200 us;
    measure(rounds_turbo, CYCLE, "turbo at 3x", 2);
    assert rounds_turbo >= 5 report "FAIL: the program stands still at 3x with turbo" severity failure;
    lockspeed <= '1';
    wait for 200 us;
    measure(rounds_turbo, CYCLE, "turbo at 1x again");

    -- slow motion at 0.5x with turbo: time runs half as fast and as exact, and
    -- the CPU has twice the clocks for each cycle
    ffspeed <= "00";
    lockspeed <= '0';
    wait for 200 us;
    measure(rounds_slow, CYCLE, "turbo at 0.5x", 12);
    assert rounds_slow * 10 >= rounds_turbo * 15 report "FAIL: turbo does not use the clocks of slow motion" severity failure;
    lockspeed <= '1';
    ffspeed <= "10";

    turbo <= '0';
    wait for 200 us;
    measure(rounds_1x, 50 * CYCLE, "1x again");
    assert rounds_turbo * 10 >= rounds_1x * 13 report "FAIL: turbo does not switch off" severity failure;

    report "PASS turbo";
    done <= true;
    wait;
  end process;
end;
