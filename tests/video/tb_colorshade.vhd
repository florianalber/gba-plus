-- Regression for gba_gpu_colorshade as used behind the framebuffer.
-- Checks the fixed six-clock latency in every mode, the raw pass-through in
-- mode 0, and that every correction mode keeps black black, greys neutral and
-- pulls saturated primaries towards grey.
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity tb_colorshade is
end entity;

architecture sim of tb_colorshade is
   signal clk   : std_logic := '0';
   signal mode  : std_logic_vector(2 downto 0) := "000";
   signal din   : std_logic_vector(14 downto 0) := (others => '0');
   signal dout  : std_logic_vector(17 downto 0);
   signal done  : boolean := false;

   function expand(c : std_logic_vector(14 downto 0)) return std_logic_vector is
   begin
      return c(14 downto 10) & c(14) & c(9 downto 5) & c(9) & c(4 downto 0) & c(4);
   end function;
begin
   clk <= not clk after 5 ns when not done;

   dut : entity work.gba_gpu_colorshade
   port map
   (
      clk100 => clk, shade_mode => mode,
      pixel_in_x => 0, pixel_in_2x => 0, pixel_in_y => 0, pixel_in_addr => 0,
      pixel_in_data => din, pixel_in_we => '0',
      pixel_out_x => open, pixel_out_2x => open, pixel_out_y => open, pixel_out_addr => open,
      pixel_out_data => dout, pixel_out_we => open
   );

   process
      variable r, g, b : integer;

      -- drive one color, wait the pipeline latency, sample
      procedure sample(c : std_logic_vector(14 downto 0)) is
      begin
         din <= c;
         for i in 1 to 6 loop wait until rising_edge(clk); end loop;
         wait for 1 ns;
         r := to_integer(unsigned(dout(17 downto 12)));
         g := to_integer(unsigned(dout(11 downto 6)));
         b := to_integer(unsigned(dout(5 downto 0)));
      end procedure;
   begin
      -- mode 0: raw pass-through, exactly six clocks after the input changes
      for i in 1 to 10 loop wait until rising_edge(clk); end loop;
      for v in 0 to 40 loop
         din <= std_logic_vector(to_unsigned((v * 797 + 5) mod 32768, 15));
         for i in 1 to 5 loop wait until rising_edge(clk); end loop;
         wait for 1 ns;
         assert dout /= expand(din) or v = 0 report "pass-through faster than 6 clocks" severity failure;
         wait until rising_edge(clk);
         wait for 1 ns;
         assert dout = expand(din) report "mode 0 is not a 6-clock pass-through" severity failure;
      end loop;

      for m in 1 to 4 loop
         mode <= std_logic_vector(to_unsigned(m, 3));
         for i in 1 to 300 loop wait until rising_edge(clk); end loop;   -- table load

         sample("000000000000000");
         assert r = 0 and g = 0 and b = 0 report "black is not black in mode " & integer'image(m) severity failure;

         sample("111111111111111");
         assert r >= 58 and g >= 58 and b >= 58 report "white too dark in mode " & integer'image(m) severity failure;

         for v in 1 to 31 loop
            sample(std_logic_vector(to_unsigned(v * 1057, 15)));        -- r = g = b = v
            assert abs(r - g) <= 2 and abs(g - b) <= 2 and abs(r - b) <= 2
               report "grey " & integer'image(v) & " tinted in mode " & integer'image(m) severity failure;
         end loop;

         sample("111110000000000");
         report "mode " & integer'image(m) & " red   -> " & integer'image(r) & " " & integer'image(g) & " " & integer'image(b);
         assert r < 63 and r > g and r > b and (g > 0 or b > 0) report "red not desaturated in mode " & integer'image(m) severity failure;
         sample("000001111100000");
         report "mode " & integer'image(m) & " green -> " & integer'image(r) & " " & integer'image(g) & " " & integer'image(b);
         assert g < 63 and g > r and g > b and r > 0 and b > 0 report "green not desaturated in mode " & integer'image(m) severity failure;
         sample("000000000011111");
         report "mode " & integer'image(m) & " blue  -> " & integer'image(r) & " " & integer'image(g) & " " & integer'image(b);
         assert b < 63 and b > r and b > g and (r > 0 or g > 0) report "blue not desaturated in mode " & integer'image(m) severity failure;
      end loop;

      -- back to off: raw again
      mode <= "000";
      for i in 1 to 20 loop wait until rising_edge(clk); end loop;
      sample("111110000000000");
      assert dout = expand(din) report "mode 0 after correction is not raw" severity failure;

      report "PASS";
      done <= true;
      wait;
   end process;
end architecture;
