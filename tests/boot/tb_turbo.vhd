-- CPU turbo on the whole GBA core, with the program in state_program. Turbo is
-- switched on while the program runs. Checks:
--   * the program gets through more rounds in the same time
--   * timers and the picture keep their speed: timer 1 still overflows every
--     2495 cycles and a frame still takes 280896 cycles
--   * time stands still while a state is written, so a snapshot holds one moment
--   * a state taken with turbo loads, and the program goes on with the next round
--   * turbo can be switched off again while the program runs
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
begin
  clk <= not clk after 5 ns when not done;
  dut : entity work.gba_top
    generic map (0, 131072, 0, 0, 0, '0', '0')
    port map (
      clk100 => clk, GBA_on => on_i, GBA_lockspeed => '1', GBA_ff_speed => "01",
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

  process
    variable t0, t_rounds, t_irq, t_frame : time;
    variable m0, n, rounds_1x, rounds_turbo : integer;

    procedure transfer(signal request : out std_logic; what : string) is
    begin
      request <= '1';
      wait until busy = '1' for 2 ms;
      assert busy = '1' report "FAIL: request not taken: " & what severity failure;
      request <= '0';
      wait until busy = '0' for 40 ms;
      assert busy = '0' report "FAIL: transfer hangs: " & what severity failure;
    end;
    -- rounds of the program in 3 ms, and the mean time between 16 overflows of timer 1
    procedure measure(variable rounds : out integer; variable irq : out time) is
    begin
      wait until rising_edge(clk) and mark2_wr = '1' for 5 ms;
      assert mark2_wr = '1' report "FAIL: no timer 1 interrupts" severity failure;
      t0 := now;
      for i in 1 to 16 loop
        wait until rising_edge(clk) and mark2_wr = '1' for 5 ms;
        assert mark2_wr = '1' report "FAIL: timer 1 interrupts stopped" severity failure;
      end loop;
      irq := (now - t0) / 16;
      wait until rising_edge(clk) and mark_wr = '1' for 5 ms;
      assert mark_wr = '1' report "FAIL: the program stands still" severity failure;
      m0 := mark;
      wait for 3 ms;
      rounds := mark - m0;
    end;
  begin
    wait for 1 us;
    on_i <= '1';
    wait until rising_edge(clk) and mark_wr = '1' and mark = 4 for 60 ms;
    assert mark_wr = '1' report "FAIL: the program did not start" severity failure;
    report "program runs at " & time'image(now);

    measure(rounds_1x, t_irq);
    report "1x: " & integer'image(rounds_1x) & " rounds in 3 ms, timer 1 every " & time'image(t_irq);
    assert abs(t_irq - 2495 * CYCLE) < 50 * CYCLE report "FAIL: timer 1 period without turbo" severity failure;

    turbo <= '1';
    measure(rounds_turbo, t_irq);
    report "turbo: " & integer'image(rounds_turbo) & " rounds in 3 ms, timer 1 every " & time'image(t_irq);
    assert abs(t_irq - 2495 * CYCLE) < 50 * CYCLE report "FAIL: timers do not keep their speed with turbo" severity failure;
    assert rounds_turbo * 10 >= rounds_1x * 13 report "FAIL: turbo does not make the program faster" severity failure;

    -- a frame
    wait until rising_edge(clk) and vblank = '1' for 20 ms;
    t0 := now;
    wait for 1 ms;
    wait until rising_edge(clk) and vblank = '1' for 20 ms;
    t_frame := now - t0;
    report "turbo: frame takes " & time'image(t_frame);
    assert abs(t_frame - 280896 * CYCLE) < 100 * CYCLE report "FAIL: the picture does not keep its speed with turbo" severity failure;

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
    -- the stop is made up for at double speed; after that the timers are back at theirs
    wait for 4 ms;
    measure(rounds_turbo, t_irq);
    report "turbo after the snapshot: " & integer'image(rounds_turbo) & " rounds in 3 ms, timer 1 every " & time'image(t_irq);
    assert abs(t_irq - 2495 * CYCLE) < 50 * CYCLE report "FAIL: timers do not return to their speed after a snapshot with turbo" severity failure;
    assert mark >= n + 5 report "FAIL: the program stands still after a snapshot with turbo" severity failure;
    transfer(load, "state with turbo");
    wait until rising_edge(clk) and mark_wr = '1' for 20 ms;
    assert mark_wr = '1' and mark = n + 1
      report "FAIL: after loading the state the program went on with round " & integer'image(mark) & ", not " & integer'image(n + 1) severity failure;
    wait until rising_edge(clk) and mark_wr = '1' and mark >= n + 20 for 20 ms;
    assert mark >= n + 20 report "FAIL: the program stands still after a load with turbo" severity failure;

    measure(rounds_turbo, t_irq);
    report "turbo after the load: " & integer'image(rounds_turbo) & " rounds in 3 ms, timer 1 every " & time'image(t_irq);
    assert abs(t_irq - 2495 * CYCLE) < 50 * CYCLE report "FAIL: timers do not keep their speed after a load with turbo" severity failure;

    turbo <= '0';
    measure(rounds_1x, t_irq);
    report "1x again: " & integer'image(rounds_1x) & " rounds in 3 ms, timer 1 every " & time'image(t_irq);
    assert abs(t_irq - 2495 * CYCLE) < 50 * CYCLE report "FAIL: timer 1 period after turbo" severity failure;
    assert rounds_turbo * 10 >= rounds_1x * 13 report "FAIL: turbo does not switch off" severity failure;

    report "PASS turbo";
    done <= true;
    wait;
  end process;
end;
