-- The game starts without the BIOS intro: when the CPU is released, its registers
-- hold the state the BIOS would hand over (PC at the ROM entry point, stacks, system
-- mode). The values are written over the internal bus while the reset is held, and
-- every write has to fall into that time: the CPU has no second register that would
-- keep a value written earlier. Nothing may be written before gb_on rises: until the
-- PLL has locked, a register write can be lost and the game would start with a wrong PC.
-- A short gb_on pulse (off and on again within the reset sequence) still starts the game.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all;
use work.pProc_bus_gba.all; use work.pRegmap_gba.all; use work.pReg_savestates.all;
entity tb_boot_skip is end;
architecture sim of tb_boot_skip is
  signal clk : std_logic := '0';
  signal gb_on : std_logic := '0';
  signal rst_o, ld_done, busy, sleep : std_logic;
  signal ibus : proc_bus_gb_type;
  signal gbus : proc_bus_gb_type;
  signal pc, r13, r0_13, r2_13, r3_13 : std_logic_vector(31 downto 0);
  signal mixed : std_logic_vector(11 downto 0);
  signal z32 : std_logic_vector(31 downto 0) := (others=>'0');
  signal z12 : std_logic_vector(11 downto 0) := (others=>'0');
  signal m_ena, m_done : std_logic := '0';
  signal early, bare, strobe_1 : boolean := false;
  signal done : boolean := false;
begin
  clk <= not clk after 5 ns when not done;
  dut: entity work.gba_savestates generic map (0,0,0)
    port map (clk100=>clk, gb_on=>gb_on, reset=>rst_o, load_done=>ld_done, increaseSSHeaderCount=>'0',
      save=>'0', load=>'0', savestate_address=>0, savestate_busy=>busy, cpu_jump=>'0', sleep_savestate=>sleep,
      internal_bus_out=>ibus, bus_ena_in=>'0', gb_bus=>gbus, SAVE_Bus_ena=>m_ena,
      SAVE_BusReadData=>z32, SAVE_BusReadDone=>m_done, bus_out_Dout=>(others=>'0'), bus_out_done=>'0');
  m_done <= m_ena when rising_edge(clk);
  r_pc : entity work.eProcReg_gba generic map (REG_SAVESTATE_PC) port map (clk, ibus, z32, pc);
  r_13 : entity work.eProcReg_gba generic map (REG_SAVESTATE_REGS, 13) port map (clk, ibus, z32, r13);
  r_013: entity work.eProcReg_gba generic map (REG_SAVESTATE_REGS_0_13) port map (clk, ibus, z32, r0_13);
  r_213: entity work.eProcReg_gba generic map (REG_SAVESTATE_REGS_2_13) port map (clk, ibus, z32, r2_13);
  r_313: entity work.eProcReg_gba generic map (REG_SAVESTATE_REGS_3_13) port map (clk, ibus, z32, r3_13);
  r_mx : entity work.eProcReg_gba generic map (REG_SAVESTATE_CPUMIXED) port map (clk, ibus, z12, mixed);
  early <= true when rising_edge(clk) and gb_on = '0' and now < 10 us and
                     (rst_o = '1' or ibus.ena = '1' or ibus.rst = '1' or m_ena = '1');
  -- eProcRegLoad_gba passes a write strobe on one clock later; the owner of the
  -- register takes the value in that clock, in its reset branch
  process (clk) begin
    if rising_edge(clk) then
      strobe_1 <= ibus.ena = '1' and ibus.rnw = '0';
      if strobe_1 and rst_o /= '1' then bare <= true; end if;
    end if;
  end process;
  process begin
    wait for 10 us;
    assert not early report "FAIL: boot sequence ran before gb_on" severity failure;
    for k in 1 to 3 loop
      gb_on <= '1';
      wait until sleep = '0' for 20 ms;   -- released in the last clock of the reset
      assert sleep = '0' report "FAIL: CPU still held" severity failure;
      wait for 1 ns;
      report "PC=" & to_hstring(pc) & " R13=" & to_hstring(r13) & " R0_13=" & to_hstring(r0_13) & " R2_13=" & to_hstring(r2_13) & " R3_13=" & to_hstring(r3_13) & " MIX=" & to_hstring(mixed);
      assert pc = x"08000000" and r13 = x"03007F00" and r0_13 = x"03007F00" and r2_13 = x"03007FA0" and r3_13 = x"03007FE0" and mixed = x"3C0" report "FAIL" severity failure;
      assert rst_o = '1' report "FAIL: CPU released before the end of the reset" severity failure;
      wait for 1 us;
      assert not bare report "FAIL: internal register written without the reset" severity failure;
      assert rst_o = '0' and sleep = '0' report "FAIL: reset not released" severity failure;
      gb_on <= '0';
      wait for 1 us;                      -- the second time: back on while the sequence for "off" still runs
      assert rst_o = '1' and sleep = '1' report "FAIL: CPU not held while off" severity failure;
      if k /= 2 then
        wait until rst_o = '0' for 1 ms;
        wait for 1 us;
        assert rst_o = '0' and sleep = '1' report "FAIL: CPU not held while off" severity failure;
      end if;
    end loop;
    report "PASS"; done <= true; wait;
  end process;
end;
