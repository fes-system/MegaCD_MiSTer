#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run in a caller-owned scratch directory outside the port.
set -euo pipefail
if [[ $# != 2 ]]; then
    echo "usage: $0 MISTEROSS WORK" >&2
    exit 2
fi
misteross=$(realpath -e "$1")
work=$(realpath -e "$2")
cd "$(dirname "$0")/../../.."
test -f "$work/OWNER"
python3 -B "$misteross/scripts/port_licenses.py" check --tree "$PWD"
python3 -B "$misteross/boards/de25nano/mister_shell/build.py" check --port "$PWD" --core-id mister.megacd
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
verilator --cc --exe --build -j 2 -Wall --top tower_adapter --Mdir "$work" \
    fes/sh2/fes_*.sv fes/tower/tower_*.sv "$PWD/fes/tower/sim/adapter.cpp"
"$work/Vtower_adapter"
