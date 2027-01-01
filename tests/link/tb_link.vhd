-- Two link modules (gba_serial) joined by a model of the cable, as two consoles
-- in multi-player mode. Console A sits on the small plug of the cable and is the
-- parent, console B is the child. Each console has its own emulated clock; B's is
-- shifted and a little slower. Checks:
--   * without a cable the registers read as with no partner and nothing is driven
--   * words go both ways at all four speeds, both consoles get their interrupt,
--     and both report the partner (link_active)
--   * a console whose emulated clock stops in the middle of a word (what a
--     rewind snapshot or a speed change would do) spoils that word, and the
--     next exchange works again
-- The bus is driven as gba_memorymux drives it: the address without its lowest
-- two bits, byte enables, the data in its place in the word.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all;
use work.pProc_bus_gba.all;

entity tb_link is
end;

architecture sim of tb_link is
  signal clk : std_logic := '0';
  signal finished : boolean := false;
  signal cable : std_logic := '0';

  type console_t is record
    adr  : std_logic_vector(27 downto 0);
    din  : std_logic_vector(31 downto 0);
    bena : std_logic_vector(3 downto 0);
    rnw  : std_logic;
    ena  : std_logic;
    rst  : std_logic;
  end record;
  constant IDLE_BUS : console_t := ((others => '0'), (others => '0'), "0000", '1', '0', '0');
  signal a, b : console_t := IDLE_BUS;
  signal bus_a, bus_b : proc_bus_gb_type;
  signal tick_a, tick_b : std_logic := '0';
  signal stop_b : boolean := false;
  signal irq_a, irq_b : std_logic;
  signal irqs_a, irqs_b : natural := 0;
  signal so_a, so_b, sck_a, sck_b, intclk_a, intclk_b : std_logic;
  signal sd_out_a, sd_dir_a, sc_out_a, sc_dir_a, active_a : std_logic;
  signal sd_out_b, sd_dir_b, sc_out_b, sc_dir_b, active_b : std_logic;
  signal si_a, si_b, sd_line, sc_line, sd_a, sd_b, sc_a, sc_b : std_logic;
