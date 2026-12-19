-- Boot skips the BIOS intro: after each reset the CPU savestate registers hold the
-- state the BIOS would hand over (PC at the ROM entry point, stacks, system mode).
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all;
use work.pProc_bus_gba.all; use work.pRegmap_gba.all; use work.pReg_savestates.all;
entity tb_boot_skip is end;
architecture sim of tb_boot_skip is
  signal clk : std_logic := '0';
  signal gb_on : std_logic := '1';
  signal rst_o, ld_done, busy : std_logic;
  signal ibus : proc_bus_gb_type;
  signal gbus : proc_bus_gb_type;
  signal pc, r13, r0_13, r2_13, r3_13 : std_logic_vector(31 downto 0);
  signal mixed : std_logic_vector(11 downto 0);
  signal z32 : std_logic_vector(31 downto 0) := (others=>'0');
  signal z12 : std_logic_vector(11 downto 0) := (others=>'0');
  signal done : boolean := false;
begin
  clk <= not clk after 5 ns when not done;
  dut: entity work.gba_savestates generic map (0,0,0)
    port map (clk100=>clk, gb_on=>gb_on, reset=>rst_o, load_done=>ld_done, increaseSSHeaderCount=>'0',
      save=>'0', load=>'0', savestate_address=>0, savestate_busy=>busy, cpu_jump=>'0',
      internal_bus_out=>ibus, bus_ena_in=>'0', gb_bus=>gbus,
      SAVE_BusReadData=>z32, SAVE_BusReadDone=>'0', bus_out_Dout=>(others=>'0'), bus_out_done=>'0');
  r_pc : entity work.eProcReg_gba generic map (REG_SAVESTATE_PC) port map (clk, ibus, z32, pc);
  r_13 : entity work.eProcReg_gba generic map (REG_SAVESTATE_REGS, 13) port map (clk, ibus, z32, r13);
  r_013: entity work.eProcReg_gba generic map (REG_SAVESTATE_REGS_0_13) port map (clk, ibus, z32, r0_13);
  r_213: entity work.eProcReg_gba generic map (REG_SAVESTATE_REGS_2_13) port map (clk, ibus, z32, r2_13);
  r_313: entity work.eProcReg_gba generic map (REG_SAVESTATE_REGS_3_13) port map (clk, ibus, z32, r3_13);
  r_mx : entity work.eProcReg_gba generic map (REG_SAVESTATE_CPUMIXED) port map (clk, ibus, z12, mixed);
  process begin
    for k in 1 to 2 loop
      if k = 2 then gb_on <= '0'; wait for 20 ns; gb_on <= '1'; end if;
      wait until rising_edge(clk) and rst_o = '1';
      wait for 1 ns;
      report "PC=" & to_hstring(pc) & " R13=" & to_hstring(r13) & " R0_13=" & to_hstring(r0_13) & " R2_13=" & to_hstring(r2_13) & " R3_13=" & to_hstring(r3_13) & " MIX=" & to_hstring(mixed);
      assert pc = x"08000000" and r13 = x"03007F00" and r0_13 = x"03007F00" and r2_13 = x"03007FA0" and r3_13 = x"03007FE0" and mixed = x"3C0" report "FAIL" severity failure;
    end loop;
    report "PASS"; done <= true; wait;
  end process;
end;
