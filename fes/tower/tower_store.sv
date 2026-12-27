// SPDX-License-Identifier: GPL-3.0-or-later
// Channel 2 of the Mega-CD controller. Cartridge data stays in 000000-3fffff
// and 32X work RAM occupies 1100000-113ffff. The host owns the channel
// during ROM download, before the expansion is released.
module tower_store (
    input  wire clk, reset, valid, wr, rom,
    input  wire [21:1] address,
    input  wire [15:0] wdata,
    input  wire [1:0] lanes,
    output wire ready,
    output wire [15:0] rdata,
    output wire [24:1] memory_addr,
    output wire [15:0] memory_data,
    output wire memory_rd,
    output wire [1:0] memory_we,
    input  wire memory_busy,
    input  wire [15:0] memory_q
);
    reg issued;
    // Keep strobes asserted until busy rises. The controller samples
    // request edges and its shared read word is valid when busy falls.
    wire request = valid && !issued && !reset;
    assign memory_addr = rom ? {3'b0, address} : {7'h44, address[17:1]};
    assign memory_data = wdata;
    assign memory_rd = request && !wr;
    assign memory_we = request && wr && !rom ? lanes : 0;
    assign ready = valid && (wr && rom || (issued && !memory_busy));
    assign rdata = memory_q;
    always @(posedge clk) begin
        if (reset || !valid || ready) issued <= 0;
        else if (memory_busy) issued <= 1;
    end
endmodule
