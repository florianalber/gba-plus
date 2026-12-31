-- Drives gba_timer (all four timers) with random but repeatable traffic:
-- register writes in all sizes, cycles from the CPU, resets and loads over the
-- savestate bus. Every change of the outputs, every value read and every change
-- of the counters (read over the savestate bus) goes to a file. Two versions
-- that behave the same give the same file for the same SEED.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all; use IEEE.math_real.all;
use std.textio.all;
use work.pProc_bus_gba.all;

entity tb_timer_trace is
  generic (SEED : positive := 1; CYCLES : positive := 400000; TRACE : string := "trace.txt");
end;

architecture sim of tb_timer_trace is
  signal clk : std_logic := '0';
  signal finished : boolean := false;
  signal reset, loading : std_logic := '0';
  signal gb_on : std_logic := '0';
  signal bus_b, ss_b : proc_bus_gb_type;
  signal adr, ss_adr : std_logic_vector(bus_b.Adr'range) := (others => '0');
  signal din, ss_din : std_logic_vector(bus_b.Din'range) := (others => '0');
  signal bena : std_logic_vector(3 downto 0) := "0000";
  signal rnw, ena, rst, ss_rnw, ss_ena : std_logic := '0';
  signal new_cycles : unsigned(7 downto 0) := (others => '0');
  signal new_cycles_valid : std_logic := '0';
  signal irp : std_logic_vector(3 downto 0);
  signal tick0, tick1 : std_logic;
  signal debug0, debug1, debug2, debug3 : std_logic_vector(31 downto 0);
begin
  clk <= not clk after 5 ns when not finished else '0';

  bus_b.Adr <= adr; bus_b.Din <= din; bus_b.bEna <= bena; bus_b.rnw <= rnw; bus_b.ena <= ena; bus_b.rst <= rst; bus_b.acc <= "10";
  bus_b.Dout <= (others => 'Z'); bus_b.done <= 'Z';
  ss_b.Adr <= ss_adr; ss_b.Din <= ss_din; ss_b.bEna <= "1111"; ss_b.rnw <= ss_rnw; ss_b.ena <= ss_ena; ss_b.rst <= '0'; ss_b.acc <= "10";
  ss_b.Dout <= (others => 'Z'); ss_b.done <= 'Z';

  dut : entity work.gba_timer generic map (is_simu => '1') port map (
    clk100 => clk, gb_on => gb_on, reset => reset, savestate_bus => ss_b, loading_savestate => loading, gb_bus => bus_b,
    new_cycles => new_cycles, new_cycles_valid => new_cycles_valid, IRP_Timer => irp,
    timer0_tick => tick0, timer1_tick => tick1,
    debugout0 => debug0, debugout1 => debug1, debugout2 => debug2, debugout3 => debug3);

  process
    variable s1 : positive := SEED; variable s2 : positive := 1234;
    variable r : real;
    file f : text;
    variable l : line;
    impure function rnd(n : positive) return natural is
    begin
      uniform(s1, s2, r); return integer(floor(r * real(n))) mod n;
    end;
    impure function rnd_bits(n : positive) return std_logic_vector is
      variable v : std_logic_vector(n - 1 downto 0);
    begin
      for i in v'range loop if rnd(2) = 1 then v(i) := '1'; else v(i) := '0'; end if; end loop;
      return v;
    end;
    function bit_of(b : boolean) return std_logic is begin if b then return '1'; else return '0'; end if; end;
    function text_of(v : std_logic_vector) return string is
      variable s : string(1 to v'length); variable n : natural := 1;
    begin
      for i in v'range loop
        if v(i) = '1' then s(n) := '1'; elsif v(i) = '0' then s(n) := '0'; else s(n) := '-'; end if;
        n := n + 1;
      end loop;
      return s;
    end;
    type shown_t is array (0 to 3) of std_logic_vector(31 downto 0);
    variable shown : shown_t := (others => (others => 'U'));
    variable outputs, last_outputs : std_logic_vector(133 downto 0) := (others => 'U');
    variable d : std_logic_vector(31 downto 0);
    variable ss_index : natural := 0;
    variable in_reset : natural := 0;
    variable overflows : natural := 0;
    variable burst : natural := 0;
    variable again_in : integer := -1;
    variable cycles_now : boolean := false;
  begin
    file_open(f, TRACE, write_mode);
    wait until rising_edge(clk); wait until rising_edge(clk);
    gb_on <= '1';
    for c in 1 to CYCLES loop
      wait until rising_edge(clk);
      wait for 1 ns;

      outputs := irp & tick0 & tick1 & debug0 & debug1 & debug2 & debug3;
      if outputs /= last_outputs then
        write(l, c); write(l, string'(" o ")); write(l, text_of(outputs)); writeline(f, l);
        last_outputs := outputs;
      end if;
      if ss_rnw = '1' and ss_b.Dout /= shown(ss_index) then
        write(l, c); write(l, string'(" s ")); write(l, ss_index); write(l, string'(" ")); write(l, text_of(ss_b.Dout)); writeline(f, l);
        shown(ss_index) := ss_b.Dout;
      end if;
      if rnw = '1' and ena = '1' then
        write(l, c); write(l, string'(" r ")); write(l, text_of(bus_b.Dout)); writeline(f, l);
      end if;
      if irp /= "0000" then overflows := overflows + 1; end if;

      -- cycles from the CPU: mostly a few, now and then none for a while or many at once
      if burst > 0 then
        burst := burst - 1;
        new_cycles_valid <= '0';
      else
        new_cycles_valid <= bit_of(rnd(3) = 0);
        if rnd(3000) = 0 then burst := 1 + rnd(3000); end if;
      end if;
      case rnd(12) is
        when 0 => new_cycles <= to_unsigned(rnd(3), 8);
        when 1 => new_cycles <= to_unsigned(rnd(256), 8);
        when others => new_cycles <= to_unsigned(1 + rnd(12), 8);
      end case;
      -- a repeated start (see below): no cycles until it is on the bus, then some at once
      if cycles_now then
        new_cycles_valid <= '1'; new_cycles <= to_unsigned(2 + rnd(10), 8);
        cycles_now := false;
      elsif again_in >= 0 then
        new_cycles_valid <= '0';
      end if;

      -- register writes and a few reads
      ena <= '0'; rst <= '0';
      if again_in = 0 then
        -- the same write once more, so that a start meets the first cycles of the start before it
        ena <= '1';
        cycles_now := true;
        again_in := -1;
      elsif again_in > 0 then
        again_in := again_in - 1;
      elsif rnd(60) = 0 then
        ena <= '1';
        adr <= std_logic_vector(to_unsigned(16#100# + 4 * rnd(4), adr'length));
        d := rnd_bits(32);
        -- mostly running, often close to the overflow, often without prescaler
        if rnd(4) /= 0 then d(23) := '1'; end if;
        if rnd(2) = 0 then d(15 downto 8) := x"FF"; end if;
        if rnd(3) = 0 then d(17 downto 16) := "00"; end if;
        if rnd(3) /= 0 then d(18) := '0'; end if;
        din <= d;
        if rnd(5) = 0 then bena <= rnd_bits(4); else bena <= "1111"; end if;
        rnw <= bit_of(rnd(5) = 0);
        if rnd(4) = 0 then
          d(23) := '1'; din <= d; bena <= "1111"; rnw <= '0';
          again_in := rnd(4);
        end if;
      end if;

      -- the counters, one timer after the other
      ss_ena <= '0'; ss_rnw <= '1';
      ss_index := (ss_index + 1) mod 4;
      ss_adr <= std_logic_vector(to_unsigned(62 + ss_index, ss_adr'length));

      -- now and then a reset, during which the savestate bus writes some of them
      if in_reset > 0 then
        in_reset := in_reset - 1;
        if rnd(3) = 0 then
          ss_ena <= '1'; ss_rnw <= '0'; ss_din <= rnd_bits(32);
        end if;
        if in_reset = 0 then reset <= '0'; end if;
      else
        case rnd(40000) is
          when 0 | 1 | 2 => reset <= '1'; in_reset := 1 + rnd(20);
          when 3 => rst <= '1';
          when 4 | 5 => loading <= not loading;
          when 6 => gb_on <= '0';
          when others => gb_on <= '1';
        end case;
      end if;
    end loop;
    assert overflows > CYCLES / 2000
      report "FAIL: the timers hardly overflowed (" & integer'image(overflows) & ")" severity failure;
    file_close(f);
    report "PASS " & integer'image(overflows) & " overflows";
    finished <= true;
    wait;
  end process;
end;
