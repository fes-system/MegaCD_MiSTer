// SPDX-License-Identifier: GPL-3.0-or-later
// FES file 6. The operator supplies 2048 primary bytes then 1024 secondary
// bytes. Cartridge mode adds a 256-byte 68000 vector ROM. No program is
// embedded in the design. Upload addresses are exact byte offsets.
module tower_rom (
    input  wire clk, held, clear, cartridge, loading, write,
    input  wire [24:0] offset,
    input  wire [15:0] data,
    output reg loaded, fault,
    input  wire [10:2] addr0,
    input  wire [9:2] addr1,
    input  wire [7:1] vector_addr,
    output reg [31:0] data0, data1,
    output reg [15:0] vector_data
);
    reg [31:0] primary_rom [0:511];
    reg [31:0] secondary_rom [0:255];
    reg [15:0] vectors [0:127];
    reg [15:0] upper_word;
    reg [11:0] next_byte;
    reg active;
    initial begin
        loaded = 0;
        fault = 0;
        active = 0;
        next_byte = 0;
    end
    wire [11:0] size = cartridge ? 12'd3328 : 12'd3072;
    wire [11:0] expected = active ? next_byte : 0;
    wire reject = !held || (active && fault) ||
                  (write && (offset != {13'b0, expected} || expected >= size));
    wire [15:0] word_in = {data[7:0], data[15:8]};
    always @(posedge clk) begin
        active <= loading;
        if (clear) begin
            loaded <= 0;
            fault <= 0;
            active <= 0;
            next_byte <= 0;
        end else if (loading) begin
            loaded <= 0;
            fault <= reject;
            if (write && !reject) next_byte <= expected + 12'd2;
            else if (!active) next_byte <= 0;
        end else if (active) begin
            loaded <= !fault && next_byte == size;
            fault <= fault || next_byte != size;
        end
        if (!clear && loading && write && !reject) begin
            if (offset[11:10] == 3) vectors[offset[7:1]] <= word_in;
            else if (!offset[1]) upper_word <= word_in;
            else if (offset[11]) secondary_rom[offset[9:2]] <= {upper_word, word_in};
            else primary_rom[offset[10:2]] <= {upper_word, word_in};
        end
        data0 <= primary_rom[addr0];
        data1 <= secondary_rom[addr1];
        vector_data <= vectors[vector_addr];
    end
endmodule
