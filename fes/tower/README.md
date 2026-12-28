# Experimental 32X expansion for Mega-CD

This is one Mega Drive with two accessories. The 68000, Z80 and VDP
use GEN's existing arbitration. The CD expansion still owns its sub-CPU,
drive and 8 KiB backup RAM. The optional adapter adds two SH-2s, a shared
bus, display and PWM. Without expansion firmware the normal CD session
uses its original media protocol, pixel enable and signed stereo samples.

## Origin of the sources

The RTL in this directory and [../sh2](../sh2) is FES code released
under GPL-3.0-or-later. The base console, CD and their dependencies retain
the terms in [the port record](../licenses.json). No S32X source, game,
firmware image or extracted ROM data is needed to build or test the port.

An earlier private feasibility experiment used files from
[S32X at 28ab9a4](https://github.com/MiSTer-devel/S32X_MiSTer/tree/28ab9a4b5e6807d339f5996fe9acc069a0879989).
The author had seen some of that RTL before starting this implementation.
This was not a personnel-separated clean room. The new processor and
adapter use the published programming and hardware interfaces. The
framebuffer backend, reset synchronizer and signed audio combiner reuse
the FES work from the private experiment. No licence was assigned to
any of the uncertain inputs.

The following table accounts for all 22 files excluded from that experiment.

| Excluded paths under rtl/ | Implementation here |
| --- | --- |
| SH/core/{SH_core,SH_pkg,SH_regfile}.sv | Single-issue execution, register state, exceptions and operands in fes_sh2.sv |
| SH/SH7604/{SH7604,SH7604_pkg,MULT}.sv | fes_sh7604, local register decoding and integer multiply/accumulate in fes_sh2 |
| SH/SH7604/{BSC,FRT,WDT,MSBY}.sv | Bus control registers, clock enables, interval counters and standby controls in fes_sh2_timers and fes_sh7604 |
| SH/SH7604/{CACHE,DIVU,DMAC,INTC,SCI,UBC}.sv | fes_sh2_cache, fes_sh2_div, fes_sh2_dma, fes_sh2_intc, fes_sh2_sci and fes_sh2_break |
| 32X/{32X,32X_PKG,IF,VDP}.sv | tower_adapter, window decoding, arbitration, registers, ROM, storage, reset, video and sound in this directory |
| GEN/{vdp,vdp_pkg}.sv | The existing Mega-CD VHDL VDP and vdp_common, with a colour-source signal sampled alongside RGB |

[The inventory](sim/excluded.sha256) lists the excluded paths and
SHA-256 digests with text line endings normalized to LF.
[The source test](sim/sources.py) rejects those names or exact contents
in the FES licence manifest and checks the new files' explicit headers.
It supplements the FES scanner. A hash comparison cannot establish
independent authorship or resolve the terms of a third-party work.

Hardware references used for the implementation and tests include the
[SH-1/SH-2 programming manual, third edition](https://bitsavers.trailing-edge.com/components/hitachi/superH/1995_SH1_SH2_Programming_Manual_3rd_Edition.pdf),
the [SH7604 hardware manual](https://antime.kapsi.fi/sega/files/sh7604.pdf)
and the [32X hardware manual](https://consolemods.org/wiki/images/e/e9/32X_Hardware_Manual_1994_Sega_text.pdf).

## Loading and ownership

The format-6 port declares an optional `sega32x` firmware slot.
With a matching FES host and runtime, set `firmware.mister.sega32x`
to a directory containing your own `32x_m_bios.bin` (2 KiB) and
`32x_s_bios.bin` (1 KiB). This selects the adapter for BIN/CUE and
CHD disc launches. Omit that setting for ordinary Mega-CD operation.
The CD BIOS and save binding stay the same. No firmware is included.

For a cartridge, set `firmware.mister.sega32xcart` to a directory
containing those two files and your own `32x_g_bios.bin` (256 bytes).
This setting only applies to `.32x`. Both settings may name the same
directory. A cartridge launch needs no disc, CD BIOS or drive service.
Use a raw, big-endian image with a `SEGA 32X` header and an even size
from 1 KiB to 4 MiB. The mapping is linear. This path has no cartridge
save support. Stop the session before changing media.

Load the CD BIOS or cartridge first. Keep RUN clear throughout the load.
An optional file at FileIO index 6 then supplies the following bytes in
ROM order. The first file word carries byte 0 in its low lane, as in the
existing ROM transfer. Each write advances the byte offset by two.

| Offset | Bytes | Contents |
| --- | ---: | --- |
| 0 | 2048 | Primary SH-2 boot ROM |
| 2048 | 1024 | Secondary SH-2 boot ROM |
| 3072 | 256 | 68000 vector ROM, cartridge sessions only |

A complete CD upload takes 3072 bytes. A cartridge session uses the
existing ROM download with index bit 6 set and takes 3328 bytes at file
6. In automatic region mode, numeric cartridge masks prefer US NTSC,
then Japanese NTSC. The letters J, U and E keep their usual meaning.
An explicit menu choice takes precedence. A running, short, oversized or
nonsequential transfer leaves the
adapter disabled and lights the user indicator. Beginning a new console
ROM download clears the previous expansion. This check covers framing,
not firmware identity. Use your own matching firmware.

A successful upload exposes the MARS identifier at A130EC. ADEN and
RES in A15100 release the two CPUs. FM selects who can draw. A grant
covers a whole SH-2 operand, including both 16-bit cycles of a longword.
SDRAM channel 2 switches to the adapter after ROM upload. Work RAM is
at physical bytes 01100000–0113FFFF. Cartridge fetches address the
first 4 MiB. The two framebuffer banks share the shell's guarded HPS
DDRAM window at 30000000–3003FFFF. Each bank has two line buffers.
The controller fetches both banks for late page flips and makes each
row available independently. It also reads the next row of the displayed
bank in advance. A write accepted for that bank since the previous line
fence, including one accepted on the new fence, forces a fresh read
behind those writes. Traffic to the other bank can continue while the
display uses an unchanged prefetched row.

All new logic runs on clk_sys. The timers use a three-in-seven enable.
The video path uses an eight-cycle dot when the expansion is drawing.
The VHDL VDP reports whether the selected pixel is a backdrop, even
when two palette entries have the same RGB value. The adapter can
invert priority per pixel in packed, direct and run-length modes.
The mixer averages signed CD and PWM samples only while PWM is enabled.

## Reproduce without firmware

Use a scratch directory with an OWNER file outside this tree. Set
MISTEROSS to sources/misteross in the FES checkout. Run from the fork root.

~~~sh
bash fes/tower/sim/run.sh "$MISTEROSS" "$WORK"
~~~

The suite uses Python 3, Icarus Verilog and Verilator with a C++ compiler.
It checks the source manifest, instruction execution under stalls, cache,
division and DMA, timers, serial, watchpoints, IRQ routing, PWM, the DREQ
FIFO and the complete adapter. The C++ test supplies two small reset
programs, models both memory ports with variable waits and checks video
pixels against independently generated rows. It flips the display at 850
offsets in horizontal blanking in each of the three active modes. The
two banks use different descriptors, with one row wrapping through zero.

The arbiter bench walks the SH-2 address and data bits, varies byte enables
and stalls both halves of a longword while the other processors request
the bus. It checks banked console accesses, held acknowledge, video ownership
and ROM reservation. CI also runs the Mega Drive FM channel test. Its six
stages carry six different sets of channel settings. Shortening that shift
register by two or three stages mixes up channels.

The scanout bench draws a native 320×224 picture over a yellow console
backdrop. It pauses a DDRAM command for 958 clocks at row 149 and checks
every dot. Four more lines test a delayed read of the other bank, a
stalled write to it and two writes that invalidate a prefetched descriptor.
The delay reproduces the bad line from FES pin #1509 in simulation.
The physical test did not measure the duration of a DDRAM stall.
The fork runs these tests after the FES port check on every PR.
Run the existing
[Mega-CD regressions](../README.md#simulation) as well.

## Limits

This is a functional bus implementation. The execution engine does not
reproduce the instruction timing of the SH-2 pipeline. The physical
SH7604 bus pins are replaced by the FES memory clients. The tests cover
the expansion's use of the peripherals and do not certify every bus
mode, watchdog reset sequence or diagnostic feature. Firmware startup and synthetic
programs in simulation do not establish retail compatibility.
Hardware acceptance requires the exact
pinned package, real drive and input, direct video and audio checks, and
backup persistence with the kit's baseline restored.
