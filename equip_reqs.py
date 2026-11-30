#!/usr/bin/env python3
"""Write each piece of equipment's base-stat requirement, for autokol's upgrade lifespan, from KoLmafia's equipment.txt and
items.txt. ASH has no function for it.

Lines are "<n><TAB><item id>|<Mus, Mys or Mox>|<base stat>" for ASH's file_to_map into a string[int]; gear with no
requirement (or 0) is left out.

Usage: equip_reqs.py <KoLmafia data dir> <output file>
"""
import html
import sys
from pathlib import Path


def main():
    data, out = Path(sys.argv[1]), Path(sys.argv[2])
    ids = {}
    for line in (data / "items.txt").read_text(encoding="utf-8", errors="replace").splitlines():
        p = line.split("\t")
        if len(p) > 1 and p[0].isdigit():
            ids.setdefault(html.unescape(p[1]).lower(), int(p[0]))
    lines = []
    for line in (data / "equipment.txt").read_text(encoding="utf-8", errors="replace").splitlines():
        p = line.split("\t")
        if line.startswith("#") or len(p) < 3:
            continue
        req = p[2].split(":")
        name = html.unescape(p[0]).lower()
        if len(req) != 2 or name not in ids or int(req[1].strip() or 0) <= 0:
            continue
        lines.append(f"{len(lines)}\t{ids[name]}|{req[0].strip()}|{int(req[1].strip())}\n")
    out.write_text("".join(lines))
    print(f"{len(lines)} equipment requirements written to {out}")


if __name__ == "__main__":
    main()
