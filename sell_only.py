#!/usr/bin/env python3
"""List the items whose only purpose is to be sold, from the KoL wiki, for autokol's selling.

autokol autosells every one held of these while all our Meat is under 100,000 (user, 2026-12-02: "Items whose only
purpose is to be sold should not have a store of them kept whilst meat is less than 100k"). Whether an item has a use
comes from the wiki (user: "Use the wiki to see if something has a use. Scripts are no use for that"). Candidates are
the items KoLmafia's data gives no use (items.txt use type none), not quest items or gifts, that autosell for Meat and
that no recipe or trade takes (autokol_useful_items.txt). Each one's wiki page then decides:
  - a Uses section (the dusty bones go into the misshapen animal skeleton): a use
  - in Category:Currency (sand dollars, spent at Big Brother's): a use
  - notes that describe a use ("Adventuring in the Elementary School with a hallpass in your inventory..."): a use
  - no page found, or a blank one: counted as a use, so it's kept
  - otherwise only for selling (the solid gold bowling ball; the commemorative war stein, whose notes say "the only
    purpose of the item appears to be converting quarters into Meat")
The pages come from the wiki cache (KOL Helper/wiki_cache/<Title>.md, the page's markdown; user, 2026-12-02: "When
you fetch a page. Cache it to minimise load on the wiki"): an item whose page isn't cached yet is kept for now. It writes one
lower-case item name a line, for ASH's file_to_map into a boolean[string].

Usage: sell_only.py <output file> <KoLmafia items.txt> <autokol_useful_items.txt> <wiki cache dir>
"""
import html
import re
import sys
from pathlib import Path

USE_WORDS = re.compile(r"\b(use[ds]?|using|usable|consum\w*|currency|exchang\w*|trade[ds]?|trading|redeem\w*|turn(?:ed|s)?"
                       r" in|in your inventory|allows?|unlock\w*|access|opens?|needed|need|required|requires?|ingredient"
                       r"|combine[ds]?|craft\w*|makes?|equip\w*|wear\w*)\b", re.I)


def section(text, name):
    """The body of a "Name\\n-----" section, up to the next section."""
    m = re.search(r"\n" + re.escape(name) + r"\n-{3,}\n(.*?)(?=\n[A-Z][^\n]*\n-{3,}\n|\Z)", text, re.S)
    return m.group(1) if m else None


def verdict(page):
    if "There is currently no text in this page" in page or "Obtained From" not in page:
        return "no page cached yet"     # a blank or missing page says nothing about uses
    text = re.sub(r"\]\([^)]*\)", "]", page)
    if section(text, "Uses") is not None:
        return "use: Uses section"
    cats = text[text.find("Retrieved from"):] if "Retrieved from" in text else ""
    if re.search(r"\[Currency\]", cats):
        return "use: currency"
    notes = section(text, "Notes")
    if notes and USE_WORDS.search(notes):
        return "use: notes say " + USE_WORDS.search(notes).group(0)
    return "sell"


def candidates(items_txt, useful_txt):
    """id, wiki title: no use in KoLmafia's data, not a quest item or gift, autosells for Meat, no recipe or trade takes it."""
    useful = {l.split("\t")[0] for l in useful_txt.read_text().splitlines()}
    for l in items_txt.read_text(encoding="utf-8", errors="replace").splitlines():
        p = l.split("\t")
        if len(p) < 7 or not p[0].isdigit() or not p[6].isdigit():
            continue
        iid, name, use, flags, price = p[0], p[1], p[4], p[5].split(","), int(p[6])
        if use == "none" and "q" not in flags and "g" not in flags and price > 0 and iid not in useful:
            title = html.unescape(name)
            yield iid, (title[0].upper() + title[1:]).replace(" ", "_")


def main():
    out, items_txt, useful_txt, cache = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4])
    sell, kept, missing = [], [], []
    for iid, title in candidates(items_txt, useful_txt):
        name = html.unescape(title.replace("_", " "))
        page = cache / (title.replace("/", "%2F") + ".md")
        v = verdict(page.read_text(encoding="utf-8", errors="replace")) if page.exists() else "no page cached yet"
        if v == "no page cached yet":
            missing.append(title)
        (sell if v == "sell" else kept).append((name, v))
    out.write_text("".join(f"{n.lower()}\ttrue\n" for n, _ in sorted(sell)))
    (Path(__file__).parent / "sell_only_unfetched.txt").write_text("".join(t + "\n" for t in sorted(missing)))
    print(f"{len(sell)} sell-only items written to {out}; {len(kept) - len(missing)} have a use; "
          f"{len(missing)} pages not cached yet (kept meanwhile; listed in sell_only_unfetched.txt)")

if __name__ == "__main__":
    main()
