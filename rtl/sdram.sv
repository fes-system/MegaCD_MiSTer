//
// sdram.v
//
// sdram controller implementation
// Copyright (c) 2018 Sorgelig
// 
// This source file is free software: you can redistribute it and/or modify 
// it under the terms of the GNU General Public License as published 
// by the Free Software Foundation, either version 3 of the License, or 
// (at your option) any later version. 
// 
// This source file is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of 
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the 
// GNU General Public License for more details.
// 
// You should have received a copy of the GNU General Public License 
// along with this program.  If not, see <http://www.gnu.org/licenses/>. 
//

module sdram
(

	// FES: interface to the onboard IS42VM16320G-6
	inout wire [15:0] SDRAM_DQ,   // 16 bit bidirectional data bus
	output reg [12:0] SDRAM_A,    // 13 bit multiplexed address bus
	output reg        SDRAM_DQML, // byte mask
	output reg        SDRAM_DQMH, // byte mask
	output reg  [1:0] SDRAM_BA,   // two banks
	output            SDRAM_nCS,  // a single chip select
	output reg        SDRAM_nWE,  // write enable
	output reg        SDRAM_nRAS, // row address select
	output reg        SDRAM_nCAS, // columns address select
	output            SDRAM_CLK,
	output            SDRAM_CKE,

	// cpu/chipset interface
	output            ram_ready, ram_asleep,
	input             sleep_ram,
	input             init,			// init signal after FPGA config to initialize RAM
	input             clk,			// sdram is accessed at up to 128MHz

	input             clk_capture, // FES: PLL output for the DQ input registers

	input      [24:1] addr0,
	input             rd0,
	input             wrl0,
	input             wrh0,
	input      [15:0] din0,
	output     [15:0] dout0,
	output            busy0,
	
	input      [24:1] addr1,
	input             rd1,
	input             wrl1,
	input             wrh1,
	input      [15:0] din1,
	output     [15:0] dout1,
	output            busy1,
	
	input      [24:1] addr2,
	input             rd2,
	input             wrl2,
	input             wrh2,
	input      [15:0] din2,
	output     [15:0] dout2,
	output            busy2
);

assign SDRAM_nCS = 0;
reg sleeping = 0;
assign SDRAM_CKE = ~sleeping;


localparam RASCAS_DELAY   = 3'd2; // FES: tRCD=18ns -> 2 cycles at 107.4 MHz
localparam BURST_LENGTH   = 3'd0; // 0=1, 1=2, 2=4, 3=8, 7=full page
localparam ACCESS_TYPE    = 1'd0; // 0=sequential, 1=interleaved
localparam CAS_LATENCY    = 3'd3; // FES: above the CAS 2 limit
localparam OP_MODE        = 2'd0; // only 0 (standard operation) allowed
localparam NO_WRITE_BURST = 1'd1; // 0=write burst enabled, 1=only single access write

