# autokol consolidation report (2026-12-03)

The brief: find where a new function or special case was added when a generic one should own the concept, and where
a general tuning pointer became a specific rule. Generalise where that is safe; report the rest.

Every function in `autokol.ash`, `autokol_tasks.ash`, `autokol_upgrade.ash`, `autokol_choice.ash` and
`autokol_pre_adv.ash` was read and tagged by concept. T = autokol_tasks.ash, U = autokol_upgrade.ash, A = autokol.ash.
Line numbers are from commit 079e720; search by function name, since the merges below have moved them.

## 1. Done: merges that don't change behaviour

Five commits, each verified on the fork and vanilla sandboxes (4 scripts verify, keep tests 0 failed). Not run live.

| Commit | What | One owner now |
|---|---|---|
| 079e720 | Four ways to get an item (gear, dwelling, quest set, quest craft) | `autokol_planGet` / `autokol_doGet` / `autokol_get` |
| a30fdcd | Ten per-life records through three storage codes; dead code | `autokol_lifeMap` + `autokol_rec` / `autokol_setRec` |
| 2f2b22f | Gate bump at 3 sites, abort guard x6, skip log x3, effect sums x2, need-terms loop x2 | `autokol_bumpGate`, `autokol_firstAbort`, `autokol_skipTask`, `autokol_effectStat`, `autokol_needTerms` |
| 5784fae | Four farm-zone pickers | `autokol_bestZone(goal)` + `autokol_zoneScore` |
| a7513f8 | Farm target written in 4 places; skill rules copied from gear rules | `autokol_setFarmTarget`; skills call `autokol_budgetFor` / `autokol_valueHeld` |

One of these does change what is bought, and is a fix: since 079e720 gear that drops could be bought without asking
autoscend's maximizer whether it would be worn. a7513f8 applies `autokol_worthGetting` to it, as for recipe and store
gear.

Size: 8,589 lines at 079e720, 8,352 now (-237).

## 2. Why this won't reach 50% by merging

- The five files are 6,486 lines of code, 1,398 of comment and 468 blank.
- Safe merges found: about 450. About 240 are done; section 5 lists the rest.
- Merges that need a decision (section 3): about 900-1,000 lines.
- Copies of autoscend's own functions (section 4): about 400 lines, removable only with upstream hooks.

All of it together is roughly 1,800 lines, about 21%. Most of the code is single-purpose and has no second copy (the
turn parser, the attack model, the Wossname route, the still, the Valhalla step). Going further means deleting
features, which is a different question from consolidating them.

## 3. Decisions, largest first

Each entry: what exists, the general principle, what would change, and lines saved.

### D1. One prioritiser for permanent things (your "houses are just another thing") — ~240 lines
Seven planners each have their own trigger, value scale, budget and order:

| Thing | Value | Budget | Compared per Meat with the others? |
|---|---|---|---|
| Gear (`upgradePass`) | score over best owned | 25/50/75% of Meat by gain | yes |
| Guild skills | same scale; heal skills flat 250, buffs halved | same | only the single best skill, against gear |
| Dwelling (`planDwelling`) | none (ordered by HP a rest) | flat quarter of Meat | never; always goes before gear |
| Hammer, mall store (`buyPermanent`) | none | all Meat on hand | never |
| Cocktail kit, bartender (T) | none | price + 1,000 | never |
| Gear in Hagnk's (`autokol_gearPull`) | maximizer score under the zone statement | pull bar, keeps 5 pulls | never; a second gear prioritiser |
| Next run's shopping list | none | min(100k, list price) | never |

Principle: one candidate list (thing, gain in one scale, route from `autokol_planGet`, cost), one budget rule, one
best-per-Meat order.

