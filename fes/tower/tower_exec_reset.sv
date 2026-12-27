// SPDX-License-Identifier: GPL-3.0-or-later
// The shell holds RESET while RUN is clear. Sample this level in the core
// clock before using it anywhere in the adapter or its video selects.
module tower_exec_reset (
    input wire clk, hold,
    output wire held
);
    (* async_reg = "true", preserve, dont_merge,
       altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [1:0] level = 2'b11;
    always @(posedge clk) level <= {level[0],hold};
    assign held=level[1];
endmodule
