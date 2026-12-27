// SPDX-License-Identifier: GPL-3.0-or-later
module registers_tb;
    bit clk, reset, tick, vres, hblank, vblank, cartridge;
    bit access, console, secondary, wr;
    bit [5:1] index;
    bit [1:0] lanes;
    bit [15:0] wdata;
    wire [15:0] rdata;
    wire fm, aden, rom_reserved, sh_reset, use_pwm;
    wire [1:0] bank, dreq;
    wire [3:0] irq0, irq1;
    wire signed [15:0] audio_left, audio_right;
    tower_registers dut(.*);

    bit signed [15:0] cd;
    wire signed [15:0] result;
    tower_mix mix(use_pwm, cd, audio_left, result);

    localparam MD = 2, M = 0, S = 1;
    integer requests;
    task automatic step;
        #1;
        if (dreq[1]) requests = requests + 1;
        clk = 1;
        #1 clk = 0;
        #1;
    endtask
    task automatic bus(input integer cpu, input [5:0] offset, input write,
                       input [15:0] value, input [1:0] bytes);
        console = cpu == MD;
        secondary = cpu == S;
        index = offset[5:1];
        access = 1;
        wr = write;
        lanes = bytes;
        wdata = value;
        #1;
        if (!write && rdata !== value)
            $fatal(1, "cpu=%d offset=%h expected=%h got=%h", cpu, offset, value, rdata);
        step();
        access = 0;
    endtask
    task automatic put(input integer cpu, input [5:0] offset, input [15:0] value);
        bus(cpu, offset, 1, value, 3);
    endtask
    task automatic get(input integer cpu, input [5:0] offset, input [15:0] value);
        bus(cpu, offset, 0, value, 3);
    endtask
    task automatic levels(input [3:0] first, second);
        if (irq0 !== first || irq1 !== second)
            $fatal(1, "IRQ %d,%d expected %d,%d", irq0, irq1, first, second);
    endtask

    initial begin
        reset = 1;
        requests = 0;
        step();
        reset = 0;
        cd = -301;
        step();
        if (!sh_reset || aden || use_pwm || result !== cd) $fatal(1, "reset");
        // The cartridge startup loop waits on REN before enabling ADEN.
        cartridge = 1;
        get(MD, 0, 16'h0080);
        bus(MD, 0, 1, 16'h8000, 2);
        get(MD, 0, 16'h8080);
        cartridge = 0;
        put(MD, 0, 1);
        get(MD, 0, 16'h0001);
        if (!sh_reset || !aden) $fatal(1, "released before RES");
        bus(MD, 0, 1, 16'h8000, 2);
        bus(MD, 0, 1, 3, 1);
        get(MD, 0, 16'h8003);
        get(M, 0, 16'h8300);
        if (!fm || sh_reset) $fatal(1, "lane update");
        put(M, 0, 15);
        put(S, 0, 10);
        if (fm) $fatal(1, "FM not returned");
        put(S, 'h20, 'hbeef);
        bus(M, 'h20, 1, 'h9600, 2);
        bus(MD, 'h20, 1, 'h0024, 1);
        get(S, 'h20, 'h9624);
        put(MD, 2, 3);
        levels(8, 8);
        hblank = 1;
        step();
        levels(10, 8);
        vblank = 1;
        step();
        levels(12, 12);
        vres = 1;
        step();
        levels(14, 14);
        put(M, 'h14, 0);
        levels(12, 14);
        put(S, 'h14, 0);
        put(M, 'h16, 0);
        put(S, 'h16, 0);
        levels(10, 8);
        put(M, 'h18, 0);
        put(S, 'h1a, 0);
        get(MD, 2, 1);
        levels(8, 0);
        put(M, 'h1a, 0);
        levels(0, 0);

        // A DREQ block must not be readable while only partly filled.
        put(MD, 8, 'hbb);
        put(MD, 'ha, 'hcde1);
        get(S, 8, 'hbb);
        get(M, 'ha, 'hcde0);
        put(MD, 'h10, 11);
        get(M, 'h10, 8);
        put(MD, 6, 5);
        if (!rom_reserved) $fatal(1, "RV");
        for (int i = 0; i < 8; i++) begin
            put(MD, 'h12, 'ha550 + i);
            if (dreq[0] !== (i >= 3)) $fatal(1, "early or late DREQ");
        end
        get(MD, 6, 'h85);
        put(MD, 'h12, 'hdead);
        for (int i = 0; i < 8; i++) begin
            if (!dreq[0]) $fatal(1, "missing DMA request");
            get(M, 'h12, 'ha550 + i);
            if (dreq[0]) $fatal(1, "no gap between DMA requests");
            step();
        end
        get(MD, 'h10, 0);
        get(MD, 6, 1);
        if (dreq[0]) $fatal(1, "extra request");

        // Test the signed 1/4 and 3/4 duty levels with unequal channels.
        // Control's request and interval bits belong to the SH-2s.
        put(MD, 'h30, 'h185);
        get(M, 'h30, 5);
        put(S, 'h30, 'h185);
        put(MD, 'h32, 65);
        bus(M, 'h34, 1, 0, 2);
        bus(M, 'h34, 1, 17, 1);
        put(S, 'h36, 49);
        get(M, 'h34, 0);
        tick = 1;
        repeat (80) step();
        tick = 0;
        if (audio_left !== -16384 || audio_right !== 16384 || result !== -8343)
            $fatal(1, "PWM %d/%d mix %d", audio_left, audio_right, result);
        if (requests != 1) $fatal(1, "DREQ1 count");
        get(S, 'h34, 'h4000);
        levels(6, 0);
        put(M, 'h1c, 0);
        levels(0, 0);
        put(S, 'h30, 'h00a);
        if (audio_left !== 16384 || audio_right !== -16384) $fatal(1, "cross routing");
        repeat (3) put(M, 'h38, 33);
        get(S, 'h38, 'h8000);
        tick = 1;
        repeat (256) step();
        if (audio_left !== 0 || audio_right !== 0) $fatal(1, "mono or hold");
        put(M, 'h30, 0);
        if (use_pwm || result !== cd) $fatal(1, "CD passthrough");
        $display("PASS system registers, level priority, DREQ FIFO and PWM mix");
        $finish;
    end
endmodule
