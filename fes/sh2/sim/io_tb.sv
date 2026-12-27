// SPDX-License-Identifier: GPL-3.0-or-later
module io_tb;
    bit clk, reset, tick, capture_in, external_clock, access, write;
    bit [6:0] index;
    bit [3:0] lanes;
    bit [31:0] wdata;
    wire [31:0] rdata;
    wire [2:0] frt_irq;
    wire wdt_irq, refresh_irq, watchdog_reset, manual_reset;
    fes_sh2_timers #(.SECONDARY(1)) timers(.stop_frt(1'b0), .*);

    wire [31:0] int_regs;
    bit nmi_pin, nmi_ack;
    bit [3:0] external_level, sci_irq;
    bit [6:0] external_vector;
    bit [1:0] dma_irq;
    bit div_irq;
    wire nmi;
    wire [3:0] level;
    wire [6:0] irq_vector;
    fes_sh2_intc controller(.write(write && access), .rdata(int_regs),
        .watchdog_irq(wdt_irq), .div_vector(7'h5e), .dma_vector0(7'h50),
        .dma_vector1(7'h51), .*);

    bit [1:0] port_select;
    bit dma;
    wire [1:0] line, serial_clock, rx_full, tx_empty;
    wire [3:0] serial_irq [0:1];
    wire [31:0] serial_data [0:1];
    for (genvar i = 0; i < 2; i = i + 1) begin : ports
        fes_sh2_sci port(.clk, .reset, .tick, .stop(1'b0), .dma, .upper(index[0]),
            .access(access && port_select[i]), .write, .lanes, .wdata,
            .rdata(serial_data[i]), .rx(line[1-i]), .sck_in(serial_clock[1-i]),
            .tx(line[i]), .sck_out(serial_clock[i]), .rx_full(rx_full[i]),
            .tx_empty(tx_empty[i]), .irq(serial_irq[i]));
    end

    wire [31:0] break_regs;
    wire request;
    bit transfer, fetch, wr, accepted, execute;
    bit [31:0] addr, data;
    bit [3:0] mask;
    fes_sh2_break observe(.reg_write(access && write && index[6:4] == 5),
        .rdata(break_regs), .index(index[3:0]), .*);

    task automatic step;
        begin #1 clk = 1; #1 clk = 0; #1; end
    endtask
    task automatic check(input [31:0] got, input [31:0] wanted);
        if (got !== wanted) $fatal(1, "got %08x expected %08x at %0t", got, wanted, $time);
    endtask
    task automatic put(input [6:0] i, input [3:0] we, input [31:0] d);
        begin
            access = 1; write = 1; index = i; lanes = we; wdata = d;
            step(); access = 0; write = 0;
        end
    endtask
    task automatic read_reg(input [6:0] i, input [3:0] mask_in);
        begin
            access = 1; index = i; lanes = mask_in; step(); access = 0;
        end
    endtask
    task automatic start_test;
        begin
            port_select = 0; dma = 0; tick = 0;
            reset = 1; step(); reset = 0; step();
        end
    endtask

    initial begin
        nmi_pin = 1;
        start_test();
        read_reg('h78, 15); check(rdata, 'h83f0);
        put('h78, 15, 'h00000001); check(rdata, 'h83f0);
        put('h78, 15, 'ha55a0001); check(rdata, 'h8001);

        // Keyed watchdog and refresh count, including read-before-clear.
        put('h20, 12, 'ha5200000);
        put('h20, 12, 'h5afe0000);
        tick = 1; repeat (4) step(); tick = 0;
        check(wdt_irq, 1);
        read_reg('h20, 8); put('h20, 12, 'ha5000000); check(wdt_irq, 0);
        put('h20, 3, 'h5a60);
        put('h20, 12, 'ha5600000);
        put('h20, 12, 'h5aff0000);
        tick = 1; repeat (2) step(); tick = 0;
        check(watchdog_reset, 1); check(manual_reset, 1); step();
        put('h7e, 15, 'ha55a0003); put('h7c, 15, 'ha55a0048);
        tick = 1; repeat (12) step(); tick = 0; check(refresh_irq, 1);
        read_reg('h7c, 15); put('h7c, 15, 'ha55a0000); check(refresh_irq, 0);

        // Compare A, capture and split counter reads spanning a carry.
        start_test();
        put('h18, 15, 'h97002526); put('h19, 15, 'h27282a2b);
        put(4, 12, 'h89010000); put(5, 12, 'h00020000);
        tick = 1; repeat (16) step(); tick = 0;
        check(frt_irq, 2); check(level, 7); check(irq_vector, 'h2b);
        read_reg(4, 4); put(4, 4, 0); check(frt_irq, 0);
        put(4, 3, 'h00ff); read_reg(4, 2);
        tick = 1; repeat (8) step(); tick = 0;
        read_reg(4, 1); check(rdata[7:0], 'hff);
        capture_in = 1; step(); capture_in = 0; step();
        read_reg(6, 12); check(rdata[31:16], 'h0100); check(irq_vector, 'h2a);
        sci_irq = 2; step(); check(level, 9); check(irq_vector, 'h27);
        put('h38, 3, 'haa00); dma_irq = 3; step(); check(irq_vector, 'h50);
        div_irq = 1; step(); check(irq_vector, 'h5e);
        external_level = 10; step(); check(irq_vector, 69);
        external_level = 14; step(); check(irq_vector, 71);
        nmi_pin = 0; step(); check(nmi, 1); nmi_ack = 1; step(); check(nmi, 0);

        // Address and data break sequence, then a delayed fetch break.
        start_test();
        put('h50, 15, 'h1234); put('h52, 12, 'h00560000);
        put('h58, 15, 'h5678); put('h5a, 12, 'h006b0000);
        put('h5c, 15, 'haabbccdd); put('h5d, 15, 'hff);
        put('h5e, 12, 'h10180000);
        transfer = 1; addr = 'h5678; mask = 15; wr = 1; data = 'haabbcc00;
        step(); check(request, 0);
        addr = 'h1234; fetch = 1; mask = 12; wr = 0; step(); check(request, 0);
        addr = 'h5678; fetch = 0; mask = 15; wr = 1; step(); check(request, 1);
        transfer = 0; accepted = 1; step(); accepted = 0; check(request, 0);
        put('h5e, 12, 'h14000000);
        addr = 'h1234; fetch = 1; mask = 12; wr = 0; transfer = 1; step(); check(request, 0);
        transfer = 0; execute = 1; step(); execute = 0; check(request, 1);

        // Common SCK with simultaneous full-duplex bytes. Clear TDRE on
        // the CPU side by reading SSR first and on the peer by DMA.
        start_test();
        port_select = 2; put(0, 15, 'h800072a5);
        port_select = 1; put(0, 15, 'h8000705a);
        read_reg(1, 8); put(1, 8, 0);
        port_select = 2; dma = 1; put(0, 1, 'ha5); dma = 0;
        tick = 1; repeat (160) step();
        check(rx_full, 3); check(tx_empty, 3);
        check(serial_irq[0], 4); check(serial_irq[1], 4);
        index = 1; #1;
        check(serial_data[0][23:16], 'ha5); check(serial_data[1][23:16], 'h5a);
        port_select = 3; dma = 1; read_reg(1, 4); check(rx_full, 0);

        // Asynchronous internal baud, 7-bit characters with even parity.
        start_test();
        port_select = 2; put(0, 15, 'h60005000);
        port_select = 1; put(0, 15, 'h60002075);
        read_reg(1, 8); put(1, 8, 0);
        tick = 1; repeat (1500) step(); check(rx_full, 2); check(serial_irq[1], 4);
        check(serial_data[1][23:16], 'h75);
        $display("PASS SH-2 timing, IRQ priority, watchpoints and duplex serial");
        $finish;
    end
endmodule
