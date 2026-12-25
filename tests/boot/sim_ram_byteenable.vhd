-- Simulation model of SyncRamDualByteEnable: the original needs Altera's altsyncram.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all;
entity SyncRamDualByteEnable is
  generic (is_simu : std_logic; is_cyclone5 : std_logic := '0';
           BYTE_WIDTH : natural := 8; ADDR_WIDTH : natural := 6; BYTES : natural := 4);
  port (
    clk : in std_logic;
    addr_a : in natural range 0 to 2**ADDR_WIDTH - 1;
    datain_a0, datain_a1, datain_a2, datain_a3 : in std_logic_vector(BYTE_WIDTH-1 downto 0);
    dataout_a : out std_logic_vector(BYTES*BYTE_WIDTH-1 downto 0);
    we_a : in std_logic := '1';
    be_a : in std_logic_vector(BYTES-1 downto 0);
    addr_b : in natural range 0 to 2**ADDR_WIDTH - 1;
    datain_b0, datain_b1, datain_b2, datain_b3 : in std_logic_vector(BYTE_WIDTH-1 downto 0);
    dataout_b : out std_logic_vector(BYTES*BYTE_WIDTH-1 downto 0);
    we_b : in std_logic := '1';
    be_b : in std_logic_vector(BYTES-1 downto 0));
end;
architecture sim of SyncRamDualByteEnable is
  type ram_t is array(0 to 2**ADDR_WIDTH - 1) of std_logic_vector(BYTES*BYTE_WIDTH-1 downto 0);
  shared variable ram : ram_t := (others => (others => '0'));
begin
  process (clk)
    variable da, db : std_logic_vector(BYTES*BYTE_WIDTH-1 downto 0);
  begin
    if rising_edge(clk) then
      da := datain_a3 & datain_a2 & datain_a1 & datain_a0;
      db := datain_b3 & datain_b2 & datain_b1 & datain_b0;
      for i in 0 to BYTES-1 loop
        if we_a = '1' and be_a(i) = '1' then
          ram(addr_a)(BYTE_WIDTH*(i+1)-1 downto BYTE_WIDTH*i) := da(BYTE_WIDTH*(i+1)-1 downto BYTE_WIDTH*i);
        end if;
        if we_b = '1' and be_b(i) = '1' then
          ram(addr_b)(BYTE_WIDTH*(i+1)-1 downto BYTE_WIDTH*i) := db(BYTE_WIDTH*(i+1)-1 downto BYTE_WIDTH*i);
        end if;
      end loop;
      dataout_a <= ram(addr_a);
      dataout_b <= ram(addr_b);
    end if;
  end process;
end;
