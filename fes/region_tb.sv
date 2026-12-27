// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
module region_tb;
    reg clk_sys = 0, clk_ref = 0, stopped = 0;
    always #9.31 if (!stopped) clk_sys = !clk_sys;
    always #10 clk_ref = !clk_ref;
    reg locked = 1, ram_ready = 0, ram_asleep = 0, rom_wait = 0, header = 0;
    reg cartridge = 0;
    reg [7:0] country;
    reg [1:0] mode;
    wire [1:0] region;
    wire stalled, sleep_ram, cfg_write;
    wire [5:0] cfg_address;
    wire [31:0] cfg_data;
    reg cfg_waitrequest = 1;
    fes_region dut(.*);
    integer writes = 0;
    always @(posedge clk_ref) begin
        if (cfg_write && !cfg_waitrequest) writes <= writes + 1;
        if (cfg_write && rom_wait) $fatal(1,"retuned during header write");
    end

    task automatic accept(input [5:0] address, input [31:0] data);
        begin
            repeat (8) begin
                @(negedge clk_ref);
                if (!cfg_write || cfg_address !== address || cfg_data !== data)
                    $fatal(1,"dropped or changed stalled configuration write");
            end
            cfg_waitrequest = 0;
            @(negedge clk_ref);
            cfg_waitrequest = 1;
        end
    endtask
    task automatic launch(input [7:0] code, input [1:0] option, input [1:0] expected);
        integer start;
        reg change;
        begin
            @(negedge clk_sys);
            start = writes;
            change = region[1] != expected[1];
            if (stalled) $fatal(1,"loader still busy");
            country = code;
            mode = option;
            rom_wait = 1;
            header = 1;
            @(negedge clk_sys);
            header = 0;
            mode = ~option;
            country = ~code;
            repeat (16) begin
                @(negedge clk_sys);
                if (!stalled || sleep_ram || region !== expected) $fatal(1,"header did not drain");
            end
            rom_wait = 0;
            if (change) begin
                wait (sleep_ram);
                repeat (3) @(negedge clk_sys);
                ram_ready = 0;
                repeat (10) @(negedge clk_sys);
                if (cfg_write || !sleep_ram) $fatal(1,"retuned before self-refresh");
                ram_asleep = 1;
                wait (cfg_write);
                accept(7,expected[1] ? 32'd2201376125 : 32'd2537930535);
                locked = 0;
                stopped = 1;
                accept(2,0);
                repeat (12) @(negedge clk_ref);
                stopped = 0;
                repeat (12) @(negedge clk_sys);
                if (!stalled || !sleep_ram || cfg_write) $fatal(1,"released before lock");
                locked = 1;
                repeat (4) @(negedge clk_ref);
                locked = 0;
                repeat (8) @(negedge clk_sys);
                if (!stalled || !sleep_ram) $fatal(1,"transient lock");
                locked = 1;
                wait (!sleep_ram);
                ram_asleep = 0;
                repeat (21) begin
                    @(negedge clk_sys);
                    if (!stalled) $fatal(1,"released before memory restart");
                end
                ram_ready = 1;
            end
            repeat (14) @(negedge clk_sys);
            if (cfg_write || stalled || region !== expected || writes != start + (change ? 2 : 0))
                $fatal(1,"region %0d, writes %0d",region,writes);
        end
    endtask
    initial begin
        repeat (8) @(negedge clk_sys);
        if (!stalled) $fatal(1,"startup not held");
        ram_ready = 1;
        launch("J",0,0);
        launch("U",0,1);
        launch("E",0,2);
        launch("U",3,2);
        launch("E",2,1);
        launch("J",3,2);
        launch("E",1,0);
        launch("5",0,2); // CD BIOS keeps its original fallback
        cartridge = 1;
        launch("5",0,1); // USA and Japan
        launch("4",0,1);
        launch("1",0,0);
        launch("8",0,2);
        launch("C",0,1);
        launch("E",0,2); // letter Europe, not a numeric mask
        launch("9",0,0);
        launch("5",3,2); // explicit PAL still wins
        launch("J",0,0);
        launch("U",0,1);
        $display("PASS region header, cartridge masks, deferred overrides, backpressure, PLL stop and memory restart");
        $finish;
    end
    initial #100000 $fatal(1,"region timeout");
endmodule
