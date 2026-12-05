#!/usr/bin/env python3
"""List every item the autoscend fork's scripts name, and how many of it they look for, for autokol's selling.

autokol sells what isn't useful, and an item is useful when a script uses it (the same test as for skills). This scans
the .ash files for $item[...] and $items[...], and for counts compared against item_amount() or available_amount() of a
single item ("item_amount($item[Star]) >= 8", "item_amount($item[hot wing]) < 4"): the largest such count is what a
quest or other use needs at once (user, 2026-11-23: "check all quests, not just the ones in autokol"). It writes
autokol_named_items.txt: one "item id<TAB>count" line per item, the count at least 3 (the usual keep for a useful item),
for ASH's file_to_map into an int[int].

Beyond a single item's amount it also reads (user, 2026-12-05: "The list of items that need higher keep numbers must
contain ALL things that need to be kept more than 3", after grimwiz listed every tomb ratchet over 3 while autoscend's
pyramid wanted wheels + ratchets >= 10):
  - sums and other expressions: every item whose amount is in the operand of a count comparison gets that count
    ("item_amount($item[crumbling wooden wheel]) + item_amount($item[tomb ratchet]) >= 10" keeps 10 of each)
  - totals kept in a variable in the same function ("int total = item_amount(...); total = total + item_amount(...);
    if((total >= 10) ...)", autoscend's L11_unlockPyramid)
  - counts passed with an item to calls that need that many held: use, create, retrieve_item, auto_buyUpTo, eat,
    drink, chew and autoscend's autoEat/autoDrink/autoChew (count first), pullXWhenHaveY and buyableMaintain (item
    first)

Usage: named_items.py <output file> <KoLmafia items.txt> <scripts dir> [more scripts dirs...]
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


ANY_AMOUNT = re.compile(r"(?:item_amount|available_amount|storage_amount|closet_amount|equipped_amount)\(\s*\$item\[((?:[^\]\\]|\\.)*)\]\s*\)")
COMPARE = re.compile(r"(<=|>=|(?<![<>=!])<(?![<=])|(?<![<>=-])>(?![>=])|==)")
NUMBER = re.compile(r"\s*(\d+)(?![\w.])")
COUNT_FIRST = re.compile(r"\b(use|create|retrieve_item|auto_buyUpTo|eat|eatsilent|drink|chew|autoEat|autoDrink|autoChew)\(\s*(\d+)\s*,\s*\$item\[((?:[^\]\\]|\\.)*)\]")
ITEM_FIRST = re.compile(r"\b(pullXWhenHaveY|buyableMaintain)\(\s*\$item\[((?:[^\]\\]|\\.)*)\]\s*,\s*(\d+)")
ASSIGN = re.compile(r"\b(\w+)\s*(?:\+=|(?<![=!<>])=(?!=))([^;]*);")


def operand(text, at, step):
    """The expression next to a comparison operator: from at, walking step (-1 left, +1 right) over balanced brackets
    until an unmatched bracket, &&, ||, a comma, ?, : or a statement end."""
    opens, closes = ("([", ")]") if step > 0 else (")]", "([")
    depth, i = 0, at
    while 0 <= i < len(text):
        c = text[i]
        if c in closes:
            if depth == 0:
                break
            depth -= 1
        elif c in opens:
            depth += 1
        elif depth == 0 and (c in ";{}?:," or text[i:i + 2] in ("&&", "||") or text[i - 1:i + 1] in ("&&", "||")
                             or (step < 0 and text[i - 6:i + 1] == "return ")):
            break
        i += step
    return text[i + 1:at + 1] if step < 0 else text[at:i]


def functions(text):
    """The file cut at top-level lines (a function's own variables stay in its piece)."""
    return re.split(r"\n(?=[A-Za-z])", text)


def expression_counts(text, counts):
    for piece in functions(text):
        totals = {}		# variable -> items whose amounts were added into it
        for m in ASSIGN.finditer(piece):
            found = [g for g in ANY_AMOUNT.findall(m.group(2))]
            found += [x for v in re.findall(r"\b\w+\b", m.group(2)) for x in totals.get(v, []) if v != m.group(1)]
            if found:
                totals.setdefault(m.group(1), [])
                totals[m.group(1)] += [x for x in found if x not in totals[m.group(1)]]
        for m in COMPARE.finditer(piece):
            op = m.group(1)
            right = NUMBER.match(piece, m.end())
            if right:
                side, n, item_on_left = operand(piece, m.start() - 1, -1), int(right.group(1)), True
            else:
                left = re.search(r"(\d+)\s*$", piece[max(0, m.start() - 12):m.start()])
                if not left:
                    continue
                side, n, item_on_left = operand(piece, m.end(), 1), int(left.group(1)), False
            items = ANY_AMOUNT.findall(side)
            items += [x for v in re.findall(r"\b\w+\b", side) for x in totals.get(v, [])]
            for it in items:
                counts[it] = max(counts.get(it, 0), held(op, n, item_on_left))
    for m in COUNT_FIRST.finditer(text):
        counts[m.group(3)] = max(counts.get(m.group(3), 0), int(m.group(2)))
    for m in ITEM_FIRST.finditer(text):
        counts[m.group(2)] = max(counts.get(m.group(2), 0), int(m.group(3)))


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
            text = f.read_text(encoding="utf-8", errors="replace")
            for m in re.finditer(r"\$items?\[((?:[^\]\\]|\\.)*)\]", text):
                names.update(split_unescaped_commas(m.group(1)))
            for m in LEFT.finditer(text):
                n = held(m.group(2), int(m.group(3)), True)
                counts[m.group(1)] = max(counts.get(m.group(1), 0), n)
            for m in RIGHT.finditer(text):
                n = held(m.group(2), int(m.group(1)), False)
                counts[m.group(3)] = max(counts.get(m.group(3), 0), n)
            expression_counts(text, counts)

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
