-- FES: place spram_sz and dpram_dif before their direct users.
--------------------------------------------------------------
-- Single port Block RAM with specific size
--------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;

USE ieee.numeric_std.all;

ENTITY spram_sz IS
	generic (
		addr_width    : integer := 8;
		data_width    : integer := 8;
		numwords      : integer := 2**8;
		mem_init_file : string := " ";
		mem_name      : string := "MEM" -- for InSystem Memory content editor.
	);
	PORT
	(
		clock   : in  STD_LOGIC;
		address : in  STD_LOGIC_VECTOR (addr_width-1 DOWNTO 0);
		data    : in  STD_LOGIC_VECTOR (data_width-1 DOWNTO 0) := (others => '0');
		enable  : in  STD_LOGIC := '1';
		wren    : in  STD_LOGIC := '0';
		q       : out STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
		cs      : in  std_logic := '1'
	);
END ENTITY;

-- FES: infer a synchronous write-first RAM. The Cyclone V single-port
-- read-during-write setting is unavailable on Agilex 5.
ARCHITECTURE SYN OF spram_sz IS
	type memory is array (0 to numwords-1) of std_logic_vector(data_width-1 downto 0);
	signal ram : memory := (others => (others => '0'));
	signal result : std_logic_vector(data_width-1 downto 0);
BEGIN
	assert mem_init_file = " " report "unexpected Mega-CD RAM initialisation file" severity failure;
	process (clock)
		variable index : integer;
	begin
		if rising_edge(clock) then
			if enable = '1' then
				index := to_integer(unsigned(address));
				if wren = '1' and cs = '1' then
					ram(index) <= data;
					result <= data;
				else
					result <= ram(index);
				end if;
			end if;
		end if;
	end process;
	q <= result when cs = '1' else (others => '1');
END SYN;

--------------------------------------------------------------
-- Single port Block RAM
--------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;

USE ieee.numeric_std.all;

ENTITY spram IS
	generic (
		addr_width    : integer := 8;
		data_width    : integer := 8;
		mem_init_file : string := " ";
		mem_name      : string := "MEM" -- for InSystem Memory content editor.
	);
	PORT
	(
		clock   : in  STD_LOGIC;
		address : in  STD_LOGIC_VECTOR (addr_width-1 DOWNTO 0);
		data    : in  STD_LOGIC_VECTOR (data_width-1 DOWNTO 0) := (others => '0');
		enable  : in  STD_LOGIC := '1';
		wren    : in  STD_LOGIC := '0';
		q       : out STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
		cs      : in  std_logic := '1'
	);
END spram;


ARCHITECTURE SYN OF spram IS
BEGIN
	spram_sz : entity work.spram_sz
	generic map(addr_width, data_width, 2**addr_width, mem_init_file, mem_name)
	port map(clock,address,data,enable,wren,q,cs);
END SYN;

--------------------------------------------------------------
-- Dual port Block RAM different parameters on ports
--------------------------------------------------------------
LIBRARY ieee;
USE ieee.std_logic_1164.all;

USE ieee.numeric_std.all;

entity dpram_dif is
	generic (
		addr_width_a  : integer := 8;
		data_width_a  : integer := 8;
		addr_width_b  : integer := 8;
		data_width_b  : integer := 8;
		mem_init_file : string := " "
	);
	PORT
	(
		clock			: in  STD_LOGIC;

		address_a	: in  STD_LOGIC_VECTOR (addr_width_a-1 DOWNTO 0);
		data_a		: in  STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0) := (others => '0');
		enable_a		: in  STD_LOGIC := '1';
		wren_a		: in  STD_LOGIC := '0';
		q_a			: out STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0);
		cs_a        : in  std_logic := '1';

		address_b	: in  STD_LOGIC_VECTOR (addr_width_b-1 DOWNTO 0) := (others => '0');
		data_b		: in  STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0) := (others => '0');
		enable_b		: in  STD_LOGIC := '1';
		wren_b		: in  STD_LOGIC := '0';
		q_b			: out STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0);
		cs_b        : in  std_logic := '1'
	);
