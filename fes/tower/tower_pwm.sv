// SPDX-License-Identifier: GPL-3.0-or-later
// Stereo PWM. One tick per SH-2 clock. Audio is the signed average level
// of a pulse, computed serially without a combinational divider.
module tower_pwm (
    input  wire clk, reset, tick, write, console,
    input  wire [3:1] index,
    input  wire [1:0] lanes,
    input  wire [11:0] wdata,
    output reg  [15:0] rdata,
    output wire enabled, interrupt_pulse, dreq,
    output wire signed [15:0] left, right
);
    reg [3:0] interval, route, timer_count;
    reg request_enable;
    reg [11:0] cycle, elapsed;
    reg [3:0] high_byte [0:2];
    wire [11:0] period = cycle - 1'd1;
    assign enabled = route != 0 && period != 0;
    wire sample = enabled && tick && elapsed + 1'd1 >= period;
    assign interrupt_pulse = sample && timer_count + 1'd1 == interval;
    assign dreq = interrupt_pulse && request_enable;
    wire control_write = write && index == 0;
    wire cycle_write = write && index == 1;
    wire enqueue = write && (index >= 2 && index <= 4);
    wire [1:0] channel = index[2:1] - 2'd2;
    wire [11:0] width_in = {lanes[1] ? wdata[11:8] : high_byte[channel], wdata[7:0]};
    wire [1:0] full, empty;
    wire [11:0] pulse [0:1];
    wire signed [15:0] amplitude [0:1];
    always @* case (index)
        0: rdata = {4'b0, interval, request_enable, 3'b0, route};
        1: rdata = {4'b0, cycle};
        2: rdata = {full[0], empty[0], 14'b0};
        3: rdata = {full[1], empty[1], 14'b0};
        4: rdata = {|full, &empty, 14'b0};
        default: rdata = 0;
    endcase
    always @(posedge clk) begin
        if (reset) begin
            route <= 0;
            interval <= 0;
            timer_count <= 0;
            request_enable <= 0;
            cycle <= 0;
            elapsed <= 0;
            for (integer b = 0; b < 3; b = b + 1) high_byte[b] <= 0;
        end else begin
            if (control_write) begin
                if (lanes[1] && !console) interval <= wdata[11:8];
                if (lanes[0]) begin
                    if (!console) request_enable <= wdata[7];
                    route <= wdata[3:0];
                end
            end
            if (cycle_write) begin
                if (lanes[1]) cycle[11:8] <= wdata[11:8];
                if (lanes[0]) cycle[7:0] <= wdata[7:0];
            end
            if (enqueue && lanes[1]) high_byte[channel] <= wdata[11:8];
            if (cycle_write || !enabled || sample) elapsed <= 0;
            else if (tick) elapsed <= elapsed + 1'd1;
            if (control_write || !enabled || interrupt_pulse) timer_count <= 0;
            else if (sample) timer_count <= timer_count + 1'd1;
        end
    end

    // A three-word queue on each side. The oldest entry is discarded on
    // overrun, while an underrun holds the last played width.
    reg [4:0] bits_left;
    reg [11:0] denominator;
    wire start = sample && bits_left == 0;
    always @(posedge clk) begin
        if (reset) bits_left <= 0;
        else if (start) begin
            bits_left <= 16;
            denominator <= period;
        end else if (bits_left != 0) bits_left <= bits_left - 1'd1;
    end
    for (genvar side = 0; side < 2; side = side + 1) begin : fifo
        reg [11:0] queue [0:2];
        reg [1:0] depth;
        reg [11:0] previous, residue;
        reg [14:0] fraction;
        reg [15:0] output_sample;
        reg clipped, active;
        wire push = enqueue && lanes[0] && (index == 4 || channel == side);
        wire drop = (sample && !empty[side]) || (full[side] && push);
        wire [1:0] tail = depth - {1'b0, drop};
        wire [12:0] difference = {residue, 1'b0} - {1'b0, denominator};
        wire [15:0] quotient = {fraction[14:0], !difference[12]};
        assign full[side] = depth == 3;
        assign empty[side] = depth == 0;
        assign pulse[side] = empty[side] ? previous : queue[0] - 1'd1;
        assign amplitude[side] = output_sample;
        always @(posedge clk) begin
            if (reset) begin
                depth <= 0;
                previous <= 0;
                active <= 0;
                output_sample <= 0;
            end else begin
                if (drop) begin
                    queue[0] <= queue[1];
                    queue[1] <= queue[2];
                end
                if (push) queue[tail] <= width_in;
                depth <= tail + {1'b0, push};
                if (sample && !empty[side]) begin
                    previous <= pulse[side];
                    active <= 1;
                end
                if (start) begin
                    clipped <= pulse[side] >= period;
                    residue <= pulse[side];
                    fraction <= 0;
                end else if (bits_left != 0) begin
                    residue <= difference[12] ? {residue[10:0], 1'b0} : difference[11:0];
                    fraction <= quotient[14:0];
                    if (bits_left == 1 && active)
                        output_sample <= clipped ? 16'h7fff : quotient ^ 16'h8000;
                end
            end
        end
    end
    assign left = !enabled ? 0 : route[1:0] == 1 ? amplitude[0] :
                  route[1:0] == 2 ? amplitude[1] : 0;
    assign right = !enabled ? 0 : route[3:2] == 1 ? amplitude[1] :
                   route[3:2] == 2 ? amplitude[0] : 0;
endmodule
