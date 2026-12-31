library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all;     

use work.pRegmap_gba.all;
use work.pProc_bus_gba.all;
use work.pReg_savestates.all;

entity gba_timer_module is
   generic
   (
      is_simu                : std_logic;
      index                  : integer;
      Reg_L                  : regmap_type;
      Reg_H_Prescaler        : regmap_type;
      Reg_H_Count_up         : regmap_type;
      Reg_H_Timer_IRQ_Enable : regmap_type;
      Reg_H_Timer_Start_Stop : regmap_type
   );
   port 
   (
      clk100              : in    std_logic; 
      gb_on               : in    std_logic;
      reset               : in    std_logic;      
      
      savestate_bus       : inout proc_bus_gb_type;
      loading_savestate   : in    std_logic;
      
      gb_bus              : inout proc_bus_gb_type := ((others => 'Z'), (others => 'Z'), (others => 'Z'), 'Z', 'Z', 'Z', "ZZ", "ZZZZ", 'Z');
      
      new_cycles          : in    unsigned(7 downto 0);
      new_cycles_valid    : in    std_logic;
      countup_in          : in    std_logic;
      
      tick                : out   std_logic := '0';
      IRP_Timer           : out   std_logic := '0';
      
      debugout            : out   std_logic_vector(31 downto 0)
   );
end entity;

architecture arch of gba_timer_module is

   signal L_Counter_Reload   : std_logic_vector(Reg_L                 .upper downto Reg_L                 .lower) := (others => '0');
   signal H_Prescaler        : std_logic_vector(Reg_H_Prescaler       .upper downto Reg_H_Prescaler       .lower) := (others => '0');
   signal H_Count_up         : std_logic_vector(Reg_H_Count_up        .upper downto Reg_H_Count_up        .lower) := (others => '0');
   signal H_Timer_IRQ_Enable : std_logic_vector(Reg_H_Timer_IRQ_Enable.upper downto Reg_H_Timer_IRQ_Enable.lower) := (others => '0');
   signal H_Timer_Start_Stop : std_logic_vector(Reg_H_Timer_Start_Stop.upper downto Reg_H_Timer_Start_Stop.lower) := (others => '0');
                                                                                                                                                    
   signal H_Timer_Start_Stop_written : std_logic;                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   

   signal counter_readback : std_logic_vector(15 downto 0) := (others => '0');
   signal counter          : unsigned(16 downto 0) := (others => '0');
   signal prescalecounter  : unsigned(10 downto 0) := (others => '0');
   signal border_select    : std_logic_vector(1 downto 0) := "00";
   signal prescale_full    : std_logic;
   signal minus_border     : unsigned(10 downto 0);
   signal counts_cycles    : std_logic;
   signal start_write      : std_logic;
   signal running          : std_logic;
   signal count_up         : std_logic;
   signal cycles_start     : std_logic;
   signal cycles_less_2    : unsigned(7 downto 0);
   signal counter_late     : unsigned(7 downto 0);
   signal counter_early    : unsigned(16 downto 0);
   signal counter_take     : std_logic;
   signal counter_term     : unsigned(16 downto 0);
   signal counter_sum      : unsigned(16 downto 0);
   signal prescale_start   : std_logic;
   signal prescale_late    : unsigned(7 downto 0);
   signal prescale_take    : std_logic;
   signal prescale_term    : unsigned(10 downto 0);
   signal prescale_sum     : unsigned(10 downto 0);
   signal timer_on         : std_logic := '0';
   signal timer_on_next    : std_logic := '0';
   
   -- savestate
   signal ss_load_timer        : std_logic; -- no second register for a load, see eProcRegLoad_gba
   signal SAVESTATE_TIMER_BACK : std_logic_vector(29 downto 0);
   
   
