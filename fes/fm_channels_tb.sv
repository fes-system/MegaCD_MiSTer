// SPDX-License-Identifier: GPL-3.0-only
// Six channel words circulate in the JT12 register file. Model them as RAM.
`timescale 1ns/1ps
module fm_channels_tb;
    reg clk = 0, rst = 0, clk_en = 0;
    reg [7:0] din = 0;
    reg [5:0] latch_fnum = 0;
    reg [2:0] ch = 0;
    reg up_alg = 0, up_fnumlo = 0, up_pms = 0;
    wire [2:0] cur_ch;

    jt12_reg #(.num_ch(6)) dut(
        .clk(clk), .rst(rst), .clk_en(clk_en), .cur_ch(cur_ch),
        .ch(ch), .op(2'd0), .din(din), .latch_fnum(latch_fnum),
        .up_alg(up_alg), .up_fnumlo(up_fnumlo), .up_pms(up_pms),
        .csm(1'b0), .flag_A(1'b0), .overflow_A(1'b0), .effect(1'b0),
        .up_keyon(1'b0), .up_dt1(1'b0), .up_tl(1'b0), .up_ks_ar(1'b0),
        .up_amen_dr(1'b0), .up_sr(1'b0), .up_sl_rr(1'b0), .up_ssgeg(1'b0),
        .fnum_ch3op1(11'd0), .fnum_ch3op2(11'd0), .fnum_ch3op3(11'd0),
        .block_ch3op1(3'd0), .block_ch3op2(3'd0), .block_ch3op3(3'd0)
    );

    reg [24:0] expected [0:7];
    reg [2:0] slot = 0;
    integer checks = 0;
    integer i, j;

    task automatic tick(input reg enabled);
        begin
            clk_en = enabled;
            #4;
            if (cur_ch !== slot || dut.regch_out !== expected[slot])
                $fatal(1, "check %0d slot %d got ch %d data %h expected %h",
                       checks, slot, cur_ch, dut.regch_out, expected[slot]);
            if (enabled) begin
                if (ch == slot) begin
                    if (up_fnumlo) expected[slot][24:11] = {latch_fnum, din};
                    if (up_alg) expected[slot][10:5] = din[5:0];
                    if (up_pms) expected[slot][2:0] = din[2:0];
                end
                // AMS belongs to the operator three channels ahead of PMS.
                if (up_pms && ch == (slot ^ 3'd4))
                    expected[slot][4:3] = din[5:4];
                slot = (slot == 6) ? 0 : (slot == 2) ? 4 : slot + 1;
            end
            clk = 1;
            #5 clk = 0;
            checks = checks + 1;
        end
    endtask

    task automatic clear;
        begin
            #1 rst = 1;
            for (integer k = 0; k < 8; k = k + 1)
                expected[k] = 0;
            #1 rst = 0;
        end
    endtask

    initial begin
        clear();
        // Hold one channel write over a complete cycle, with stalled clocks.
        for (i = 0; i < 6; i = i + 1) begin
            ch = (i < 3) ? i : i + 1;
            for (j = 0; j < 3; j = j + 1) begin
                {up_fnumlo, up_alg, up_pms} = 3'b100 >> j;
                din = 8'h91 + i * 17 + j;
                latch_fnum = 6'h35 - i;
                repeat (6) begin
                    tick(0);
                    tick(1);
                end
            end
        end
        {up_fnumlo, up_alg, up_pms} = 0;
        repeat (48) tick(1);
        // A disabled write must leave the entire channel file unchanged.
        ch = slot;
        {up_fnumlo, up_alg, up_pms} = 3'b111;
        din = 0;
        latch_fnum = 0;
        repeat (9) tick(0);
        {up_fnumlo, up_alg, up_pms} = 0;
        repeat (19) tick(1);
        clear();
        repeat (12) tick(1);
        $display("PASS six independent JT12 channels, %0d checks", checks);
        $finish;
    end
endmodule
