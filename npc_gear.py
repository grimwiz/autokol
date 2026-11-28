#!/usr/bin/env python3
"""Write the equipment NPC stores sell, for autokol's upgrade check, from KoLmafia's npcstores.txt and items.txt.

Lines are "<n><TAB><item id>|<store name>|<shop id>" for ASH's file_to_map into a string[int]. The check buys gear from stores that
are open (npc_price > 0) and logs useful gear in stores that aren't, as a reason to do the quest that opens them.

Usage: npc_gear.py <KoLmafia data dir> <output file>
"""
import html
import sys
from pathlib import Path

SLOTS = ("hat", "shirt", "pants", "offhand", "container", "accessory", "weapon")


def main():
    data, out = Path(sys.argv[1]), Path(sys.argv[2])
    ids, kind = {}, {}
    for line in (data / "items.txt").read_text(encoding="utf-8", errors="replace").splitlines():
        p = line.split("\t")
        if len(p) > 4 and p[0].isdigit():
            name = html.unescape(p[1]).lower()
            ids.setdefault(name, int(p[0]))
            kind[name] = p[4].split(",")[0].strip()
    lines, seen = [], set()
    for line in (data / "npcstores.txt").read_text(encoding="utf-8", errors="replace").splitlines():
        if line.startswith("#"):
            continue
        p = line.split("\t")
        if len(p) < 4:
            continue
        name = html.unescape(p[2]).lower()
        if kind.get(name) not in SLOTS or (name, p[0]) in seen:
            continue
        seen.add((name, p[0]))
        lines.append(f"{len(lines)}\t{ids[name]}|{p[0]}|{p[1]}\n")
    out.write_text("".join(lines))
    print(f"{len(lines)} store gear entries written to {out}")


if __name__ == "__main__":
    main()