begin 

   SAVESTATE_TIMER_BACK(0)            <= timer_on;       
   SAVESTATE_TIMER_BACK(1)            <= timer_on_next;  
   SAVESTATE_TIMER_BACK(18 downto 2)  <= std_logic_vector(counter);        
   SAVESTATE_TIMER_BACK(29 downto 19) <= std_logic_vector(prescalecounter);

   iSAVESTATE_TIMER : entity work.eProcRegLoad_gba generic map (REG_SAVESTATE_TIMER, index) port map (clk100, savestate_bus, SAVESTATE_TIMER_BACK, ss_load_timer);


   iL_Counter_Reload   : entity work.eProcReg_gba generic map ( Reg_L                  ) port map  (clk100, gb_bus, counter_readback   , L_Counter_Reload  );  
   iH_Prescaler        : entity work.eProcReg_gba generic map ( Reg_H_Prescaler        ) port map  (clk100, gb_bus, H_Prescaler        , H_Prescaler       );  
   iH_Count_up         : entity work.eProcReg_gba generic map ( Reg_H_Count_up         ) port map  (clk100, gb_bus, H_Count_up         , H_Count_up        );   
   iH_Timer_IRQ_Enable : entity work.eProcReg_gba generic map ( Reg_H_Timer_IRQ_Enable ) port map  (clk100, gb_bus, H_Timer_IRQ_Enable , H_Timer_IRQ_Enable);  
   iH_Timer_Start_Stop : entity work.eProcReg_gba generic map ( Reg_H_Timer_Start_Stop ) port map  (clk100, gb_bus, H_Timer_Start_Stop , H_Timer_Start_Stop , H_Timer_Start_Stop_written );  
   
   debugout <= x"00" & H_Timer_Start_Stop & H_Timer_IRQ_Enable & "000" & H_Count_up & H_Prescaler & counter_readback;
   
   -- 0, 1, 2, 3 for a prescaler of 1, 64, 256 and 1024 cycles
   prescale_full <= '1' when (border_select = "00" and prescalecounter /= 0) or
                             (border_select = "01" and prescalecounter(10 downto 6) /= 0) or
                             (border_select = "10" and prescalecounter(10 downto 8) /= 0) or
                             (border_select = "11" and prescalecounter(10) = '1') else '0';

   -- the prescaler as a negative number, to be added to the prescale counter
   minus_border  <= to_unsigned(16#7FF#, 11) when border_select = "00" else
                    to_unsigned(16#7C0#, 11) when border_select = "01" else
                    to_unsigned(16#700#, 11) when border_select = "10" else
                    to_unsigned(16#400#, 11);

   counts_cycles <= '1' when (H_Count_up = "0" or index = 0) else '0';
   start_write   <= '1' when (H_Timer_Start_Stop_written = '1' and loading_savestate = '0' and H_Timer_Start_Stop = "1" and timer_on = '0') else '0';
   running       <= timer_on and timer_on_next;
   count_up      <= '1' when (H_Count_up = "1" and countup_in = '1') else '0';

   -- Counter and prescale counter have one adder each. The cycles arrive late in
   -- the clock period, so on their way to the adder stands only the choice
   -- between them and the other operand, which is known early. Whether the sum
   -- is stored is decided beside the adder, in the process.
   -- A timer that waits for its start counts the cycles from the third on.
   cycles_less_2   <= new_cycles - 2;
   cycles_start    <= '1' when (timer_on_next = '1' and new_cycles >= 2) else '0';

   counter_late    <= new_cycles when running = '1' else cycles_less_2;
   counter_early   <= to_unsigned(1, 17) when (count_up = '1' or prescale_full = '1') else
                      '1' & unsigned(L_Counter_Reload); -- less 16#10000#, which is the same as plus 16#10000# in 17 bits
   counter_take    <= '1' when (running = '0' or (count_up = '0' and counts_cycles = '1' and new_cycles_valid = '1')) else '0';
   counter_term    <= resize(counter_late, 17) when counter_take = '1' else counter_early;
   counter_sum     <= counter + counter_term;

   prescale_start  <= (not running) or count_up;
   prescale_late   <= cycles_less_2 when prescale_start = '1' else new_cycles;
   prescale_take   <= '1' when (prescale_start = '1' or (counts_cycles = '1' and new_cycles_valid = '1')) else '0';
   prescale_term   <= resize(prescale_late, 11) when prescale_take = '1' else minus_border;
   prescale_sum    <= prescalecounter + prescale_term;

   process (clk100)
   begin
      if rising_edge(clk100) then
      
         tick      <= '0';
         IRP_Timer <= '0';

         if (reset = '1') then
      
            -- the reset is held while gba_savestates writes the register
            if (ss_load_timer = '1') then
               timer_on         <= savestate_bus.Din(0);
               timer_on_next    <= savestate_bus.Din(1);
               counter          <= unsigned(savestate_bus.Din(18 downto 2));
               prescalecounter  <= unsigned(savestate_bus.Din(29 downto 19));
            end if;
      
         elsif (gb_on = '1') then
         
            -- set_settings
            if (H_Timer_Start_Stop_written = '1' and loading_savestate = '0') then
               timer_on_next <= H_Timer_Start_Stop(H_Timer_Start_Stop'left);
            end if;
            
            border_select <= H_Prescaler;

            --work
            
            if (new_cycles_valid = '1') then
               timer_on <= timer_on_next;
            end if;

            if (running = '1' and count_up = '1') then
            
               counter <= counter_sum;
               if (new_cycles_valid = '1' and counts_cycles = '1' and cycles_start = '1' and H_Prescaler /= "00") then
                  prescalecounter <= prescale_sum;
               end if;
               
            elsif (running = '1') then
            
               if (counts_cycles = '1' and new_cycles_valid = '1') then
                  if (H_Prescaler = "00") then
                     counter <= counter_sum;
                  else
                     prescalecounter <= prescale_sum;
                  end if;
               elsif (prescale_full = '1') then
                  prescalecounter <= prescale_sum;
                  counter         <= counter_sum;
               elsif (counter(16) = '1') then
                  counter <= counter_sum;
                  tick    <= '1';
                  if (H_Timer_IRQ_Enable = "1") then
                     IRP_Timer <= '1';
                  end if;
               end if;
               
            else
            
               if (start_write = '1') then
                  counter         <= '0' & unsigned(L_Counter_Reload);
                  prescalecounter <= (others => '0');
               end if;
               if (new_cycles_valid = '1' and counts_cycles = '1' and cycles_start = '1') then
                  if (H_Prescaler = "00") then
                     counter <= counter_sum;
                  else
                     prescalecounter <= prescale_sum;
                  end if;
               end if;
               
            end if;
            
         end if;
         
         counter_readback <= std_logic_vector(counter(15 downto 0));
      
      end if;
   end process;
  

end architecture;