begin
  clk <= not clk after 5 ns when not finished else '0';

  bus_a.Adr <= a.adr; bus_a.Din <= a.din; bus_a.bEna <= a.bena; bus_a.rnw <= a.rnw; bus_a.ena <= a.ena;
  bus_a.rst <= a.rst; bus_a.acc <= "10"; bus_a.Dout <= (others => 'Z'); bus_a.done <= 'Z';
  bus_b.Adr <= b.adr; bus_b.Din <= b.din; bus_b.bEna <= b.bena; bus_b.rnw <= b.rnw; bus_b.ena <= b.ena;
  bus_b.rst <= b.rst; bus_b.acc <= "10"; bus_b.Dout <= (others => 'Z'); bus_b.done <= 'Z';

  -- emulated clocks: one cycle every 6 clocks; B starts later and every 64th
  -- of its cycles is a clock longer (0.26 % slower)
  process (clk)
    variable ca : integer range 0 to 7 := 0;
    variable cb : integer range 0 to 7 := 3;
    variable nb : integer range 0 to 63 := 0;
  begin
    if rising_edge(clk) then
      tick_a <= '0'; tick_b <= '0';
      if ca = 5 then ca := 0; tick_a <= '1'; else ca := ca + 1; end if;
      if not stop_b then
        if (nb /= 63 and cb = 5) or cb = 6 then
          cb := 0; tick_b <= '1';
          if nb = 63 then nb := 0; else nb := nb + 1; end if;
        else
          cb := cb + 1;
        end if;
      end if;
      if irq_a = '1' then irqs_a <= irqs_a + 1; end if;
      if irq_b = '1' then irqs_b <= irqs_b + 1; end if;
    end if;
  end process;

  -- The cable. SD is one line with a pull-up that either console may pull low,
  -- SC is driven by the parent, the parent's plug grounds its SI, and the
  -- parent's SO goes to the child's SI. Without a cable all inputs float high.
  sd_line <= '0' when (sd_dir_a = '1' and sd_out_a = '0') or (sd_dir_b = '1' and sd_out_b = '0') else '1';
  sc_line <= sc_out_a when sc_dir_a = '1' else sc_out_b when sc_dir_b = '1' else '1';
  si_a <= '0' when cable = '1' else '1';
  si_b <= so_a when cable = '1' else '1';
  sd_a <= sd_line when cable = '1' else '1' when sd_dir_a = '0' else sd_out_a;
  sd_b <= sd_line when cable = '1' else '1' when sd_dir_b = '0' else sd_out_b;
  sc_a <= sc_line when cable = '1' else '1' when sc_dir_a = '0' else sc_out_a;
  sc_b <= sc_line when cable = '1' else '1' when sc_dir_b = '0' else sc_out_b;

  con_a : entity work.gba_serial port map (
    clk100 => clk, gb_bus => bus_a, new_cycles => x"01", new_cycles_valid => tick_a, new_exact_cycle => tick_a,
    IRP_Serial => irq_a, serial_data_out => so_a, serial_data_in => si_a, serial_clk_out => sck_a,
    serial_clk_in => sc_a, serial_int_clock => intclk_a, serial_sd_out => sd_out_a, serial_sd_in => sd_a,
    serial_sd_dir => sd_dir_a, serial_sc_out => sc_out_a, serial_sc_in => sc_a, serial_sc_dir => sc_dir_a,
    link_active => active_a);
  con_b : entity work.gba_serial port map (
    clk100 => clk, gb_bus => bus_b, new_cycles => x"01", new_cycles_valid => tick_b, new_exact_cycle => tick_b,
    IRP_Serial => irq_b, serial_data_out => so_b, serial_data_in => si_b, serial_clk_out => sck_b,
    serial_clk_in => sc_b, serial_int_clock => intclk_b, serial_sd_out => sd_out_b, serial_sd_in => sd_b,
    serial_sd_dir => sd_dir_b, serial_sc_out => sc_out_b, serial_sc_in => sc_b, serial_sc_dir => sc_dir_b,
    link_active => active_b);

  process
    constant SIODATA : integer := 16#120#;
    constant SIOCNT  : integer := 16#128#;   -- the word at 0x128 holds SIOCNT and, in its upper half, SIOMLT_SEND
    constant RCNT    : integer := 16#134#;
    type speed_cycles_t is array (0 to 3) of natural;
    constant BIT_CYCLES : speed_cycles_t := (1747, 436, 291, 145);
    variable va, vb : std_logic_vector(31 downto 0);
    variable seed : unsigned(31 downto 0) := x"1D872B41";
    variable wa, wb : std_logic_vector(15 downto 0);
    variable na, nb : natural;

    impure function rnd return std_logic_vector is
    begin
      seed := seed xor shift_left(seed, 13);
      seed := seed xor shift_right(seed, 17);
      seed := seed xor shift_left(seed, 5);
      return std_logic_vector(seed(15 downto 0));
    end;
    procedure wr(signal c : out console_t; adr : integer; upper : boolean; value : std_logic_vector(15 downto 0)) is
    begin
      wait until rising_edge(clk);
      c.adr <= std_logic_vector(to_unsigned(adr, 28)); c.rnw <= '0'; c.ena <= '1';
      if upper then c.bena <= "1100"; c.din <= value & x"0000"; else c.bena <= "0011"; c.din <= x"0000" & value; end if;
      wait until rising_edge(clk);
      c.ena <= '0'; c.rnw <= '1'; c.bena <= "0000";
      wait until rising_edge(clk);
    end;
    procedure rd(signal c : out console_t; signal bus_c : in proc_bus_gb_type; adr : integer;
                 variable value : out std_logic_vector(31 downto 0)) is
    begin
      wait until rising_edge(clk);
      c.adr <= std_logic_vector(to_unsigned(adr, 28)); c.rnw <= '1'; c.ena <= '1';
      wait until rising_edge(clk);
      c.ena <= '0';
      wait for 1 ns;
      value := bus_c.Dout;
    end;
    procedure ticks(n : natural) is
    begin
      for i in 1 to n loop
        wait until rising_edge(clk) and tick_a = '1';
      end loop;
    end;
    procedure setup(speed : natural) is
      variable cnt : std_logic_vector(15 downto 0);
    begin
      cnt := x"6000" or std_logic_vector(to_unsigned(speed, 16));   -- multi-player mode, interrupt on
      wr(a, RCNT, false, x"0000"); wr(b, RCNT, false, x"0000");
      wr(a, SIOCNT, false, cnt);   wr(b, SIOCNT, false, cnt);
    end;
    -- one exchange started by the parent; returns what both consoles hold afterwards
    procedure exchange(speed : natural; word_a, word_b : std_logic_vector(15 downto 0)) is
      variable cnt : std_logic_vector(15 downto 0);
    begin
      cnt := x"6080" or std_logic_vector(to_unsigned(speed, 16));
      wr(a, SIOCNT, true, word_a); wr(b, SIOCNT, true, word_b);
      na := irqs_a; nb := irqs_b;
      wr(a, SIOCNT, false, cnt);
      ticks(BIT_CYCLES(speed) * 60);
      rd(a, bus_a, SIODATA, va); rd(b, bus_b, SIODATA, vb);
    end;
  begin
    -- no cable: multi-player mode reads as without a partner
    wait for 1 us;
    setup(3);
    ticks(40000);
    wr(a, SIOCNT, true, x"1234");
    wr(a, SIOCNT, false, x"6083");
    ticks(20000);
    rd(a, bus_a, SIOCNT, va);
    assert va = x"12346043" report "FAIL: no cable: SIOCNT reads " & to_hstring(va) severity failure;
    rd(a, bus_a, SIODATA, va);
    assert va = x"FFFFFFFF" report "FAIL: no cable: data reads " & to_hstring(va) severity failure;
    rd(a, bus_a, 16#124#, va);
    assert va = x"FFFFFFFF" report "FAIL: no cable: slots 2 and 3 read " & to_hstring(va) severity failure;
    assert irqs_a = 0 and active_a = '0' report "FAIL: no cable: the port saw a partner" severity failure;
    assert sd_dir_a = '0' and sc_dir_a = '0' and so_a = '1' and intclk_a = '0'
      report "FAIL: no cable: pins are driven" severity failure;
    -- normal serial mode stays "no cable" too
    wr(a, SIOCNT, false, x"4081");
    ticks(2000);
    rd(a, bus_a, SIOCNT, va);
    assert va(15 downto 0) = x"4041" and irqs_a = 0 and intclk_a = '0'
      report "FAIL: normal mode: SIOCNT reads " & to_hstring(va) severity failure;
    report "no cable: as without a partner";

    cable <= '1';
    for speed in 3 downto 0 loop
      setup(speed);
      ticks(20000);     -- the parent needs 16384 cycles of a quiet cable to take its role
      rd(a, bus_a, SIOCNT, va);
      assert va(7 downto 2) = "000010" report "FAIL: parent before the first word: SIOCNT " & to_hstring(va) severity failure;
      assert active_a = '1' report "FAIL: parent does not report the cable" severity failure;
      for n in 1 to 6 loop
        wa := rnd; wb := rnd;
        exchange(speed, wa, wb);
        assert va = wb & wa and vb = wb & wa
          report "FAIL: speed " & integer'image(speed) & ": sent " & to_hstring(wa) & " and " & to_hstring(wb) &
                 ", parent holds " & to_hstring(va) & ", child " & to_hstring(vb) severity failure;
        assert irqs_a = na + 1 and irqs_b = nb + 1 report "FAIL: interrupts missing after an exchange" severity failure;
        rd(a, bus_a, SIOCNT, va); rd(b, bus_b, SIOCNT, vb);
        assert va(7 downto 2) = "000010" report "FAIL: parent after a word: SIOCNT " & to_hstring(va) severity failure;
        assert vb(7 downto 2) = "000111" report "FAIL: child after a word: SIOCNT " & to_hstring(vb) severity failure;
        assert active_a = '1' and active_b = '1' report "FAIL: partner not reported" severity failure;
      end loop;
      report "speed " & integer'image(speed) & ": 6 words both ways";
    end loop;

    -- the child's emulated clock stands still for 2.5 ms inside a word
    setup(3);
    ticks(20000);
    exchange(3, x"5A5A", x"C33C");
    assert va = x"C33C5A5A" report "FAIL: exchange before the stop" severity failure;
    wr(a, SIOCNT, true, x"1111"); wr(b, SIOCNT, true, x"2222");
    na := irqs_b;
    wr(a, SIOCNT, false, x"6083");
    ticks(500);
    stop_b <= true;
    wait for 2500 us;
    stop_b <= false;
    ticks(20000);
    rd(b, bus_b, SIODATA, vb);
    assert vb /= x"22221111" or irqs_b = na report "FAIL: the stopped console still got its word" severity failure;
    report "a stopped clock spoils the word (child holds " & to_hstring(vb) & ")";
    ticks(40000);
    for n in 1 to 3 loop
      wa := rnd; wb := rnd;
      exchange(3, wa, wb);
    end loop;
    assert va = wb & wa and vb = wb & wa
      report "FAIL: no recovery after the stop: parent " & to_hstring(va) & ", child " & to_hstring(vb) severity failure;

    -- leaving multi-player mode ends the report
    wr(b, SIOCNT, false, x"0000");
    wr(a, SIOCNT, false, x"0000");
    ticks(10);
    assert active_a = '0' and active_b = '0' report "FAIL: partner still reported outside multi-player mode" severity failure;

    report "PASS link";
    finished <= true;
    wait;
  end process;
end;
