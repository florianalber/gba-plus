-- Drives gba_sound_ch3 with random but repeatable bus traffic (register and
-- wave memory writes in all sizes, reads, restarts, resets) and writes every
-- change of its outputs and every value read to a file. Two versions of the
-- module that behave the same give the same file for the same SEED.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all; use IEEE.math_real.all;
use std.textio.all;
use work.pProc_bus_gba.all;
entity tb_sound_ch3 is
  generic (SEED : positive := 1; CYCLES : positive := 300000; TRACE : string := "trace.txt");
end;
architecture sim of tb_sound_ch3 is
  signal clk : std_logic := '0';
  signal finished : boolean := false;
  signal reset, loading, ch_on_ss, cyc : std_logic := '0';
  signal gb_on : std_logic := '0';
  signal bus_b : proc_bus_gb_type;
  signal out_b : signed(15 downto 0);
  signal on_b : std_logic;
  signal adr  : std_logic_vector(bus_b.Adr'range) := (others => '0');
  signal din  : std_logic_vector(bus_b.Din'range) := (others => '0');
  signal bena : std_logic_vector(3 downto 0) := "0000";
  signal rnw, ena, rst : std_logic := '0';
begin
  clk <= not clk after 5 ns when not finished else '0';
  bus_b.Adr <= adr; bus_b.Din <= din; bus_b.bEna <= bena; bus_b.rnw <= rnw; bus_b.ena <= ena; bus_b.rst <= rst; bus_b.acc <= "10";
  bus_b.Dout <= (others => 'Z'); bus_b.done <= 'Z';

  dut : entity work.gba_sound_ch3 port map (clk, reset, gb_on, ch_on_ss, loading, bus_b, cyc, out_b, on_b);

  process
    variable s1 : positive := SEED; variable s2 : positive := 99;
    variable r : real;
    variable changes, nonzero : natural := 0;
    variable last : signed(15 downto 0) := (others => '0');
    variable last_on : std_logic := '0';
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
    variable d : std_logic_vector(31 downto 0);
  begin
    file_open(f, TRACE, write_mode);
    wait until rising_edge(clk); wait until rising_edge(clk);
    gb_on <= '1';
    for c in 1 to CYCLES loop
      wait until rising_edge(clk);
      wait for 1 ns;
      if out_b /= last or on_b /= last_on then
        write(l, c); write(l, string'(" ")); write(l, to_integer(out_b)); write(l, string'(" ")); write(l, on_b);
        writeline(f, l);
        last_on := on_b;
      end if;
      if rnw = '1' and ena = '1' then
        write(l, c); write(l, string'(" read "));
        for i in bus_b.Dout'range loop
          if bus_b.Dout(i) = '1' then write(l, string'("1")); elsif bus_b.Dout(i) = '0' then write(l, string'("0")); else write(l, string'("-")); end if;
        end loop;
        writeline(f, l);
      end if;
      if out_b /= last then changes := changes + 1; last := out_b; end if;
      if out_b /= 0 then nonzero := nonzero + 1; end if;

      ena <= '0'; reset <= '0'; rst <= '0';
      if rnd(2) = 0 then cyc <= '1'; else cyc <= '0'; end if;
      if rnd(6) = 0 then
        ena <= '1';
        case rnd(10) is
          when 0 | 1 => adr <= std_logic_vector(to_unsigned(16#70#, adr'length));
          when 2 | 3 => adr <= std_logic_vector(to_unsigned(16#74#, adr'length));
          when 4 => adr <= std_logic_vector(to_unsigned(16#90#, adr'length));
          when 5 => adr <= std_logic_vector(to_unsigned(16#94#, adr'length));
          when 6 => adr <= std_logic_vector(to_unsigned(16#98#, adr'length));
          when 7 => adr <= std_logic_vector(to_unsigned(16#9C#, adr'length));
          when others => adr <= std_logic_vector(to_unsigned(16#60# + 4 * rnd(20), adr'length));
        end case;
        d := rnd_bits(32);
        -- often: channel on, both banks, a high rate, restart, no length stop
        if rnd(3) /= 0 then d(7) := '1'; d(30 downto 29) := std_logic_vector(to_unsigned(1 + rnd(3), 2)); end if;
        if rnd(2) = 0 then d(10 downto 3) := x"FF"; d(15) := '1'; d(14) := '0'; end if;
        din <= d;
        if rnd(4) = 0 then bena <= rnd_bits(4); else bena <= "1111"; end if;
        if rnd(8) = 0 then rnw <= '1'; else rnw <= '0'; end if;
      end if;
      case rnd(60000) is
        when 0 => gb_on <= '0';
        when 1 | 2 => reset <= '1'; if rnd(2) = 0 then ch_on_ss <= '1'; else ch_on_ss <= '0'; end if;
        when 3 => rst <= '1';
        when 4 | 5 => loading <= not loading;
        when others => gb_on <= '1';
      end case;
    end loop;
    assert changes > CYCLES / 2000 and nonzero > CYCLES / 20
      report "FAIL: channel 3 hardly played (" & integer'image(changes) & " changes)" severity failure;
    file_close(f);
    report "PASS " & integer'image(changes) & " changes of the output, " & integer'image(nonzero) & " clocks with sound";
    finished <= true;
    wait;
  end process;
end;
