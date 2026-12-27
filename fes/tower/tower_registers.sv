// SPDX-License-Identifier: GPL-3.0-or-later
// System registers shared by the console and both processors. 'access' is
// the completion of a single 16-bit transfer, including any lane strobes.
module tower_registers (
    input  wire clk, reset, tick, vres, hblank, vblank, cartridge,
    input  wire access, console, secondary, wr,
    input  wire [5:1] index,
    input  wire [1:0] lanes,
    input  wire [15:0] wdata,
    output reg  [15:0] rdata,
    output reg fm, aden, rom_reserved,
    output reg [1:0] bank,
    output wire sh_reset,
    output wire [3:0] irq0, irq1,
    output wire [1:0] dreq,
    output wire use_pwm,
    output wire signed [15:0] audio_left, audio_right
);
    reg release_sh, reset_enable, cartridge_mode;
    reg [3:0] masks [0:1];
    reg [1:0] vres_pending, vertical, horizontal, command_irq, sound;
    reg allow_vblank, last_h, last_v, last_reset;
    reg [7:0] line_reload, line_count;
    reg [15:0] mail [0:7];
    reg [23:0] source, destination;
    reg [15:0] remaining;
    reg moving;
    reg [15:0] fifo [0:7];
    reg [3:0] pushed, taken;
    reg gap;
    wire [3:0] queued = pushed - taken;
    wire full = queued == 8;
    // The consumer gets a four-word group only once it is complete.
    wire available = queued >= 4 || (taken[1:0] != 0 && queued != 0);
    wire consume = access && !console && !wr && index == 9 && available && moving;
    wire produce = access && console && wr && index == 9 && moving && !full;
    wire next_line = hblank && !last_h;
    wire reload = !hblank && last_h;
    wire first_blank = vblank && !last_v;
    wire pwm_irq, pwm_req;
    wire [15:0] pwm_read;
    wire [2:0] slot = index[3:1];
    wire [15:0] mask = {{8{lanes[1]}}, {8{lanes[0]}}};
    wire [15:0] merged = (rdata & ~mask) | (wdata & mask);
    assign sh_reset = reset || !aden || !release_sh;
    assign dreq = {pwm_req, moving && available && !gap};

    tower_pwm pwm (
        .clk, .reset, .tick, .write(access && wr && index[5:4] == 3),
        .console, .index(slot), .lanes, .wdata(wdata[11:0]), .rdata(pwm_read),
        .enabled(use_pwm), .interrupt_pulse(pwm_irq), .dreq(pwm_req),
        .left(audio_left), .right(audio_right)
    );

    function automatic [3:0] level(input [4:0] active_irq);
        level = active_irq[4] ? 14 : active_irq[3] ? 12 : active_irq[2] ? 10 :
                active_irq[1] ? 8 : active_irq[0] ? 6 : 0;
    endfunction
    wire [1:0] response = command_irq & {masks[1][1], masks[0][1]};
    assign irq0 = level({vres_pending[0], vertical[0], horizontal[0], response[0], sound[0]});
    assign irq1 = level({vres_pending[1], vertical[1], horizontal[1], response[1], sound[1]});
    always @* begin
        case (index)
            0: rdata = console ? {fm, 7'b0, reset_enable, 5'b0, release_sh, aden} :
                                 {fm, 5'b0, aden, !cartridge, allow_vblank, 3'b0, masks[secondary]};
            1: rdata = console ? {14'b0, command_irq} : 0;
            2: rdata = console ? {14'b0, bank} : {8'b0, line_reload};
            3: rdata = console ? {8'b0, full, 4'b0, moving, 1'b0, rom_reserved} :
                                 {full, !available, 11'b0, moving, 1'b0, rom_reserved};
            4: rdata = {8'b0, source[23:16]};
            5: rdata = source[15:0];
            6: rdata = {8'b0, destination[23:16]};
            7: rdata = destination[15:0];
            8: rdata = remaining;
            9: rdata = available ? fifo[taken[2:0]] : 0;
            13: rdata = console ? {15'b0, cartridge_mode} : 0;
            default: rdata = index[5:4] == 2 ? mail[slot] :
                             index[5:4] == 3 ? pwm_read : 0;
        endcase
    end

    always @(posedge clk) begin
        last_h <= hblank;
        last_v <= vblank;
        last_reset <= vres;
        gap <= consume;
        if (reset) begin
            fm <= 0;
            aden <= 0;
            release_sh <= 0;
            // Signal reset readiness to the 68000 while both SH-2s are held.
            reset_enable <= 1;
            cartridge_mode <= 0;
            bank <= 0;
            command_irq <= 0;
            vres_pending <= 0;
            horizontal <= 0;
            vertical <= 0;
            sound <= 0;
            masks[0] <= 0;
            masks[1] <= 0;
            allow_vblank <= 0;
            line_count <= 0;
            line_reload <= 0;
            source <= 0;
            destination <= 0;
            remaining <= 0;
            pushed <= 0;
            taken <= 0;
            moving <= 0;
            rom_reserved <= 0;
            for (integer i = 0; i < 8; i = i + 1) mail[i] <= 0;
        end else begin
            if (sh_reset) begin
                vres_pending <= 0;
                vertical <= 0;
                horizontal <= 0;
                sound <= 0;
                masks[0] <= 0;
                masks[1] <= 0;
            end else begin
                if (vres && !last_reset) vres_pending <= 3;
                for (integer i = 0; i < 2; i = i + 1) begin
                    if (first_blank && masks[i][3]) vertical[i] <= 1;
                    if (next_line && (!vblank || allow_vblank) && line_count == 0 &&
                        masks[i][2]) horizontal[i] <= 1;
                    if (pwm_irq && masks[i][0]) sound[i] <= 1;
                end
            end
            if (reload) begin
                if (line_count == 0 || (vblank && !allow_vblank)) line_count <= line_reload;
                else line_count <= line_count - 1'd1;
            end
            if (consume) begin
                taken <= taken + 1'd1;
                remaining <= remaining - 1'd1;
                if (remaining == 1) moving <= 0;
            end
            if (produce) begin
                fifo[pushed[2:0]] <= wdata;
                pushed <= pushed + 1'd1;
            end
            if (access && wr) begin
                if (index[5:4] == 2) mail[slot] <= merged;
                if (index == 0 && lanes[1]) fm <= wdata[15];
                if (console) case (index)
                    0: if (lanes[0]) begin
                        reset_enable <= wdata[7];
                        release_sh <= wdata[1];
                        aden <= wdata[0];
                    end
                    1: command_irq <= merged[1:0];
                    2: bank <= merged[1:0];
                    3: if (lanes[0]) begin
                        rom_reserved <= wdata[0];
                        moving <= wdata[2];
                        if (!wdata[2] || !moving) begin
                            pushed <= 0;
                            taken <= 0;
                        end
                    end
                    4: source[23:16] <= merged[7:0];
                    5: source[15:0] <= merged & 16'hfffe;
                    6: destination[23:16] <= merged[7:0];
                    7: destination[15:0] <= merged & 16'hfffe;
                    8: remaining <= merged & 16'hfffc;
                    13: cartridge_mode <= merged[0];
                    default: ;
                endcase
                else case (index)
                    0: if (lanes[0]) begin
                        allow_vblank <= wdata[7];
                        masks[secondary] <= wdata[3:0];
                    end
                    2: line_reload <= merged[7:0];
                    10: vres_pending[secondary] <= 0;
                    11: vertical[secondary] <= 0;
                    12: horizontal[secondary] <= 0;
                    13: command_irq[secondary] <= 0;
                    14: sound[secondary] <= 0;
                    default: ;
                endcase
            end
        end
    end
endmodule
