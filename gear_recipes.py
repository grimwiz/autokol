#!/usr/bin/env python3
"""Write the crafting recipes autokol's upgrade check plans with, from KoLmafia's concoctions.txt.

KoLmafia hides some recipes from scripts (get_ingredients returns nothing for smithing without a hammer), so the check
reads its own table: every meatpasting, smithing, multi-use, single-use, cooking and mixing recipe, by item id.
Equipment and non-equipment alike, so the parts of a part can be planned too, however many steps down (user, 2026-11-26:
"planners need to be iterative": the Sandcastle is 20 bricks of sand, multi-used from 5 handfuls each, and turtlemail
gear is multi-used from turtlemail bits). The check uses a method only when we can: a hammer for smithing, an oven for
cooking, a cocktail kit for mixing (recipeMethodOk).

Output lines are "<n><TAB><output id>|<method>|<part id>:<qty>,<part id>:<qty>...[|MANUAL]" for ASH's file_to_map
into a string[int]. MANUAL marks a recipe KoLmafia's create() won't make (it "currently ignores MANUAL recipes
entirely"), such as the Clothing of Loathing, so the check smiths it on the crafting page itself.

Usage: gear_recipes.py <KoLmafia data dir (items.txt, concoctions.txt)> <output file>
"""
import html
import re
import sys
from pathlib import Path

# The use-a-material-and-pick methods (user, 2026-12-20: "fix the missing recipes, all this class of item"): grubby wool,
# a burning newspaper, a glob of melted wax, a metal meteoroid, inflammable leaves. KoLmafia's create() makes them (its
# GrubbyWoolRequest and the rest), but get_ingredients names no parts, so without these lines the planner saw nothing.
METHODS = {"COMBINE", "SMITH", "WSMITH", "ASMITH", "MUSE", "SUSE", "COOK", "MIX",
           "WOOL", "NEWSPAPER", "WAX", "METEOROID", "BURNING_LEAVES"}

# Recipes that only work under an effect KoLmafia's data doesn't name, written as NEEDS:<effect>; the planner skips them
# unless it's active (autokol_smith.ash, loadRecipes). 100 interesting-looking twigs make a house of twigs and spit only
# in Form of...Bird! (wiki: Interesting-looking twig): on 2026-12-20 autogrim bought 100 for 46,800 Meat and the make
# failed. The bird form (a llama lama gong) is left out (user: "such a niche complexity we can live without it").
NEEDS = {"house of twigs and spit": "Form of...Bird!"}


def main():
    data, out = Path(sys.argv[1]), Path(sys.argv[2])
    ids = {}
    for line in (data / "items.txt").read_text(encoding="utf-8", errors="replace").splitlines():
        p = line.split("\t")
        if len(p) > 1 and p[0].isdigit():
            ids.setdefault(html.unescape(p[1]).lower(), int(p[0]))
    lines, skipped = [], 0
    for line in (data / "concoctions.txt").read_text(encoding="utf-8", errors="replace").splitlines():
        if line.startswith("#"):
            continue
        p = line.split("\t")
        if len(p) < 3:
            continue
        method = p[1].split(",")[0].strip()
        if method not in METHODS:
            continue
        out_id = ids.get(html.unescape(p[0]).lower())
        parts = []
        for x in p[2:]:
            m = re.match(r"(.*) \((\d+)\)$", x)
            name, qty = (m.group(1), int(m.group(2))) if m else (x, 1)
            pid = ids.get(html.unescape(name).lower())
            if pid is None:
                parts = None
                break
            parts.append(f"{pid}:{qty}")
        if out_id is None or not parts:
            skipped += 1
            continue
        manual = "|MANUAL" if "MANUAL" in [m.strip() for m in p[1].split(",")] else ""
        needs = NEEDS.get(html.unescape(p[0]).lower())
        manual += f"|NEEDS:{needs}" if needs else ""
        lines.append(f"{len(lines)}\t{out_id}|{method}|{','.join(parts)}{manual}\n")
    out.write_text("".join(lines))
    print(f"{len(lines)} recipes written to {out}; {skipped} skipped (names not matched)")


if __name__ == "__main__":
    main()
