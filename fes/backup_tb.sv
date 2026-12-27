// SPDX-License-Identifier: GPL-3.0-or-later
// Drive the file-5 mount and status[17] transactions at emu's hps_io boundary.
`timescale 1ns/1ps
module backup_tb;
    bit clk, downloading, mounted, ack;
    logic [63:0] options = 0;
    always #5 clk = !clk;
    emu dut(.CLK_AUDIO(1'b0), .RESET(1'b0));

    task automatic request(input bit load, input integer index);
        repeat (2) @(negedge clk);
        if ({dut.sd_rd, dut.sd_wr} !== {load,!load} ||
            dut.sd_lba[0] !== index || dut.bk_state !== 1'b1)
            $fatal(1,"expected load=%b sector=%d, got rd=%b wr=%b lba=%d active=%b",
                   load,index,dut.sd_rd,dut.sd_wr,dut.sd_lba[0],dut.bk_state);
    endtask

    task automatic transfer(input bit load, input integer index);
        request(load,index);
        ack = 1;
        repeat (3) @(negedge clk);
        if ({dut.sd_rd, dut.sd_wr} !== 2'b00 || dut.sd_lba[0] !== index)
            $fatal(1,"sector %d changed during acknowledgement",index);
        ack = 0;
        @(negedge clk);
    endtask

    task automatic idle;
        repeat (3) @(negedge clk);
        if ({dut.bk_state,dut.sd_rd,dut.sd_wr} !== 3'b000 || dut.sd_lba[0] !== 0)
            $fatal(1,"stale request after release, active=%b rd=%b wr=%b lba=%d",
                   dut.bk_state,dut.sd_rd,dut.sd_wr,dut.sd_lba[0]);
    endtask

    task automatic save;
        options[17] = 1;
        for (integer n=0; n<16; n=n+1) transfer(0,n);
        idle(); // no second save while the request is held
        options[17] = 0;
        idle();
    endtask

    initial begin
        force dut.clk_sys = clk;
        force dut.ioctl_index = 8'd5;
        force dut.ioctl_download = downloading;
        force dut.img_mounted = mounted;
        force dut.img_readonly = 1'b0;
        force dut.sd_ack = ack;
        force dut.status = options;
        idle();
        downloading = 1;
        @(negedge clk);
        mounted = 1;
        @(negedge clk);
        mounted = 0;
        downloading = 0;
        for (integer n=0; n<16; n=n+1) transfer(1,n);
        idle();
        save();
        // One incorrect sector status makes the host release bit 17
        // without acknowledging the current sector. A retry starts at zero.
        for (integer bad=15; bad>=0; bad=bad-1) begin
            options[17] = 1;
            for (integer n=0; n<bad; n=n+1) transfer(0,n);
            request(0,bad);
            options[17] = 0;
            idle();
            save();

            // Also cover a failed sector transfer after ack has risen.
            // Deselect and clear the save request together, then give
            // the next request just one clock of low time.
            options[17] = 1;
            for (integer n=0; n<bad; n=n+1) transfer(0,n);
            request(0,bad);
            ack = 1;
            repeat (2) @(negedge clk);
            ack = 0;
            options[17] = 0;
            @(negedge clk);
            save();
        end
        $display("PASS Mega-CD load, save and 32 retries across all 16 sectors");
        $finish;
    end
endmodule
