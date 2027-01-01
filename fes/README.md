# Mega-CD on FES DE25

The [upstream](https://github.com/MiSTer-devel/MegaCD_MiSTer) mirror is
`master`. The FES branch is `fes`. This is the CD expansion baseline for
[fes-system/fes#1289](https://github.com/fes-system/fes/issues/1289).
The [experimental 32X adapter](tower/README.md) stays disabled unless the
host supplies expansion firmware. A CD launch needs a host drive service,
a user-supplied regional CD BIOS and matching disc media. An experimental
cartridge launch takes a raw `.32x` image and the three 32X boot ROMs.
No firmware or game is included.

## Port changes

- The shell gets native pixels, sync, audio and aspect. CPU HDMI handles
  scaling. The port omits the upstream video mixer and unused DDRAM cache.
  With the border off, the line counter advances before the last 7 pixels
  in H32 or 14 in H40. Updating vertical blanking between active rows
  keeps the first and last captured lines at the full display width.
- One retunable PLL uses the board reference for RAM, system and DQ
  capture clocks. The profiles cover NTSC and PAL. The SDRAM controller
  uses CAS 3, explicit precharge and refresh, the shell's input registers
  and rotating grants for the three clients. At BIOS byte 0x1f0 the
  loader samples the Region option or the header country. A PAL transition
  drains the current word and puts SDRAM into self-refresh. FileIO waits
  for the PLL handshake, stable lock and the SDRAM exit interval. A menu change takes effect at next launch.
  The port constraints identify only the first flip-flop of each of the
  three two-stage synchronizers in `fes/region.sv`.
- The VHDL memory wrappers infer synchronous RAM. Two byte banks give
  the CPU and the CD or backup engine their 8-bit and 16-bit ports.
  The source lists order direct entity instantiations before use. Explicit
  widths, reset values and declarations remove Quartus Pro ambiguities.
- The CDD bridge accepts a reply once after its three words. FileIO
  backpressure spaces successive CD data and audio writes so the receiving
  edge detectors see each word. The existing CD file indices and drive
  commands remain unchanged. The optional adapter uses index 6.
- The runtime mounts internal backup RAM (8 KiB) through file index 5.
  Bit 17 requests a snapshot on Stop. The optional RAM cartridge and
  menu-triggered backup transfers are disabled so that only the session
  owner can request a save.
- FES names a pad's buttons by place: A is the bottom one, B the right, X the
  left and Y the top. The `jn` line puts A, B and C on X, A and B, from left
  to right as on a real Mega Drive pad, and X, Y and Z on L, Y and R.

## Simulation

Set `WORK` to an owned scratch directory and `MISTEROSS` to
`sources/misteross` in the FES checkout. Run from this fork.

```sh
ghdl -a --std=93 --workdir="$WORK" rtl/MCD/CDC.vhd fes/cdc_tb.vhd
ghdl -r --std=93 --workdir="$WORK" cdc_tb --assert-level=error --ieee-asserts=disable
ghdl -a --std=93 --workdir="$WORK" rtl/bram.vhd fes/ram_tb.vhd
ghdl -r --std=93 --workdir="$WORK" ram_tb --assert-level=error
iverilog -g2012 -s cd_tb -o "$WORK/cd" rtl/hps_ext.v fes/cd_write.sv fes/cd_tb.sv
vvp "$WORK/cd"
iverilog -g2012 -s region_tb -o "$WORK/region" fes/region.sv fes/region_tb.sv
vvp "$WORK/region"
python3 fes/run_emu.py --misteross "$MISTEROSS" "$WORK"
iverilog -g2012 -DSIMULATION -s fm_channels_tb -o "$WORK/fm" \
  rtl/GEN/jt12/jt12_{reg,sh_rst,kon,mod,csr,sumch}.v fes/fm_channels_tb.sv
vvp "$WORK/fm"
(
    SRC=$PWD
    cd "$WORK" || exit 1
    set -e
    flags="--std=93 -frelaxed -fsynopsys -fexplicit"
    ghdl -a $flags "$SRC/rtl/bram.vhd" "$SRC/rtl/GEN/vdp_common.vhd" \
        "$SRC/rtl/GEN/vdp.vhd" "$SRC/fes/video_tb.vhd"
    ghdl -e $flags video_tb
    for wide in true false
    do
        for mode in "" "-geuropean=true" "-geuropean=true -gtall=true"
        do
            ghdl -r $flags video_tb -gwide="$wide" $mode --assert-level=error --ieee-asserts=disable
        done
    done
)
shell="$MISTEROSS/boards/de25nano/mister_shell/sys"
for period in 9312 9398
do
    verilator --binary --timing -Wno-fatal --top-module sdram_tb -GPERIOD="$period" \
        --Mdir "$WORK" fes/sdram_tb.sv rtl/sdram.sv "$shell/altddio_out.v" \
        "$shell/fes_sdram_capture.v" "$MISTEROSS/cores/fes-common/sim/sdram/fes_sdram_chip.v"
    "$WORK/Vsdram_tb"
done
```

The CD decoder bench checks every RAM pulse across three sectors. It
expects 1,026 words per enabled sector, no writes with WRRQ clear and no
repeated write while either the decoder or its clock enables stall. The
decoder registers the current step alongside its payload so RAM sees a
one-clock write even when the data registers hold.

The video bench programs the VDP through its control port and checks
every row and the complete frame period in both widths at 224 lines
(NTSC and PAL) and 240 lines (PAL).

The FM bench compares all 25 bits of each JT12 channel with independent
storage through register writes, stalls, idle rotations and reset. The
six enabled shifts preserve the six voices. A control with only four
stages returned channel 0 data in slot 5 at check 8.

The backup bench mounts all 16 sectors of the 8 KiB internal RAM. It
interrupts a save before each possible acknowledgement and retries from
sector zero. Other benches cover the RAM ports, wire protocol, audio outputs and
SDRAM model. The mixer test drives samples from the Genesis, PCM and
CDDA paths into the top with CLK_AUDIO tied low as on DE25. It checks
signed stereo at the emu pins with filtering and both gain settings.
Hardware acceptance also needs a signed-off build, a live drive and
gameplay including audio and a backup RAM round trip.
