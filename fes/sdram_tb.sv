// SPDX-License-Identifier: GPL-3.0-or-later
// Full-size DE25 board SDRAM, with the FES project's timing checker.
`timescale 1ps/1ps
module sdram_tb #(parameter integer PERIOD = 9312);
    reg clk = 0, init = 1, capture = 0;
    always #(PERIOD/2) clk = !clk;
    always @(clk) capture <= #7200 clk;

    wire [12:0] row;
    wire [1:0] bank, mask;
    wire [15:0] dq;
    wire cs, ras, cas, we, dram_clk, cke;
    reg [23:0] addr [0:2];
    reg [15:0] din [0:2];
    wire [15:0] dout [0:2];
    reg [2:0] rd = 0, lo = 0, hi = 0;
    wire [2:0] busy;
    wire ram_ready, ram_asleep;
    reg sleep_ram = 0;

    sdram dut(
        .clk(clk), .init(init), .ram_ready(ram_ready), .sleep_ram(sleep_ram), .ram_asleep(ram_asleep), .clk_capture(capture),
        .SDRAM_DQ(dq), .SDRAM_A(row), .SDRAM_BA(bank),
        .SDRAM_DQML(mask[0]), .SDRAM_DQMH(mask[1]),
        .SDRAM_nCS(cs), .SDRAM_nRAS(ras), .SDRAM_nCAS(cas),
        .SDRAM_nWE(we), .SDRAM_CLK(dram_clk), .SDRAM_CKE(cke),
        .addr0(addr[0]), .din0(din[0]), .dout0(dout[0]), .busy0(busy[0]),
        .rd0(rd[0]), .wrl0(lo[0]), .wrh0(hi[0]),
        .addr1(addr[1]), .din1(din[1]), .dout1(dout[1]), .busy1(busy[1]),
        .rd1(rd[1]), .wrl1(lo[1]), .wrh1(hi[1]),
        .addr2(addr[2]), .din2(din[2]), .dout2(dout[2]), .busy2(busy[2]),
        .rd2(rd[2]), .wrl2(lo[2]), .wrh2(hi[2])
    );

    wire [15:0] returned;
    wire drive;
    wire [31:0] violations, refreshes, columns;
    wire [15:0] dq_return;
    assign #5500 dq_return = returned;
    assign dq = drive ? dq_return : 16'hzzzz;
    fes_sdram_chip #(.CLK_PS(PERIOD), .T_INIT_PS(100000000), .EXPECT_EMRS(1)) chip (
        .clk(dram_clk), .cke(cke), .cs_n(cs), .ras_n(ras), .cas_n(cas), .we_n(we),
        .ba(bank), .a(row), .dqm(mask), .dq_in(dq), .dq_in_oe(dut.dq_oe),
        .dq_out(returned), .drive(drive), .fault(4'd0), .violations(violations),
        .refreshes(refreshes), .columns(columns), .activates()
    );

    task automatic access(input integer channel, input [23:0] word_addr,
                          input [1:0] write_mask, input [15:0] value);
        integer latency;
        begin
            @(negedge clk);
            addr[channel] = word_addr;
            din[channel] = value;
            rd[channel] = !(|write_mask);
            hi[channel] = write_mask[1];
            lo[channel] = write_mask[0];
            latency = 0;
            while (!busy[channel]) begin
                @(negedge clk);
                latency = latency + 1;
                if (latency > 80) $fatal(1,"starvation on %d rd=%b hi=%b busy=%b last=%b req=%b columns=%d",channel,rd,hi,busy,dut.selected,dut.request,columns);
            end
            rd[channel] = 0;
            hi[channel] = 0;
            lo[channel] = 0;
            while (busy[channel]) @(negedge clk);
            if (!(|write_mask) && dout[channel] !== value)
                $fatal(1,"channel %d addr %h got %h expected %h",channel,word_addr,dout[channel],value);
        end
    endtask
    task automatic stream(input integer channel, input [23:0] base);
        integer i;
        reg [15:0] value;
        reg [23:0] loc;
        begin
            for (i = 0; i < 2048; i = i+1) begin
                loc = base + 24'(i*7919 % 65536);
                value = 16'hAC02 + 16'(i*31 + channel);
                access(channel,loc,3,value);
                access(channel,loc,0,value);
                access(channel,loc,1,16'h00F5);
                access(channel,loc,0,{value[15:8],8'hF5});
                access(channel,loc,2,16'h8100);
                access(channel,loc,0,16'h81F5);
                repeat (i%13) @(negedge clk);
            end
        end
    endtask
    // Check CKE transitions at the actual SDRAM sampling edge. The shared
    // model checks the refresh command and idle banks, but does not model
    // the device's internal oscillator while CKE is low.
    reg prev_cke = 1;
    integer entries = 0, exits = 0;
    time wakeup = 0;
    always @(posedge dram_clk) begin
        if (!cke && prev_cke) begin
            if ({cs,ras,cas,we} != 4'b0001) $fatal(1,"self-refresh command");
            entries = entries + 1;
        end
        if (cke && !prev_cke) begin
            wakeup = $time;
            exits = exits + 1;
        end
        if ((!prev_cke || (wakeup != 0 && $time-wakeup < 80000)) && {ras,cas,we} != 7)
            $fatal(1,"command during self-refresh or tXSR");
        prev_cke = cke;
    end
    integer before_refresh;
    initial begin
        repeat (8) @(negedge clk);
        init = 0;
        repeat (16600) @(negedge clk);
        // BIOS upload through channel 2, read by the Genesis on channel 1.
        if (!ram_ready) $fatal(1,"initialization incomplete");
        access(2,24'h780040,3,16'h5441);
        sleep_ram = 1;
        repeat (20) @(negedge clk);
        if (!ram_asleep || ram_ready || cke) $fatal(1,"did not enter self-refresh");
        init = 1;
        repeat (32) @(negedge clk);
        if (ram_ready || !ram_asleep || cke) $fatal(1,"left self-refresh without lock");
        init = 0;
        repeat (12) @(negedge clk);
        sleep_ram = 0;
        repeat (8) @(negedge clk);
        if (ram_ready || !cke) $fatal(1,"tXSR");
        repeat (12) @(negedge clk);
        if (!ram_ready || ram_asleep || !cke) $fatal(1,"exit incomplete");
        if (entries != 1 || exits != 1) $fatal(1,"missing CKE edge");
        access(1,24'h780040,0,16'h5441);
        fork
            stream(0,24'h800000);
            stream(1,24'h400000);
            stream(2,24'h700000);
        join
        access(1,24'h780040,0,16'h5441);
        if (columns != 36867) $fatal(1,"command count %d", columns);
        before_refresh = refreshes;
        repeat (int'(64'd64000000000 / 64'(PERIOD))) @(negedge clk);
        if (violations != 0 || refreshes - before_refresh < 8192)
            $fatal(1,"SDRAM violations %d refreshes %d",violations,refreshes - before_refresh);
        $display("PASS: %d ps, %d column commands, %d refreshes in 64 ms, no violations",
                 PERIOD, columns, refreshes - before_refresh);
        $finish;
    end
    initial #(64'd100000000000) $fatal(1,"timeout");
endmodule
