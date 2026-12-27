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
bash fes/tower/sim/rtl.sh "$work"
