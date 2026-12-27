-- SPDX-License-Identifier: GPL-3.0-or-later
-- Exercise the Mega-CD VDP through its register bus. The FES capture
-- engine accepts a frame only if every active row has the same width.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity video_tb is
    generic(wide : boolean := true; european : boolean := false;
            tall : boolean := false);
end video_tb;

architecture sim of video_tb is
    function select_n(flag: boolean; a,b: natural) return natural is
    begin
        if flag then return a; else return b; end if;
    end function;
    constant width: positive := select_n(wide,320,256);
    constant height: positive := select_n(tall,240,224);
    constant lines: positive := select_n(european,313,262);
    constant half_period: time := select_n(european,9398,9312) * 1 ps;
    signal clk, rst_n, sel, stop : std_logic := '0';
    signal di : std_logic_vector(15 downto 0) := (others=>'0');
    signal cs_n, req, req32, ack, ack32, dot, vs, hb, vb : std_logic;
    signal res : std_logic_vector(1 downto 0);
    signal pal : std_logic;
begin
    pal <= '1' when european else '0';
    assert european or not tall report "240-line check needs PAL" severity failure;
    clk <= not clk after half_period when stop='0' else '0';
    dut: entity work.vdp
        port map (rst_n=>rst_n, clk=>clk, sel=>sel, a=>"00100",
            rnw=>'0', di=>di, dtack_n=>cs_n,
            vram_req=>req, vram_ack=>ack, vram_q=>x"1111",
            vram32_req=>req32, vram32_ack=>ack32, vram32_q=>x"11111111",
            hl=>'1', intack=>'0', bg_n=>'1', vbus_data=>x"0000", vbus_dtack_n=>'1',
            pal=>pal, ce_pix=>dot, vs=>vs, hbl=>hb, vbl=>vb, resolution=>res,
            en_bga=>'0', en_bgb=>'0', en_spr=>'0');
    process(clk) begin
        if rising_edge(clk) then ack<=req;ack32<=req32;end if;
    end process;
    process
        procedure put(v: std_logic_vector(15 downto 0)) is
        begin
            wait until falling_edge(clk);
            di<=v;sel<='1';
            for i in 1 to 512 loop
                wait until falling_edge(clk);
                exit when cs_n='0';
            end loop;
            assert cs_n='0' report "control write not acknowledged" severity failure;
            sel<='0';
            for i in 1 to 40 loop wait until falling_edge(clk);end loop;
        end procedure;
        variable pixels, rows, clocks : natural := 0;
        variable last_vs : std_logic := '1';
        variable started : boolean := false;
    begin
        for i in 1 to 64 loop wait until falling_edge(clk); end loop;
        rst_n<='1';
        put(x"8004");
        if tall then put(x"814c"); else put(x"8144"); end if;
        for i in 2 to 18 loop
            if i=12 and wide then put(x"8c81");
            else put(std_logic_vector(to_unsigned(32768+256*i,16))); end if;
        end loop;

        -- Sample on the clock enable seen by the port's output register.
        for i in 1 to 3*3420*lines loop
            wait until falling_edge(clk);
            if last_vs='1' and vs='0' then
                if started then
                    assert clocks=3420*lines report "wrong frame period " & integer'image(clocks) severity failure;
                    assert rows=height and pixels=0 report "wrong row count " & integer'image(rows) severity failure;
                    assert (wide and res(0)='1') or (not wide and res(0)='0')
                        report "wrong resolution" severity failure;
                    report "PASS Mega-CD video " & integer'image(width) & "x" & integer'image(rows) &
                           " clocks " & integer'image(clocks);
                    stop<='1'; wait;
                end if;
                started:=true;
            end if;
            last_vs:=vs;
            if started then
                clocks:=clocks+1;
                if dot='1' then
                    if hb='0' and vb='0' then
                        pixels:=pixels+1;
                    elsif pixels/=0 then
                        assert pixels=width
                            report "row " & integer'image(rows) & " has " & integer'image(pixels) &
                                   " pixels, expected " & integer'image(width) severity failure;
                        rows:=rows+1;
                        pixels:=0;
                    end if;
                end if;
            end if;
        end loop;
        assert false report "no complete frame" severity failure;
        wait;
    end process;
end sim;