end entity;


-- FES: Agilex 5 true dual-port blocks use a common clock and equal
-- widths. Split the backup, transfer and CDC memories into two byte
-- lanes. The narrow port's low address bit selects the registered lane.
ARCHITECTURE SYN OF dpram_dif IS
	constant lanes : positive := data_width_b / data_width_a;
	signal read_a, read_b : std_logic_vector(data_width_b-1 downto 0);
	signal lane_a : natural range 0 to lanes-1 := 0;
BEGIN
	assert mem_init_file = " " report "unexpected Mega-CD RAM initialisation file" severity failure;
	assert (data_width_a = data_width_b and addr_width_a = addr_width_b) or
		(data_width_a * 2 = data_width_b and addr_width_a = addr_width_b + 1)
		report "unsupported Mega-CD port widths" severity failure;

	process (clock)
	begin
		if rising_edge(clock) then
			if enable_a = '1' then
				lane_a <= to_integer(unsigned(address_a)) mod lanes;
			end if;
		end if;
	end process;
	q_a <= read_a((lane_a+1)*data_width_a-1 downto lane_a*data_width_a)
		when cs_a = '1' else (others => '1');
	q_b <= read_b when cs_b = '1' else (others => '1');

	bank : for i in 0 to lanes-1 generate
		constant hi : integer := (i+1)*data_width_a-1;
		constant lo : integer := i*data_width_a;
		type memory is array (natural range 0 to 2**addr_width_b-1) of std_logic_vector(data_width_a-1 downto 0);
		shared variable ram : memory := (others => (others => '0'));
	begin
		process (clock)
			variable a : integer;
		begin
			if rising_edge(clock) then
				a := to_integer(unsigned(address_a)) / lanes;
				if enable_a = '1' then
					if wren_a = '1' and cs_a = '1' and to_integer(unsigned(address_a)) mod lanes = i then
						ram(a) := data_a;
					end if;
					-- FES: use one unconditional synchronous read per enabled
					-- port. A separate read in the else arm infers asynchronous
					-- VRAM on Agilex. The variable gives own-port write-through.
					read_a(hi downto lo) <= ram(a);
				end if;
			end if;
		end process;
		process (clock)
			variable b : integer;
		begin
			if rising_edge(clock) then
				b := to_integer(unsigned(address_b));
				if enable_b = '1' then
					if wren_b = '1' and cs_b = '1' then
						ram(b) := data_b(hi downto lo);
					end if;
					read_b(hi downto lo) <= ram(b);
				end if;
			end if;
		end process;
	end generate;
END SYN;

--------------------------------------------------------------
-- Dual port Block RAM same parameters on both ports (for VDP)
--------------------------------------------------------------
LIBRARY ieee;
USE ieee.std_logic_1164.all;

USE ieee.numeric_std.all;

entity DualPortRAM is
	generic (
		addrbits    : integer := 8;
		databits    : integer := 8
	);
	PORT
	(
		clock			: in  STD_LOGIC;

		address_a	: in  STD_LOGIC_VECTOR (addrbits-1 DOWNTO 0);
		data_a		: in  STD_LOGIC_VECTOR (databits-1 DOWNTO 0) := (others => '0');
		wren_a		: in  STD_LOGIC := '0';
		q_a			: out STD_LOGIC_VECTOR (databits-1 DOWNTO 0);

		address_b	: in  STD_LOGIC_VECTOR (addrbits-1 DOWNTO 0) := (others => '0');
		data_b		: in  STD_LOGIC_VECTOR (databits-1 DOWNTO 0) := (others => '0');
		wren_b		: in  STD_LOGIC := '0';
		q_b			: out STD_LOGIC_VECTOR (databits-1 DOWNTO 0)
	);
end entity;


