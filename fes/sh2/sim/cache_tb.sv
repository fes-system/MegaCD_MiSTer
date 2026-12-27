// SPDX-License-Identifier: GPL-3.0-or-later
module cache_tb;
    bit clk, reset, purge, valid, wr, fetch, tas_read, enable, two_way, no_data_fill, no_code_fill;
    bit [1:0] tag_way;
    bit [31:0] addr, wdata;
    bit [3:0] lanes;
    wire ready, bus_valid, bus_wr;
    wire [31:0] rdata, bus_addr, bus_wdata;
    wire [3:0] bus_lanes;
    bit bus_ready;
    bit [31:0] bus_rdata;
    fes_sh2_cache dut(.*);
    integer cycles, transfers, total;
    logic [31:0] checked_addr, value;
    logic [3:0] stalls;
    task automatic tick;
        begin
            #1 clk = 1;
            #1 clk = 0;
            #1;
        end
    endtask
    task automatic clear;
        begin
            purge = 1; tick(); purge = 0;
        end
    endtask
    // A hit, array access or purge has no external side effects. Demand
    // fills end with the actual word requested, wrapping at the line end.
    task automatic run(input [31:0] address, input [3:0] mask, input [31:0] data,
                       input [31:0] expected, input integer count);
        bit done;
        begin
            valid = 1; addr = address; wr = |mask; lanes = wr ? mask : tas_read ? 4'b0010 : 4'hf;
            wdata = data; cycles = 0; transfers = 0; stalls = 3; done = 0;
            while (!done && cycles < 60) begin
                #1;
                bus_ready = bus_valid && stalls == 0;
                bus_rdata = bus_addr ^ 32'hdeadbeef;
                #1;
                if (bus_valid) begin
                    checked_addr = address;
                    if (count == 4) checked_addr[3:0] = {address[3:2] + transfers[1:0] + 2'd1, 2'b00};
                    if (transfers >= count || bus_addr !== checked_addr ||
                        bus_wr !== wr || (wr && bus_wdata !== data) || bus_lanes !== lanes)
                        $fatal(1, "bad access %08x beat %d at %08x", addr, transfers, bus_addr);
                    if (bus_ready) begin
                        transfers = transfers + 1;
                        stalls = 4;
                    end else stalls = stalls - 1'd1;
                end
                done = ready;
                if (done) value = rdata;
                tick();
                cycles = cycles + 1;
                bus_ready = 0;
            end
            if (!done || count != transfers || (!wr && expected !== value))
                $fatal(1, "addr=%08x expected=%08x got=%08x transfers=%d/%d",
                       address, expected, value, transfers, count);
            valid = 0;
            total = total + 1;
        end
    endtask
    task automatic read_through(input [31:0] location, input integer count);
        run(location, 0, 0, location ^ 32'hdeadbeef, count);
    endtask
    // Alternate locations before a partial store. The old bytes must come
    // from this address, even when the previous operation touched another way.
    task automatic byte_writes(input [31:0] location, input [31:0] neighbor,
                               input integer external_beats);
        logic [31:0] prior_word, update_word, expected;
        begin
            for (integer m = 1; m < 16; m = m + 1) begin
                prior_word = 32'h36c5807f ^ location ^ (m * 32'h01010101);
                update_word = ~prior_word;
                expected = prior_word;
                for (integer n = 0; n < 4; n = n + 1)
                    if (m[n]) expected[n*8 +: 8] = update_word[n*8 +: 8];
                run(location, 15, prior_word, 0, external_beats);
                run(neighbor, 15, 32'ha1b2c3d4, 0, external_beats);
                run(location, m[3:0], update_word, 0, external_beats);
                if (cycles != (external_beats == 0 ? 2 : 5))
                    $fatal(1, "masked write latency %d at %08x", cycles, location);
                run(location, 0, 0, expected, 0);
                run(neighbor, 0, 0, 32'ha1b2c3d4, 0);
            end
        end
    endtask
    initial begin
        total = 0; reset = 1; tick(); reset = 0;
        read_through(8, 1);
        run(32'hc0000008, 15, 32'habcdef01, 0, 0);
        run(32'hc0000008, 0, 0, 32'habcdef01, 0);
        enable = 1;
        read_through(8, 4);
        read_through(12, 0);
        read_through(0, 0);
        read_through(4, 0);
        run(8, 4'b0010, 32'h00005a00, 0, 1);
        run(8, 0, 0, 32'hdead5ae7, 0);
        // A second processor has modified the shared byte behind
        // this cache. TAS must see the external byte, even on a hit.
        tas_read = 1;
        read_through(8, 1);
        tas_read = 0;
        run(8, 4'b0010, 32'h0000be00, 0, 1);
        read_through(8, 0);
        // A TAS miss neither fills a line nor issues a burst.
        tas_read = 1;
        read_through(32'h38, 1);
        tas_read = 0;
        read_through(32'h38, 4);
        run(8, 4'b0010, 32'h00005a00, 0, 1);
        read_through(32'h20000008, 1);
        run(32'h20000008, 15, 0, 0, 1);
        run(8, 0, 0, 32'hdead5ae7, 0);
        run(32'h40000000, 15, 0, 0, 0);
        read_through(8, 4);
        no_data_fill = 1;
        read_through(32'h400, 1);
        read_through(8, 0);
        fetch = 1;
        read_through(32'h400, 4);
        no_code_fill = 1;
        read_through(32'h800, 1);
        no_code_fill = 0; no_data_fill = 0; fetch = 0;
        read_through(32'h800, 4);
        read_through(32'hc00, 4);
        read_through(32'h000, 0);
        read_through(32'h1000, 4);
        read_through(32'h400, 4);
        clear();
        tag_way = 1;
        run(32'h60002404, 15, 0, 0, 0);
        run(32'h60000000, 0, 0, 32'h2404, 0);
        run(32'hc0000400, 15, 32'h01234567, 0, 0);
        run(32'h2400, 0, 0, 32'h01234567, 0);
        clear();
        two_way = 1;
        run(32'hc0000008, 15, 32'habcdef01, 0, 0);
        read_through(32'h000, 4);
        read_through(32'h400, 4);
        read_through(32'h800, 4);
        read_through(32'h000, 4);
        run(32'hc0000400, 0, 0, 32'h01234567, 0);
        run(32'hc0000008, 0, 0, 32'habcdef01, 0);
        clear();
        two_way = 0;
        for (integer i = 0; i < 1024; i = i + 1)
            byte_writes(32'hc0000000 + 4*i, 32'hc0000000 + 4*(i ^ 1023), 0);
        // Four conflicting lines fill the four ways. Exercise each word as
        // a write-through hit with three external wait states.
        for (integer i = 0; i < 4; i = i + 1)
            read_through(i * 1024, 4);
        for (integer i = 0; i < 4; i = i + 1)
            for (integer j = 0; j < 4; j = j + 1)
                byte_writes(i * 1024 + 4*j, (3-i) * 1024 + 4*(3-j), 1);
        $display("PASS SH-2 cache %0d operations with waits", total);
        $finish;
    end
endmodule
