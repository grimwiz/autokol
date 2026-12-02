#!/usr/bin/env python3
"""List the boss attacks autoscend fights with but never buys, for autokol's guild skills.

autoscend's default combat (auto_combat_default_stage5.ash) picks each class's attacks: attackMinor for ordinary fights,
attackMajor for the bosses (the war bosses, Groar, the sea and Sorceress bosses). Its skill shopping (auto_buySkills in
paths/auto_path_util.ash) buys a fixed few, and not always the attacks: a Seal Clubber gets Lunge Smack but never
Lunging Thrust-Smack, so without it the bosses get a plain weapon attack. On 2026-12-02 autogrim, a level 15 Seal
Clubber, lost to The Big Wisniewski four times that way, Lunge Smack included (user: "do #1": autokol buys the class
combat skills autoscend's combat uses but never buys). Only the boss attacks: skills set as attackMajor and never as
attackMinor, so not every skill autoscend can use (user: "not all useable skills are necessary"; Northern Explosion,
both attacks against physically resistant monsters only, is left out). Skills of other paths and classes are filtered
out in ASH by class, level and training cost (autokol_pickGuildSkill). Commented-out lines (// or #) don't count. It writes one
lower-case skill name a line, for ASH's file_to_map into a boolean[string].

Usage: combat_skills.py <output file> <autoscend scripts dir>
"""
import re
import sys
from pathlib import Path

ATTACK = re.compile(r"attack(Major|Minor)\s*=\s*useSkill\(\s*\$skill\[((?:[^\]\\]|\\.)*)\]", re.I)
BOUGHT = re.compile(r"have_skill\(\s*\$skill\[((?:[^\]\\]|\\.)*)\]\s*\)", re.I)


def code_lines(path):
    return [re.sub(r"^\s*#.*", "", l.split("//")[0]) for l in
            path.read_text(encoding="utf-8", errors="replace").splitlines()]


def main():
    out, scripts = Path(sys.argv[1]), Path(sys.argv[2])
    major, minor = set(), set()
    for code in code_lines(scripts / "combat" / "auto_combat_default_stage5.ash"):
        for m in ATTACK.finditer(code):
            (major if m.group(1).lower() == "major" else minor).add(m.group(2).replace("\\", "").strip().lower())
    # the skills auto_buySkills buys: the ones its "!have_skill($skill[...])" checks name, inside that function
    bought, inside, depth = set(), False, 0
    for code in code_lines(scripts / "paths" / "auto_path_util.ash"):
        if not inside and re.match(r"\s*boolean\s+auto_buySkills\s*\(\s*\)", code):
            inside, depth = True, 0
        if inside:
            bought.update(m.group(1).replace("\\", "").strip().lower() for m in BOUGHT.finditer(code))
            depth += code.count("{") - code.count("}")
            if depth <= 0 and "}" in code:
                inside = False
    names = sorted(major - minor - bought - {""})
    out.write_text("".join(f"{n}\ttrue\n" for n in names))
    print(f"{len(names)} boss attacks written to {out} ({len(bought)} bought by auto_buySkills left out)")


if __name__ == "__main__":
    main()
