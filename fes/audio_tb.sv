// SPDX-License-Identifier: GPL-3.0-or-later
// Drive the actual emu mixer with signed stereo samples. On DE25 the shell
// holds CLK_AUDIO low and reads AUDIO_L/R on hps_io's clk_sys.
`timescale 1ns/1ps
module audio_tb;
    bit clk;
    always #5 clk = !clk;
    logic [63:0] options = 0;
    logic [15:0] gen_l,gen_r,pcm_l,pcm_r,disc_l,disc_r;
    wire signed [15:0] left,right;
    wire signed_samples;
    wire [1:0] mix;
    emu dut(.CLK_AUDIO(1'b0),.RESET(1'b0),.AUDIO_L(left),.AUDIO_R(right),
            .AUDIO_S(signed_samples),.AUDIO_MIX(mix));
    task automatic check_pair(input integer l, input integer r);
        repeat (4) @(negedge clk);
        if (left !== l[15:0] || right !== r[15:0] || signed_samples !== 1'b1 || mix !== 0)
            $fatal(1,"expected signed stereo %0d/%0d, got %0d/%0d",l,r,left,right);
    endtask
    task automatic check_gain(input bit high_gain);
        integer previous, sample;
        begin
            options[58:57] = high_gain ? 2 : 1;
            @(negedge clk);
            previous = -32768;
            for (integer i=-32768; i<=32767; i=i+1) begin
                sample = $signed(dut.compr(i[15:0]));
                if ($isunknown(sample) || sample < previous ||
                    (i < 0 && sample >= 0) || (i > 0 && sample <= 0) ||
                    (i == 0 && sample != 0))
                    $fatal(1,"boost %0d input %0d, previous %0d, output %0d",
                           high_gain,i,previous,sample);
                previous = sample;
            end
        end
    endtask
    initial begin
        force dut.clk_sys = clk;
        force dut.tower_use_pwm = 0;
        force dut.status = options;
        force dut.GEN_AUDL = gen_l;
        force dut.GEN_AUDR = gen_r;
        force dut.MCD_PCM_SL = pcm_l;
        force dut.MCD_PCM_SR = pcm_r;
        force dut.MCD_CDDA_SL = disc_l;
        force dut.MCD_CDDA_SR = disc_r;

        gen_l = 0; gen_r = 0;
        pcm_l = 0; pcm_r = 0;
        disc_l = 10004; disc_r = -12004;
        check_pair(2501,-3001);
        force dut.tower_use_pwm = 1;
        force dut.tower_l = -32768;
        force dut.tower_r = 32767;
        check_pair(-15134,14883);
        force dut.tower_use_pwm = 0;
        options[58:57] = 1;
        check_pair(5002,-6002);
        options[58:57] = 2;
        check_pair(10004,-12004);

        options = 0;
        gen_l = 4000; gen_r = -2000;
        pcm_l = 2000; pcm_r = -4000;
        disc_l = 6000; disc_r = 4000;
        check_pair(4000,-1000);

        force dut.dbg_menu = 1;
        options[25] = 1;
        check_pair(3500,0);
        options[26] = 1;
        check_pair(2000,-1000);
        options[25] = 0;
        check_pair(2500,-2000);
        options = 0;
        // GEN already includes the CD input when the filter is selected.
        options[27] = 1;
        check_pair(4000,-2000);
        gen_l = -32768; gen_r = 32767;
        check_pair(-32768,32767);
        options[58:57] = 1;
        check_pair(-32768,32767);
        options[58:57] = 2;
        check_pair(-32768,32767);
        gen_l = -32767; gen_r = 32766;
        check_pair(-32768,32767);
        gen_l = -16000; gen_r = 16000;
        check_pair(-30675,30675);
        options[58:57] = 1;
        check_pair(-28577,28577);
        gen_l = 0; gen_r = 0;
        check_pair(0,0);
        check_gain(0);
        check_gain(1);
        $display("PASS emu signed stereo, PWM, CDDA, PCM, both boosts and filtered routing with CLK_AUDIO low");
        $finish;
    end
    initial #1000 $fatal(1,"audio test timeout");
endmodule
