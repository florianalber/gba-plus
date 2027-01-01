-- Runs gba_cpu alone on a real program: program/rom.hex at 0x08000000 and 4 KB
-- of RAM at 0x03000000, both in whole words. The CPU is started the way
-- gba_savestates starts it (registers written over the savestate bus while the
-- reset is held, system mode, PC at the start of the ROM). The memory answers
-- every access after a random number of clocks.
--
-- The program only runs the instructions under test and leaves what it saw in
-- the RAM. At the end it writes where its table of expected words is, where
-- the observed words are and how many, and a mark. The bench compares the two
-- and names every word that differs.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all; use IEEE.math_real.all;
use std.textio.all;
use work.pProc_bus_gba.all;

entity tb_cpu_program is
  generic (SEED : positive := 1; ROM : string := "rom.hex"; CYCLES : positive := 400000);
end;

architecture sim of tb_cpu_program is
  constant ROM_WORDS : natural := 4096;
  constant RAM_WORDS : natural := 1024;
  constant REPORT_AT : natural := 16#FF0# / 4;       -- expected table, observed table, words, mark
  constant MARK : std_logic_vector(31 downto 0) := x"C0DE0001";
  type mem_t is array (natural range <>) of std_logic_vector(31 downto 0);

  signal clk : std_logic := '0';
  signal finished : boolean := false;
  signal reset : std_logic := '1';
  signal gb_on : std_logic := '0';
  signal ss_b : proc_bus_gb_type;
  signal ss_adr : std_logic_vector(ss_b.Adr'range) := (others => '0');
  signal ss_din : std_logic_vector(ss_b.Din'range) := (others => '0');
  signal ss_rnw, ss_ena : std_logic := '0';

  signal adr, dout : std_logic_vector(31 downto 0);
  signal din : std_logic_vector(31 downto 0) := (others => '0');
  signal rnw, ena : std_logic;
  signal bus_done : std_logic := '0';
  signal acc : std_logic_vector(1 downto 0);
  signal waitcnt : unsigned(14 downto 0) := (others => '0');
  signal waitcnt_update : std_logic := '0';

  -- what a word of the program's tables is about
  function name_of(i : natural) return string is
    type names_t is array (0 to 4) of string(1 to 3);
    constant MODES : names_t := ("IRQ", "SVC", "ABT", "UND", "FIQ");
    variable k : natural;
  begin
    if i < 85 then
      k := i mod 17;
      if k = 15 then return "store in " & MODES(i / 17) & ", r14 of the user in the second store";
      elsif k = 16 then return "store in " & MODES(i / 17) & ", r15";
      else return "store in " & MODES(i / 17) & ", r" & integer'image(k) & " of the user";
      end if;
    elsif i < 190 then
      k := (i - 85) mod 21;
      if k < 14 then return "load in " & MODES((i - 85) / 21) & ", r" & integer'image(k + 1) & " as the mode sees it";
      else return "load in " & MODES((i - 85) / 21) & ", r" & integer'image(k - 6) & " as system mode sees it";
      end if;
    elsif i < 205 then return "store in system mode, r" & integer'image(i - 190);
    elsif i < 219 then return "load in system mode, r" & integer'image(i - 204);
    elsif i < 223 then return "base in the list: store without writeback, word " & integer'image(i - 219);
    elsif i < 226 then return "base in the list: store with writeback, base first, word " & integer'image(i - 223);
    elsif i < 230 then return "base in the list: store with writeback, base second, word " & integer'image(i - 226);
    elsif i < 234 then return "base in the list: store downwards with writeback, word " & integer'image(i - 230);
    elsif i < 238 then return "base in the list: store downwards without writeback, word " & integer'image(i - 234);
    elsif i < 241 then return "base in the list: load, word " & integer'image(i - 238);
    elsif i < 244 then return "store of user registers in IRQ with its stack pointer as base, word " & integer'image(i - 241);
    else return "load of user registers in IRQ with its stack pointer as base, word " & integer'image(i - 244);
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
    wait_cnt_value => waitcnt, wait_cnt_update => waitcnt_update, Underclock => "00", bus_lowbits => open,
    settle => '0', dma_on => '0', do_step => '1', done => open, CPU_bus_idle => open,
    PC_in_BIOS => open, lastread => open, jump_out => open,
    new_cycles_out => open, new_cycles_valid => open,
    dma_new_cycles => '0', dma_first_cycles => '0', dma_dword_cycles => '0', dma_toROM => '0',
    dma_init_cycles => '0', dma_cycles_adrup => (others => '0'),
    IRP_in => (others => '0'), cpu_IRP => '0', new_halt => '0',
    DISPSTAT_debug => (others => '0'), debug_fifocount => 0,
    timerdebug0 => (others => '0'), timerdebug1 => (others => '0'), timerdebug2 => (others => '0'), timerdebug3 => (others => '0'),
    cyclenr => open, cyclecount => open, cyclesum => open,
    debug_cpu_pc => open, debug_cpu_mixed => open);

  process
    variable s1 : positive := SEED; variable s2 : positive := 4711;
    variable r : real;
    impure function rnd(n : positive) return natural is
    begin
      uniform(s1, s2, r); return integer(floor(r * real(n))) mod n;
    end;
    file f : text;
    variable l : line;
    variable rom_mem : mem_t(0 to ROM_WORDS - 1) := (others => (others => '0'));
    variable ram_mem : mem_t(0 to RAM_WORDS - 1) := (others => (others => '0'));
    variable words : natural := 0;
    variable answer_in : integer := -1;
    variable v, expected, observed : std_logic_vector(31 downto 0);
    variable index, at_expected, at_observed, count, wrong : natural := 0;
    variable bad_access, done : boolean := false;

    -- a write of one register as gba_savestates does it: address and data, the strobe, one clock more
    procedure write_register(word : natural; value : std_logic_vector(31 downto 0)) is
    begin
      ss_adr <= std_logic_vector(to_unsigned(word, ss_adr'length)); ss_din <= value; ss_rnw <= '0';
      wait until rising_edge(clk); wait for 1 ns;
      ss_ena <= '1';
      wait until rising_edge(clk); wait for 1 ns;
      ss_ena <= '0';
      wait until rising_edge(clk); wait for 1 ns;
    end;
  begin
    file_open(f, ROM, read_mode);
    while not endfile(f) loop
      readline(f, l);
      hread(l, v);
      rom_mem(words) := v;
      words := words + 1;
    end loop;
    file_close(f);

    wait until rising_edge(clk); wait until rising_edge(clk); wait for 1 ns;
    gb_on <= '1';
    for word in 0 to 46 loop
      if word = 0 then write_register(word, x"08000000");          -- PC
      elsif word = 46 then write_register(word, x"000003C0");      -- system mode, ARM, as after the boot
      else write_register(word, x"00000000");
      end if;
    end loop;
    ss_rnw <= '1';
    -- wait states as games set them, without 8 cycles for the save memory
    waitcnt <= to_unsigned(16#4314#, 15); waitcnt_update <= '1';
    wait until rising_edge(clk); wait for 1 ns;
    waitcnt_update <= '0';
    for i in 1 to 8 loop wait until rising_edge(clk); end loop;
    wait for 1 ns;
    reset <= '0';

    for c in 1 to CYCLES loop
      wait until rising_edge(clk);
      wait for 1 ns;
      bus_done <= '0';
      if ena = '1' then
        answer_in := rnd(4);
        index := to_integer(unsigned(adr(23 downto 2)));
        v := (others => '0');
        if acc /= ACCESS_32BIT or adr(1 downto 0) /= "00" then
          bad_access := true;
          report "access that is not a whole word at " & to_hstring(adr) severity error;
        elsif adr(31 downto 24) = x"08" and index < ROM_WORDS and rnw = '1' then
          v := rom_mem(index);
        elsif adr(31 downto 24) = x"03" and index < RAM_WORDS then
          if rnw = '1' then v := ram_mem(index); else ram_mem(index) := dout; end if;
        else
          bad_access := true;
          report "access outside the memory at " & to_hstring(adr) severity error;
        end if;
      end if;
      if answer_in = 0 then bus_done <= '1'; din <= v; end if;
      if answer_in >= 0 then answer_in := answer_in - 1; end if;
      if ram_mem(REPORT_AT + 3) = MARK then done := true; exit; end if;
    end loop;

    if not done then
      report "FAIL: the program did not come to its end" severity error;
    elsif bad_access then
      report "FAIL: the program left its memory" severity error;
    else
      at_expected := to_integer(unsigned(ram_mem(REPORT_AT)(23 downto 2)));
      at_observed := to_integer(unsigned(ram_mem(REPORT_AT + 1)(23 downto 2)));
      count := to_integer(unsigned(ram_mem(REPORT_AT + 2)));
      for i in 0 to count - 1 loop
        expected := rom_mem(at_expected + i);
        observed := ram_mem(at_observed + i);
        if observed /= expected then
          wrong := wrong + 1;
          report "word " & integer'image(i) & " (" & name_of(i) & "): " & to_hstring(observed) & ", expected " & to_hstring(expected) severity warning;
        end if;
      end loop;
      if wrong = 0 then
        report "PASS " & integer'image(count) & " words as expected";
      else
        report "FAIL: " & integer'image(wrong) & " of " & integer'image(count) & " words differ" severity error;
      end if;
    end if;
    finished <= true;
    wait;
  end process;
end;
