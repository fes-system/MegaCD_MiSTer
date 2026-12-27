// SPDX-License-Identifier: GPL-3.0-or-later
// Drive the public interface only. The tiny reset programs below are
// purpose-written SH-2 instructions. No BIOS, game or external ROM is used.
#include "Vtower_adapter.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

using Bytes = std::vector<uint8_t>;
static Vtower_adapter d;
static uint32_t clocks, reads, writes, scan_reads;
static uint32_t deadline = 500000;
static uint32_t seed = 0x7ab342c1;
static Bytes ram(1 << 18, 0x33), rom(1 << 22, 0xff);
static std::vector<uint64_t> fb(32768);

static unsigned random_delay(unsigned limit) {
    seed ^= seed << 13;
    seed ^= seed >> 17;
    seed ^= seed << 5;
    return seed % limit;
}

static void check(bool good, const char *why) {
    if (!good) {
        std::fprintf(stderr, "clock %u: %s\n", clocks, why);
        std::exit(1);
    }
}

// Vary the latency of the 16-bit SDRAM port. The controller raises
// BUSY after seeing a strobe and returns the word as it lowers BUSY.
static void sdram() {
    static unsigned addr, data, mask, delay, busy;
    if (delay) {
        check(d.memory_addr == addr && d.memory_data == data, "SDRAM operand changed");
        if (--delay == busy) d.memory_busy = 1;
        if (!delay) {
            bool cart = addr < (1u << 21);
            check(cart || (addr >> 17) == 0x44, "SDRAM outside allocation");
            unsigned offset = 2 * (cart ? addr : addr & 0x1ffff);
            Bytes &v = cart ? rom : ram;
            if (mask) {
                check(!cart, "write to ROM");
                if (mask & 2) v.at(offset) = data >> 8;
                if (mask & 1) v.at(offset + 1) = data;
                ++writes;
            } else {
                ++reads;
            }
            d.memory_q = (v.at(offset) << 8) | v.at(offset + 1);
            d.memory_busy = 0;
        }
    } else if (d.memory_rd || d.memory_we) {
        check(!d.memory_rd || !d.memory_we, "read and write at once");
        addr = d.memory_addr;
        data = d.memory_data;
        mask = d.memory_we;
        busy = 2 + random_delay(13);
        delay = busy + 1 + random_delay(4);
    }
}

// A stalled request must survive unchanged. Split reads at the end of
// the bank, even when the last word of the row wraps back through zero.
static void tick() {
    static unsigned count, next, wait, stalled, addr, burst, mask;
    static uint64_t data;
    d.ddram_busy = random_delay(5) == 0;
    d.ddram_dout_ready = 0;
    if (wait) --wait;
    else if (count && random_delay(10)) {
        d.ddram_dout = fb.at(next++);
        d.ddram_dout_ready = 1;
        --count;
    }
    d.clk = 0;
    d.eval();
    if (!d.reset) {
        unsigned command = (d.ddram_we << 1) | d.ddram_rd;
        if (stalled) {
            check(command == stalled && addr == d.ddram_addr && burst == d.ddram_burstcnt &&
                  mask == d.ddram_be && (!d.ddram_we || data == d.ddram_din), "DDRAM stall");
        }
        addr = d.ddram_addr;
        burst = d.ddram_burstcnt;
        mask = d.ddram_be;
        data = d.ddram_din;
        stalled = d.ddram_busy ? command : 0;
        if (!d.ddram_busy && command) {
            check(command != 3 && (addr >> 15) == 0xc00, "DDRAM command or window");
            unsigned a = addr & 32767;
            if (d.ddram_rd) {
                check(!count && burst && (a & 16383) + burst <= 16384, "DDRAM burst");
                next = a;
                count = burst;
                wait = 2 + random_delay(15);
                ++scan_reads;
            } else {
                check(burst == 1 && mask, "DDRAM write");
                for (unsigned j = 0; j < 8; ++j) {
                    if (mask & (1u << j)) {
                        uint64_t m = uint64_t(0xff) << (j * 8);
                        fb[a] = (fb[a] & ~m) | (data & m);
                    }
                }
            }
        }
        sdram();
    }
    d.eval();
    d.clk = 1;
    d.eval();
    check(++clocks < deadline, "timeout");
}

