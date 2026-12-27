// SPDX-License-Identifier: GPL-3.0-or-later
// 32X display controller. The base console supplies the raster and a real
// colour-source flag. The add-on expands each active row to 320 dots.
module tower_video (
    input  wire clk, reset, tick, pal,
    input  wire valid, palette_sel, framebuffer_sel, overwrite, wr,
    input  wire [15:0] address, wdata,
    input  wire [1:0] lanes,
    output wire ready,
    output reg  [15:0] rdata,
    input  wire hblank, vblank, base_ce, foreground,
    output wire pixel_ce, overlay,
    output wire [14:0] colour,
    output reg frame, start_line,
    output reg [7:0] line,
    output reg [15:0] display_addr,
    output wire pointer, sample,
    input  wire [15:0] display_q,
    input  wire line_ready,
    output wire [15:0] draw_addr, draw_d,
    output wire [1:0] draw_we,
    output wire draw_rd,
    input  wire draw_space, draw_valid,
    input  wire [15:0] draw_q
);
    localparam [1:0] BLANK = 0, PACKED = 1, DIRECT = 2, RLE = 3;
    reg [1:0] mode, row_mode;
    reg front, row_front, tall, shift, next_frame;
    reg [7:0] length, remaining;
    reg [15:0] fill_addr, fill_data;
    reg filling;
    reg [2:0] wait_ticks;
    reg [15:0] palette [0:255];
    wire palette_ok = hblank || vblank || mode == BLANK || mode == DIRECT;
    wire [15:0] lane_mask = {{8{lanes[1]}}, {8{lanes[0]}}};
    wire [15:0] merged = (rdata & ~lane_mask) | (wdata & lane_mask);
    wire [1:0] nonzero = {|wdata[15:8], |wdata[7:0]};
    wire [1:0] byte_write = overwrite || !(&lanes) ? nonzero & lanes : lanes;
    wire write_slot = filling && wait_ticks == 0;
    wire fill_commit = write_slot && draw_space;
    assign draw_addr = filling ? fill_addr : address;
    assign draw_d = filling ? fill_data : wdata;
    assign draw_we = filling ? {2{write_slot}} :
                     valid && framebuffer_sel && wr ? byte_write : 0;
    assign draw_rd = valid && framebuffer_sel && !wr && !filling;
    assign ready = framebuffer_sel ? !filling && (wr ? (draw_space || byte_write == 0) : draw_valid) :
                   palette_sel ? palette_ok : address[2:0] != 4 || !wr || !filling;
    wire commit = valid && ready && wr;
    wire write_reg = commit && !framebuffer_sel && !palette_sel;
    always @* begin
        if (framebuffer_sel) rdata = draw_q;
        else if (palette_sel) rdata = palette[address[7:0]];
        else case (address[2:0])
            0: rdata = {!pal, 1'b0, front, 5'b0, tall, 5'b0, mode};
            1: rdata = {15'b0, shift};
            2: rdata = {8'b0, length};
            3: rdata = fill_addr;
            4: rdata = fill_data;
            5: rdata = {vblank, hblank, palette_ok, 11'b0, filling, frame};
            default: rdata = 0;
        endcase
    end
    always @(posedge clk) begin
        if (commit && palette_sel && &lanes) palette[address[7:0]] <= wdata;
        if (reset) begin
            mode <= BLANK;
            front <= 0;
            tall <= 0;
            shift <= 0;
            next_frame <= 0;
            frame <= 0;
            filling <= 0;
            fill_addr <= 0;
            fill_data <= 0;
            length <= 0;
            remaining <= 0;
            wait_ticks <= 0;
        end else begin
            if (write_reg) case (address[2:0])
                0: begin front <= merged[13]; tall <= pal && merged[7]; mode <= merged[1:0]; end
                1: shift <= merged[0];
                2: length <= merged[7:0];
                3: if (!filling) fill_addr <= merged;
                4: begin
                    fill_data <= merged;
                    if (lanes[0]) begin
                        remaining <= length;
                        filling <= 1;
                        wait_ticks <= 7;
                    end
                end
                5: if (lanes[0]) next_frame <= wdata[0];
                default: ;
            endcase
            if (filling) begin
                if (wait_ticks != 0 && tick) wait_ticks <= wait_ticks - 1'd1;
                if (fill_commit) begin
                    // Auto fill wraps within a 256-word page.
                    fill_addr[7:0] <= fill_addr[7:0] + 1'd1;
                    remaining <= remaining - 1'd1;
                    wait_ticks <= 3;
                    if (remaining == 0) filling <= 0;
                end
            end else if (vblank || mode == BLANK) frame <= next_frame;
        end
    end

    // A row starts in the preceding horizontal blank. The line descriptor
    // and up to 320 words are prefetched before the first active dot.
    reg last_h, last_v, last_frame, need_pointer;
    reg [2:0] countdown;
    reg low_byte;
    reg [7:0] repeat_left, repeat_index;
    wire row_start = hblank && !vblank && (last_v || !last_h);
    wire visible = !vblank && !hblank && row_mode != BLANK && (line < 224 || tall);
    wire dot = visible && (last_h || countdown == 0);
    wire [7:0] palette_index = row_mode == PACKED ?
        (low_byte ? display_q[7:0] : display_q[15:8]) :
        (repeat_left != 0 ? repeat_index : display_q[7:0]);
    wire [15:0] pixel = row_mode == DIRECT ? display_q : palette[palette_index];
    assign colour = pixel[14:0];
    assign overlay = visible && line_ready && !need_pointer &&
                     (!foreground || (row_front ^ pixel[15]));
    assign pixel_ce = visible ? dot : base_ce;
    assign pointer = need_pointer;
    assign sample = dot;
    always @(posedge clk) begin
        last_h <= hblank;
        last_v <= vblank;
        last_frame <= frame;
        if (reset) begin
            start_line <= 0;
            line <= 0;
            display_addr <= 0;
            need_pointer <= 1;
            row_mode <= BLANK;
            row_front <= 0;
            low_byte <= 0;
            countdown <= 0;
            repeat_left <= 0;
        end else begin
            start_line <= row_start;
            if (row_start) line <= last_v ? 0 : line + 1'd1;
            if (hblank) begin
                row_mode <= mode;
                row_front <= front;
                low_byte <= shift;
                repeat_left <= 0;
            end
            if (row_start || last_frame != frame) need_pointer <= 1;
            else if (need_pointer && line_ready && !start_line) begin
                display_addr <= display_q;
                need_pointer <= 0;
            end else if (dot) case (row_mode)
                DIRECT: display_addr <= display_addr + 1'd1;
                PACKED: begin
                    if (low_byte) display_addr <= display_addr + 1'd1;
                    low_byte <= !low_byte;
                end
                RLE: if (repeat_left != 0) repeat_left <= repeat_left - 1'd1;
                     else begin
                         repeat_index <= display_q[7:0];
                         repeat_left <= display_q[15:8];
                         display_addr <= display_addr + 1'd1;
                     end
                default: ;
            endcase
            if (dot) countdown <= 7;
            else if (countdown != 0) countdown <= countdown - 1'd1;
        end
    end
endmodule
