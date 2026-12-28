#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# The port CI job has already checked the FES licence record and DE25 shell.
set -euo pipefail
work=$(realpath -e "${1:?expected a scratch directory}")
test -f "$work/OWNER"
cd "$(dirname "$0")/../../.."
python3 -B fes/tower/sim/sources.py
bench() {
    local top=$1
    shift
    iverilog -g2012 -s "$top" -o "$work/$top" "$@"
    vvp "$work/$top"
}
bench cpu_tb fes/sh2/fes_sh2.sv fes/sh2/sim/cpu_tb.sv
bench cache_tb fes/sh2/fes_sh2_cache.sv fes/sh2/sim/cache_tb.sv
bench engines_tb fes/sh2/fes_sh2_{div,dma}.sv fes/sh2/sim/engines_tb.sv
bench io_tb fes/sh2/fes_sh2_{timers,intc,sci,break}.sv fes/sh2/sim/io_tb.sv
bench registers_tb fes/tower/tower_{pwm,mix,registers}.sv fes/tower/sim/registers_tb.sv
bench arbiter_tb fes/tower/tower_bus.sv fes/tower/sim/arbiter_tb.sv
bench scanout_tb fes/tower/tower_{buffers,video}.sv fes/tower/sim/scanout_tb.sv
bench fm_channels_tb -DSIMULATION rtl/GEN/jt12/jt12_{reg,sh_rst,kon,mod,csr,sumch}.v fes/fm_channels_tb.sv
verilator --cc --exe --build -j 2 -Wall --top tower_adapter --Mdir "$work" \
    fes/sh2/fes_*.sv fes/tower/tower_*.sv "$PWD/fes/tower/sim/adapter.cpp"
"$work/Vtower_adapter"
