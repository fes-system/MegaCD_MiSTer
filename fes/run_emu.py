#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Test Mega-CD audio and backup transfers at the emu boundary."""
import argparse
import os
from pathlib import Path
import re
import subprocess


def icarus_top(text):
    # Icarus cannot parse two unrelated unpacked array assignments. Expand
    # their existing constants in index order for simulation only.
    lut = re.search(r"wire \[7:0\] color_lut\[16\] = '\{([^}]+)\};", text)
    if not lut:
        raise ValueError("unexpected palette definition")
    colors = [value.strip() for value in lut[1].split(",")]
    if len(colors) != 16 or not all(re.fullmatch(r"8'd\d+", v) for v in colors):
        raise ValueError("unexpected palette entries")
    palette = "\n".join(f"assign color_lut[{i}] = {v};" for i, v in enumerate(colors))
    text = text.replace(lut[0], "wire [7:0] color_lut[16];\n" + palette)
    banks = "BANK_REG <= '{0,1,2,3,4,5,6,7};"
    if text.count(banks) != 1:
        raise ValueError("unexpected bank initialization")
    return text.replace(banks, "for (integer i=0;i<8;i=i+1) BANK_REG[i] <= i;")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--misteross", type=Path, help="check the DE25 shell and use its port list")
    parser.add_argument("work", type=Path, help="existing test output directory")
    args = parser.parse_args()
    src = Path(__file__).resolve().parent
    shell = src.parent
    if args.misteross:
        shell = args.misteross.resolve() / "boards/de25nano/mister_shell"
        if ".CLK_AUDIO(1'b0)" not in (shell / "fes_de25_mister_shell.v").read_text():
            raise ValueError("recheck the shell audio clock contract")
    top = icarus_top((src.parent / "MegaCD.sv").read_text())
    # The version string does not affect the mixer.
    top = top.replace('`include "build_id.v"', '`define BUILD_DATE "000000"')
    (args.work / "emu.sv").write_text(top)
    ivl = os.getenv("IVL")
    # Each bench drives its missing submodules' outputs at the emu pins.
    for bench in ("audio_tb", "backup_tb"):
        image = bench + ".vvp"
        subprocess.run(["iverilog", *(["-B", ivl] if ivl else []), "-g2012", "-i",
                        "-I", shell, "-s", bench, "-o", image, "emu.sv",
                        src / "tower/tower_mix.sv", src / (bench + ".sv")],
                       cwd=args.work, check=True)
        subprocess.run(["vvp", *(["-M", ivl] if ivl else []), image],
                       cwd=args.work, check=True, timeout=15)


if __name__ == "__main__":
    main()