Decisions needed:
- (a) A dwelling's gain in the gear scale, e.g. the rest turns it saves at a turn's value.
- (b) The dwelling then competes with gear instead of always going first.
- (c) Hammer and kit bought as a craft's tool only (`planTool` already plans them).
- (d) Whether "3 gear + 5 skills + 1 pull a check" becomes one count.
- (e) Which score decides a Hagnk's pull.
- (f) **The 50,000 store reserve.** `buyPermanent` keeps 50,000 Meat for our own mall store (your rule, 2026-11-19:
  the store's price is kept from the start so buffs don't delay it). No code buys the store ("isn't automated
  yet"), so on an account without one the reserve never ends. While under 50k it blocks every buff purchase and
  makes the fallback farm Meat instead of experience (`autokol_shortOfMeat`). Either the purchase gets written or
  the reserve needs an end.

### D2. Getting HP is five mechanisms — ~100 lines
Buying restores, resting, farming, stalling and buying with farmed Meat each have rules: the 75% line, to-full after
a restore failure, the 3-rest cap, the "short of Meat and have regen" case. Farming is compared with resting as HP
per turn. Buying a restore is never priced against either.
Principle: each HP source has a cost in Meat (a turn at `autokol_turnValue` less what it earns); take the cheapest.
Changes: when a restore is bought instead of farmed, and which of the dated rules survive as rules.

### D3. One zone value instead of a ladder — ~100 lines
`autokol_fallbackTask` is a fixed order: started side quest, farm target, new side quests, Meat when short,
power-level, experience, easiest. Meat against experience is decided three ways: a switch on being short of Meat, a
weighted sum `lostMeat + 50 * lostExp` in `autokol_buyBeatsFarm`, and the farm bias.
Principle: one Meat value for a turn in a zone (Meat + experience at a price + chance of a wanted item x its price).
Changes: which zone a spare turn goes to. `autokol_bestZone` (done) is the first half.

### D4. The gate is five rules stacked — ~75 lines
In date order: +1 per death (11-20), +1 per 5 rests (11-21), floor = our stat + 1 (11-22), cap of +5 (11-28), ML cut
first (12-01). The first two only decide when we are already under the gate, yet they need two extra counters in the
ML-cut record and two extra parameters everywhere.
Decisions:
- (a) Drop the two per-count layers; the floor decides.
- (b) One `autokol_zoneBlockedBy(loc)` for the five places that ask "may we go there". They differ today: only tasks
  check ghosts; the war-outfit farm skips the hit floor.
- (c) Hit floor and stat floor as one requirement record.
- (d) Every trigger gets the same response. Today ghost aborts, refusals and the Billiards decline skip the ML cut,
  and refusals skip the +5 cap.

### D5. Quest prerequisites and one-off buyers — ~175 lines
- **Task routers (~30).** `processTasks` chains `wossnameTask`, `islandTask`, `palindomeTask`, the power-level swap
  and the Billiards property. Two are just "this task first needs item X", which `autokol_get` covers. The Palindome
  router still excludes Ronin, which predates the getter's pull route.
- **Clowniness (~85).** Its own maximiser, puller and crafter. Its pulls check neither the pull limit nor the
  one-a-day rule. Generalising means a need registered for the Fun House and "clowniness" as a scored modifier.
- **Eight one-off buyers (~60).** Speed-run pies, bartender, Legendary Epic Weapon, cocktail kit, the cave door
  skill, shopping list, the still, the amnesia antidote, the terrarium. Each has its own budget or pull rule.

### D6. Selling — ~100 lines
Three sell loops, a six-step keep ladder, and one-item rules written more than once (meat stacks, rat whisker).
`sellWhiskers` is 65 lines of form parsing for 50 Meat a whisker. What a drop is "worth" (`autokol_dropSaleValue`)
disagrees with what is done with it: mall prices are counted that are only ever "queued", and copies are valued
that `autokol_keepFor` keeps. That inflates a zone's Meat value. `planPart` ignores the keep rules and can use up
kept items.

### D7. Needs come from four places — ~45 lines
`autokol_stuckTerms` and `autokol_kitNeeds` are per-quest tables written as code, and they disagree on A-Boo Peak:
uncapped resistance plus HP in one, capped at 5 with no HP in the other. One data table would feed both, and forces
one answer. `autokol_unlockLodgePantry` is a private potion buyer with its own price rule.

### D8. Side quests — ~45 lines
Each quest's item, zone and need is written three times (keep count, zone goals, hand-in). The farming is what
`autokol_get` does. Not checked: whether the drop table covers these quest items.

### D9. One fight record per zone — ~40 lines
"One-hit zone" has two definitions (9 of 10 for farm safety; 3 of 4 and sticky for regen gear) over three records
with windows of 10, 4 and 5 fights. "Can a monster here hurt us" has six thresholds (Moxie +10, expected damage 0,
a quarter of max HP, a third of HP, current HP, under regen).

### D10. Small rules, each a decision
- Five "short of Meat" thresholds: the reserve, 9k, 10k, 100k, Meat/10.
- The diet prices a turn at a fixed 500; everything else uses `autokol_turnValue`.
- Seals use one constant for stats-as-turns; the diet uses a table by level.
- `autokol_nemesisCave` requires level 8 and blocks the cave for the day after one failed adventure. That goes
  against "no blanket zone blocks".
- `_autokol_lastStandTries > 5` is a retry counter. That goes against "no retry counts".
- A failed Legendary Epic Weapon purchase switches your `auto_nemesisInRun` setting off for every later run.
- Only a lost fight gets the exact zone (`autokol_deathZone`); hit floors, rest counts and fight records from the
  same turn still use the loose name match that function was written to avoid.
- Tree's Last Stand keeps "one" bar skin, where `autokol_keepFor` sets the keep count everywhere else.
- File layering: `autokol_pre_adv.ash` imports tasks without upgrade, so tasks can't call the getter. That is why
  the call-by-name wrappers and "|"-joined item strings exist (~25 lines).

## 4. Copies of autoscend that only an upstream change removes — ~400 lines
- `autokol_doTasks` (251 lines) is vanilla `doTasks()` with 6 changed lines.
- `autokol_begin` (146 lines) is vanilla `auto_begin` with 3 differences.
- `autokol_ghostTerms` / `autokol_canHurtGhosts` copy `auto_ghost_prep`'s test.
- `autokol_wossnameIslandWar` rewrites `L12_islandWar`.

Two small upstream PRs would remove about 370 lines: `doTasks` calling a task processor named by a property, and
`auto_begin`'s setup split from its loop. Until then every upstream edit has to be copied by hand, and nothing
records which upstream revision `autokol_doTasks` matches.

## 5. Likely bugs found (read from the code; none checked in logs)
1. **Abort guard alternates.** All six abort handlers share one `_autokol_lastAbort` slot with different keys. When
   two match the same stop (a gave-up fight in a zone; restore failure with amnesia), they overwrite each other's
   key, so "same abort, same turn ends the day" never fires and the gate is bumped each time round.
2. **`_auto_lowHpZone` means two things.** `autokol_farmFirstTask` sets it to skip the heal on an item-farming turn,
   but `autokol_addZoneRegen` reads it as "HP-farming turn" and adds regen gear and the ML cap.
3. **Ghost stop shadows other stops.** `autokol_noteAbortedTurn` checks only that we stand in a ghost zone, so a
   restore failure there is taken as the ghost stop.
4. **A-Boo Peak's two term lists** (D7).
5. **The store reserve** (D1 f).

## 6. Safe merges not yet done (~200 lines)
- One `autokol_noteTurn(t)`; the session log read once a turn instead of three times (~20).
- One "owns any familiar" scan instead of three (~20).
- Wossname: one task-to-sidequest map; the outfit and flaregun three-step written once (~23).
- The garnish/cocktail table written twice; the kit test four times (~10).
- `autokol_totalMeat` written three times; "Meat past autoscend's reserve" four times (~8).
- `autokol_gearPull`: one weights call and one bookkeeping block for its two halves (~12).
- The three gear candidate loops as one (~8); `slotBar`'s three blocks (~10).
- Diet: one price test for its two copies (~6).
- The duplicate `autokol_emptyStorageWhenFree()` call at A:1127; stale comments (Valhalla "not automated",
  "the one change is the choice script").
- Old-format poisonous-gear list onto the shared store, at an ascension boundary (~20).

## 7. Suggested order
1. D1 (f), the 50k reserve, and the bugs in section 5: small, and they change behaviour today.
2. D1 as a whole: the largest duplicated concept, and the one you named.
3. D4 (a): removes the most tangled code for the least behaviour change.
4. The two upstream hook PRs (section 4).
5. D2 and D3 together: both are "price a turn once".
