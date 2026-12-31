-- Drives gba_rtc_clock with a random but repeatable sequence and writes every
-- change of its outputs to a file, counted in clocks from the end of the
-- initialization. Two versions of the module that behave the same give the
-- same file for the same SEED.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all; use IEEE.math_real.all;
use std.textio.all;
entity tb_rtc_trace is
  generic (SEED   : positive := 1;
           CLK_HZ : positive := 7;
           CYCLES : positive := 6000;
           TRACE  : string := "trace.txt");
end;
architecture sim of tb_rtc_trace is
  signal clk                 : std_logic := '0';
  signal finished            : boolean := false;
  signal initialize          : std_logic := '0';
  signal timestamp_now       : std_logic_vector(31 downto 0) := (others => '0');
  signal timestamp_saved     : std_logic_vector(31 downto 0) := (others => '0');
  signal saved_time_in       : std_logic_vector(41 downto 0) := (others => '0');
  signal game_time_write     : std_logic := '0';
  signal game_time_time_only : std_logic := '0';
  signal game_reset          : std_logic := '0';
  signal game_time_in        : std_logic_vector(41 downto 0) := (others => '0');
  signal timestamp_out       : std_logic_vector(31 downto 0);
  signal saved_time_out      : std_logic_vector(41 downto 0);
  signal initialization_done : std_logic;
