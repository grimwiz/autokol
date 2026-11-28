#!/usr/bin/env python3
"""Write the non-combat rewards autokol's farm planner reads, from autokol_nc_map.json (nc_map.py's parse of KoLmafia's
ChoiceAdventures.java).

Each line is one option that gives an item, with the choices that lead to it:
  "<n><TAB><location>|<choice>|<option>|<item id>|<path>|<roots>"
for ASH's file_to_map into a string[int]. <path> is the earlier steps as "choice:option,choice:option" (empty for a
choice the zone gives directly), and <roots> is how many choices the zone gives directly, so the planner can split the
zone's non-combat rate between them.

KoLmafia's data doesn't say which option leads to which choice (it works that out as it goes), so the paths are below,
from autoscend's own handlers (spookyForestChoiceHandler in quests/level_02.ash, blackForestChoiceHandler in
quests/level_11.ash). A choice not listed is taken as one the zone gives directly.

Left out: options that spend or sell the item named (Tree's Last Stand sells bar skins and sells the sapling, the
LavaCo factory converts one item into another) and "skip" options that only keep an item. Left out of the rewards and
of the zone's count too: the Spooky Forest's choices 45-47, which give what 503-507 give and look like the forest's
old non-combats (Arboreal Respite, 502, leads to the new ones), and 26-29, the starter-item paths behind 506 option 1,
whose steps autoscend's handler doesn't spell out.

Some options name an item only in their text (KoLmafia's item field is the one it tracks, such as the wedding cake, not
the white rice). Those, checked by hand against the text, are in TEXT_REWARDS. Matching item names in the text
generally picks up costs too (the cobbler's options mention the blackberries they spend).

Usage: nc_rewards.py <autokol_nc_map.json> <KoLmafia items.txt> <output file>
"""
import html
import json
import re
import sys
from pathlib import Path

# child choice -> (parent choice, the parent's option that leads to it)
PATHS = {
    503: (502, 1), 505: (502, 2), 506: (502, 3), 504: (503, 3), 507: (506, 3),
    924: (923, 1), 925: (923, 2), 926: (923, 3), 927: (923, 4), 928: (924, 2), 1018: (924, 3), 1019: (1018, 1),
}
SPENDING_CHOICES = {504, 1091}
NOT_MODELLED = {26, 27, 28, 29, 45, 46, 47}
TEXT_REWARDS = {
    (73, 3): ["white rice"], (505, 1): ["spooky mushroom"], (505, 2): ["tree-holed coin"], (507, 1): ["spooky temple map"],
    (513, 1): ["ice-cold willer"], (514, 1): ["rat whisker", "smiling rat"], (515, 1): ["bottle of tequila"],
    (1436, 1): ["pool cue"],
}
SPENDING_TEXT = re.compile(r"^(skip|try for|buy|sell|trade)\b", re.I)


def path_to(choice):
    steps = []
    while choice in PATHS:
        parent, option = PATHS[choice]
        steps.insert(0, f"{parent}:{option}")
        choice = parent
    return ",".join(steps)


def main():
    nc_map, items_txt, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    ids = {}
    for line in items_txt.read_text(encoding="utf-8", errors="replace").splitlines():
        p = line.split("\t")
        if len(p) > 1 and p[0].isdigit():
            ids.setdefault(html.unescape(p[1]).lower(), int(p[0]))
    choices = json.loads(nc_map.read_text(encoding="utf-8"))
    roots = {}
    for c in choices:
        if c.get("loc") and c["id"] not in NOT_MODELLED:
            root = int(path_to(c["id"]).split(":")[0]) if c["id"] in PATHS else c["id"]
            roots.setdefault(c["loc"], set()).add(root)
    lines, unmatched = [], 0
    for c in choices:
        loc = c.get("loc")
        if not loc or c["id"] in SPENDING_CHOICES or c["id"] in NOT_MODELLED:
            continue
        for i, opt in enumerate(c["options"]):
            names = opt[1:] + TEXT_REWARDS.get((c["id"], i + 1), [])
            if not names or SPENDING_TEXT.match(opt[0]):
                continue
            for name in names:
                iid = ids.get(html.unescape(name).lower())
                if iid is None:
                    unmatched += 1
                    continue
                lines.append(f"{len(lines)}\t{loc}|{c['id']}|{i + 1}|{iid}|{path_to(c['id'])}|{len(roots[loc])}\n")
    out.write_text("".join(lines))
    print(f"{len(lines)} rewards written to {out}; {unmatched} item names not matched")


if __name__ == "__main__":
    main()
