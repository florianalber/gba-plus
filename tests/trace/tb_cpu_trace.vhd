-- Runs gba_cpu on a memory that holds a random but repeatable program at every
-- address: instructions of all kinds in ARM and Thumb, with random data for
-- loads. Interrupts, halts, DMA pauses, slow steps, wait states, resets and
-- loads over the savestate bus come at random times. Every change of the
-- outputs and of the registers (read over the savestate bus) goes to a file.
-- Two versions that behave the same give the same file for the same SEED.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all; use IEEE.math_real.all;
use std.textio.all;
use work.pProc_bus_gba.all;

entity tb_cpu_trace is
  generic (SEED : positive := 1; CYCLES : positive := 100000; TRACE : string := "trace.txt");
end;

architecture sim of tb_cpu_trace is
  signal clk : std_logic := '0';
  signal finished : boolean := false;
  signal reset : std_logic := '1';
  signal gb_on : std_logic := '0';
  signal ss_b : proc_bus_gb_type;
  signal ss_adr : std_logic_vector(ss_b.Adr'range) := (others => '0');
  signal ss_din : std_logic_vector(ss_b.Din'range) := (others => '0');
  signal ss_rnw, ss_ena : std_logic := '0';

  signal adr, dout, lastread, dbg_pc, dbg_mixed : std_logic_vector(31 downto 0);
  signal din : std_logic_vector(31 downto 0) := (others => '0');
  signal rnw, ena, cpu_done, idle, in_bios, jump : std_logic;
  signal bus_done : std_logic := '0';
  signal acc, lowbits : std_logic_vector(1 downto 0);
  signal waitcnt : unsigned(14 downto 0) := (others => '0');
  signal waitcnt_update, settle, dma_on, do_step, cpu_irp, new_halt : std_logic := '0';
  signal underclock : std_logic_vector(1 downto 0) := "00";
  signal irp_in : std_logic_vector(15 downto 0) := (others => '0');
  signal dma_new, dma_first, dma_dword, dma_rom, dma_init : std_logic := '0';
  signal dma_adrup : std_logic_vector(3 downto 0) := (others => '0');
  signal new_cycles : unsigned(7 downto 0);
  signal new_cycles_valid : std_logic;

  function mix(x : unsigned(31 downto 0)) return unsigned is
    variable h : unsigned(31 downto 0) := x;
  begin
    h := h xor shift_right(h, 16);
    h := resize(h * to_unsigned(16#45D9F3B#, 32), 32);
    h := h xor shift_right(h, 15);
    h := resize(h * to_unsigned(16#16A6B45#, 32), 32);
    h := h xor shift_right(h, 16);
    return h;
  end;

  -- a random word, shaped so that every kind of ARM instruction comes up often
  function arm_word(h : unsigned(31 downto 0); k : unsigned(31 downto 0)) return std_logic_vector is
    variable w : std_logic_vector(31 downto 0) := std_logic_vector(h);
  begin
    if k(7 downto 6) /= "00" then w(31 downto 28) := "1110"; end if;          -- mostly without a condition
    case to_integer(k(3 downto 0)) is
      when 0 to 5 => w(27 downto 26) := "00";                                 -- data processing and what shares its codes
      when 6 to 8 => w(27 downto 26) := "01";                                 -- load and store
      when 9      => w(27 downto 25) := "000"; w(7) := '1'; w(4) := '1';      -- halfword loads, multiply, swap
      when 10     => w(27 downto 25) := "100";                                -- block transfer
      when 11     => w(27 downto 25) := "101";                                -- branch, mostly a short one
                     if k(8) = '1' then w(23 downto 10) := (others => w(9)); end if;
      when 12     => w(27 downto 24) := "0000"; w(7 downto 4) := "1001";      -- multiply
      when 13     => w(27 downto 23) := "00010"; w(20) := '0';                -- status register, swap
                     if k(9) = '1' then w(27 downto 4) := x"12FFF1"; end if;  -- branch and exchange
      when 14     => if k(9 downto 8) = "00" then w(27 downto 24) := "1111";  -- software interrupt
                     else w(27 downto 26) := "00"; w(15 downto 12) := "1111"; -- a result that goes to the PC
                     end if;
      when others => null;                                                    -- anything
    end case;
    return w;
  end;

  function memory(a : std_logic_vector(31 downto 0); size : std_logic_vector(1 downto 0); program : positive) return std_logic_vector is
    variable h, k : unsigned(31 downto 0);
    variable w : std_logic_vector(31 downto 0);
  begin
    if size = ACCESS_32BIT then
      h := mix(unsigned(a(31 downto 2) & "00") + to_unsigned(program * 7919, 32));
      k := mix(h + 1);
      return arm_word(h, k);
    else
      h := mix(unsigned(a(31 downto 1) & '1') + to_unsigned(program * 7919, 32));
      w := std_logic_vector(h);
      return w;
    end if;
  end;
begin
  clk <= not clk after 5 ns when not finished else '0';

  ss_b.Adr <= ss_adr; ss_b.Din <= ss_din; ss_b.bEna <= "1111"; ss_b.rnw <= ss_rnw; ss_b.ena <= ss_ena; ss_b.rst <= '0'; ss_b.acc <= "10";
  ss_b.Dout <= (others => 'Z'); ss_b.done <= 'Z';

  dut : entity work.gba_cpu generic map (is_simu => '0') port map (
    clk100 => clk, gb_on => gb_on, reset => reset, savestate_bus => ss_b,
    gb_bus_Adr => adr, gb_bus_rnw => rnw, gb_bus_ena => ena, gb_bus_acc => acc, gb_bus_dout => dout,
    gb_bus_din => din, gb_bus_done => bus_done,
    wait_cnt_value => waitcnt, wait_cnt_update => waitcnt_update, Underclock => underclock, bus_lowbits => lowbits,
    settle => settle, dma_on => dma_on, do_step => do_step, done => cpu_done, CPU_bus_idle => idle,
    PC_in_BIOS => in_bios, lastread => lastread, jump_out => jump,
    new_cycles_out => new_cycles, new_cycles_valid => new_cycles_valid,
    dma_new_cycles => dma_new, dma_first_cycles => dma_first, dma_dword_cycles => dma_dword, dma_toROM => dma_rom,
    dma_init_cycles => dma_init, dma_cycles_adrup => dma_adrup,
    IRP_in => irp_in, cpu_IRP => cpu_irp, new_halt => new_halt,
    DISPSTAT_debug => (others => '0'), debug_fifocount => 0,
    timerdebug0 => (others => '0'), timerdebug1 => (others => '0'), timerdebug2 => (others => '0'), timerdebug3 => (others => '0'),
    cyclenr => open, cyclecount => open, cyclesum => open,
    debug_cpu_pc => dbg_pc, debug_cpu_mixed => dbg_mixed);

  process
    variable s1 : positive := SEED; variable s2 : positive := 31337;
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
    type modes_t is array (0 to 6) of std_logic_vector(3 downto 0);
    constant MODES : modes_t := (x"0", x"1", x"2", x"3", x"7", x"B", x"F");
    type shown_t is array (0 to 46) of std_logic_vector(31 downto 0);
    variable shown : shown_t := (others => (others => 'U'));
    variable outputs, last_outputs : std_logic_vector(178 downto 0) := (others => 'U');
    variable ss_index : natural := 0;
    variable answer_in : integer := -1;
    variable in_reset : natural := 8;
    variable dma_left, slow_left : natural := 0;
    variable fetches, thumbs, writes, jumps : natural := 0;
    variable v : std_logic_vector(31 downto 0);
  begin
    file_open(f, TRACE, write_mode);
    wait until rising_edge(clk); wait until rising_edge(clk);
    gb_on <= '1';
    for c in 1 to CYCLES loop
      wait until rising_edge(clk);
      wait for 1 ns;

      outputs := adr & rnw & ena & acc & dout & lowbits & cpu_done & idle & in_bios & lastread & jump
                 & std_logic_vector(new_cycles) & new_cycles_valid & dbg_pc & dbg_mixed;
      if outputs /= last_outputs then
        write(l, c); write(l, string'(" o ")); write(l, to_hstring(outputs)); writeline(f, l);
        last_outputs := outputs;
      end if;
      if ss_rnw = '1' and ss_b.Dout /= shown(ss_index) then
        write(l, c); write(l, string'(" s ")); write(l, ss_index); write(l, string'(" ")); write(l, to_hstring(ss_b.Dout)); writeline(f, l);
        shown(ss_index) := ss_b.Dout;
      end if;
      if ena = '1' then
        if rnw = '1' then fetches := fetches + 1; else writes := writes + 1; end if;
        if rnw = '1' and acc = ACCESS_16BIT then thumbs := thumbs + 1; end if;
      end if;
      if jump = '1' then jumps := jumps + 1; end if;

      -- the memory answers each access after 1 to 4 clocks
      bus_done <= '0';
      if ena = '1' then answer_in := rnd(4); v := memory(adr, acc, SEED); end if;
      if answer_in = 0 then bus_done <= '1'; din <= v; end if;
      if answer_in >= 0 then answer_in := answer_in - 1; end if;

      -- the rest of the GBA: steps, DMA pauses, interrupts, halts
      if slow_left > 0 then slow_left := slow_left - 1; do_step <= bit_of(rnd(4) = 0);
      else do_step <= '1'; if rnd(5000) = 0 then slow_left := 1 + rnd(400); end if;
      end if;
      dma_new <= '0'; dma_first <= '0'; dma_dword <= '0'; dma_rom <= '0'; dma_init <= '0';
      if dma_left > 0 then
        dma_left := dma_left - 1;
        dma_on <= bit_of(dma_left > 0);
        if rnd(3) = 0 then
          dma_new <= '1'; dma_first <= bit_of(rnd(4) = 0); dma_dword <= bit_of(rnd(2) = 0);
          dma_rom <= bit_of(rnd(8) = 0); dma_adrup <= rnd_bits(4);
        elsif rnd(10) = 0 then
          dma_init <= '1';
        end if;
      elsif rnd(3000) = 0 then
        dma_left := 2 + rnd(60); dma_on <= '1';
      end if;
      settle <= bit_of(rnd(4000) = 0);
      cpu_irp <= bit_of(rnd(1500) = 0);
      if rnd(300) = 0 then irp_in <= rnd_bits(16); end if;
      new_halt <= bit_of(rnd(30000) = 0);
      -- Wait states: the cycle counters of the CPU are integers of 5 bits. With
      -- the slowest settings a sum leaves that range, which stops the simulation
      -- (the hardware wraps around). So no 8 cycles for the save memory, and the
      -- second and third ROM area always with one cycle for following accesses.
      waitcnt_update <= '0';
      if c = 1 or rnd(8000) = 0 then
        v := rnd_bits(32);
        if v(1 downto 0) = "11" then v(1 downto 0) := "10"; end if;
        v(7) := '1';
        v(10) := '1';
        waitcnt <= unsigned(v(14 downto 0)); waitcnt_update <= '1';
      end if;
      if rnd(20000) = 0 then underclock <= rnd_bits(2); elsif rnd(2000) = 0 then underclock <= "00"; end if;

      -- the registers, one address after the other
      ss_ena <= '0'; ss_rnw <= '1';
      ss_index := (ss_index + 1) mod 47;
      ss_adr <= std_logic_vector(to_unsigned(ss_index, ss_adr'length));

      -- a reset now and then, during which the savestate bus writes registers
      if in_reset > 0 then
        in_reset := in_reset - 1;
        answer_in := -1;
        if rnd(2) = 0 then
          ss_ena <= '1'; ss_rnw <= '0';
          ss_index := rnd(47);
          ss_adr <= std_logic_vector(to_unsigned(ss_index, ss_adr'length));
          v := rnd_bits(32);
          if ss_index = 46 then v(9 downto 6) := MODES(rnd(7)); v(0) := '0'; end if;
          ss_din <= v;
        end if;
        if in_reset = 0 then reset <= '0'; end if;
      elsif rnd(15000) = 0 then
        reset <= '1'; in_reset := 4 + rnd(120);
      end if;
    end loop;
    file_close(f);
    if fetches > CYCLES / 40 and thumbs > CYCLES / 400 and writes > CYCLES / 2000 and jumps > CYCLES / 2000 then
      report "PASS " & integer'image(fetches) & " reads, " & integer'image(thumbs) & " of 16 bits, "
             & integer'image(writes) & " writes, " & integer'image(jumps) & " jumps";
    else
      report "FAIL: the program hardly ran: " & integer'image(fetches) & " reads, " & integer'image(thumbs) & " of 16 bits, "
             & integer'image(writes) & " writes, " & integer'image(jumps) & " jumps" severity error;
    end if;
    finished <= true;
    wait;
  end process;
end;
