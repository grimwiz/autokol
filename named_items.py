#!/usr/bin/env python3
"""List every item the autoscend fork's scripts name, and how many of it they look for, for autokol's selling.

autokol sells what isn't useful, and an item is useful when a script uses it (the same test as for skills). This scans
the .ash files for $item[...] and $items[...], and for counts compared against item_amount() or available_amount() of a
single item ("item_amount($item[Star]) >= 8", "item_amount($item[hot wing]) < 4"): the largest such count is what a
quest or other use needs at once (user, 2026-11-23: "check all quests, not just the ones in autokol"). It writes
autokol_named_items.txt: one "item id<TAB>count" line per item, the count at least 3 (the usual keep for a useful item),
for ASH's file_to_map into an int[int].

autoscend's scripts for other challenge paths (autoscend/paths/<path>.ash, all but auto_path_util.ash) are skipped:
autokol plays Standard and unrestricted runs, and an item only such a path names has no purpose here (user,
2026-12-02: items whose only purpose is to be sold aren't kept while Meat is under 100k; the solid gold bowling ball
was kept because kingdom_of_exploathing.ash names it).

Usage: named_items.py <output file> <KoLmafia items.txt> <scripts dir> [more scripts dirs...]
  as run on 2026-12-02: <fork RELEASE/scripts> <autokol scripts> and the git checkouts of autosea, autoslime, autohobo,
  autodread and nemesis (KoLmafia/git/grimwiz-<name>), so what those scripts use (sand dollars for autosea's maps) is
  named too; third-party scripts (ocd-cleanup, philter) are not scanned.
"""
import html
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


# A count compared with one item's amount, either way round, as the count that has to be held for the test to pass.
AMOUNT = r"(?:item_amount|available_amount)\(\s*\$item\[((?:[^\]\\]|\\.)*)\]\s*\)"
LEFT = re.compile(AMOUNT + r"\s*(<=|>=|<|>|==)\s*(\d+)")
RIGHT = re.compile(r"(\d+)\s*(<=|>=|<|>|==)\s*" + AMOUNT)


def held(op, n, item_on_left):
    """How many must be held for "amount op n" (or "n op amount") to be about having enough."""
    if not item_on_left:
        op = {"<": ">", ">": "<", "<=": ">=", ">=": "<=", "==": "=="}[op]
    return {">=": n, ">": n + 1, "<": n, "<=": n + 1, "==": n}[op]


def main():
    out, items_txt, dirs = Path(sys.argv[1]), Path(sys.argv[2]), [Path(d) for d in sys.argv[3:]]
    by_name = {}
    for line in items_txt.read_text(encoding="utf-8", errors="replace").splitlines():
        p = line.split("\t")
        if len(p) > 1 and p[0].isdigit():
            by_name.setdefault(html.unescape(p[1]).lower(), int(p[0]))
    names = set()
    counts = {}
    for scripts in dirs:
        for f in scripts.rglob("*.ash"):
            if f.parent.name == "paths" and f.parent.parent.name == "autoscend" and f.name != "auto_path_util.ash":
                continue    # another challenge path's own script: autokol plays Standard and unrestricted runs
            text = f.read_text(encoding="utf-8", errors="replace")
            for m in re.finditer(r"\$items?\[((?:[^\]\\]|\\.)*)\]", text):
                names.update(split_unescaped_commas(m.group(1)))
            for m in LEFT.finditer(text):
                n = held(m.group(2), int(m.group(3)), True)
                counts[m.group(1)] = max(counts.get(m.group(1), 0), n)
            for m in RIGHT.finditer(text):
                n = held(m.group(2), int(m.group(1)), False)
                counts[m.group(3)] = max(counts.get(m.group(3), 0), n)

    def item_id(n):
        key = html.unescape(n.replace("\\", "")).lower()
        if key.startswith("[") and key.endswith("]") and key[1:-1].isdigit():
            return int(key[1:-1])
        if key.isdigit():
            return int(key)
        return by_name.get(key)

    keep, unknown = {}, []
    for n in names:
        i = item_id(n)
        if i is not None:
            keep[i] = 3
        elif html.unescape(n).lower() != "none":
            unknown.append(n)
    for n, c in counts.items():
        i = item_id(n)
        if i is not None:
            keep[i] = max(keep.get(i, 3), c)
    out.write_text("".join(f"{i}\t{c}\n" for i, c in sorted(keep.items())))
    more = sum(1 for c in keep.values() if c > 3)
    print(f"{len(keep)} named items written to {out}, {more} of them kept above 3; "
          f"{len(unknown)} names not matched exactly (mafia's fuzzy names)")


if __name__ == "__main__":
    main()
