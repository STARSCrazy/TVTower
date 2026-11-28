#!/usr/bin/env python3
"""Turn the addresses of a TVTower crash/hang report into BlitzMax
functions and source lines (see README.md, "Absturz- und Hängeberichte").

Usage:
  python tools/aibench/symbolize.py <crash-or-hang .txt> [--exe <TVTower exe>] [--all]

The report lists "TVTower.exe+0x<offset>" for the crash site ("ip") and
return address candidates found on the stack ("ret?"). They are resolved
with addr2line against an exe built with -gdb (unstripped, DWARF). The exe
must be the one that wrote the report: its link stamp is compared with the
"link stamp" line of the report.

Without --exe the script looks for the exe run_series.ps1 kept for the
series: <series>/exe/<linkstamp>/*.exe (the report sits in <series>/dumps/).
A -gdb build keeps its DWARF info in <exe>.debug next to the exe (post.bmk);
addr2line finds it through the exe's debug link.

"ret?" entries are only candidates (stale values on the stack look the
same); entries whose preceding instruction is a call are marked as call
sites, the others are dropped unless --all is given.
"""

import argparse
import glob
import os
import re
import struct
import subprocess
import sys

ADDR2LINE = r"D:\Dev-Tools\BlitzMax\MinGW32x86\bin\addr2line.exe"
OBJDUMP = r"D:\Dev-Tools\BlitzMax\MinGW32x86\bin\objdump.exe"


def pe_info(path):
    """(link stamp, preferred image base, sections [(va, size, raw offset)])"""
    with open(path, "rb") as f:
        data = f.read(4096)
        pe = struct.unpack_from("<I", data, 0x3C)[0]
        stamp = struct.unpack_from("<I", data, pe + 8)[0]
        sections_count = struct.unpack_from("<H", data, pe + 6)[0]
        optional_size = struct.unpack_from("<H", data, pe + 20)[0]
        magic = struct.unpack_from("<H", data, pe + 24)[0]
        base = struct.unpack_from("<I", data, pe + 24 + 28)[0] if magic == 0x10B else struct.unpack_from("<Q", data, pe + 24 + 24)[0]
        sections = []
        offset = pe + 24 + optional_size
        for i in range(sections_count):
            vsize, va, raw_size, raw = struct.unpack_from("<IIII", data, offset + 8)
            sections.append((va, vsize, raw))
            offset += 40
    return stamp, base, sections


def read_code(path, sections, rva, length):
    for va, size, raw in sections:
        if va <= rva < va + size:
            with open(path, "rb") as f:
                f.seek(raw + rva - va)
                return f.read(length)
    return b""


def is_call_site(path, sections, rva):
    """does a call instruction end right before this return address?"""
    before = read_code(path, sections, rva - 7, 7)
    if len(before) < 7:
        return False
    if before[2] == 0xE8:  # call rel32
        return True
    if before[5] == 0xFF and (before[6] >> 3) & 7 == 2:  # call r/m32, 2 bytes
        return True
    if before[4] == 0xFF and (before[5] >> 3) & 7 == 2:  # call [reg+disp8]
        return True
    if before[1] == 0xFF and (before[2] >> 3) & 7 == 2:  # call [reg+disp32]
        return True
    if before[0] == 0xFF and (before[1] >> 3) & 7 == 2:  # call [disp32] / with SIB
        return True
    return False


def resolve(exe, addresses):
    if not addresses:
        return []
    out = subprocess.run([ADDR2LINE, "-f", "-i", "-p", "-e", exe] + [hex(a) for a in addresses],
                         capture_output=True, text=True, check=True).stdout
    # with -i one address may give several lines ("(inlined by)")
    results, current = [], []
    for line in out.splitlines():
        if line.startswith(" (inlined by)"):
            current.append(line.strip())
        else:
            if current:
                results.append(current)
            current = [line.strip()]
    if current:
        results.append(current)
    return results


def find_exe(report, stamp):
    series = os.path.dirname(os.path.dirname(os.path.abspath(report)))
    candidates = glob.glob(os.path.join(series, "exe", f"{stamp:08x}", "*.exe"))
    return candidates[0] if candidates else None


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("report")
    parser.add_argument("--exe")
    parser.add_argument("--all", action="store_true", help="also list stack values that are no call sites")
    args = parser.parse_args()

    text = open(args.report, encoding="utf-8", errors="replace").read()
    m = re.search(r"link stamp 0x([0-9A-Fa-f]+)", text)
    report_stamp = int(m.group(1), 16) if m else None

    exe = args.exe or (find_exe(args.report, report_stamp) if report_stamp is not None else None)
    if not exe:
        print("no matching exe found - pass --exe (an exe built with bmk -gdb)")
        return 1
    stamp, base, sections = pe_info(exe)
    if report_stamp is not None and stamp != report_stamp:
        print(f"WARNING: exe link stamp 0x{stamp:08X} != report 0x{report_stamp:08X} - lines will be wrong")
    print(f"exe: {exe} (link stamp 0x{stamp:08X})")

    for line in text.splitlines():
        hit = re.search(r"TVTower[\w.]*\.exe\+0x([0-9A-Fa-f]+)", line)
        if hit and line.startswith("exception "):
            hit = None  # the same address follows as "ip" in the stack list
        if line.startswith("stack ") or line.startswith("exception ") or line.startswith("stalled") or line.startswith("TVTower "):
            print(line)
        if not hit:
            continue
        rva = int(hit.group(1), 16)
        kind = "ip" if (" ip " in line or line.startswith("exception ")) else "ret"
        if kind == "ret":
            if not is_call_site(exe, sections, rva) and not args.all:
                continue
            # the call instruction lies before the return address
            lookup = base + rva - 1
        else:
            lookup = base + rva
        names = resolve(exe, [lookup])
        label = "  at  " if kind == "ip" else "  from"
        for i, n in enumerate(names[0] if names else ["??"]):
            print(f"{label if i == 0 else '      '} +0x{rva:X}  {n}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
