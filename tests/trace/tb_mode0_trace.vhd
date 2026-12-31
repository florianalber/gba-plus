-- Drives gba_drawer_mode0 with random but repeatable lines: every setting of a
-- tile background, scroll positions, mosaic, a memory and a palette that hold
-- a hash of the address and answer after a random delay, settings that change
-- in the middle of a line, and lines that start while one is still drawn.
-- Every change of the outputs goes to a file. Two versions of the module that
-- behave the same give the same file for the same SEED.
library IEEE; use IEEE.std_logic_1164.all; use IEEE.numeric_std.all; use IEEE.math_real.all;
use std.textio.all;
entity tb_mode0_trace is
  generic (SEED : positive := 1; CYCLES : positive := 200000; TRACE : string := "trace.txt");
end;
architecture sim of tb_mode0_trace is
  signal clk : std_logic := '0';
  signal finished : boolean := false;
  signal drawline, lockspeed, hicolor, mosaic : std_logic := '0';
  signal busy, pixel_we : std_logic;
  signal pixelpos : integer range 0 to 511 := 0;
  signal ypos, ypos_mosaic : integer range 0 to 159 := 0;
  signal mapbase : unsigned(4 downto 0) := (others => '0');
  signal tilebase, screensize : unsigned(1 downto 0) := "00";
  signal mosaic_h : unsigned(3 downto 0) := (others => '0');
  signal scrollX, scrollY : unsigned(8 downto 0) := (others => '0');
  signal pixeldata : std_logic_vector(15 downto 0);
  signal pixel_x : integer range 0 to 239;
  signal pal_addr : integer range 0 to 127;
  signal vram_addr : integer range 0 to 16383;
  signal pal_data, vram_data : std_logic_vector(31 downto 0) := (others => '0');
  signal pal_valid, vram_valid : std_logic := '0';

  function mix(x : unsigned(31 downto 0)) return unsigned is
    variable h : unsigned(31 downto 0) := x;
  begin
    h := h xor shift_right(h, 16); h := resize(h * to_unsigned(16#45d9f3b#, 32), 32);
    h := h xor shift_right(h, 15); h := resize(h * to_unsigned(16#16a85063#, 32), 32);
    h := h xor shift_right(h, 16);
    return h;
  end;
begin
  clk <= not clk after 5 ns when not finished else '0';

  dut : entity work.gba_drawer_mode0 port map (
    clk100 => clk, drawline => drawline, busy => busy, lockspeed => lockspeed, pixelpos => pixelpos,
    ypos => ypos, ypos_mosaic => ypos_mosaic, mapbase => mapbase, tilebase => tilebase, hicolor => hicolor,
    mosaic => mosaic, Mosaic_H_Size => mosaic_h, screensize => screensize, scrollX => scrollX, scrollY => scrollY,
    pixel_we => pixel_we, pixeldata => pixeldata, pixel_x => pixel_x,
    PALETTE_Drawer_addr => pal_addr, PALETTE_Drawer_data => pal_data, PALETTE_Drawer_valid => pal_valid,
    VRAM_Drawer_addr => vram_addr, VRAM_Drawer_data => vram_data, VRAM_Drawer_valid => vram_valid);

  process
    variable s1 : positive := SEED; variable s2 : positive := 4711;
    variable r : real;
    variable pixels, lines, colored : natural := 0;
    variable gap, tick : natural := 0;
    variable period : positive := 3;
    variable l_busy, l_we : std_logic := 'U';
    variable l_data : std_logic_vector(15 downto 0) := (others => 'U');
    variable l_x, l_pal, l_vram : integer := -1;
    variable mem, m_mem : unsigned(31 downto 0) := (others => '0');
    variable m_vram, m_pal : integer := -1;
    file f : text;
    variable l : line;
    impure function rnd(n : positive) return natural is
    begin
      uniform(s1, s2, r); return integer(floor(r * real(n))) mod n;
    end;
    impure function rnd_u(n : positive) return unsigned is
      variable v : unsigned(n - 1 downto 0);
    begin
      for i in v'range loop if rnd(2) = 1 then v(i) := '1'; else v(i) := '0'; end if; end loop;
      return v;
    end;
    impure function rnd_bit return std_logic is
    begin
      if rnd(2) = 1 then return '1'; else return '0'; end if;
    end;
    -- one setting of the background changes
    procedure change(which : natural) is
    begin
      case which is
        when 0 => hicolor <= rnd_bit;
        when 1 => scrollX <= rnd_u(9);
        when 2 => scrollY <= rnd_u(9);
        when 3 => screensize <= rnd_u(2);
        when 4 => tilebase <= rnd_u(2);
        when 5 => mapbase <= rnd_u(5);
        when 6 => mosaic <= rnd_bit;
        when 7 => mosaic_h <= rnd_u(4);
        when 8 => ypos <= rnd(160);
        when others => ypos_mosaic <= rnd(160);
      end case;
    end;
  begin
    file_open(f, TRACE, write_mode);
    mem := to_unsigned(SEED, 32);
    wait until rising_edge(clk); wait until rising_edge(clk);
    for c in 1 to CYCLES loop
      wait until rising_edge(clk);
      wait for 1 ns;
      if busy /= l_busy or pixel_we /= l_we or pixeldata /= l_data or pixel_x /= l_x or pal_addr /= l_pal or vram_addr /= l_vram then
        write(l, c); write(l, string'(" ")); write(l, busy); write(l, pixel_we); write(l, string'(" "));
        write(l, pixel_x); write(l, string'(" "));
        for i in pixeldata'range loop
          if pixeldata(i) = '1' then write(l, string'("1")); elsif pixeldata(i) = '0' then write(l, string'("0")); else write(l, string'("-")); end if;
        end loop;
        write(l, string'(" ")); write(l, pal_addr); write(l, string'(" ")); write(l, vram_addr);
        writeline(f, l);
        l_busy := busy; l_we := pixel_we; l_data := pixeldata; l_x := pixel_x; l_pal := pal_addr; l_vram := vram_addr;
      end if;
      if pixel_we = '1' then
        pixels := pixels + 1;
        if pixeldata(15) = '0' then colored := colored + 1; end if;
      end if;

      -- the memories answer one clock after the address, when they are free
      if vram_addr /= m_vram or mem /= m_mem then
        vram_data <= std_logic_vector(mix(mem xor to_unsigned(vram_addr, 32))); m_vram := vram_addr;
      end if;
      if pal_addr /= m_pal or mem /= m_mem then
        pal_data <= std_logic_vector(mix(mem xor to_unsigned(pal_addr + 16#40000#, 32))); m_pal := pal_addr;
      end if;
      m_mem := mem;
      if rnd(8) = 0 then vram_valid <= '0'; else vram_valid <= '1'; end if;
      if rnd(8) = 0 then pal_valid <= '0'; else pal_valid <= '1'; end if;

      -- the position of the pixel clock, which a locked line must not overtake
      tick := tick + 1;
      if tick >= period then
        tick := 0;
        if pixelpos < 511 then pixelpos <= pixelpos + 1; end if;
      end if;

      drawline <= '0';
      if busy = '0' and drawline = '0' then
        if gap > 0 then
          gap := gap - 1;
        else
          for i in 0 to 9 loop change(i); end loop;
          lockspeed <= rnd_bit;
          -- every fourth line with the settings that give the largest sums
          if rnd(4) = 0 then scrollX <= to_unsigned(504 + rnd(8), 9); scrollY <= to_unsigned(504 + rnd(8), 9); end if;
          if rnd(6) = 0 then mem := rnd_u(32); end if;
          pixelpos <= 0; tick := 0; period := 3 + rnd(28);
          drawline <= '1';
          lines := lines + 1;
          gap := rnd(6);
        end if;
      elsif busy = '1' then
        if rnd(300) = 0 then change(rnd(10)); end if;
        if rnd(40000) = 0 then drawline <= '1'; pixelpos <= 0; end if;
      end if;
    end loop;
    assert pixels > CYCLES / 60 and colored > pixels / 2 and lines > CYCLES / 20000
      report "FAIL: hardly anything drawn (" & integer'image(pixels) & " pixels in " & integer'image(lines) & " lines)" severity failure;
    file_close(f);
    report "PASS " & integer'image(lines) & " lines, " & integer'image(pixels) & " pixels, " & integer'image(colored) & " of them with a color";
    finished <= true;
    wait;
  end process;
end;
