// SPDX-License-Identifier: GPL-3.0-or-later
// Check pins at the shared 16-bit port, including waits with all three
// requesters active. Addresses below are word indices, as on tower_bus.
module arbiter_tb;
    bit clk, reset, sh_reset, fm, rom_reserved;
    bit [1:0] bank;
    bit md_valid, md_wr;
    bit [23:1] md_addr;
    bit [1:0] md_lanes;
    bit [15:0] md_wdata;
    wire md_ready;
    wire [15:0] md_rdata;
    bit [1:0] sh_valid, sh_wr, sh_locked;
    bit [28:1] addr0, addr1;
    bit [3:0] lanes0, lanes1;
    bit [31:0] data0, data1;
    wire [1:0] sh_ready;
    wire [31:0] sh_rdata;
    wire valid, wr, console, secondary;
    wire [28:1] addr;
    wire [1:0] lanes;
    wire [15:0] wdata;
    bit ready;
    bit [15:0] rdata;
    tower_bus bus(.*);

    int cycles, beats;
    task automatic tick;
        #5 clk = 1;
        #5 clk = 0;
        cycles++;
    endtask
    task automatic idle;
        if ({valid,md_ready,sh_ready} !== 4'b0)
            $fatal(1, "unexpected grant or completion at %0d", cycles);
    endtask

    // A grant belongs to one processor until the last beat is accepted.
    task automatic transfer(input [1:0] cpu, input write, input [28:1] index,
                            input [1:0] mask, input [15:0] value, response, input last);
        int waits;
        waits = 2 + beats % 7;
        rdata = ~response;
        for (int i=0; i<=waits; i++) begin
            ready = i == waits;
            if (ready) rdata = response;
            #1;
            if ({valid,console,secondary,wr,addr,lanes,wdata} !==
                {1'b1,cpu==2,cpu==1,write,index,mask,value})
                $fatal(1, "grant changed at %0d, cpu=%d addr=%h lanes=%b data=%h",
                       cycles, cpu, addr, lanes, wdata);
            if ({md_ready,sh_ready} !== 3'b000)
                $fatal(1, "early completion at %0d", cycles);
            tick();
        end
        ready = 0;
        beats++;
        if (valid !== !last || {md_ready,sh_ready} !== (last ? 3'b001 << cpu : 3'b000))
            $fatal(1, "completion at %0d, cpu=%d last=%b", cycles, cpu, last);
    endtask

    task automatic sh_op(input id, write, input [28:1] index,
                         input [3:0] mask, input [31:0] value);
        sh_valid = 2'b01 << id;
        sh_wr = {~write,~write};
        sh_wr[id] = write;
        addr0 = id ? ~index : index;
        addr1 = id ? index : ~index;
        lanes0 = id ? ~mask : mask;
        lanes1 = id ? mask : ~mask;
        data0 = id ? ~value : value;
        data1 = id ? value : ~value;
        tick();
        md_valid = 1;
        sh_valid = 3;
        if (mask[3:2] != 0)
            transfer(id, write, index, mask[3:2], value[31:16], 16'h7654, mask[1:0]==0);
        if (mask[1:0] != 0)
            transfer(id, write, index | 28'd1, mask[1:0], value[15:0], 16'h3210, 1);
        if (!write && ((mask[3:2] != 0 && sh_rdata[31:16] !== 16'h7654) ||
                       (mask[1:0] != 0 && sh_rdata[15:0] !== 16'h3210)))
            $fatal(1, "SH read returned %h", sh_rdata);
        sh_valid = 0;
        md_valid = 0;
        tick();
        idle();
    endtask
    task automatic md_op(input [23:1] index, input [28:1] mapped, input write);
        md_valid = 1;
        md_addr = index;
        md_wr = write;
        md_lanes = write ? 2'b10 : 2'b11;
        md_wdata = 16'h5ca3;
        tick();
        sh_valid = 3;
        transfer(2, write, mapped, md_lanes, md_wdata, 16'h7fa5, 1);
        sh_valid = 0;
        // The console can hold its request past DTACK without a second grant.
        repeat (3) begin
            tick();
            if ({valid,md_ready,sh_ready} !== 4'b0100 || (!write && md_rdata !== 16'h7fa5))
                $fatal(1, "console acknowledge at %0d", cycles);
        end
        md_valid = 0;
        tick();
        idle();
    endtask

    initial begin
        reset = 1;
        tick();
        reset = 0;
        idle();
        fm = 1;
        for (int id=0; id<2; id++) begin
            for (int i=0; i<32; i++) begin
                sh_op(id, 1, 28'd2 << (i%27), 4'b1111, 32'd1 << i);
                sh_op(id, 0, 28'hffffffe ^ (28'd2 << (i%27)), 4'b1111, ~(32'd1 << i));
            end
            for (int i=0; i<4; i++)
                sh_op(id, 1, i<2 ? 28'h2000001 : 28'h2000000, 4'd1 << i, 32'h0f5a1ecd);
            sh_op(id, 0, 28'h2000000, 4'b1100, 32'habcd0000);
            sh_op(id, 0, 28'h2000001, 4'b0011, 32'h0000abce);
        end
        for (int page=0; page<4; page++) begin
            bank = page;
            md_op(23'h480043, 28'h1000043 | (page << 19), 0);
        end
        fm = 0;
        md_op(23'h420000, 28'h2000000, 1);
        // Keep both requests asserted. Enabling one region must not
        // accidentally grant the other, even with priority on that CPU.
        addr0 = 28'h2000000;
        addr1 = 28'h1000000;
        lanes0 = 4'b1100;
        lanes1 = 4'b1100;
        sh_wr = 0;
        sh_valid = 3;
        rom_reserved = 1;
        repeat (6) begin tick(); idle(); end
        rom_reserved = 0;
        tick();
        transfer(1, 0, addr1, 2'b11, data1[31:16], 16'hf5ac, 1);
        sh_valid = 1;
        repeat (6) begin tick(); idle(); end
        fm = 1;
        tick();
        transfer(0, 0, addr0, 2'b11, data0[31:16], 16'h8b43, 1);
        sh_valid = 0;
        tick();
        idle();
        $display("PASS arbiter %0d transfers in %0d clocks", beats, cycles);
        $finish;
    end
endmodule
