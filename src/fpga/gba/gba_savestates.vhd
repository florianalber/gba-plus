library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all;     

library MEM;

use work.pProc_bus_gba.all;

entity gba_savestates is
   generic
   (
      Softmap_GBA_WRam_ADDR    : integer; -- count:   65536  -- 256 Kbyte Data for GBA WRam Large
      Softmap_GBA_FLASH_ADDR   : integer; -- count:  131072  -- 128/512 Kbyte Data for GBA Flash
      Softmap_GBA_EEPROM_ADDR  : integer; -- count:    8192  -- 8/32 Kbyte Data for GBA EEProm 
      is_simu                  : std_logic := '0'
   );
   port 
   (
      clk100                 : in     std_logic;  
      gb_on                  : in     std_logic;
      reset                  : out    std_logic := '0';

      load_done              : out    std_logic := '0';
      boot_done              : out    std_logic := '0'; -- the CPU may run: gb_on is high and the boot sequence is through
      
      increaseSSHeaderCount  : in     std_logic;  
      save                   : in     std_logic;  
      load                   : in     std_logic;
      rewind_mode            : in     std_logic := '0'; -- save without WRam Large: it stays in SDRAM and is copied there
      savestate_address      : in     integer;
      savestate_busy         : out    std_logic;

      cpu_jump               : in     std_logic;
      
      internal_bus_out       : inout  proc_bus_gb_type := ((others => 'Z'), (others => 'Z'), (others => 'Z'), 'Z', 'Z', 'Z', "ZZ", "ZZZZ", 'Z');
      loading_savestate      : out    std_logic := '0';
      saving_savestate       : out    std_logic := '0';
      sleep_savestate        : out    std_logic := '1';
      bus_ena_in             : in     std_logic;
      
      gb_bus                 : inout  proc_bus_gb_type := ((others => 'Z'), (others => 'Z'), (others => 'Z'), 'Z', 'Z', 'Z', "ZZ", "ZZZZ", 'Z');
       
      SAVE_BusAddr           : buffer std_logic_vector(27 downto 0);
      SAVE_BusRnW            : out    std_logic;
      SAVE_BusACC            : out    std_logic_vector(1 downto 0);
      SAVE_BusWriteData      : out    std_logic_vector(31 downto 0);
      SAVE_Bus_ena           : out    std_logic := '0';
      
      SAVE_BusReadData       : in     std_logic_vector(31 downto 0);
      SAVE_BusReadDone       : in     std_logic;
      
      bus_out_Din            : out    std_logic_vector(63 downto 0) := (others => '0');
      bus_out_Dout           : in     std_logic_vector(63 downto 0);
      bus_out_Adr            : buffer std_logic_vector(25 downto 0) := (others => '0');
      bus_out_rnw            : out    std_logic := '0';
      bus_out_ena            : out    std_logic := '0';
      bus_out_active         : out    std_logic := '0'; 
      bus_out_be             : out    std_logic_vector(7 downto 0) := (others => '0');
      bus_out_done           : in     std_logic
   );
end entity;

