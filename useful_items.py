#!/usr/bin/env python3
"""List every useful item, and how many of it one recipe takes, for autokol's selling.

autokol keeps useful things and sells only what has no use. The named-items list only knew the items a script names, so
sellDrops treated everything else as junk: before 2026-11-26 it sold 42 white, 24 red and 22 brown pixels (the Crackpot
Mystic makes potions, gear and food from them), 16 turtlemail bits, 16 loose teeth, 25 skeleton bones, seal figurines,
spore pods and handfuls of sand. User, 2026-11-26: "iterate to keep all craftable gear not just one step and only sell
craftable items when you have 100 spare"; "your instruction is to keep useful things. handfuls of sand are crafting gear
to make a sandcastle. keep seal items and spore pods and similar".

Useful is:
  - anything with a use in KoLmafia's items.txt: gear, food, drink, spleen items, potions, usables (the seal
    figurines), combat items (spore pods, throwing knives, sand), familiar hatchlings and the rest. Only "none" is no use.
  - quest items, and HP or MP restores
  - an ingredient of anything useful, to any depth: KoLmafia's recipes (concoctions.txt) and the trades in
    coinmasters.txt (the Crackpot Mystic's pixel rows and every other shop that takes items)
It writes one "item id<TAB>count" line per useful item, the count being the most one recipe for a useful product takes
(0 for an item no recipe takes), for ASH's file_to_map into an int[int]. sellDrops keeps that many plus 20 spare (user,
2026-11-27: "keeping 100 of many things is too much for a first ascension and will hold up meat, reduce the 100 to 20").

Beside it, autokol_item_uses.txt: "item id<TAB>kind<TAB>products" for each useful item, kind being u (a use of its own
besides wearing it: food, potion, usable, combat item, quest item, restore and the like), g (gear, no other use) or i
(only an ingredient), and products the useful items its recipes make, comma-separated. sellDrops walks it at sale time:
an ingredient whose products are all gear we already own makes nothing we want (user, 2026-11-27: "some things which,
for example make non-quest equipment that is already owned, are no longer useful").

Usage: useful_items.py <output file> <KoLmafia jar>
"""
import re
import sys
import zipfile
from pathlib import Path

COUNT = re.compile(r"\s*\((\d+)\)$")
ID = re.compile(r"^\[(\d+)\]")


# item uses (items.txt) that are a slot to wear the item in
GEAR = {"hat", "weapon", "offhand", "shirt", "pants", "accessory", "container", "familiar", "sixgun", "folder", "sticker",
        "card", "bootspur", "bootskin"}
# item uses that aren't a use: none, and the markers for what kind of crafting takes it or how many can be used at once
NOT_A_USE = {"none", "paste", "cook", "smith", "mix", "craft", "fancy", "multiple", "single"}


def rows(text):
    for line in text.splitlines():
        line = line.rstrip("\r")
        if line and not line.startswith("#"):
            yield line.split("\t")


def parse(entry):
    """'[123]name (4)' -> (id or None, lower-case name, count)."""
    entry = entry.strip()
    n = 1
    m = COUNT.search(entry)
    if m:
        n = int(m.group(1))
        entry = entry[: m.start()]
    i = None
    m = ID.match(entry)
    if m:
        i = int(m.group(1))
        entry = entry[m.end():]
    return i, entry.strip().lower(), n


def main():
    out, jar = Path(sys.argv[1]), sys.argv[2]
    with zipfile.ZipFile(jar) as z:
        data = {f: z.read(f"data/{f}.txt").decode("utf-8", errors="replace")
                for f in ("items", "concoctions", "coinmasters", "restores")}

    ids = {}            # lower-case name -> id (the first, for names several items share)
    useful = set()      # ids
    kind = {}           # id -> "u" (a use of its own), "g" (gear only) or "i" (ingredient only)
    for f in rows(data["items"]):
        if len(f) < 6 or not f[0].isdigit():
            continue
        i, name, uses, access = int(f[0]), f[1].lower(), f[4], f[5]
        ids.setdefault(name, i)
        uses = {u.strip() for u in uses.split(",")} - {""}
        if uses - {"none"} or "q" in access.split(","):
            useful.add(i)
        if uses - GEAR - NOT_A_USE or "q" in access.split(","):
            kind[i] = "u"
        elif uses & GEAR:
            kind[i] = "g"

    def item_id(i, name):
        return i if i is not None else ids.get(name)

    for r in rows(data["restores"]):
        i = item_id(*parse(r[0])[:2])
        if i is not None:
            useful.add(i)
            kind[i] = "u"

    recipes = []        # (product id, [(ingredient id, count)])
    for r in rows(data["concoctions"]):
        if len(r) < 3:
            continue
        p = item_id(*parse(r[0])[:2])
        ings = []
        for e in r[2:]:
            if not e.strip() or e.strip().isdigit():
                continue
            i, name, n = parse(e)
            i = item_id(i, name)
            if i is not None:
                ings.append((i, n))
        if p is not None and ings:
            recipes.append((p, ings))
    for r in rows(data["coinmasters"]):
        if len(r) < 4 or not r[1].startswith("ROW"):
            continue
        p = item_id(*parse(r[2])[:2])
        ings = [(item_id(i, name), n) for i, name, n in map(parse, r[3:]) if name]
        ings = [(i, n) for i, n in ings if i is not None]
        if p is not None and ings:
            recipes.append((p, ings))

    need = {i: 0 for i in useful}   # id -> most one recipe for a useful product takes
    changed = True
    while changed:      # to any depth: an ingredient of something useful is useful
        changed = False
        for p, ings in recipes:
            if p not in need:
                continue
            for i, n in ings:
                if i != p and n > need.get(i, -1):
                    need[i] = n
                    changed = True
    out.write_text("".join(f"{i}\t{n}\n" for i, n in sorted(need.items())))
    print(f"{len(need)} useful items written to {out}")

    products = {}       # ingredient id -> the useful items its recipes make
    for p, ings in recipes:
        if p not in need:
            continue
        for i, n in ings:
            if i != p:
                products.setdefault(i, set()).add(p)
    uses_out = out.with_name("autokol_item_uses.txt")
    uses_out.write_text("".join(f"{i}\t{kind.get(i, 'i')}\t{','.join(map(str, sorted(products.get(i, ()))))}\n"
                                for i in sorted(need)))
    print(f"{len(need)} item uses written to {uses_out}")


if __name__ == "__main__":
    main()
