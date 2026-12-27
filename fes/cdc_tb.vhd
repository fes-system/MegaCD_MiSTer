-- SPDX-License-Identifier: GPL-3.0-only
-- Check the decoder at its RAM pins, including skipped decoder clocks.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity cdc_tb is end;
architecture test of cdc_tb is
    signal clk, reset_n, enable, phase_p, phase_n, rs, cd_wr : std_logic := '0';
    signal wr_n : std_logic := '1';
    signal di : std_logic_vector(7 downto 0) := (others => '0');
    signal word, data : std_logic_vector(15 downto 0) := (others => '0');
    signal addr : std_logic_vector(15 downto 1);
    signal we : std_logic;
begin
    dut : entity work.CDC
        port map (CLK => clk, RESET_N => reset_n, ENABLE => enable,
            CLKEN_P => phase_p, CLKEN_N => phase_n, DI => di, DO => open,
            CS_N => '0', RS => rs, RD_N => '1', WR_N => wr_n, INT_N => open,
            HDO => open, HRD_N => '1', DTEN_N => open, WAIT_N => open,
            CD_DI => word, CD_WR => cd_wr, RAM_A_WR => addr, RAM_A_RD => open,
            RAM_DI => x"00", RAM_DO => data, RAM_WE => we);

    process
        variable writes : natural := 0;
        procedure tick(expected : std_logic := '0') is
        begin
            wait for 5 ns;
            clk <= '1';
            wait for 5 ns;
            assert we = expected report "incorrect RAM write pulse" severity failure;
            clk <= '0';
        end;
        procedure ctrl(value : std_logic_vector(7 downto 0)) is
        begin
            rs <= '0'; wr_n <= '0'; di <= x"0A"; tick;
            wr_n <= '1'; tick;
            rs <= '1'; wr_n <= '0'; di <= value; tick;
            wr_n <= '1'; tick;
        end;
    begin
        tick;
        reset_n <= '1'; enable <= '1'; phase_p <= '1';
        ctrl(x"84"); -- decode with WRRQ
        for sector in 0 to 2 loop
            if sector = 2 then
                ctrl(x"80"); -- keep decoding with RAM writes masked
            end if;
            for i in 0 to 1175 loop
                word <= std_logic_vector(to_unsigned(sector * 4096 + i, 16));
                cd_wr <= '1';
                enable <= '0'; tick;
                enable <= '1';
                if sector < 2 and i >= 6 and i < 1032 then
                    tick('1');
                    assert data = word and unsigned(addr) = (sector + 1) * 1176 + i - 6
                        report "incorrect RAM word or address" severity failure;
                    writes := writes + 1;
                else
                    tick;
                end if;
                -- Hold the input strobe over both kinds of stall. Change
                -- input data to catch a spurious second acceptance.
                word <= not word;
                if i mod 2 = 0 then
                    enable <= '0'; tick; enable <= '1';
                else
                    phase_p <= '0'; phase_n <= '0'; tick;
                end if;
                phase_p <= '0'; phase_n <= '1'; tick;
                cd_wr <= '0'; tick;
                phase_p <= '1'; phase_n <= '0';
            end loop;
        end loop;
        assert writes = 2052 severity failure;
        report "PASS CDC decoder, 2052 writes, stalled steps and masked sector";
        wait;
    end process;
end;
