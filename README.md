# autokol

A KoLmafia script that plays an ascension's days and the days after the King. It runs autoscend's day one turn at a time,
with its own work between turns: the start of a new account (the lives autoscend won't begin by itself), item getting
(buy, craft, farm or pull, through one planner), gear upgrades, HP farming, side quests and the Nemesis quest, and,
after the King, Meat farming. autoscend is imported, not changed.

It is also the shared library for grimwiz's other auto scripts (autosea, autohobo, autoslime, autodread): they import
its functions from `scripts/autokol/` instead of keeping their own copies.

**Status:** in development, played daily on two accounts.

## Install

In KoLmafia's command line:

```
git checkout https://github.com/grimwiz/autokol.git
```

Update later with `git update`. It needs [autoscend](https://github.com/loathers/autoscend). VeracityMeatFarm is
optional (Meat farming after the King).

## Use

```
autokol          play today's turns
autokol 50       at most 50 turns
```

The files in `scripts/autokol/` are parts and libraries; don't run them directly. The Python files at the top level
generate the tables in `data/autokol/` from KoLmafia's data and the KoL wiki.
