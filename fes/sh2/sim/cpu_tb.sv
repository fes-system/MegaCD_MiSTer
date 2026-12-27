// SPDX-License-Identifier: GPL-3.0-or-later
// Independent instruction tests. All processor state is established through
// reset, instructions and bus transfers. No firmware or assembler required.
module cpu_tb;
    bit clk, reset, manual_reset, stop_multiply, ready, nmi, dma_error, breakpoint;
    bit [3:0] irq_level;
    bit [7:0] irq_vector;
    bit [31:0] rdata;
    wire valid, wr, fetch, locked, tas_read, irq_accept, sleeping, execute;
    wire [31:0] addr, wdata, pc;
    wire [15:0] insn;
    wire [3:0] lanes;
    fes_sh2 dut(.*);

    logic [31:0] mem [0:4095];
    integer cycles, cases, waits, locks, acks, seed;
    bit stalled;
    logic [70:0] pending;
    localparam [15:0] NOP = 16'h0009, SLEEP = 16'h001b;
    task automatic tick;
        begin
            #1;
            if (stalled && (!valid || {wr, fetch, locked, addr, lanes, wdata} !== pending))
                $fatal(1, "transfer changed while stalled at %08x", pc);
            if (valid && !stalled) begin
                pending = {wr, fetch, locked, addr, lanes, wdata};
                waits = $random(seed) & 3;
            end
            ready = valid && waits == 0;
            stalled = valid && !ready;
            if (stalled) waits = waits - 1;
            if (ready) begin
                if (|addr[31:14]) $fatal(1, "unexpected access %08x", addr);
                if (locked) locks = locks + 1;
                rdata = mem[addr[13:2]];
                if (wr) for (integer b = 0; b < 4; b = b + 1)
                    if (lanes[b]) mem[addr[13:2]][b*8 +: 8] = wdata[b*8 +: 8];
            end
            #1 clk = 1;
            #1 clk = 0;
            if (irq_accept) begin
                acks = acks + 1;
                irq_level = 0; nmi = 0; dma_error = 0; breakpoint = 0;
            end
            cycles = cycles + 1;
            if (cycles > 500) $fatal(1, "timeout pc=%08x op=%04x", pc, insn);
        end
    endtask
    task automatic check(input [63:0] got, input [63:0] wanted);
        if (got !== wanted)
            $fatal(1, "test=%d op=%04x pc=%08x got=%016x wanted=%016x",
                   cases, mem[67][31:16], pc, got, wanted);
    endtask
    task automatic setup(input [31:0] r0, input [31:0] r1, input [31:0] r2,
                         input [31:0] sr, input [15:0] op);
        begin
            cases = cases + 1;
            cycles = 0; waits = 0; locks = 0; acks = 0;
            reset = 1; tick(); reset = 0;
            mem[0] = 'h100; mem[1] = 'h4000;
            mem[2] = 'h200; mem[3] = 'h3800;
            mem[64] = 32'hd01fd120;
            mem[65] = 32'hd220d321;
            mem[66] = {16'h430e, NOP};
            mem[67] = {op, SLEEP};
            mem[68] = {SLEEP, SLEEP};
            mem[96] = r0; mem[97] = r1; mem[98] = r2; mem[99] = sr;
            mem[128] = {SLEEP, SLEEP};
            mem[4094] = 0; mem[4095] = 0;
        end
    endtask
    task automatic finish_program;
        begin
            while (!sleeping) tick();
            #1;
        end
    endtask
    task automatic single(input [31:0] a, input [31:0] b, input [31:0] sr,
                          input [15:0] op);
        begin
            setup(0, a, b, sr, op);
            finish_program();
        end
    endtask
    task automatic fault(input [7:0] vector, input [31:0] saved);
        begin
            mem[vector] = 'h200;
            finish_program();
            check(pc, 'h202); check(dut.sp, 'h3ff8);
            check(mem[4094], saved); check(mem[4095], mem[99] & 'h3f3);
        end
    endtask

    // Table 4.10. Raise the interrupt at the next fetch, including
    // cases where the special register transfer itself had to wait.
    task automatic inhibit(input [15:0] op, input bit nonmaskable);
        begin
            setup(0, 'h1000, 0, 0, op);
            mem[67] = {op, 16'h7201}; // ADD #1,R2
            mem[68] = {16'h7202, SLEEP};
            mem[1024] = 0;
            mem[72] = 'h200;
            mem[11] = 'h200;
            mem[1024+72] = 'h200; // LDC R1,VBR
            mem[1024+11] = 'h200;
            while (!(fetch && pc == 'h10e)) tick();
            if (nonmaskable) nmi = 1;
            else begin irq_level = 8; irq_vector = 72; end
            finish_program();
            check(acks, 1);
            check(dut.r[2], 1);
            check(mem[4094], 'h110);
        end
    endtask
    reg [31:0] a, b, c;
    reg signed [63:0] x, y;
    reg [63:0] ux, uy;
    initial begin
        cases = 0; seed = 80911;
        for (integer i = 0; i < 128; i = i + 1) begin
            a = $random(seed); b = $random(seed); c = $random(seed) & 1;
            x = {{32{a[31]}}, a}; y = {{32{b[31]}}, b};
            ux = {32'b0, a}; uy = {32'b0, b};
            single(a, b, c, 16'h312e); // ADDC
            check({dut.sr[0], dut.r[1]}, ux + uy + c);
            single(a, b, c, 16'h312a); // SUBC
            check({dut.sr[0], dut.r[1]}, (ux - uy - c) & 64'h1ffffffff);
            single(a, b, c, 16'h312f); // ADDV
            check(dut.sr[0], x + y > 2147483647 || x + y < -2147483648);
            single(a, b, c, 16'h312b); // SUBV
            check(dut.sr[0], x - y > 2147483647 || x - y < -2147483648);
            single(a, b, c, 16'h3125);
            check({dut.mach, dut.macl}, ux * uy);
            single(a, b, c, 16'h312d);
            check({dut.mach, dut.macl}, x * y);
            single(a, b, c, 16'h4125); // ROTCR
            check({dut.r[1], dut.sr[0]}, {c[0], a});
            single(a, b, c, 16'h212d); // XTRCT
            check(dut.r[1], {b[15:0], a[31:16]});
        end
        single('h80000000, 0, 0, 16'h312f);
        check(dut.sr[0], 0);
        single(0, 'hffffffff, 1, 16'h612a);
        check({dut.sr[0], dut.r[1]}, 33'h100000000);

        // Unsigned 32 / 16 by sixteen DIV1 steps and final ROTCL.
        setup(0, 32'd12345678, 32'd1234 << 16, 0, 16'h0019);
        mem[67] = {16'h0019, 16'h3124};
        for (integer j = 68; j < 75; j = j + 1) mem[j] = 32'h31243124;
        mem[75] = 32'h31244124;
        mem[76] = {SLEEP, NOP};
        finish_program();
        check(dut.r[1][15:0], 12345678 / 1234);

        // Multiply/accumulate, including equal pointers and saturation.
        setup(0, 'h1000, 'h1008, 0, 16'h0028);
        mem[67] = 32'h0028011f;
        mem[68] = {16'h412f, SLEEP};
        mem[1024] = -3; mem[1025] = 6; mem[1026] = 32'hfffe0000;
        finish_program();
        check({dut.mach, dut.macl}, -14); check(dut.r[1], 'h100a); check(dut.r[2], 'h100a);
        setup(0, 'h1000, 'h1004, 2, 16'h0028);
        mem[67] = 32'h0028012f;
        mem[1024] = 32'h80000000; mem[1025] = 32'h80000000;
        finish_program();
        check({dut.mach, dut.macl}, 64'h7fffffffffff);

        setup(0, 'h1000, 'h1004, 2, 16'h0028);
        mem[67] = 32'h0028012f;
        mem[1024] = 32'h80000000; mem[1025] = 32'h7fffffff;
        finish_program();
        check({dut.mach, dut.macl}, 64'hffff800000000000);

        // Byte lanes, load extensions, predecrement and postincrement.
        mem[1024] = 32'hfedcba98;
        single(0, 'h1001, 0, 16'h6124);
        check(dut.r[1], 32'hffffffdc); check(dut.r[2], 'h1002);
        single(0, 'h1002, 0, 16'h6225);
        check(dut.r[2], 32'hffffba98);
        single('h1002, 'hdeadbeef, 0, 16'h2125);
        check(mem[1024], 32'hbeefba98); check(dut.r[1], 'h1000);
        single('h1004, 0, 0, 16'h2116);
        check(mem[1024], 'h1004); check(dut.r[1], 'h1000);
        single('h1001, 0, 0, 16'h411b);
        check(mem[1024], 32'h00801004); check(dut.sr[0], 1); check(locks, 2);
        single('h1001, 0, 0, 16'h411b);
        check(dut.sr[0], 0); check(locks, 2);
        setup(2, 'h1000, 0, 0, 16'h411e);
        mem[67] = 32'h411eceff;
        mem[68] = 32'hcd30cf01;
        mem[69] = {16'hcc02, SLEEP};
        finish_program();
        check(mem[1024], 32'h00802104); check(dut.sr[0], 1); check(locks, 6);

        // A taken branch executes its slot once. An interrupt pending in
        // that slot must resume at the target, with the old SR and SP.
        setup(0, 2, 3, 0, 16'ha004);
        mem[67] = 32'ha0047101;
        mem[70] = {16'h7120, SLEEP};
        mem[72] = 'h200;
        mem[128] = 32'h002b7102; // RTE, ADD #2,R1
        while (!(execute && pc == 'h10e)) tick();
        irq_level = 8; irq_vector = 72;
        finish_program();
        check(dut.r[1], 37); check(mem[4094], 'h118);
        check(dut.sp, 'h4000); check(dut.sr, 0); check(acks, 1);

        for (integer group = 0; group < 3; group++) begin
            inhibit(16'h0102 + group*16, 0); // STC
            inhibit(16'h010a + group*16, 0); // STS
            inhibit(16'h4102 + group*16, 0); // STS.L
            inhibit(16'h4103 + group*16, 0); // STC.L
            inhibit(16'h4106 + group*16, 0); // LDS.L
            inhibit(16'h4107 + group*16, 0); // LDC.L
            inhibit(16'h410a + group*16, 0); // LDS
            inhibit(16'h410e + group*16, 0); // LDC
        end
        inhibit(16'h4122, 1);
        // The instruction after STC may still raise an address error.
        setup(0, 0, 'h1001, 0, 16'h0102);
        mem[67] = 32'h01026126;
        fault(9, 'h10e);

        setup(0, 0, 0, 1, 16'hffff); fault(4, 'h10c);
        setup(0, 0, 0, 0, 16'ha004);
        mem[67] = 32'ha004000b; fault(6, 'h118);
        setup(0, 0, 0, 0, 16'hc322); fault(34, 'h10e);
        setup(0, 0, 'h1001, 0, 16'h6126); fault(9, 'h10c);
        check(dut.r[2], 'h1001);
        setup(0, 'h1001, 0, 0, 16'h2126); fault(9, 'h10c);
        check(dut.r[1], 'h1001);
        setup(0, 0, 32'hffffff00, 0, 16'h6120); fault(9, 'h10c);
        setup(0, 0, 32'hfffffe00, 0, 16'h6122); fault(9, 'h10c);
        setup(0, 32'hc0000000, 0, 0, 16'h411b); fault(9, 'h10c);
        manual_reset = 1; setup(0, 0, 0, 0, NOP);
        finish_program(); check(dut.sp, 'h3800); check(pc, 'h202);
        $display("PASS SH-2 %0d reset-to-sleep cases with stalled transfers", cases);
        $finish;
    end
endmodule