architecture arch of gba_savestates is

   constant STATESIZE      : integer := 16#18346#;
   
   constant SETTLECOUNT    : integer := 100;
   constant HEADERCOUNT    : integer := 2;
   constant INTERNALSCOUNT : integer := 68;
   constant REGISTERCOUNT  : integer := 256;
   
   constant SAVETYPESCOUNT : integer := 5;
   signal savetype_counter : integer range 0 to SAVETYPESCOUNT;
   type t_savetype is record
      addr  : std_logic_vector(27 downto 0);
      count : integer;
   end record;
   type t_savetypes is array(0 to SAVETYPESCOUNT - 1) of t_savetype;
   constant savetypes : t_savetypes := 
   (
      (x"2000000", 65536),
      (x"3000000", 8192),
      --(x"4000000", 256),
      (x"5000000", 256),
      (x"6000000", 24576),
      (x"7000000", 256)
      --(x"D000000", 8192),
      --(x"E000000", 131072)
   );
   
   constant REGDEFAULTCOUNT : integer := 8;
   signal regdefault_counter : integer range 0 to REGDEFAULTCOUNT;
   type t_regdefaulttype is record
      addr  : std_logic_vector(9 downto 0);
      def   : std_logic_vector(31 downto 0);
   end record;
   type t_regdefaults is array(0 to REGDEFAULTCOUNT - 1) of t_regdefaulttype;
   constant regdefaults : t_regdefaults := 
   (
      ("00" & x"00", x"00000080"),
      ("00" & x"20", x"00000100"),
      ("00" & x"24", x"01000000"),
      ("00" & x"30", x"00000100"),
      ("00" & x"34", x"01000000"),
      ("00" & x"88", x"00000200"),
      ("01" & x"34", x"00008000"), -- RCNT: general purpose mode, as the BIOS leaves it
      ("11" & x"00", x"00000001")  -- POSTFLG: set, as the BIOS leaves it (boot skips the BIOS)
   );

   -- Boot skips the BIOS intro: after a reset the CPU starts at the ROM entry point in
   -- the state the BIOS hands over (system mode, interrupts unmasked, stack pointers set),
   -- as mGBA's "skip BIOS" does. The values are written into the CPU's registers while
   -- the reset is held (RESET_FILL). A savestate load is not affected.
   --
   -- The sequence runs when gb_on rises, not at power-up: the first clocks after the
   -- FPGA is configured come from a PLL that has not locked yet, and register writes
   -- made then can be lost. The CPU stays off until the sequence is through: the ROM
   -- cache clears itself for 1024 clocks after gb_on and must not be asked before.
   -- The BIOS also clears the RAM; the large WRam is in SDRAM
   -- and holds random data after power-up, so all RAM is cleared here before the start.
   signal booting         : std_logic := '0';

   -- Value of every internal register after a reset: zero, except what the BIOS hands over.
   function bootvalue(adr : integer) return std_logic_vector is
   begin
      case adr is
         when  0     => return x"08000000";  -- PC: ROM entry point
         when 14     => return x"03007F00";  -- R13 system/user
         when 24     => return x"03007F00";  -- R13 banked user/system
         when 34     => return x"03007FA0";  -- R13 IRQ
         when 37     => return x"03007FE0";  -- R13 supervisor
         when 46     => return x"000003C0";  -- CPU mixed: system mode (x"F" << 6), ARM, flags clear, IRQ/FIQ unmasked
         when others => return x"00000000";
      end case;
   end function;

   -- A write to an internal register takes three clocks: address and data, the strobe,
   -- one clock to let the register take it (see eProcRegLoad_gba). The CPU, DMA and timer
   -- registers have no second register that the reset pulse copies from: they are written
   -- while the reset is held, at the end of a load and of a reset.
   signal write_phase     : integer range 0 to 2 := 0;

   type tstate is
   (
      IDLE,
      RESET_CLEAR,
      RESET_REGISTER,
      RESET_FILL,
      RESET_RELEASE,
      BOOT_CLEAR_NEXT,
      BOOT_CLEAR_WRITE,
      SAVE_WAITJUMP,
      SAVE_WAITSETTLE,
      SAVEINTERNALS_WAIT,
      SAVEINTERNALS_READ,
      SAVEINTERNALS_WRITE,
      SAVEREGISTER_READ,
      SAVEREGISTER_WRITE,
      SAVEMEMORY_NEXT,
      SAVEMEMORY_READ,
      SAVEMEMORY_WRITE,
      SAVESIZEAMOUNT,
      LOAD_WAITSETTLE,
      LOAD_HEADERAMOUNTCHECK,
      LOADINTERNALS_READ,
      LOADINTERNALS_WRITE,
      LOAD_RELEASE,
      LOADREGISTER_READ,
      LOADREGISTER_WRITEFIRST,
      LOADREGISTER_WRITE,
      LOADMEMORY_NEXT,
      LOADMEMORY_READ,
      LOADMEMORY_WRITEFIRST,
      LOADMEMORY_WRITE
   );
   signal state : tstate := IDLE;
   
   signal count    : integer range 0 to 131072 := 0;
   signal maxcount : integer range 0 to 131072;
   
   signal settle   : integer range 0 to SETTLECOUNT := 0;
   
   signal gb_on_1  : std_logic := '0';
   
   signal registerram_addr_r    : integer range 0 to 255 := 0;
   signal registerram_addr_w    : integer range 0 to 255 := 0;
   signal registerram_DataOut   : std_logic_vector(31 downto 0) := (others => '0');
   signal registerram_DataIn    : std_logic_vector(31 downto 0) := (others => '0');
   signal registerram_we        : std_logic_vector(3 downto 0) := (others => '0');
   
   signal registerram_readen    : std_logic;
   signal registerram_readvalid : std_logic;
   
   signal internal_databuffer   : std_logic_vector(63 downto 0) := (others => '0');
   signal first_dword           : std_logic := '0';

   signal header_amount         : unsigned(31 downto 0) := (others => '0');

   -- Gated pipeline for combinational bus readback signals.
   -- done/Dout are purely combinational from Adr (address-decode MUX across
   -- all eProcReg_gba instances).  The fan-out path takes ~10.7 ns — longer
   -- than one 9.93 ns clock period.  We gate capture with bus_wait so that
   -- done_r/dout_r only sample after Adr has been stable for a full extra
   -- cycle, giving the decode ~20 ns (2 periods) to settle.  A matching
   -- set_multicycle_path constraint in the SDC tells the fitter.
   signal done_r   : std_logic := '0';
   signal dout_r   : std_logic_vector(proc_buswidth-1 downto 0) := (others => '0');
   signal bus_wait : std_logic := '0';