static uint16_t md(uint32_t address, int value = -1, unsigned lanes = 3) {
    d.md_valid = 1;
    d.md_addr = address >> 1;
    d.md_wr = value >= 0;
    d.md_wdata = value;
    d.md_lanes = lanes;
    unsigned start = clocks;
    do {
        tick();
        check(clocks - start < 6000, "missing 68000 response");
    } while (!d.md_ready);
    uint16_t result = d.md_rdata;
    d.md_valid = 0;
    tick();
    check(!d.md_ready, "spurious 68000 response");
    return result;
}

static void upload(const Bytes &v, bool skip = false) {
    d.loading = 1;
    for (unsigned i = 0; i < v.size(); i += 2) {
        d.write = 1;
        d.upload_addr = skip && i == 16 ? 18 : i;
        d.upload_data = v.at(i) | (v.at(i + 1) << 8);
        tick();
        d.write = 0;
        tick();
    }
    d.loading = 0;
    tick();
    tick();
}

static void put32(Bytes &v, unsigned p, uint32_t word) {
    for (int j = 0; j < 4; ++j) v.at(p + j) = word >> (24 - j * 8);
}

static void reset_program(Bytes &v, unsigned cpu, uint32_t key) {
    unsigned p = cpu * 2048;
    put32(v, p, 0x40);
    put32(v, p + 4, 0x06030000 + cpu * 4096);
    put32(v, p + 0x40, 0xd107d208); // mov.l @($60,pc),r1 / mov.l @($64,pc),r2
    put32(v, p + 0x44, 0x21226312); // mov.l r2,@r1 / mov.l @r1,r3
    put32(v, p + 0x48, 0xd1072132); // mov.l @($68,pc),r1 / mov.l r3,@r1
    put32(v, p + 0x4c, 0x001b0009); // sleep / nop
    put32(v, p + 0x60, 0x26020000 + 4 * cpu);
    put32(v, p + 0x64, key);
    put32(v, p + 0x68, 0x20004020 + 4 * cpu);
}

// Both CPUs cache the same zero before either attempts TAS.B. Their
// separate ready flags let the console release both contenders together.
static void contend() {
    d.reset = d.held = d.clear = 1;
    tick();
    d.clear = 0;
    Bytes image(3072);
    for (unsigned cpu = 0; cpu < 2; ++cpu) {
        unsigned p = cpu * 2048;
        put32(image, p, 0x40);
        put32(image, p + 4, 0x06030000 + cpu * 4096);
        put32(image, p + 0x40, 0xd10fe001); // CCR address, MOV #1,R0
        put32(image, p + 0x44, 0x2100d20f); // enable cache, load semaphore address
        put32(image, p + 0x48, 0xd30fd410); // load own flag and release addresses
        put32(image, p + 0x4c, 0x6122e033); // MOV.L @R2,R1 / MOV #0x33,R0
        put32(image, p + 0x50, 0x23016042); // signal ready / read release
        put32(image, p + 0x54, 0x200889fc); // TST R0,R0 / BT $52
        put32(image, p + 0x58, 0x421b0029); // TAS.B @R2 / MOVT R0
        put32(image, p + 0x5c, 0x23017302); // publish T / ADD #2,R3
        put32(image, p + 0x60, 0x60202301); // publish sign-extended cached byte
        put32(image, p + 0x64, 0x001b0009); // SLEEP / NOP
        put32(image, p + 0x80, 0xfffffe92);
        put32(image, p + 0x84, 0x06020000);
        put32(image, p + 0x88, 0x20004020 + 4 * cpu);
        put32(image, p + 0x8c, 0x2000402c);
    }
    upload(image);
    put32(ram, 0x20000, 0);
    unsigned before = reads;
    d.held = d.reset = 0;
    tick();
    md(0xa15100, 3);
    for (int i = 0; i < 1000; ++i) tick();
    check(md(0xa15120) == 0x33 && md(0xa15124) == 0x33, "barrier");
    check(reads == before + 16, "both caches must be warm");
    md(0xa1512c, 1);
    for (int i = 0; i < 1000; ++i) tick();
    unsigned first = md(0xa15120);
    unsigned second = md(0xa15124);
    check(first + second == 1 && ram.at(0x20000) == 0x80, "two TAS owners or none");
    check(md(0xa15122) == 0xff80 && md(0xa15126) == 0xff80, "stale TAS write");
    check(reads == before + 18, "TAS reads must bypass the caches");
}

