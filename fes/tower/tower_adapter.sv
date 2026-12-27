// SPDX-License-Identifier: GPL-3.0-or-later
// One adapter on the existing Mega Drive bus. Software that does not
// supply the optional firmware leaves the expansion absent.
module tower_adapter (
    input  wire clk, reset, held, clear, cartridge, loading, write,
    input  wire [24:0] upload_addr,
    input  wire [15:0] upload_data,
    output wire present, fault, aden,
    input  wire md_valid, md_wr, vres,
    input  wire [23:1] md_addr,
    input  wire [1:0] md_lanes,
    input  wire [15:0] md_wdata,
    output wire md_ready,
    output wire [15:0] md_rdata,
    input  wire pal, hblank, vblank, base_ce, foreground,
    output wire pixel_ce, overlay,
    output wire [14:0] colour,
    output wire use_pwm,
    output wire signed [15:0] audio_left, audio_right,
    output wire [24:1] memory_addr,
    output wire [15:0] memory_data,
    output wire memory_rd,
    output wire [1:0] memory_we,
    input  wire memory_busy,
    input  wire [15:0] memory_q,
    input  wire ddram_busy,
    output wire [28:0] ddram_addr,
    output wire [7:0] ddram_burstcnt,
    output wire ddram_rd, ddram_we,
    output wire [63:0] ddram_din,
    output wire [7:0] ddram_be,
    input  wire [63:0] ddram_dout,
    input  wire ddram_dout_ready
);
    wire [31:0] sh_addr [0:1], sh_wdata [0:1], boot_data [0:1];
    wire [3:0] sh_lanes [0:1], irq [0:1];
    wire [1:0] sh_valid, sh_wr, sh_locked, sh_ready, boot_request;
    wire [1:0] serial_data, serial_clock, dreq, bank;
    wire [31:0] sh_rdata;
    wire valid, wr, console, secondary;
    wire [28:1] addr;
    wire [15:0] wdata, rdata, vector_data;
    wire [1:0] lanes;
    wire ready, fm, sh_reset, rom_reserved;
    wire bad_image, underrun;
    wire inactive = reset || !present;
    assign fault = bad_image || (present && underrun);

    // Timekeeping at three sevenths of the console master clock in both
    // regions. FPGA logic uses a single clock throughout the adapter.
    reg [2:0] divider;
    wire tick = divider >= 4;
    always @(posedge clk) begin
        if (inactive) divider <= 0;
        else divider <= tick ? divider - 3'd4 : divider + 3'd3;
    end

    tower_rom firmware (
        .clk, .held, .clear, .cartridge, .loading, .write, .offset(upload_addr), .data(upload_data),
        .loaded(present), .fault(bad_image),
        .addr0(sh_addr[0][10:2]), .addr1(sh_addr[1][9:2]),
        .vector_addr(addr[7:1]), .data0(boot_data[0]), .data1(boot_data[1]), .vector_data
    );

    for (genvar id = 0; id < 2; id = id + 1) begin : processor
        reg boot_ready;
        wire [31:0] pc;
        wire [15:0] insn;
        wire execute, sleeping, fetch;
        assign boot_request[id] = sh_valid[id] && sh_addr[id][28:14] == 0;
        always @(posedge clk) begin
            if (sh_reset) boot_ready <= 0;
            else boot_ready <= boot_request[id] && !boot_ready;
        end
        fes_sh7604 #(.SECONDARY(id != 0)) chip (
            .clk, .reset(sh_reset), .manual_reset(1'b0), .tick,
            .valid(sh_valid[id]), .wr(sh_wr[id]), .fetch, .locked(sh_locked[id]),
            .addr(sh_addr[id]), .lanes(sh_lanes[id]), .wdata(sh_wdata[id]),
            .ready(boot_ready || sh_ready[id]),
            .rdata(boot_ready ? boot_data[id] : sh_rdata),
            .external_level(irq[id]), .external_vector({4'b1000, irq[id][3:1]}),
            .nmi_pin(1'b1), .dreq, .capture_in(1'b0), .external_clock(1'b0),
            .serial_rx(serial_data[1-id]), .serial_clock_in(serial_clock[1-id]),
            .serial_tx(serial_data[id]), .serial_clock_out(serial_clock[id]),
            .pc, .insn, .execute, .sleeping
        );
        // High bits select SH-2 cache aliases. Byte addresses are conveyed
        // by the lane strobes. The remaining taps are for simulation.
        wire unused_trace = &{1'b0, sh_addr[id][31:29], sh_addr[id][0], pc, insn, execute, sleeping, fetch};
    end

    tower_bus arbiter (
        .clk, .reset(inactive), .sh_reset, .fm, .rom_reserved, .bank,
        .md_valid, .md_wr, .md_addr, .md_lanes, .md_wdata, .md_ready, .md_rdata,
        .sh_valid(sh_valid & ~boot_request), .sh_wr, .sh_locked,
        .addr0(sh_addr[0][28:1]), .addr1(sh_addr[1][28:1]),
        .lanes0(sh_lanes[0]), .lanes1(sh_lanes[1]),
        .data0(sh_wdata[0]), .data1(sh_wdata[1]), .sh_ready, .sh_rdata,
        .valid, .wr, .console, .secondary, .addr, .lanes, .wdata, .ready, .rdata
    );
    wire registers = addr[28:6] == 23'h100;
    wire id_read = console && addr[28:2] == 27'hffb;
    wire vectors = console && cartridge && addr[28:8] == 0;
    wire rom = cartridge && addr[28:22] == 7'h08;
    wire work_ram = addr[28:18] == 11'h180;
    wire framebuffer_sel = addr[28:18] == 11'h100;
    wire palette_sel = addr[28:9] == 20'h21;
    wire video_regs = addr[28:4] == 25'h410;
    wire video = (video_regs || framebuffer_sel || palette_sel) && (console != fm);
    wire [15:0] sys_read, video_read, memory_read;
    wire video_ready, memory_ready;
    reg vector_ready;
    reg [15:0] hint_vector [0:1];
    wire hint = addr[7:2] == 6'h1c;
    always @(posedge clk) begin
        if (inactive) begin
            vector_ready <= 0;
            hint_vector[0] <= 0;
            hint_vector[1] <= 0;
        end else begin
            vector_ready <= valid && vectors && !vector_ready;
            if (valid && vectors && wr && ready && hint) begin
                if (lanes[1]) hint_vector[addr[1]][15:8] <= wdata[15:8];
                if (lanes[0]) hint_vector[addr[1]][7:0] <= wdata[7:0];
            end
        end
    end
    assign ready = work_ram || rom ? memory_ready : video ? video_ready :
                   vectors ? vector_ready : 1'b1;
    assign rdata = registers ? sys_read : video ? video_read :
                   work_ram || rom ? memory_read :
                   id_read ? (addr[1] ? 16'h5253 : 16'h4d41) :
                   vectors ? (hint ? hint_vector[addr[1]] : vector_data) : 0;

    tower_registers system_regs (
        .clk, .reset(inactive), .tick, .vres, .hblank, .vblank, .cartridge,
        .access(valid && registers), .console, .secondary, .wr, .index(addr[5:1]),
        .lanes, .wdata, .rdata(sys_read), .fm, .aden, .rom_reserved, .bank,
        .sh_reset, .irq0(irq[0]), .irq1(irq[1]), .dreq, .use_pwm, .audio_left, .audio_right
    );

    tower_store store (
        .clk, .reset(inactive), .valid(valid && (work_ram || rom)), .wr, .rom,
        .address(addr[21:1]), .wdata, .lanes, .ready(memory_ready), .rdata(memory_read),
        .memory_addr, .memory_data, .memory_rd, .memory_we, .memory_busy, .memory_q
    );

    wire [15:0] display_addr, display_q, draw_addr, draw_d, draw_q;
    wire [1:0] draw_we;
    wire [7:0] line;
    wire frame, start_line, pointer, sample, line_ready, draw_rd, draw_space, draw_valid;
    tower_video display (
        .clk, .reset(inactive), .tick, .pal, .valid(valid && video), .palette_sel,
        .framebuffer_sel, .overwrite(addr[17]), .wr, .address(addr[16:1]), .wdata,
        .lanes, .ready(video_ready), .rdata(video_read),
        .hblank, .vblank, .base_ce, .foreground, .pixel_ce, .overlay, .colour,
        .frame, .start_line, .line, .display_addr, .pointer, .sample, .display_q, .line_ready,
        .draw_addr, .draw_d, .draw_we, .draw_rd, .draw_space, .draw_valid, .draw_q
    );
    tower_buffers buffers (
        .clk, .reset_n(!inactive), .frame, .start_line, .line, .display_addr,
        .pointer, .sample, .display_q, .line_ready, .underrun, .draw_addr, .draw_d,
        .draw_we, .draw_rd, .draw_space, .draw_valid, .draw_q,
        .ddram_busy, .ddram_addr, .ddram_burstcnt, .ddram_rd, .ddram_we,
        .ddram_din, .ddram_be, .ddram_dout, .ddram_dout_ready
    );
endmodule