begin
  clk <= not clk after 5 ns when not finished else '0';

  dut : entity work.gba_rtc_clock
    generic map (CLK_FREQUENCY_HZ => CLK_HZ)
    port map (clk => clk, initialize => initialize, timestamp_now => timestamp_now,
              timestamp_saved => timestamp_saved, saved_time_in => saved_time_in,
              game_time_write => game_time_write, game_time_time_only => game_time_time_only,
              game_reset => game_reset, game_time_in => game_time_in,
              timestamp_out => timestamp_out, saved_time_out => saved_time_out,
              initialization_done => initialization_done);

  process
    variable s1 : positive := SEED;
    variable s2 : positive := 4711;
    file f : text;
    variable l : line;

    impure function rnd(n : positive) return natural is
      variable r : real;
    begin
      uniform(s1, s2, r);
      return integer(floor(r * real(n))) mod n;
    end;
    impure function rnd_bits(n : positive) return std_logic_vector is
      variable v : std_logic_vector(n - 1 downto 0);
    begin
      for i in v'range loop
        if rnd(2) = 1 then v(i) := '1'; else v(i) := '0'; end if;
      end loop;
      return v;
    end;
    function bcd(value : natural; width : positive) return std_logic_vector is
    begin
      return std_logic_vector(to_unsigned((value / 10) * 16 + value mod 10, width));
    end;
    function days_in_month(year, month : natural) return natural is
    begin
      case month is
        when 4 | 6 | 9 | 11 => return 30;
        when 2 => if year mod 4 = 0 then return 29; else return 28; end if;
        when others => return 31;
      end case;
    end;
    -- a calendar, often close to a rollover; quality 0 = valid, else damaged
    impure function rnd_calendar return std_logic_vector is
      variable year, month, day, hour, minute, second : natural;
      variable v : std_logic_vector(41 downto 0);
    begin
      year := rnd(100);
      if rnd(4) = 0 then year := 96 + rnd(4); end if;
      month := 1 + rnd(12);
      if rnd(4) = 0 then month := 2; elsif rnd(5) = 0 then month := 12; end if;
      day := 1 + rnd(days_in_month(year, month));
      if rnd(2) = 0 then day := days_in_month(year, month) - rnd(2); end if;
      hour := rnd(24);
      if rnd(2) = 0 then hour := 23; end if;
      minute := rnd(60);
      if rnd(2) = 0 then minute := 59; end if;
      second := rnd(60);
      if rnd(2) = 0 then second := 57 + rnd(3); end if;
      v := bcd(year, 8) & bcd(month, 5) & bcd(day, 6) & std_logic_vector(to_unsigned(rnd(7), 3)) &
           bcd(hour, 6) & bcd(minute, 7) & bcd(second, 7);
      case rnd(12) is
        when 0 => v(rnd(42)) := not v(rnd(42));           -- one bit (often) wrong
        when 1 => v := rnd_bits(42);                       -- anything
        when 2 => v(28 downto 23) := bcd(days_in_month(year, month) + 1, 6);  -- one day too many
        when 3 => v(22 downto 20) := "111";
        when 4 => v(19 downto 14) := bcd(24 + rnd(6), 6);
        when others => null;
      end case;
      return v;
    end;
    impure function rnd_elapsed return unsigned is
      variable v : unsigned(31 downto 0);
    begin
      case rnd(8) is
        when 0      => v := to_unsigned(0, 32);
        when 1      => v := to_unsigned(rnd(130), 32);
        when 2      => v := to_unsigned(rnd(8000), 32);
        when 3 | 4  => v := to_unsigned(rnd(200000), 32);
        when 5      => v := to_unsigned(rnd(40000000), 32);
        when 6      => v := resize(unsigned(rnd_bits(28)), 32);
        when others => v := unsigned(rnd_bits(32));
      end case;
      return v;
    end;

    variable last_time  : std_logic_vector(41 downto 0);
    variable last_stamp : std_logic_vector(31 downto 0);
    variable last_done  : std_logic;
    variable elapsed, base : unsigned(31 downto 0);
    variable idle : natural := 0;
    variable changes : natural := 0;
    variable hold_initialize : boolean;

    procedure note(cycle : integer) is
    begin
      write(l, cycle); write(l, string'(" "));
      hwrite(l, "00" & saved_time_out); write(l, string'(" "));
      hwrite(l, timestamp_out); write(l, string'(" "));
      write(l, initialization_done);
      writeline(f, l);
      last_time := saved_time_out; last_stamp := timestamp_out; last_done := initialization_done;
      changes := changes + 1;
    end;
  begin
    file_open(f, TRACE, write_mode);
    wait for 1 ns;
    assert initialization_done = '0' report "FAIL: done before initialize" severity failure;
    note(-2);

    for i in 0 to rnd(5) loop wait until rising_edge(clk); end loop;
    saved_time_in <= rnd_calendar;
    elapsed := rnd_elapsed;
    base    := unsigned(rnd_bits(32));
    if rnd(10) = 0 then
      -- the host clock went back
      timestamp_now   <= std_logic_vector(base);
      timestamp_saved <= std_logic_vector(base + elapsed);
    else
      timestamp_saved <= std_logic_vector(base);
      timestamp_now   <= std_logic_vector(base + elapsed);
    end if;
    initialize <= '1';
    hold_initialize := rnd(2) = 0;
    wait until rising_edge(clk);
    if not hold_initialize then
      initialize <= '0';
      -- the inputs may change once the pulse is over
      if rnd(2) = 0 then
        saved_time_in   <= rnd_calendar;
        timestamp_now   <= rnd_bits(32);
        timestamp_saved <= rnd_bits(32);
      end if;
    end if;

    -- nothing may show before the end of the initialization
    for i in 0 to 400000 loop
      wait for 1 ns;
      exit when initialization_done = '1';
      assert saved_time_out = last_time and timestamp_out = last_stamp
        report "FAIL: outputs changed during the initialization" severity failure;
      wait until rising_edge(clk);
    end loop;
    assert initialization_done = '1' report "FAIL: initialization did not end" severity failure;

    for cycle in 0 to CYCLES - 1 loop
      if saved_time_out /= last_time or timestamp_out /= last_stamp or initialization_done /= last_done then
        note(cycle);
      end if;

      game_time_write <= '0';
      game_reset      <= '0';
      if idle > 0 then
        idle := idle - 1;
        if rnd(10) = 0 then game_time_in <= rnd_calendar; end if;
      else
        case rnd(16) is
          when 0 to 8 =>
            game_time_in    <= rnd_calendar;
            game_time_write <= '1';
            if rnd(3) = 0 then game_time_time_only <= '1'; else game_time_time_only <= '0'; end if;
            if rnd(12) = 0 then game_reset <= '1'; end if;
          when 9 =>
            game_reset <= '1';
          when 10 =>
            initialize      <= not initialize;
            saved_time_in   <= rnd_calendar;
            timestamp_now   <= rnd_bits(32);
            timestamp_saved <= rnd_bits(32);
          when 11 =>
            game_time_time_only <= not game_time_time_only;
            game_time_in        <= rnd_calendar;
          when others => null;
        end case;
        -- most of the time the next thing happens within a few clocks, to hit
        -- the clock before, at and after a tick or a write
        case rnd(5) is
          when 0 | 1  => idle := rnd(3);
          when 2      => idle := rnd(2 * CLK_HZ + 2);
          when 3      => idle := rnd(8 * CLK_HZ);
          when others => idle := rnd(40 * CLK_HZ);
        end case;
      end if;

      wait until rising_edge(clk);
      wait for 1 ns;
    end loop;
    note(CYCLES);
    file_close(f);
    assert changes > 20 report "FAIL: the outputs hardly changed" severity failure;
    report "PASS " & integer'image(changes) & " changes";
    finished <= true;
    wait;
  end process;
end;