static void raster(unsigned mode, bool shift, bool priority, unsigned delay = 0) {
    constexpr unsigned fb0 = 0x840000, vdp = 0xa15180;
    // Distinct row pointers and colours on alternating pages expose
    // stale prefetch data even when the previous image had the same mode.
    static unsigned pass;
    const unsigned row = ++pass & 1 ? 0xff59 : 0x0141;
    const unsigned a = 0x0111 + (pass & 15), b = 0x8222 + (pass & 15);
    d.vblank = 1;
    d.hblank = 1;
    md(vdp, 0);
    md(vdp + 2, shift);
    md(0xa15202, a);
    md(0xa15204, b);
    md(0xa15202, 0x3333, 1);
    check(md(0xa15202) == a, "byte access changed palette");
    // The wrapping row shares its descriptor with direct-colour pixel 167.
    md(fb0, row);
    for (unsigned i = 0; i < 320; ++i) {
        unsigned word = mode == 2 ? ((i & 1) ? b : a) :
                        mode == 1 ? 0x0102 : ((i & 1) ? 0x0302 : 0x0301);
        unsigned address = (row + i) & 0xffff;
        if (address) md(fb0 + 2 * address, word);
    }
    // A blank display can switch banks after both rows are already
    // prefetched. The first dot must use the new bank's descriptor.
    if (delay) {
        d.vblank = 0;
        for (unsigned i = 0; i < delay; ++i) tick();
    }
    md(vdp + 10, (md(vdp + 10) ^ 1) & 1);
    md(vdp, (priority << 13) | mode);
    d.vblank = 0;
    for (unsigned i = delay; i < 850; ++i) tick();
    d.hblank = 0;
    for (int c = 0; c < 2560; ++c) {
        unsigned x = c / 8;
        d.foreground = x >= 160;
        d.clk = 0;
        d.eval();
        check(d.pixel_ce == (c % 8 == 0), "dot cadence");
        if (d.pixel_ce) {
            bool second = mode == 3 ? (x / 4) & 1 : (x + shift) & 1;
            unsigned expected = mode == 2 && row + x == 0x10000 ? row & 0x7fff :
                                second ? b & 0x7fff : a;
            if (d.colour != expected)
                std::fprintf(stderr, "mode=%u shift=%d x=%u colour=%04x overlay=%d fault=%d\n",
                             mode, shift, x, d.colour, d.overlay, d.fault);
            check(d.colour == expected, "row data");
            check(d.overlay == (!d.foreground || (priority != second)), "priority");
        }
        tick();
    }
    d.hblank = 1;
    d.vblank = 1;
    tick();
    check(!d.fault, "underrun");
}

