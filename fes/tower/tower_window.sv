// SPDX-License-Identifier: GPL-3.0-or-later
// Console expansion cycles are admitted by the same GEN arbiter that
// already owns cartridge, CD and RAM selection.
module tower_window (
    input  wire present, cartridge, aden, read,
    input  wire [23:1] addr,
    output wire selected
);
    wire identify = read && addr[23:2] == 22'h284c3b; // A130EC..A130EF
    wire ports = addr[23:8] == 16'ha151;
    wire palette = addr[23:9] == 15'h50a9;
    wire frame = addr[23:18] == 6'h21;
    wire vectors = addr[23:8] == 0;
    wire rom = addr[23:19] == 5'h11 || addr[23:20] == 4'h9;
    assign selected = present && (identify || ports || palette ||
                      (aden && (frame || (cartridge && (vectors || rom)))));
    wire unused_offset = &{1'b0, addr[1]};
endmodule
