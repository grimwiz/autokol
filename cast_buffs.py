#!/usr/bin/env python3
"""List the effects autoscend (and autokol) ask for, for autokol's guild skills.

autokol buys guild skills that help the ascension (autokol_buyGuildSkills), and a buff skill helps only if something
casts it (user, 2026-11-27: "skip buffs that autoscend doesnt cast", after grimwiz bought Ghostly Shell and Blessing of
She-Who-Was and nothing cast them). autoscend gets a buff by asking for its effect: buffMaintain($effect[...]), or
tryEffects / a buffMaintain loop over $effects[...]. Merely naming an effect isn't asking for it: auto_buff.ash's switch
("case $effect[Ghostly Shell]: useSkill = $skill[Ghostly Shell];") says how each effect is got, and lists such as the
facial expressions only check what's active. Commented-out calls (// or #) don't count. It writes one lower-case effect
name a line, for ASH's file_to_map into a boolean[string].

Usage: cast_buffs.py <output file> <scripts dir> [more scripts dirs...]
"""
import re
import sys
from pathlib import Path



def split_unescaped_commas(s):
    parts, cur, i = [], "", 0
    while i < len(s):
        if s[i] == "\\" and i + 1 < len(s):
            cur += s[i + 1]
            i += 2
            continue
        if s[i] == ",":
            parts.append(cur)
            cur = ""
        else:
            cur += s[i]
        i += 1
    parts.append(cur)
    return [p.strip() for p in parts if p.strip()]


CALL = re.compile(r"buffMaintain\s*\(\s*\$effect\[((?:[^\]\\]|\\.)*)\]", re.I)
LIST_CALL = re.compile(r"(?:tryEffects|buffMaintain)\s*\(\s*\$effects\[((?:[^\]\\]|\\.)*)\]", re.I)
LOOP = re.compile(r"foreach\s+\w+\s+in\s+\$effects\[((?:[^\]\\]|\\.)*)\]", re.I)


def main():
    out, dirs = Path(sys.argv[1]), [Path(d) for d in sys.argv[2:]]
    names = set()
    for scripts in dirs:
        for f in scripts.rglob("*.ash"):
            lines = [re.sub(r"^\s*#.*", "", l.split("//")[0]) for l in
                     f.read_text(encoding="utf-8", errors="replace").splitlines()]
            for i, code in enumerate(lines):
                for m in CALL.finditer(code):
                    names.add(m.group(1).replace("\\", "").strip().lower())
                for m in LIST_CALL.finditer(code):
                    names.update(n.lower() for n in split_unescaped_commas(m.group(1)))
                for m in LOOP.finditer(code):
                    if any(re.search(r"buffMaintain|tryEffects", l) for l in lines[i:i + 8]):
                        names.update(n.lower() for n in split_unescaped_commas(m.group(1)))
    names.discard("")
    out.write_text("".join(f"{n}\ttrue\n" for n in sorted(names)))
    print(f"{len(names)} effects written to {out}")


if __name__ == "__main__":
    main()
