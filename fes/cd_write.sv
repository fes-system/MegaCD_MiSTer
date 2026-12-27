// SPDX-License-Identifier: GPL-3.0-or-later
// Convert the shell's back-to-back wide IO writes to CDC/CDDA write pulses.
module fes_cd_write (
    input wire clk, wr,
    input wire [15:0] data,
    output wire busy, strobe,
    output reg [15:0] word_out
);
    reg [3:0] remaining = 0;
    assign busy = |remaining;
    assign strobe = remaining[3];

    always @(posedge clk) begin
        if (wr) begin
            word_out <= data;
            remaining <= 15;
        end else if (busy) begin
            remaining <= remaining - 1'd1;
        end
    end
endmodule
