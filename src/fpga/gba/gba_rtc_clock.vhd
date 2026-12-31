library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

-- Cartridge RTC timekeeper.
--
-- The Pocket core clock is 100.663296 MHz (6 * 2^24 Hz), not 100 MHz.
--
-- The calendar is kept in the BCD layout that the game and the save file use,
-- so nothing is converted on the way in or out. One piece of logic steps it by
-- a second, a minute, an hour or a day. The running clock uses the second;
-- the time that passed while the core was off is added with all four before
-- initialization_done rises. Until then the outputs show the power-on values.
entity gba_rtc_clock is
   generic
   (
      CLK_FREQUENCY_HZ : positive := 100663296
   );
   port
   (
      clk                 : in  std_logic;
      initialize          : in  std_logic;
      timestamp_now       : in  std_logic_vector(31 downto 0);
      timestamp_saved     : in  std_logic_vector(31 downto 0);
      saved_time_in       : in  std_logic_vector(41 downto 0);
      game_time_write     : in  std_logic;
      game_time_time_only : in  std_logic;
      game_reset          : in  std_logic;
      game_time_in        : in  std_logic_vector(41 downto 0);
      timestamp_out       : out std_logic_vector(31 downto 0);
      saved_time_out      : out std_logic_vector(41 downto 0);
      initialization_done : out std_logic := '0'
   );
end entity;

