-- SPDX-License-Identifier: GPL-3.0-only
-- Test the Mega-CD byte/word bridge, equal-width RAM and single-port word RAM.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ram_tb is end;
architecture test of ram_tb is
	signal clk, wa, wb, cs : std_logic := '0';
	signal ena, enb : std_logic := '1';
	signal aa : std_logic_vector(4 downto 0) := (others => '0');
	signal ab : std_logic_vector(3 downto 0) := (others => '0');
	signal da, qa, x, y : std_logic_vector(7 downto 0) := (others => '0');
	signal db, qb, qs : std_logic_vector(15 downto 0) := (others => '0');
begin
	mixed : entity work.dpram_dif generic map (5,8,4,16)
		port map (clk,aa,da,ena,wa,qa,cs,ab,db,enb,wb,qb,cs);
	equal : entity work.dpram generic map (4,8)
		port map (clk,aa(3 downto 0),da,ena,wa,x,cs,ab,db(7 downto 0),enb,wb,y,cs);
	wordram : entity work.spram generic map (4,16)
		port map (clk,ab,db,enb,wb,qs,cs);

	process
		procedure tick is
		begin
			wait for 5 ns;
			clk <= '1';
			wait for 5 ns;
			clk <= '0';
		end procedure;
	begin
		cs <= '1';
		wb <= '1';
		for i in 0 to 15 loop
			ab <= std_logic_vector(to_unsigned(i,4));
			db <= std_logic_vector(to_unsigned(16#8123# + 257*i,16));
			tick;
			assert qb = db and qs = db and y = db(7 downto 0) report "write first" severity failure;
		end loop;
		wb <= '0';
		for i in 0 to 15 loop
			aa <= std_logic_vector(to_unsigned(2*i,5));
			ab <= std_logic_vector(to_unsigned(i,4));
			tick;
			assert qa = qb(7 downto 0) and qb = qs report "low byte" severity failure;
			aa <= std_logic_vector(to_unsigned(2*i+1,5));
			tick;
			assert qa = qb(15 downto 8) and y = qb(7 downto 0) report "high byte" severity failure;
		end loop;
		aa <= "00001"; da <= x"FC"; wa <= '1';
		ab <= "1010"; db <= x"ABCD"; wb <= '1';
		tick;
		assert qa = x"FC" and x = x"FC" and qb = x"ABCD" report "parallel stores" severity failure;
		wa <= '0'; wb <= '0'; ab <= "0000";
		tick;
		assert qb = x"FC23" and qs = x"8123" report "preserve low byte" severity failure;
		ena <= '0'; aa <= "00000"; wa <= '1'; da <= x"0F";
		tick;
		assert qa = x"FC" and x = x"FC" report "disabled lane retention" severity failure;
		ena <= '1';
		tick;
		wa <= '0';
		tick;
		assert qb = x"FC0F" and y = x"0F" report "preserve high byte" severity failure;
		cs <= '0'; wb <= '1'; db <= x"EEEE";
		tick;
		assert qa = x"FF" and qb = x"FFFF" and qs = x"FFFF" report "inactive" severity failure;
		wb <= '0'; cs <= '1';
		tick;
		assert qb = x"FC0F" and qs = x"8123" report "masked write" severity failure;
		report "PASS mixed-width, equal-width and word RAM" severity note;
		wait;
	end process;
end;
