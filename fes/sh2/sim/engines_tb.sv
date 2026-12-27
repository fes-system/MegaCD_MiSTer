// SPDX-License-Identifier: GPL-3.0-or-later
module engines_tb;
    bit clk, reset, tick, div_write;
    bit [2:0] div_index;
    bit [31:0] wdata;
    wire [31:0] div_data;
    wire busy, div_irq;
    wire [6:0] div_vector;
    fes_sh2_div divunit(.clk, .reset, .tick, .write(div_write), .index(div_index),
        .wdata, .rdata(div_data), .busy, .irq(div_irq), .irq_vector(div_vector));

    bit admit, standby, nmi, rx_full, tx_empty, access, write, ready;
    bit [1:0] dreq;
    bit [6:0] index;
    bit [2:1] lanes;
    bit [31:0] result;
    wire [1:0] irq;
    wire [6:0] vector0, vector1;
    wire error, valid, wr;
    wire [31:0] addr, data, rdata;
    wire [3:0] mask;
    fes_sh2_dma dma(.*);
    task automatic step;
        begin #1 clk = 1; #1 clk = 0; #1; end
    endtask
    task automatic check(input [31:0] got, input [31:0] wanted);
        if (got !== wanted) $fatal(1, "got %08x expected %08x at %0t", got, wanted, $time);
    endtask
    task automatic putdiv(input [2:0] i, input [31:0] d);
        begin
            div_write = 1; div_index = i; wdata = d; step(); div_write = 0;
        end
    endtask
    task automatic divide(input signed [63:0] a, input signed [31:0] b, input short_div);
        integer cycles;
        reg signed [63:0] q;
        reg overflow;
        begin
            q = b == 0 ? 0 : a / b;
            overflow = b == 0 || q < -64'sd2147483648 || q > 64'sd2147483647;
            putdiv(2, 0); putdiv(0, b); putdiv(4, a[63:32]);
            putdiv(short_div ? 1 : 5, a[31:0]);
            cycles = 1;
            tick = 0;
            repeat (3) step();
            tick = 1;
            while (busy && cycles < 60) begin step(); cycles = cycles + 1; end
            check(cycles, overflow ? 6 : 39);
            div_index = 2; #1; check(div_data, overflow);
            div_index = 1; #1;
            if (overflow) check(div_data, (a[63] ^ b[31]) ? 32'h80000000 : 32'h7fffffff);
            else begin
                check(div_data, q[31:0]);
                div_index = 4; #1; check(div_data, a % b);
            end
        end
    endtask
    task automatic put(input [6:0] i, input [31:0] d);
        begin
            access = 1; write = 1; index = i; lanes = 3; wdata = d;
            step(); access = 0; write = 0;
        end
    endtask
    task automatic get(input [6:0] i, input [31:0] d);
        begin
            access = 1; index = i; step(); check(rdata, d); access = 0;
        end
    endtask
    task automatic beat(input writing, input [31:0] a, input [3:0] sel, input [31:0] d);
        begin
            result = ~d;
            repeat (5) begin
                #1; check(valid, 1); check(wr, writing); check(addr, a); check(mask, sel);
                if (writing) check(data, d);
                step();
            end
            result = d; ready = 1; step(); ready = 0;
        end
    endtask

    integer seed;
    reg signed [31:0] a, b;
    initial begin
        reset = 1; step(); reset = 0; seed = 123;
        divide(-99, 5, 1); divide(19, -11, 1); divide(64'h80000000, -1, 0);
        divide(-64'sd2147483648, -1, 1); divide(64'h7fffffffffffffff, 1, 0);
        divide(-99, 0, 0); divide(10, 0, 1);
        for (integer i = 0; i < 500; i = i + 1) begin
            a = $random(seed); b = $random(seed);
            divide(a, b >>> 20, 1);
            divide({a, 18'b0}, b, 0);
        end
        putdiv(3, 'h58); putdiv(2, 2); putdiv(0, 0); putdiv(1, 1);
        repeat (6) step();
        check(div_irq, 1); check(div_vector, 'h58);
        putdiv(2, 0); check(div_irq, 0);

        // Sega FIFO to SDRAM. One external edge per word and a single
        // completion interrupt, even with repeated bus backpressure.
        put('h60, 'h20004012); put('h61, 'h06000100); put('h62, 2);
        put('h68, 'h57); put('h63, 'h44e5); put('h6c, 1);
        admit = 1; step(); check(valid, 0); dreq = 1; step();
        beat(0, 'h20004012, 3, 'h1234); beat(1, 'h06000100, 12, 'h12341234);
        step(); check(valid, 0); dreq = 0; step(); dreq = 1; step();
        beat(0, 'h20004012, 3, 'h5678); beat(1, 'h06000102, 3, 'h56785678);
        check(irq, 1); check(vector0, 'h57);
        get('h61, 'h06000104); get('h62, 0);
        put('h63, 'h44e5); check(irq, 1); get('h63, 'h44e7);
        put('h63, 0); check(irq, 0);
        // Longword stereo PWM request. Capture the edge with no grant.
        put('h64, 'h06000080); put('h65, 'h20004034); put('h66, 1);
        put('h6a, 'h59); put('h67, 'h18e5);
        admit = 0; dreq = 2; step(); dreq = 0; step(); check(valid, 0);
        admit = 1; step(); beat(0, 'h06000080, 15, 'h01700210);
        beat(1, 'h20004034, 15, 'h01700210); check(irq, 2); check(vector1, 'h59);
        get('h67, 'h18e7); put('h67, 0);
        // One 16-byte request consumes four counts and buffers all reads
        // before any writes. Source always advances, including fixed mode.
        put('h60, 'h1000); put('h61, 'h1100); put('h62, 4);
        put('h63, 'h4e05); step();
        for (integer i = 0; i < 4; i = i + 1) beat(0, 'h1000 + 4*i, 15, i);
        for (integer i = 0; i < 4; i = i + 1) beat(1, 'h1100 + 4*i, 15, i);
        get('h60, 'h1010); get('h61, 'h1110); get('h62, 0);
        get('h63, 'h4e07); put('h63, 0);
        // Alignment faults stop transfers before either bus side changes.
        put('h60, 'h1001); put('h62, 1); put('h63, 'h0a01); step();
        check(error, 1); check(valid, 0); get('h6c, 5); put('h63, 0);
        put('h6c, 1); get('h6c, 1); nmi = 1; step(); nmi = 0;
        get('h6c, 3); put('h6c, 1); get('h6c, 1);
        $display("PASS signed divider, FIFO, PWM, block DMA and alignment faults");
        $finish;
    end
endmodule