architecture rtl of gba_rtc_clock is

   -- year(41..34) month(33..29) day(28..23) weekday(22..20) hour(19..14)
   -- minute(13..7) second(6..0). Every field but the weekday has its ones
   -- digit in the low four bits and the tens digit above.
   subtype calendar_t is std_logic_vector(41 downto 0);

   -- 1 January 2000, 00:00:00. The RTC powers on with a Saturday; its RESET
   -- command sets weekday 0.
   constant POWER_ON_TIME : calendar_t :=
      x"00" & "00001" & "000001" & "110" & "000000" & "0000000" & "0000000";
   constant RESET_TIME : calendar_t :=
      x"00" & "00001" & "000001" & "000" & "000000" & "0000000" & "0000000";

   type state_t is (WAIT_FOR_INITIALIZE, CATCH_UP_COMPARE, CATCH_UP_STEP, RUNNING);
   type unit_t is (NONE, SECOND, MINUTE, HOUR, DAY);

   signal state             : state_t := WAIT_FOR_INITIALIZE;
   signal calendar          : calendar_t := POWER_ON_TIME;
   signal stepped           : calendar_t;
   signal step_unit         : unit_t;
   signal catch_up_unit     : unit_t := NONE;
   signal remaining_seconds : unsigned(31 downto 0) := (others => '0');
   signal second_divider    : integer range 0 to CLK_FREQUENCY_HZ - 1 := 0;
   signal timestamp_reg     : unsigned(31 downto 0) := (others => '0');
   signal pending_game_time : calendar_t := (others => '0');
   signal pending_time_only : std_logic := '0';
   signal game_time_pending : std_logic := '0';
   signal init_done_reg     : std_logic := '0';

   function seconds_in(unit : unit_t) return natural is
   begin
      case unit is
         when DAY    => return 86400;
         when HOUR   => return 3600;
         when MINUTE => return 60;
         when SECOND => return 1;
         when NONE   => return 0;
      end case;
   end function;

   function bcd_next(value : std_logic_vector) return std_logic_vector is
      variable digits : unsigned(value'length - 1 downto 0);
   begin
      digits := unsigned(value);
      if digits(3 downto 0) = 9 then
         digits(digits'high downto 4) := digits(digits'high downto 4) + 1;
         digits(3 downto 0) := "0000";
      else
         digits(3 downto 0) := digits(3 downto 0) + 1;
      end if;
      return std_logic_vector(digits);
   end function;

   function is_leap_year(year : std_logic_vector(7 downto 0)) return boolean is
   begin
      -- The S-3511 RTC exposes only 00..99.  GBA software conventionally
      -- interprets that range as 2000..2099, where every /4 year is leap.
      -- Ten leaves a remainder of two, so an odd tens digit needs a ones
      -- digit of 2 or 6 and an even one needs 0, 4 or 8.
      return year(0) = '0' and year(1) = year(4);
   end function;

   function last_day(year  : std_logic_vector(7 downto 0);
                     month : std_logic_vector(4 downto 0)) return std_logic_vector is
   begin
      case month is
         when "00100" | "00110" | "01001" | "10001" => return "110000";
         when "00010" =>
            if is_leap_year(year) then return "101001";
            else return "101000";
            end if;
         when others => return "110001";
      end case;
   end function;

   -- The calendar one second, minute, hour or day later.
   function step(value : calendar_t; unit : unit_t) return calendar_t is
      variable result : calendar_t;
      variable carry  : boolean;
   begin
      result := value;

      carry := unit = SECOND;
      if carry then
         if value(6 downto 0) = "1011001" then
            result(6 downto 0) := (others => '0');
         else
            result(6 downto 0) := bcd_next(value(6 downto 0));
            carry := false;
         end if;
      end if;

      carry := carry or unit = MINUTE;
      if carry then
         if value(13 downto 7) = "1011001" then
            result(13 downto 7) := (others => '0');
         else
            result(13 downto 7) := bcd_next(value(13 downto 7));
            carry := false;
         end if;
      end if;

      carry := carry or unit = HOUR;
      if carry then
         if value(19 downto 14) = "100011" then
            result(19 downto 14) := (others => '0');
         else
            result(19 downto 14) := bcd_next(value(19 downto 14));
            carry := false;
         end if;
      end if;

      carry := carry or unit = DAY;
      if carry then
         if value(22 downto 20) = "110" then
            result(22 downto 20) := "000";
         else
            result(22 downto 20) := std_logic_vector(unsigned(value(22 downto 20)) + 1);
         end if;

         if value(28 downto 23) = last_day(value(41 downto 34), value(33 downto 29)) then
            result(28 downto 23) := "000001";
            if value(33 downto 29) = "10010" then
               result(33 downto 29) := "00001";
               if value(41 downto 34) = x"99" then
                  result(41 downto 34) := x"00";
               else
                  result(41 downto 34) := bcd_next(value(41 downto 34));
               end if;
            else
               result(33 downto 29) := bcd_next(value(33 downto 29));
            end if;
         else
            result(28 downto 23) := bcd_next(value(28 downto 23));
         end if;
      end if;

      return result;
   end function;

   function valid_bcd_hms(value : std_logic_vector(19 downto 0)) return boolean is
   begin
      if unsigned(value(17 downto 14)) > 9 or
         unsigned(value(10 downto 7)) > 9 or
         unsigned(value(3 downto 0)) > 9 then
         return false;
      end if;

      return (unsigned(value(19 downto 18)) < 2 or
              (unsigned(value(19 downto 18)) = 2 and
               unsigned(value(17 downto 14)) <= 3)) and
             unsigned(value(13 downto 11)) <= 5 and
             unsigned(value(6 downto 4)) <= 5;
   end function;

   function valid_bcd_time(value : calendar_t) return boolean is
   begin
      if unsigned(value(41 downto 38)) > 9 or unsigned(value(37 downto 34)) > 9 or
         unsigned(value(32 downto 29)) > 9 or unsigned(value(26 downto 23)) > 9 or
         not valid_bcd_hms(value(19 downto 0)) then
         return false;
      end if;

      -- With valid digits the BCD fields compare like the numbers they hold.
      return unsigned(value(33 downto 29)) >= 1 and
             unsigned(value(33 downto 29)) <= 18 and
             unsigned(value(28 downto 23)) >= 1 and
             unsigned(value(28 downto 23)) <=
                unsigned(last_day(value(41 downto 34), value(33 downto 29))) and
             unsigned(value(22 downto 20)) <= 6;
   end function;

begin

   -- Calendar, epoch and ready flag become visible together: no consumer can
   -- observe a value from the middle of the catch-up.
   timestamp_out       <= std_logic_vector(timestamp_reg) when init_done_reg = '1' else (others => '0');
   saved_time_out      <= calendar when init_done_reg = '1' else POWER_ON_TIME;
   initialization_done <= init_done_reg;

   step_unit <= catch_up_unit when state = CATCH_UP_STEP else SECOND;
   stepped   <= step(calendar, step_unit);

   process (clk)
      variable elapsed : unsigned(32 downto 0);
   begin
      if rising_edge(clk) then
         case state is
            when WAIT_FOR_INITIALIZE =>
               init_done_reg  <= '0';
               second_divider <= 0;

               if initialize = '1' then
                  -- The top bit is the borrow: set when the saved time is later.
                  elapsed := ('0' & unsigned(timestamp_now)) - ('0' & unsigned(timestamp_saved));
                  if valid_bcd_time(saved_time_in) then
                     calendar <= saved_time_in;
                     if elapsed(32) = '0' then
                        remaining_seconds <= elapsed(31 downto 0);
                     else
                        -- A host clock rollback must not run the cartridge
                        -- calendar backwards or turn into an unsigned wrap.
                        remaining_seconds <= (others => '0');
                     end if;
                  else
                     -- Defensive last resort.  Integration is expected to
                     -- select validated footer or Pocket BCD data.  If neither
                     -- is valid, use the RTC power-on date without applying an
                     -- untrusted elapsed interval.
                     calendar          <= POWER_ON_TIME;
                     remaining_seconds <= (others => '0');
                  end if;

                  timestamp_reg <= unsigned(timestamp_now);
                  state         <= CATCH_UP_COMPARE;
               end if;

            when CATCH_UP_COMPARE =>
               -- The comparison is registered before the subtraction and the
               -- calendar step use it, so neither path holds both.
               if remaining_seconds >= 86400 then
                  catch_up_unit <= DAY;
               elsif remaining_seconds >= 3600 then
                  catch_up_unit <= HOUR;
               elsif remaining_seconds >= 60 then
                  catch_up_unit <= MINUTE;
               elsif remaining_seconds /= 0 then
                  catch_up_unit <= SECOND;
               else
                  catch_up_unit <= NONE;
               end if;
               state <= CATCH_UP_STEP;

            when CATCH_UP_STEP =>
               calendar          <= stepped;
               remaining_seconds <= remaining_seconds - seconds_in(catch_up_unit);
               if catch_up_unit = NONE then
                  init_done_reg <= '1';
                  state         <= RUNNING;
               else
                  state <= CATCH_UP_COMPARE;
               end if;

            when RUNNING =>
               if game_reset = '1' then
                  -- S-3511 RESET command: reset calendar/time and status.
                  -- The host timestamp marker remains current so later
                  -- persisted catch-up starts from the reset calendar.
                  calendar          <= RESET_TIME;
                  second_divider    <= 0;
                  game_time_pending <= '0';
                  pending_time_only <= '0';
               elsif game_time_write = '1' and game_time_time_only = '1' and
                     valid_bcd_hms(game_time_in(19 downto 0)) then
                  -- Command 0x66 replaces only hour/minute/second.
                  pending_game_time(19 downto 0) <= game_time_in(19 downto 0);
                  pending_time_only <= '1';
                  game_time_pending <= '1';
                  second_divider    <= 0;
               elsif game_time_write = '1' and game_time_time_only = '0' and
                     valid_bcd_time(game_time_in) then
                  -- Validate and capture first; the calendar takes the value
                  -- on the following clock.
                  pending_game_time <= game_time_in;
                  pending_time_only <= '0';
                  game_time_pending <= '1';
                  second_divider    <= 0;
               elsif game_time_pending = '1' then
                  -- A game write is an atomic calendar replacement.  Resetting
                  -- the fractional divider gives the newly written second a
                  -- full, deterministic duration.
                  if pending_time_only = '0' then
                     calendar(41 downto 20) <= pending_game_time(41 downto 20);
                  end if;
                  calendar(19 downto 0) <= pending_game_time(19 downto 0);
                  game_time_pending <= '0';
                  pending_time_only <= '0';
                  second_divider    <= 0;
               elsif second_divider = CLK_FREQUENCY_HZ - 1 then
                  second_divider <= 0;
                  timestamp_reg  <= timestamp_reg + 1;
                  calendar       <= stepped;
               else
                  second_divider <= second_divider + 1;
               end if;
         end case;
      end if;
   end process;

end architecture;