begin

   SAVE_BusACC          <= ACCESS_32BIT;
   internal_bus_out.acc <= ACCESS_32BIT;
   
   internal_bus_out.bEna <= x"F";
   
   gregisterram : for i in 0 to 3 generate
      signal registerram_dout_single : std_logic_vector(7 downto 0);
      signal registerram_din_single  : std_logic_vector(7 downto 0);
   begin
      iregisterram: entity MEM.SyncRamDual
      generic map
      (
         DATA_WIDTH => 8,
         ADDR_WIDTH => 8
      )
      port map
      (
         clk        => clk100,
         
         addr_a     => registerram_addr_r,
         datain_a   => x"00",
         dataout_a  => registerram_dout_single,
         we_a       => '0',
         re_a       => '1',
                  
         addr_b     => registerram_addr_w,
         datain_b   => registerram_din_single,
         dataout_b  => open,
         we_b       => registerram_we(i),
         re_b       => '0' 
      );
      
      registerram_din_single <= registerram_DataIn(((i+1) * 8) - 1 downto (i * 8));
      registerram_DataOut(((i+1) * 8) - 1 downto (i * 8)) <= registerram_dout_single;
   end generate;
   
   -- The boot sequence is not reported: a Memory requested meanwhile stays pending
   -- until its own load has raised busy.
   savestate_busy <= '0' when state = IDLE or booting = '1' else '1';

   process (clk100)
   begin
      if rising_edge(clk100) then

         SAVE_Bus_ena         <= '0';
         bus_out_ena          <= '0';
         internal_bus_out.ena <= '0';
         internal_bus_out.rst <= '0';
         reset                <= '0';
         registerram_we       <= "0000";
         registerram_readen   <= '0';
         load_done            <= '0';

         bus_out_be    <= x"FF";

         -- Gated pipeline: only capture bus response when address is stable.
         -- bus_wait is set to '1' by the state machine whenever Adr changes;
         -- it auto-clears here after 1 cycle, then capture resumes.
         if bus_wait = '0' then
            done_r <= internal_bus_out.done;
            dout_r <= internal_bus_out.Dout;
         else
            done_r <= '0';
         end if;
         bus_wait <= '0';

         registerram_readvalid <= registerram_readen;

         case state is
         
            when IDLE =>
               savetype_counter <= 0;
               if (gb_on /= gb_on_1) then
                  -- off: stop with a clean CPU; on: set up everything and start the game.
                  -- gb_on_1 follows only here: a change during a sequence is seen after it.
                  gb_on_1              <= gb_on;
                  state                <= RESET_CLEAR;
                  booting              <= gb_on;
               elsif (gb_bus.ena = '1' and gb_bus.rnw = '0') then
                  registerram_DataIn   <= gb_bus.Din;
                  registerram_addr_w   <= to_integer(unsigned(gb_bus.adr(9 downto 2)));
                  registerram_we       <= gb_bus.bEna;
               elsif (save = '1' and gb_on = '1') then  -- a request while the core is off waits for the start
                  state                <= SAVE_WAITJUMP;
                  header_amount        <= header_amount + 1;
               elsif (load = '1' and gb_on = '1') then
                  state                <= LOAD_WAITSETTLE;
                  settle               <= 0;
                  sleep_savestate      <= '1';
               end if;
               
            -- #################
            -- Reset
            -- #################   
               
            when RESET_CLEAR =>
               state                <= RESET_REGISTER;
               internal_bus_out.rst <= '1';
               regdefault_counter   <= 0;
               
            when RESET_REGISTER => 
               if (regdefault_counter < REGDEFAULTCOUNT) then
                  registerram_DataIn   <= regdefaults(regdefault_counter).def;
                  registerram_addr_w   <= to_integer(unsigned(regdefaults(regdefault_counter).addr(9 downto 2)));
                  registerram_we       <= "1111";
                  regdefault_counter   <= regdefault_counter + 1;
               elsif (booting = '1') then
                  -- clear the RAM first
                  state             <= LOAD_WAITSETTLE;
                  settle            <= 0;
                  loading_savestate <= '1';
               else
                  state       <= RESET_FILL;
                  reset       <= '1';
                  count       <= 0;
                  write_phase <= 0;
               end if;

            -- all internal registers, with the reset held
            when RESET_FILL =>
               reset <= '1';
               if (count < INTERNALSCOUNT) then
                  case write_phase is
                     when 0 =>
                        internal_bus_out.adr <= std_logic_vector(to_unsigned(count, internal_bus_out.adr'length));
                        internal_bus_out.Din <= bootvalue(count);
                        internal_bus_out.rnw <= '0';
                        write_phase          <= 1;
                     when 1 =>
                        internal_bus_out.ena <= '1';
                        write_phase          <= 2;
                     when others =>
                        write_phase          <= 0;
                        count                <= count + 1;
                  end case;
               else
                  state <= RESET_RELEASE;
               end if;

            -- the last clock of the reset: the registers that have a second one copy it now
            when RESET_RELEASE =>
               state <= IDLE;
               reset <= '1';
               if (booting = '1') then
                  booting           <= '0';
                  boot_done         <= gb_on;
                  loading_savestate <= '0';
                  sleep_savestate   <= '0';
               end if;

            when BOOT_CLEAR_NEXT =>
               if (savetype_counter < SAVETYPESCOUNT) then
                  state             <= BOOT_CLEAR_WRITE;
                  count             <= 2;
                  maxcount          <= savetypes(savetype_counter).count * 2; -- count steps by 2 per DWORD
                  SAVE_BusAddr      <= savetypes(savetype_counter).addr;
                  SAVE_BusWriteData <= (others => '0');
                  SAVE_Bus_ena      <= '1';
               else
                  state       <= RESET_FILL;
                  reset       <= '1';
                  count       <= 0;
                  write_phase <= 0;
               end if;

            when BOOT_CLEAR_WRITE =>
               if (SAVE_BusReadDone = '1') then
                  SAVE_BusAddr <= std_logic_vector(unsigned(SAVE_BusAddr) + 4);
                  if (count < maxcount) then
                     count        <= count + 2;
                     SAVE_Bus_ena <= '1';
                  else
                     savetype_counter <= savetype_counter + 1;
                     state            <= BOOT_CLEAR_NEXT;
                  end if;
               end if;

            -- #################
            -- SAVE
            -- #################
            
            when SAVE_WAITJUMP =>
               if (cpu_jump = '1') then
                  state                <= SAVE_WAITSETTLE;
                  settle               <= 0;
                  sleep_savestate      <= '1';
               end if;
            
            when SAVE_WAITSETTLE =>
               if (bus_ena_in = '1') then
                  settle <= 0;
               elsif (settle < SETTLECOUNT) then
                  settle <= settle + 1;
               else
                  state                <= SAVEINTERNALS_WAIT;
                  first_dword          <= '1';
                  SAVE_BusRnW          <= '1';
                  bus_out_Adr          <= std_logic_vector(to_unsigned(savestate_address + HEADERCOUNT, 26));
                  bus_out_rnw          <= '0';
                  internal_bus_out.adr <= (others => '0');
                  internal_bus_out.rnw <= '1';
                  internal_bus_out.ena <= '1';
                  count                <= 2;
                  saving_savestate     <= '1';
                  bus_wait             <= '1';
                  done_r               <= '0';
               end if;

            when SAVEINTERNALS_WAIT =>
               if (done_r = '1') then
                  if (first_dword = '1') then
                     first_dword          <= '0';
                     internal_bus_out.adr <= std_logic_vector(unsigned(internal_bus_out.adr) + 1);
                     internal_bus_out.ena <= '1';
                     bus_wait             <= '1';
                     done_r               <= '0';
                     if (is_simu = '0') then
                        internal_databuffer(31 downto 0) <= dout_r;
                     else
                        for i in 0 to 31 loop
                           if (dout_r(i) = '0') then internal_databuffer(i) <= '0'; else internal_databuffer(i) <= '1'; end if;
                        end loop;
                     end if;
                  else
                     if (is_simu = '0') then
                        internal_databuffer(63 downto 32) <= dout_r;
                     else
                        for i in 0 to 31 loop
                           if (dout_r(i) = '0') then internal_databuffer(32 + i) <= '0'; else internal_databuffer(32 + i) <= '1'; end if;
                        end loop;
                     end if;
                     state       <= SAVEINTERNALS_READ;
                  end if;
               end if;
              
            when SAVEINTERNALS_READ =>
               if (done_r = '1') then
                  state          <= SAVEINTERNALS_WRITE;
                  bus_out_Din    <= internal_databuffer;
                  bus_out_ena    <= '1';
                  bus_out_active <= '1';
               end if;
            
            when SAVEINTERNALS_WRITE => 
               if (bus_out_done = '1') then
                  bus_out_active <= '0';
                  bus_out_Adr <= std_logic_vector(unsigned(bus_out_Adr) + 2);
                  if (count < INTERNALSCOUNT) then
                     state                <= SAVEINTERNALS_WAIT;
                     first_dword          <= '1';
                     count                <= count + 2;
                     internal_bus_out.adr <= std_logic_vector(unsigned(internal_bus_out.adr) + 1);
                     internal_bus_out.ena <= '1';
                     bus_wait             <= '1';
                     done_r               <= '0';
                  else
                     state              <= SAVEREGISTER_READ;
                     first_dword        <= '1';
                     registerram_addr_r <= 0;
                     registerram_readen <= '1';
                     count              <= 2;
                  end if;
               end if;
            
             when SAVEREGISTER_READ =>
               if (registerram_readvalid = '1') then
                  if (first_dword = '1') then
                     first_dword              <= '0';
                     registerram_addr_r       <= registerram_addr_r + 1;
                     registerram_readen       <= '1';
                     bus_out_Din(31 downto 0) <= registerram_DataOut;
                  else
                     state                     <= SAVEREGISTER_WRITE;
                     bus_out_Din(63 downto 32) <= registerram_DataOut;
                     bus_out_ena               <= '1';
                     bus_out_active            <= '1';
                  end if;
               end if;
            
            when SAVEREGISTER_WRITE => 
               if (bus_out_done = '1') then
                  bus_out_active <= '0';
                  bus_out_Adr <= std_logic_vector(unsigned(bus_out_Adr) + 2);
                  if (count < REGISTERCOUNT) then
                     state                <= SAVEREGISTER_READ;
                     first_dword          <= '1';
                     count                <= count + 2;
                     registerram_addr_r   <= registerram_addr_r + 1;
                     registerram_readen   <= '1';
                  else 
                     state <= SAVEMEMORY_NEXT;
                  end if;
               end if;
            
            when SAVEMEMORY_NEXT =>
               if (rewind_mode = '1' and savetype_counter = 0) then
                  -- keep the file layout, only step over the WRam Large entries
                  bus_out_Adr      <= std_logic_vector(unsigned(bus_out_Adr) + savetypes(0).count);
                  savetype_counter <= 1;
               elsif (savetype_counter < SAVETYPESCOUNT) then
                  state        <= SAVEMEMORY_READ;
                  first_dword  <= '1';
                  count        <= 2;
                  maxcount     <= savetypes(savetype_counter).count;
                  SAVE_BusAddr <= savetypes(savetype_counter).addr;
                  SAVE_Bus_ena <= '1';
               else
                  state          <= SAVESIZEAMOUNT;
                  bus_out_Adr    <= std_logic_vector(to_unsigned(savestate_address, 26));
                  bus_out_Din    <= std_logic_vector(to_unsigned(STATESIZE, 32)) & std_logic_vector(header_amount);
                  bus_out_ena    <= '1';
                  bus_out_active <= '1';
                  if (increaseSSHeaderCount = '0') then
                     bus_out_be  <= x"F0";
                  end if;
               end if;
            
            when SAVEMEMORY_READ =>
               if (SAVE_BusReadDone = '1') then
                  if (first_dword = '1') then
                     first_dword               <= '0';
                     bus_out_Din(31 downto 0)  <= SAVE_BusReadData;
                     SAVE_BusAddr              <= std_logic_vector(unsigned(SAVE_BusAddr) + 4);
                     SAVE_Bus_ena              <= '1';
                  else
                     state                      <= SAVEMEMORY_WRITE;
                     bus_out_Din(63 downto 32)  <= SAVE_BusReadData;
                     bus_out_ena                <= '1';
                     bus_out_active             <= '1';
                  end if;
               end if;
               
            when SAVEMEMORY_WRITE =>
               if (bus_out_done = '1') then
                  bus_out_active <= '0';
                  bus_out_Adr <= std_logic_vector(unsigned(bus_out_Adr) + 2);
                  if (count < maxcount) then
                     state        <= SAVEMEMORY_READ;
                     first_dword  <= '1';
                     count        <= count + 2;
                     SAVE_BusAddr <= std_logic_vector(unsigned(SAVE_BusAddr) + 4);
                     SAVE_Bus_ena <= '1';
                  else 
                     savetype_counter <= savetype_counter + 1;
                     state            <= SAVEMEMORY_NEXT;
                  end if;
               end if;
            
            when SAVESIZEAMOUNT =>
               if (bus_out_done = '1') then
                  state            <= IDLE;
                  saving_savestate <= '0';
                  sleep_savestate  <= '0';
                  bus_out_active   <= '0';
               end if;
            
            
            -- #################
            -- LOAD
            -- #################
            
            when LOAD_WAITSETTLE =>
               if (bus_ena_in = '1') then
                  settle <= 0;
               elsif (settle < SETTLECOUNT) then
                  settle <= settle + 1;
               elsif (booting = '1') then
                  state                <= BOOT_CLEAR_NEXT;
                  SAVE_BusRnW          <= '0';
               else
                  state                <= LOAD_HEADERAMOUNTCHECK;
                  bus_out_Adr          <= std_logic_vector(to_unsigned(savestate_address, 26));
                  bus_out_rnw          <= '1';
                  bus_out_ena          <= '1';
                  bus_out_active       <= '1';
               end if;
               
            when LOAD_HEADERAMOUNTCHECK =>
               if (bus_out_done = '1') then
                  bus_out_active       <= '0';
                  if (bus_out_Dout(63 downto 32) = std_logic_vector(to_unsigned(STATESIZE, 32))) then
                     header_amount        <= unsigned(bus_out_Dout(31 downto 0));
                     -- IO registers and memories first; the internal registers follow last,
                     -- when nothing can change them any more before the core runs
                     state                <= LOADREGISTER_READ;
                     SAVE_BusRnW          <= '0';
                     SAVE_BusAddr         <= x"4000000";
                     registerram_addr_w   <= 0;
                     bus_out_Adr          <= std_logic_vector(to_unsigned(savestate_address + HEADERCOUNT + INTERNALSCOUNT, 26));
                     bus_out_rnw          <= '1';
                     bus_out_ena          <= '1';
                     bus_out_active       <= '1';
                     count                <= 2;
                     loading_savestate    <= '1';
                  else
                     state                <= IDLE;
                     sleep_savestate      <= '0';
                  end if;
               end if;
            
            -- Internal registers: two per entry, each written as in RESET_FILL. The reset
            -- is held since the last memory entry.
            when LOADINTERNALS_READ =>
               reset <= '1';
               if (bus_out_done = '1') then
                  bus_out_active       <= '0';
                  state                <= LOADINTERNALS_WRITE;
                  internal_bus_out.Din <= bus_out_Dout(31 downto 0);
                  internal_databuffer(63 downto 32) <= bus_out_Dout(63 downto 32);
                  first_dword          <= '1';
                  write_phase          <= 1;
               end if;

            when LOADINTERNALS_WRITE =>
               reset <= '1';
               case write_phase is
                  when 0 =>
                     internal_bus_out.adr <= std_logic_vector(unsigned(internal_bus_out.adr) + 1);
                     internal_bus_out.Din <= internal_databuffer(63 downto 32);
                     write_phase          <= 1;
                  when 1 =>
                     internal_bus_out.ena <= '1';
                     write_phase          <= 2;
                  when others =>
                     write_phase          <= 0;
                     if (first_dword = '1') then
                        first_dword       <= '0';
                     elsif (count < INTERNALSCOUNT) then
                        state                <= LOADINTERNALS_READ;
                        count                <= count + 2;
                        bus_out_Adr          <= std_logic_vector(unsigned(bus_out_Adr) + 2);
                        bus_out_ena          <= '1';
                        bus_out_active       <= '1';
                        internal_bus_out.adr <= std_logic_vector(unsigned(internal_bus_out.adr) + 1);
                     else
                        state <= LOAD_RELEASE;
                     end if;
               end case;

            -- the last clock of the reset, as in RESET_RELEASE
            when LOAD_RELEASE =>
               state             <= IDLE;
               reset             <= '1';
               loading_savestate <= '0';
               sleep_savestate   <= '0';
               load_done         <= '1';

            when LOADREGISTER_READ =>
               if (bus_out_done = '1') then
                  bus_out_active       <= '0';
                  state                <= LOADREGISTER_WRITEFIRST;
                  SAVE_BusWriteData    <= bus_out_Dout(31 downto 0);
                  SAVE_Bus_ena         <= '1';
                  registerram_DataIn   <= bus_out_Dout(31 downto 0);
                  registerram_we       <= "1111";
               end if;
               
            when LOADREGISTER_WRITEFIRST => 
               if (SAVE_BusReadDone = '1') then
                  state                <= LOADREGISTER_WRITE;
                  SAVE_BusAddr         <= std_logic_vector(unsigned(SAVE_BusAddr) + 4);
                  SAVE_BusWriteData    <= bus_out_Dout(63 downto 32);
                  SAVE_Bus_ena         <= '1';
                  registerram_DataIn   <= bus_out_Dout(63 downto 32);
                  registerram_we       <= "1111";
                  registerram_addr_w   <= registerram_addr_w + 1;
               end if;
            
            when LOADREGISTER_WRITE => 
               if (SAVE_BusReadDone = '1') then
                  SAVE_BusAddr <= std_logic_vector(unsigned(SAVE_BusAddr) + 4);
                  bus_out_Adr <= std_logic_vector(unsigned(bus_out_Adr) + 2);
                  if (count < REGISTERCOUNT) then
                     state              <= LOADREGISTER_READ;
                     count              <= count + 2;
                     bus_out_ena        <= '1';
                     bus_out_active     <= '1';
                     registerram_addr_w <= registerram_addr_w + 1;
                  else 
                     state       <= LOADMEMORY_NEXT;
                  end if;
               end if;
            
            when LOADMEMORY_NEXT =>
               if (savetype_counter < SAVETYPESCOUNT) then
                  state          <= LOADMEMORY_READ;
                  count          <= 2;
                  maxcount       <= savetypes(savetype_counter).count;
                  SAVE_BusAddr   <= savetypes(savetype_counter).addr;
                  bus_out_ena    <= '1';
                  bus_out_active <= '1';
               else
                  state                <= LOADINTERNALS_READ;
                  reset                <= '1';
                  bus_out_Adr          <= std_logic_vector(to_unsigned(savestate_address + HEADERCOUNT, 26));
                  bus_out_ena          <= '1';
                  bus_out_active       <= '1';
                  internal_bus_out.adr <= (others => '0');
                  internal_bus_out.rnw <= '0';
                  count                <= 2;
               end if;
            
            when LOADMEMORY_READ =>
               if (bus_out_done = '1') then
                  bus_out_active    <= '0';
                  state             <= LOADMEMORY_WRITEFIRST;
                  SAVE_BusWriteData <= bus_out_Dout(31 downto 0);
                  SAVE_Bus_ena      <= '1';
               end if;
               
            when LOADMEMORY_WRITEFIRST =>
               if (SAVE_BusReadDone = '1') then
                  state             <= LOADMEMORY_WRITE;
                  SAVE_BusAddr      <= std_logic_vector(unsigned(SAVE_BusAddr) + 4);
                  SAVE_BusWriteData <= bus_out_Dout(63 downto 32);
                  SAVE_Bus_ena      <= '1';
               end if;
               
            when LOADMEMORY_WRITE =>
               if (SAVE_BusReadDone = '1') then
                  SAVE_BusAddr <= std_logic_vector(unsigned(SAVE_BusAddr) + 4);
                  bus_out_Adr  <= std_logic_vector(unsigned(bus_out_Adr) + 2);
                  if (count < maxcount) then
                     state          <= LOADMEMORY_READ;
                     count          <= count + 2;
                     bus_out_ena    <= '1';
                     bus_out_active <= '1';
                  else 
                     savetype_counter <= savetype_counter + 1;
                     state            <= LOADMEMORY_NEXT;
                  end if;
               end if;
         
         
         end case;

         -- nothing runs until the boot sequence has released the CPU
         if (gb_on = '0') then
            sleep_savestate <= '1';
            boot_done       <= '0';
         end if;
         
      end if;
   end process;
   

end architecture;




