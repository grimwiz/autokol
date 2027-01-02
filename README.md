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

## A new account's first King

The first run is slow and poor. After its King and Nemesis, autokol earns the essentials, in this order:

1. **Meat gear**, the quickest to pay for itself first, and only if it earns its price back before step 5 is paid for.
   It wears it only where that doesn't let the monsters start hitting you. Meat potions come after gear, and only when
   they earn more than they cost.
2. **A mall store**, at 50,000 Meat.
3. **The sea's equipment**: 10,000 for a SCUBA tank if nothing you own breathes underwater, and about 21,000 for sand dollars.
4. **Gear that survives The Briniest Deepests**, the first pearl zone. autokol doesn't go to the sea until an outfit you own
   passes: no single hit there can kill you, and a fight takes less than 90% of your HP. It saves for what's missing.
5. **20,000 Meat** to start the sea with, then pearls (this needs [autosea](https://github.com/grimwiz/autosea)).
6. **Gear for all five pearl zones**, bought or made when it costs less than the turns and pearls it brings in three days,
   counting the HP and MP each fight takes: gear that kills in one cast can save more than gear that only survives. A pearl
   takes 60 won fights with under 6 resistance to the zone's element, and 10 with 18.
   Then diving and Meat gear for farming between pearls. Water pressure takes off your Meat and item bonuses, and "better
   diver" gear gives them back; pearls aren't affected.
7. **The wish list**: gear you would have worn during the run if you'd had the Meat. Each time you run autokol it buys what
   it can with everything over 20,000 Meat.

It says READY TO ASCEND once the wish list and stock are bought, you have a Gelatinous Cubeling (or it costs over 300,000
Meat), and you can pay for the next run's food. You start the ascension yourself. After that, the shop after each King
spends at most a tenth of your Meat, so it builds up.

An account that has already ascended and has a store skips all this. To do the same by hand, `set autokol_setup = done`.

## What it sells

autokol sells things by itself. What it does with your items:

**After each turn it sells what that turn dropped.** At most the copies that just dropped are sold, never quest items or
gifts, so the stock you already had is left alone (the exceptions are below). Of each item it keeps:

| Item | Kept |
|---|---|
| Listed in `data/autokol/autokol_keep.txt` | the number given there (-1 = all) |
| Gear no wanted recipe uses | as many as can be worn: 3 of an accessory, 2 of a one-handed weapon, else 1 |
| Named by autoscend or autokol | 3, or the most a script asks for |
| Food, drink and spleen items | at least 3 |
| Anything with a use, or an ingredient of something still wanted | 20 more than the number above, or than the most one recipe takes if that's higher |
| Anything else | 1 |

It also keeps what an open side quest needs.

**How it sells the rest:**

- Worth over 100 Meat in the mall and at least twice its autosell price: listed in your mall store at 95% of the cheapest
  price, or at your own price if you already list it. Without a store it stays in your inventory.
- Otherwise, or if that price is below the lowest the mall allows, it's autosold.
- Rat whiskers go to the Pretentious Artist once his quest is done.

If you have no mall store, autokol buys one (50,000 Meat) as soon as you're level 9, can use the mall and have the Meat.

**Sold even if you already had them:**

- Meat stacks and dense meat stacks: all of them, every turn.
- Items whose only purpose is to be sold (`data/autokol/autokol_sell_only.txt`): all of them, while your Meat on hand, in
  the closet and in Hagnk's totals under 100,000.
- Containers (`data/autokol/autokol_openables.txt`) are opened when their contents are worth more than they are, and the
  contents are sold like drops.
- **When short of Meat** (under 5,000 x the day of the run), and with pulls left over at bedtime: unblemished pearls, gold
  wedding rings, solid gold bowling balls, commemorative war steins and some boss trophies. It takes them from your
  inventory or pulls them from Hagnk's, and autosells them. Not in hardcore.

**To change what gets sold, set the number to keep.** Add a line to `data/autokol/autokol_keep.txt`: the item's name, a tab,
and how many to keep (-1 keeps all of them, so none are sold). An update that changes the file may overwrite your line.

Two things don't use that number:

- Meat stacks and dense meat stacks are always sold.
- The sales for when Meat is short have their own: `auto_pullForMeatKeep` is how many of each to keep (default 0).
  `auto_pearlMeatBelow` changes the 5,000, and `set auto_pearlForMeat = false` stops these sales.