ARCHITECTURE SYN OF DualPortRAM IS
BEGIN
	ram : entity work.dpram_dif generic map(addrbits,databits,addrbits,databits)
	port map(clock,address_a,data_a,'1',wren_a,q_a,'1',address_b,data_b,'1',wren_b,q_b,'1');
END SYN;

--------------------------------------------------------------
-- Dual port Block RAM with byte enable (for VDP)
--------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;

USE ieee.numeric_std.all;

ENTITY obj_cache IS
	PORT
	(
		byteena_a	: IN STD_LOGIC_VECTOR (3 DOWNTO 0) :=  (OTHERS => '1');
		clock		: IN STD_LOGIC  := '1';
		data		: IN STD_LOGIC_VECTOR (31 DOWNTO 0);
		rdaddress	: IN STD_LOGIC_VECTOR (6 DOWNTO 0);
		wraddress	: IN STD_LOGIC_VECTOR (6 DOWNTO 0);
		wren		: IN STD_LOGIC  := '0';
		q			: OUT STD_LOGIC_VECTOR (31 DOWNTO 0)
	);
END obj_cache;


ARCHITECTURE SYN OF obj_cache IS
	signal byte_write : std_logic_vector(3 downto 0);
BEGIN
	-- FES: use named signals as VHDL-93 port actuals.
	byte_write <= byteena_a when wren = '1' else (others => '0');

	ram0: entity work.dpram_dif generic map(7,8,7,8)
	port map
	(
		clock, rdaddress, (others => '0'), '1', '0', q(7 downto 0), '1', wraddress, data(7 downto 0), '1', byte_write(0)
	);

	ram1: entity work.dpram_dif generic map(7,8,7,8)
	port map
	(
		clock, rdaddress, (others => '0'), '1', '0', q(15 downto 8), '1', wraddress, data(15 downto 8), '1', byte_write(1)
	);

	ram2: entity work.dpram_dif generic map(7,8,7,8)
	port map
	(
		clock, rdaddress, (others => '0'), '1', '0', q(23 downto 16), '1', wraddress, data(23 downto 16), '1', byte_write(2)
	);
	
	ram3: entity work.dpram_dif generic map(7,8,7,8)
	port map
	(
		clock, rdaddress, (others => '0'), '1', '0', q(31 downto 24), '1', wraddress, data(31 downto 24), '1', byte_write(3)
	);

END SYN;
 

--------------------------------------------------------------
-- Dual port Block RAM same parameters on both ports
--------------------------------------------------------------
LIBRARY ieee;
USE ieee.std_logic_1164.all;

USE ieee.numeric_std.all;

entity dpram is
	generic (
		addr_width    : integer := 8;
		data_width    : integer := 8;
		mem_init_file : string := " "
	);
	PORT
	(
		clock			: in  STD_LOGIC;

		address_a	: in  STD_LOGIC_VECTOR (addr_width-1 DOWNTO 0);
		data_a		: in  STD_LOGIC_VECTOR (data_width-1 DOWNTO 0) := (others => '0');
		enable_a		: in  STD_LOGIC := '1';
		wren_a		: in  STD_LOGIC := '0';
		q_a			: out STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
		cs_a        : in  std_logic := '1';

		address_b	: in  STD_LOGIC_VECTOR (addr_width-1 DOWNTO 0) := (others => '0');
		data_b		: in  STD_LOGIC_VECTOR (data_width-1 DOWNTO 0) := (others => '0');
		enable_b		: in  STD_LOGIC := '1';
		wren_b		: in  STD_LOGIC := '0';
		q_b			: out STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
		cs_b        : in  std_logic := '1'
	);
end entity;


ARCHITECTURE SYN OF dpram IS
BEGIN
	ram : entity work.dpram_dif generic map(addr_width,data_width,addr_width,data_width,mem_init_file)
	port map(clock,address_a,data_a,enable_a,wren_a,q_a,cs_a,address_b,data_b,enable_b,wren_b,q_b,cs_b);
END SYN;