int main() {
    d.reset = d.held = d.clear = d.vblank = d.hblank = 1;
    tick();
    tick();
    d.clear = 0;
    Bytes image(3072);
    reset_program(image, 0, 0x184bd75a);
    reset_program(image, 1, 0xf6239dae);
    upload(Bytes(2048));
    check(!d.present && d.fault, "accepted truncated firmware");
    upload(Bytes(3074));
    check(!d.present && d.fault, "accepted trailing bytes");
    upload(image, true);
    check(!d.present && d.fault, "accepted out-of-order offset");
    d.held = 0;
    upload(image);
    check(!d.present && d.fault, "accepted running upload");
    d.held = 1;
    upload(image);
    check(d.present && !d.fault, "CD load rejected");
    d.reset = d.held = 0;
    tick();
    check(md(0xa130ec) == 0x4d41 && md(0xa130ee) == 0x5253, "missing MARS");
    md(0xa15100, 3);
    check(d.aden, "ADEN low");
    for (int i = 0; i < 120; ++i) md(0xa1512e, i);
    check(md(0xa15120) == 0x184b && md(0xa15122) == 0xd75a &&
          md(0xa15124) == 0xf623 && md(0xa15126) == 0x9dae, "dual SH-2 boot");
    check(reads == 4 && writes == 4 && md(0xa1512e) == 119, "shared bus");
    md(0x840040, 0x55aa);
    md(0x860040, 0x0077);
    check(md(0x840040) == 0x5577, "overwrite zero pixels");
    md(0x840040, 0, 2);
    check(md(0x840040) == 0x5577, "byte write of zero");
    md(0x840040, 0);
    check(md(0x840040) == 0, "word clear");
    md(0xa15100, 0x8003);
    md(0x840040, 0x8888);
    md(0xa15100, 3);
    check(md(0x840040) == 0, "unauthorized draw");
    md(0xa15184, 3);
    md(0xa15186, 0x22fe);
    md(0xa15188, 0x7942);
    check(md(0xa1518a) & 2, "fill not busy");
    for (unsigned offset : {0x22fe, 0x22ff, 0x2200, 0x2201})
        check(md(0x840000 + 2 * offset) == 0x7942, "fill page wrap");
    check(md(0x844600) == 0 && md(0xa15186) == 0x2202, "fill boundary");

    raster(1, false, false);
    raster(1, true, true);
    raster(2, false, false);
    raster(3, false, true);
    // Spend up to 5,000 clocks on each additional row. Keep the
    // timeout for the other tests independent of the sweep.
    unsigned remaining = deadline - clocks;
    for (unsigned delay = 1; delay <= 850; ++delay) {
        for (unsigned mode : {1u, 2u, 3u}) {
            deadline = clocks + 5000;
            raster(mode, mode == 1 && (delay & 1), delay & 2, delay);
        }
    }
    deadline = clocks + remaining;
    std::puts("PASS 2550 framebuffer flips across packed, direct and run-length modes");
    contend();

    d.reset = d.held = d.clear = 1;
    tick();
    d.clear = 0;
    check(!d.present && !d.fault, "stale adapter");
    d.cartridge = 1;
    upload(image);
    check(!d.present && d.fault, "cartridge without vectors");
    image.resize(3328);
    put32(image, 3072, 0xf1edbead);
    upload(image);
    check(d.present && !d.fault, "cartridge load rejected");
    d.reset = d.held = 0;
    tick();
    md(0xa15100, 1);
    check(md(0) == 0xf1ed && md(2) == 0xbead, "vector ROM");
    md(0x70, 0x1234);
    md(0x72, 0x5678);
    check(md(0x70) == 0x1234 && md(0x72) == 0x5678, "H interrupt vector");
    put32(rom, 0x278, 0xdeadbeef);
    put32(rom, 0x300278, 0x13572468);
    md(0xa15104, 3);
    check(md(0x880278) == 0xdead && md(0x90027a) == 0x2468, "cartridge bank");
    check(!d.fault, "fault after cartridge test");
    std::printf("PASS adapter in %u clocks, %u framebuffer reads\n", clocks, scan_reads);
}