localparam MODE = { 3'b000, NO_WRITE_BURST, OP_MODE, CAS_LATENCY, ACCESS_TYPE, BURST_LENGTH}; 

// FES: a seven-clock slot. A separate PRECHARGE at +5 meets tRAS (42 ns)
// and leaves two clocks for tRP. A refresh needs nine clocks (tRFC=80 ns).
localparam START = 1;
localparam COLUMN = START + RASCAS_DELAY;
localparam PRE = START + 5;
localparam RFC = START + 7;
reg [3:0] state = 0;
reg [22:1] a;
reg [15:0] data;
reg        we;
reg  [1:0] ba;
reg  [1:0] dqm;
reg  [2:0] selected = 0;
reg  [2:0] outstanding = 0;
reg  [2:0] old_rd = 0, old_wr = 0;
wire [2:0] wr = {wrl2|wrh2,wrl1|wrh1,wrl0|wrh0};
wire [2:0] rd = {rd2,rd1,rd0};
wire [2:0] request = ((rd & ~old_rd) | (wr & ~old_wr)) & ~outstanding;
// Rotate after each grant. Continuous sub-CPU and Genesis traffic
// must not strand the host's cartridge backup reads and writes.
reg [1:0] next_channel = 0;
reg [1:0] grant;
always @* begin
	case(next_channel)
		1: grant = request[1] ? 1 : request[2] ? 2 : 0;
		2: grant = request[2] ? 2 : request[0] ? 0 : 1;
		default: grant = request[0] ? 0 : request[1] ? 1 : 2;
	endcase
end

wire active = |selected;
assign {busy2,busy1,busy0} = outstanding;

// Cold initialization. A deliberate region retune uses self-refresh.
// 16384 clocks exceed the 100 us power-up interval at both rates.
reg [1:0] init_sync = 2'b11;
reg [14:0] settle = 0;
wire waiting = !settle[14];
always @(posedge clk) begin
	init_sync <= {init_sync[0],init};
	if(init_sync[1] && !sleeping) settle <= 0;
	else if(waiting) settle <= settle + 1'd1;
end

// The shell captures at the pins and hands off on the falling edge 4.5
// clocks after READ. Complete on the fifth clock even if another channel
// has started. Each client holds its request until it observes busy.
wire [15:0] dq_in;
fes_sdram_capture #(.FALLING(1)) dq_capture
(
	.capture_clock(clk_capture),
	.clock(clk),
	.SDRAM_DQ(SDRAM_DQ),
	.data(dq_in)
);
reg [2:0] done1 = 0, done2 = 0, done3 = 0, done4 = 0, done5 = 0;
reg [15:0] dout;
assign dout0 = dout;
assign dout1 = dout;
assign dout2 = dout;

// Reset steps 13..1: PRECHARGE ALL, ten refreshes, mode register,
// extended mode register (all banks, full drive strength).
reg [3:0] step = 13;
// Quiesce only after the open row is precharged and the return pipeline
// has drained. CKE goes low with AUTO REFRESH, then stays low while the
// PLL is free to stop. After raising CKE allow >80 ns tXSR at either rate.
reg [4:0] pause = 0;
wire enter_sleep = sleep_ram && state == 0 && step == 0 && outstanding == 0;
wire leave_sleep = ram_asleep && !sleep_ram && !init_sync[1];
assign ram_ready = !waiting && step == 0 && pause == 0;
assign ram_asleep = pause == 8;
always @(posedge clk) begin
	if(waiting || pause == 20) pause <= 0;
	else if(ram_asleep) begin
		if(leave_sleep) pause <= 9;
	end else if(pause != 0 || enter_sleep) pause <= pause + 1'd1;
end
reg [9:0] refresh = 0;
always @(posedge clk) begin
	if(waiting) begin
		state <= 0;
		step <= 13;
		refresh <= 0;
		old_rd <= 0;
		old_wr <= 0;
		outstanding <= 0;
		selected <= 0;
		{done1,done2,done3,done4,done5} <= 0;
	end else if(pause != 0 || enter_sleep) begin
		refresh <= 0;
	end else begin
		old_rd <= old_rd & rd;
		old_wr <= old_wr & wr;
		if(refresh != 0) refresh <= refresh - 1'd1;

		done1 <= (state == COLUMN) ? selected : 3'd0;
		done2 <= done1;
		done3 <= done2;
		done4 <= done3;
		done5 <= done4;
		if(|done5) dout <= dq_in;
		outstanding <= outstanding & ~done5;

		if(state != 0) begin
			state <= state + 1'd1;
			if(state == (active ? PRE : RFC)) begin
				state <= 0;
				selected <= 0;
				if(step != 0) step <= step - 1'd1;
			end
		end else if(step != 0) begin
			state <= START;
		end else if(refresh == 0) begin
			refresh <= 766; // <=773 clocks, including an access in progress
			state <= START;
		end else if(|request) begin
			state <= START;
			if(grant == 0) begin
				next_channel <= 1;
				{ba,a} <= addr0;
				data <= din0;
				we <= wr[0];
				dqm <= ~{wrh0,wrl0};
				selected <= 3'b001;
				old_rd[0] <= rd[0];
				old_wr[0] <= wr[0];
				outstanding[0] <= 1;
			end else if(grant == 1) begin
				next_channel <= 2;
				{ba,a} <= addr1;
				data <= din1;
				we <= wr[1];
				dqm <= ~{wrh1,wrl1};
				selected <= 3'b010;
				old_rd[1] <= rd[1];
				old_wr[1] <= wr[1];
				outstanding[1] <= 1;
			end else begin
				next_channel <= 0;
				{ba,a} <= addr2;
				data <= din2;
				we <= wr[2];
				dqm <= ~{wrh2,wrl2};
				selected <= 3'b100;
				old_rd[2] <= rd[2];
				old_wr[2] <= wr[2];
				outstanding[2] <= 1;
			end
		end
	end
end

localparam CMD_NOP          = 3'b111;
localparam CMD_ACTIVE       = 3'b011;
localparam CMD_READ         = 3'b101;
localparam CMD_WRITE        = 3'b100;
localparam CMD_PRECHARGE    = 3'b010;
localparam CMD_AUTO_REFRESH = 3'b001;
localparam CMD_LOAD_MODE    = 3'b000;

reg [15:0] dq_out;
reg dq_oe = 0;
assign SDRAM_DQ = dq_oe ? dq_out : 16'hzzzz;
always @(posedge clk) begin
	dq_oe <= 0;
	{SDRAM_nRAS,SDRAM_nCAS,SDRAM_nWE} <= CMD_NOP;
	{SDRAM_DQMH,SDRAM_DQML} <= 0;
	if(leave_sleep) sleeping <= 0;
	if(pause == 4) begin
		{SDRAM_nRAS,SDRAM_nCAS,SDRAM_nWE} <= CMD_AUTO_REFRESH;
		sleeping <= 1;
	end else if(state == START) begin
		SDRAM_BA <= 0;
		SDRAM_A <= 0;
		if(active) begin
			{SDRAM_nRAS,SDRAM_nCAS,SDRAM_nWE} <= CMD_ACTIVE;
			SDRAM_BA <= ba;
			SDRAM_A <= a[13:1];
		end else if(step == 13) begin
			{SDRAM_nRAS,SDRAM_nCAS,SDRAM_nWE} <= CMD_PRECHARGE;
			SDRAM_A <= 13'h400;
		end else if(step == 2 || step == 1) begin
			{SDRAM_nRAS,SDRAM_nCAS,SDRAM_nWE} <= CMD_LOAD_MODE;
			SDRAM_BA <= step == 1 ? 2'b10 : 2'b00;
			SDRAM_A <= step == 1 ? 13'd0 : MODE;
		end else begin
			{SDRAM_nRAS,SDRAM_nCAS,SDRAM_nWE} <= CMD_AUTO_REFRESH;
		end
	end else if(active && state == COLUMN) begin
		{SDRAM_nRAS,SDRAM_nCAS,SDRAM_nWE} <= we ? CMD_WRITE : CMD_READ;
		SDRAM_A <= {4'b0000,a[22:14]};
		{SDRAM_DQMH,SDRAM_DQML} <= we ? dqm : 2'b00;
		dq_out <= data;
		dq_oe <= we;
	end else if(active && state == PRE) begin
		{SDRAM_nRAS,SDRAM_nCAS,SDRAM_nWE} <= CMD_PRECHARGE;
		SDRAM_A <= 0;
	end
end

altddio_out
#(
	.extend_oe_disable("OFF"),
	.intended_device_family("Cyclone V"),
	.invert_output("OFF"),
	.lpm_hint("UNUSED"),
	.lpm_type("altddio_out"),
	.oe_reg("UNREGISTERED"),
	.power_up_high("OFF"),
	.width(1)
)
sdramclk_ddr
(
	.datain_h(1'b0),
	.datain_l(1'b1),
	.outclock(clk),
	.dataout(SDRAM_CLK),
	.aclr(1'b0),
	.aset(1'b0),
	.oe(1'b1),
	.outclocken(1'b1),
	.sclr(1'b0),
	.sset(1'b0)
);

endmodule
