-- Drives gba_dma (all four channels) with random but repeatable traffic:
-- register writes in all sizes, start triggers, a bus that answers after a
-- random delay, resets and loads over the savestate bus. Every change of the
-- outputs, every value read and every change of the internal addresses and
-- counters (read over the savestate bus) goes to a file. Two versions that
-- behave the same give the same file for the same SEED.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all; use IEEE.math_real.all;
use std.textio.all;
use work.pProc_bus_gba.all;

entity tb_dma_trace is
  generic (SEED : positive := 1; CYCLES : positive := 400000; TRACE : string := "trace.txt");
end;

architecture sim of tb_dma_trace is
  signal clk : std_logic := '0';
  signal finished : boolean := false;
  signal reset, loading : std_logic := '0';
  signal bus_b, ss_b : proc_bus_gb_type;
  signal adr, ss_adr : std_logic_vector(bus_b.Adr'range) := (others => '0');
  signal din, ss_din : std_logic_vector(bus_b.Din'range) := (others => '0');
  signal bena : std_logic_vector(3 downto 0) := "0000";
  signal rnw, ena, rst, ss_rnw, ss_ena : std_logic := '0';
  signal new_cycles : unsigned(7 downto 0) := (others => '0');
  signal new_cycles_valid, cpu_idle, do_step, hblank, vblank, video_start, video_stop : std_logic := '0';
  signal sound_req : std_logic_vector(1 downto 0) := "00";
  signal bus_din : std_logic_vector(31 downto 0) := (others => '0');
  signal bus_done, bus_unread : std_logic := '0';

  signal irp : std_logic_vector(3 downto 0);
  signal lastread, bus_dout, debug : std_logic_vector(31 downto 0);
  signal dma_on, dma_soon, c_new, c_first, c_dword, c_rom, c_init, bus_rnw, bus_ena : std_logic;
  signal c_adrup : std_logic_vector(3 downto 0);
  signal eepromcount : unsigned(16 downto 0);
  signal bus_adr : std_logic_vector(27 downto 0);
  signal bus_acc : std_logic_vector(1 downto 0);
begin
  clk <= not clk after 5 ns when not finished else '0';

  bus_b.Adr <= adr; bus_b.Din <= din; bus_b.bEna <= bena; bus_b.rnw <= rnw; bus_b.ena <= ena; bus_b.rst <= rst; bus_b.acc <= "10";
  bus_b.Dout <= (others => 'Z'); bus_b.done <= 'Z';
  ss_b.Adr <= ss_adr; ss_b.Din <= ss_din; ss_b.bEna <= "1111"; ss_b.rnw <= ss_rnw; ss_b.ena <= ss_ena; ss_b.rst <= '0'; ss_b.acc <= "10";
  ss_b.Dout <= (others => 'Z'); ss_b.done <= 'Z';

  dut : entity work.gba_dma port map (
    clk100 => clk, reset => reset, savestate_bus => ss_b, loading_savestate => loading, gb_bus => bus_b,
    new_cycles => new_cycles, new_cycles_valid => new_cycles_valid,
    IRP_DMA => irp, lastread_dma => lastread, dma_on => dma_on, CPU_bus_idle => cpu_idle, do_step => do_step, dma_soon => dma_soon,
    sound_dma_req => sound_req, hblank_trigger => hblank, vblank_trigger => vblank,
    videodma_start => video_start, videodma_stop => video_stop,
    dma_new_cycles => c_new, dma_first_cycles => c_first, dma_dword_cycles => c_dword, dma_toROM => c_rom,
    dma_init_cycles => c_init, dma_cycles_adrup => c_adrup, dma_eepromcount => eepromcount,
    dma_bus_Adr => bus_adr, dma_bus_rnw => bus_rnw, dma_bus_ena => bus_ena, dma_bus_acc => bus_acc,
    dma_bus_dout => bus_dout, dma_bus_din => bus_din, dma_bus_done => bus_done, dma_bus_unread => bus_unread,
    debug_dma => debug);

  process
    variable s1 : positive := SEED; variable s2 : positive := 4711;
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
    type regions_t is array (0 to 7) of std_logic_vector(3 downto 0);
    constant REGIONS : regions_t := (x"2", x"3", x"6", x"7", x"8", x"9", x"D", x"E");
    type shown_t is array (0 to 11) of std_logic_vector(31 downto 0);
    variable shown : shown_t := (others => (others => 'U'));
    variable outputs, last_outputs : std_logic_vector(159 downto 0) := (others => 'U');
    variable d : std_logic_vector(31 downto 0);
    variable ss_index : natural := 0;
    variable answer_in : integer := -1;
    variable in_reset : natural := 0;
    variable transfers, irqs : natural := 0;
    variable channel : natural;
  begin
    file_open(f, TRACE, write_mode);
    wait until rising_edge(clk); wait until rising_edge(clk);
    for c in 1 to CYCLES loop
      wait until rising_edge(clk);
      wait for 1 ns;

      outputs := irp & lastread & dma_on & dma_soon & c_new & c_first & c_dword & c_rom & c_init & c_adrup
                 & std_logic_vector(eepromcount) & bus_adr & bus_rnw & bus_ena & bus_acc & bus_dout & debug;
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
      if bus_ena = '1' and bus_rnw = '0' then transfers := transfers + 1; end if;
      if irp /= "0000" then irqs := irqs + 1; end if;

      -- the bus answers each access after 1 to 6 clocks
      bus_done <= '0';
      if bus_ena = '1' then answer_in := rnd(6); end if;
      if answer_in = 0 then
        bus_done <= '1'; bus_din <= rnd_bits(32); bus_unread <= bit_of(rnd(8) = 0);
      end if;
      if answer_in >= 0 then answer_in := answer_in - 1; end if;

      cpu_idle <= bit_of(rnd(8) /= 0);
      do_step  <= bit_of(rnd(8) /= 0);
      new_cycles_valid <= bit_of(rnd(3) = 0);
      new_cycles <= to_unsigned(1 + rnd(12), 8);
      hblank <= bit_of(rnd(200) = 0);
      vblank <= bit_of(rnd(3000) = 0);
      sound_req(0) <= bit_of(rnd(500) = 0);
      sound_req(1) <= bit_of(rnd(700) = 0);
      video_start <= bit_of(rnd(2000) = 0);
      video_stop <= bit_of(rnd(5000) = 0);

      -- register writes and a few reads
      ena <= '0'; rst <= '0';
      if rnd(40) = 0 then
        ena <= '1';
        channel := rnd(4);
        d := rnd_bits(32);
        case rnd(4) is
          when 0 =>
            adr <= std_logic_vector(to_unsigned(16#B0# + 12 * channel, adr'length));
            if rnd(4) /= 0 then d(27 downto 24) := REGIONS(rnd(8)); end if;
          when 1 =>
            adr <= std_logic_vector(to_unsigned(16#B4# + 12 * channel, adr'length));
            if rnd(4) /= 0 then d(27 downto 24) := REGIONS(rnd(8)); end if;
          when others =>
            adr <= std_logic_vector(to_unsigned(16#B8# + 12 * channel, adr'length));
            -- mostly short transfers that are switched on
            if rnd(6) /= 0 then d(15 downto 0) := std_logic_vector(to_unsigned(1 + rnd(24), 16)); end if;
            if rnd(20) = 0 then d(15 downto 0) := x"0000"; end if;
            if rnd(4) /= 0 then d(31) := '1'; end if;
            if rnd(3) = 0 then d(29 downto 28) := "00"; end if;
        end case;
        din <= d;
        if rnd(5) = 0 then bena <= rnd_bits(4); else bena <= "1111"; end if;
        rnw <= bit_of(rnd(10) = 0);
      end if;

      -- the internal registers, one address after the other
      ss_ena <= '0'; ss_rnw <= '1';
      ss_index := (ss_index + 1) mod 12;
      ss_adr <= std_logic_vector(to_unsigned(50 + ss_index, ss_adr'length));

      -- now and then a reset, during which the savestate bus writes some of them
      if in_reset > 0 then
        in_reset := in_reset - 1;
        if rnd(3) = 0 then
          ss_ena <= '1'; ss_rnw <= '0'; ss_din <= rnd_bits(32);
          if rnd(2) = 0 then ss_din(27 downto 24) <= REGIONS(rnd(8)); end if;
          if rnd(2) = 0 then ss_din(16 downto 5) <= (others => '0'); end if;
        end if;
        if in_reset = 0 then reset <= '0'; end if;
      else
        case rnd(40000) is
          when 0 | 1 | 2 => reset <= '1'; in_reset := 1 + rnd(40); answer_in := -1;
          when 3 => rst <= '1';
          when 4 | 5 => loading <= not loading;
          when others => null;
        end case;
      end if;
    end loop;
    assert transfers > CYCLES / 200 and irqs > 5
      report "FAIL: hardly any transfers (" & integer'image(transfers) & ", " & integer'image(irqs) & " interrupts)" severity failure;
    file_close(f);
    report "PASS " & integer'image(transfers) & " transfers, " & integer'image(irqs) & " interrupts";
    finished <= true;
    wait;
  end process;
end;
