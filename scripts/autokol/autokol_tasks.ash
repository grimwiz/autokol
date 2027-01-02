script "autokol_tasks.ash";
since r29000;
import <autoscend.ash>
import <autokol/autokol_common.ash>
import <autokol/autokol_sell.ash>

// autokol's task loop (user, 2026-11-21: "build the hybrid task loop in autokol"), so autokol can run on vanilla autoscend.
// autoscend's doTasks() is a preamble (out-of-adventure checks, resetState, skill buying, the council, Item of the Month
// tasks) and then process_tasks(), which runs the quest tasks listed in data/autoscend_task_order.txt in order, each a
// boolean function called by name. A task decides and adventures in one call, so nothing can ask it what it would do.
// So autokol plays its own copy:
//   - autokol_doTasks(): vanilla doTasks() as of autoscend e9ff51d2 (2026-11-10), word for word, except that it ends in
//     autokol_processTasks(). It must be refreshed when autoscend's doTasks() changes.
//   - autokol_processTasks(): loads the same task file each turn, so new and reordered tasks come through on their own,
//     and runs it with autokol's tasks first (autokol_ownTasks) and autokol's gate on every task (autokol_taskAllowed).
// Nothing in autoscend is changed, and on the fork its own extras in doTasks() are left out, as on vanilla.

// ---- Zones we can't hit in (user, 2026-11-21) ----
// The Defiled Alcove's zombies had defence 53-54 and autogrim's hit stat was 47, so autoscend ran from every one: 11
// adventures, no damage, no progress. The user: "11 adventures for no progress should increase the entry level up to the
// point at which it at least starts to hit things". A fight we didn't win and did no damage in, against a monster whose
// defence is over our main stat, raises the zone's stat floor (its entry level) to that defence (autokol_noteNoDamage),
// so a task whose last adventure was there is skipped until we reach it. Until 2026-12-08 this was a hit floor of its
// own, on the weapon's stat, beside the stat floor (user: "simplify the gate, there is duplication of hit gate and stat
// gate"). Kept per ascension:
//   autokol_taskZoneNames  = "<ascension>|<task>=<zone name>|..."   (the zone each task last adventured in)

// Records kept for this life, by key: "<ascension>|<key>=<value>|...". One store for all of them (autokol_lifeMap,
// autokol_saveLifeMap) and one accessor pair (autokol_rec, autokol_setRec). Per-zone records are keyed by zone name
// (user, 2026-11-22: "mark by zone name"; 2026-11-24: "key floors by name, as you were told to"): 58 zones have no
// location number and all read as -1, so a record keyed by number gave every one of them the same entry (grimwiz's
// "-1:159" floor on 2026-11-24). Zone names can hold commas and colons, never "|" or "=". An entry with no "=" is a key
// with no value (autokol_singleShotZones was written that way).
string[string] autokol_lifeMapFrom(string raw)
{
	string[string] m;
	string prefix = my_ascensions() + "|";
	if(index_of(raw, prefix) != 0) return m;		// another life's
	foreach i, e in split_string(substring(raw, length(prefix)), "\\|")
	{
		int at = index_of(e, "=");
		if(at > 0) m[substring(e, 0, at)] = substring(e, at + 1);
		else if(at < 0 && e != "") m[e] = "";
	}
	return m;
}

string autokol_lifeMapText(string[string] m)
{
	string out = my_ascensions() + "|";
	boolean first = true;
	foreach k, v in m
	{
		out += (first ? "" : "|") + k + "=" + v;
		first = false;
	}
	return out;
}

string[string] autokol_lifeMap(string prop)
{
	return autokol_lifeMapFrom(get_property(prop));
}

void autokol_saveLifeMap(string prop, string[string] m)
{
	set_property(prop, autokol_lifeMapText(m));
}

// One record's value, "" when there is none.
string autokol_rec(string prop, string key)
{
	string[string] m = autokol_lifeMap(prop);
	return (m contains key) ? m[key] : "";
}

void autokol_setRec(string prop, string key, string value)
{
	string[string] m = autokol_lifeMap(prop);
	m[key] = value;
	autokol_saveLifeMap(prop, m);
}

boolean autokol_cutZoneMl(location loc, string why, boolean death, boolean restSet);

location autokol_taskZone(string task)
{
	string zone = autokol_rec("autokol_taskZoneNames", task);
	return zone == "" ? $location[none] : zone.to_location();
}

void autokol_noteTaskZone(string task, location loc)
{
	if(loc == $location[none] || autokol_taskZone(task) == loc) return;
	autokol_setRec("autokol_taskZoneNames", task, loc.to_string());
}

boolean autokol_statsTooLowFor(location loc);
int autokol_statNeededFor(location loc);
void autokol_raiseStatFloor(location loc, string why, int seen);
void autokol_setStatFloor(location loc, int floor, string why, string how);
int autokol_gateStatNow();
int autokol_gateStatNow(stat s);
int autokol_zoneGateStat(location loc);
int autokol_bareStat();

// The most a bump may raise a zone's floor to: 5 over what the zone wanted before (autokol_raiseStatFloor has the
// history), uncapped where KoL gives the zone no recommendation (recommended_stat 0, as for the Haert of the Cyrpt).
int autokol_floorCap(location loc)
{
	return loc.recommended_stat > 0 ? autokol_statNeededFor(loc) + 5 : 1000000;
}

// After a fight we didn't win: no damage done, against a monster whose defence is over our main stat (buffs left out).
// The zone's stat floor goes to that defence (see "Zones we can't hit in" above), within the bump's cap
// (autokol_floorCap; user, 2026-12-08: "the defence based raise must be still capped by the gate cap increase"),
// unless the zone has ML to cut. A win
// with no damage (an item, a familiar) says nothing about hitting (user, 2026-11-25: "only raise the gate if the turn
// wasn't won", after grimwiz's electric boning knife beat the wall of bones and set Tower Level 3's floor at 975).
void autokol_noteNoDamage(location loc, monster mob, int dealt, string result)
{
	if(loc == $location[none] || mob == $monster[none] || dealt > 0 || result == "won" || result == "ended") return;
	int defence = monster_defense(mob);
	int ours = autokol_gateStatNow();
	if(ours >= defence) return;
	string why = "did no damage to " + mob + ", whose defence " + defence + " is over our " + my_primestat() + " of " + ours;
	if(autokol_cutZoneMl(loc, why, false, false)) return;
	int floor = min(defence, autokol_floorCap(loc));
	autokol_setStatFloor(loc, floor, why, floor < defence ? "its defence, capped at 5 over what the zone wanted" : "its defence");
}

// autokol's gate on a task: false skips it this turn. The holds the pre-adventure script recorded for it (one hit,
// autokol_holdForDanger; stats, autokol_holdForStat) must be ones we can now meet, and we must be able to hurt the ghosts
// of the zone it last went to.
boolean autokol_canHurtGhosts(location loc);
boolean autokol_canHurtGhosts(location loc, item weapon);
item autokol_ghostWeapon(string task, location loc);

// The tower is autoscend's (user, 2026-11-25: "autokol needs an override for the tower levels, it needs to let go and
// allow autoscend to handle it without interfering"). That day grimwiz beat the wall of bones with the electric boning
// knife, which does no damage, so autokol's hit floor (now autokol_noteNoDamage) put Tower Level 3 at the wall's defence of 975 and
// autokol_taskAllowed skipped L13_towerAscent from then on: the day ended at turn 936 with 51 adventures left. From the
// start of the Naughty Sorceress quest until it's finished, autokol gates no task, runs none of its own, records nothing
// about the zones, farms no HP and leaves the statement, gear, familiar and healing to autoscend.
boolean autokol_inTower()
{
	int status = internalQuestStatus("questL13Final");
	return status >= 0 && status < 9999;
}

// A task skipped this turn, said once per key (the reason and the figures it turns on).
// A gate or a death is a good time for a pull (user, 2026-12-09: "when a gate triggers or a death, maybe thats a good time
// for a pull"): autokol_gearPull takes one outside the day's pacing at its next check, still keeping the reserve and
// only for gear worth a pull. terms: what a need asks for (autokol_addNeed), added to the statement that pull is scored with.
void autokol_pullChance(string why, string terms)
{
	set_property("_autokol_pullChance", why);
	set_property("_autokol_pullChanceTerms", terms);
}

void autokol_pullChance(string why)
{
	autokol_pullChance(why, "");
}

boolean autokol_skipTask(string task, string key, string why)
{
	string logged = get_property("_autokol_skipLogged");
	if(!contains_text("," + logged + ",", "," + task + "@" + key + ","))
	{
		set_property("_autokol_skipLogged", logged + (logged == "" ? "" : ",") + task + "@" + key);
		print("autokol: skipping " + task + " for now: it last went to " + why, "blue");
	}
	return false;
}

// The safety gates (autokol_zoneSurvivable) are calculated once, by the pre-adventure script, where the zone is known and
// autoscend has dressed for it (user, 2026-12-22: "unify the check so that there is no gap to fall into - doing it just
// once"). A second calculation here, in the last zone's gear, read the Haunted Gallery as safe while the pre-adventure
// check, in the Gallery's gear, didn't; autogrim's day stopped on the same refusal twice. A stop records the task's hold
// (autokol_holdForDanger) and this only reads it. Held until one of the gates can be met: base Muscle has grown by the max
// HP short, or base Moxie by the Moxie short (each against the best the pre-adventure check's weighted dressing reached),
// or the gear and buffs on now reach a need (a pull or purchase for it, autokol_holdNeeds), or we level up; then the
// pre-adventure check decides again. Before that it was the 2026-11-24 rule (deaths gate the zone), which the fight model
// replaced.
// A hold (";" between fields: the record map itself splits on "|"): "<zone>;<level>;<base Muscle>;<base Moxie>;<best max
// HP>;<best Moxie>;<best initiative>;<HP needed>;<Moxie needed>;<initiative needed>;<monster>"
void autokol_holdForDanger(string task, location loc, int hpBest, int moxBest, int initBest)
{
	autokol_setRec("autokol_dangerHolds", task, loc + ";" + my_level() + ";" + my_basestat($stat[Muscle]) + ";"
		+ my_basestat($stat[Moxie]) + ";" + hpBest + ";" + moxBest + ";" + initBest + ";" + autokol_needHp + ";"
		+ autokol_needMox + ";" + autokol_needInit + ";" + autokol_unsafeMonster);
}

// Old holds the zone's gates no longer need (user, 2026-12-22: "when measuring fitness for a zone go back over old holds
// and remove those which have been superceded"): the gates move together, Moxie lowering a monster's hit and so the max HP
// it wants, which the release rule (autokol_dangerHeld), taking each gate on its own, doesn't see. On 2026-12-22 autogrim's Dark Neck
// would have stayed held at 26 Moxie and 34 max HP, where the Hellion's biggest hit was under max HP (5 Hellions, no
// damage taken). So each time the pre-adventure check measures a zone, every hold's zone is measured too, as we are now,
// and the holds it passes go (cleared ones as well). A hold lifted on gear worn for another zone only means the
// pre-adventure check decides again when the task goes there. The monster that caused the hold is measured by name, or a
// boss's hold would go at once in a zone that has other monsters.
void autokol_sweepHolds()
{
	string[string] holds = autokol_lifeMap("autokol_dangerHolds");
	boolean[string] gone;
	foreach task, hold in holds
	{
		string[int] h = split_string(hold, ";");
		location zone = h[0].to_location();
		if(hold != "" && zone != $location[none] && !autokol_zoneSurvivable(zone, count(h) > 10 ? h[10].to_monster() : $monster[none])) continue;
		gone[task] = true;
		if(hold != "") print("autokol: " + task + "'s hold at " + zone + " is superseded: the zone passes the gates now.", "blue");
	}
	if(count(gone) == 0) return;
	foreach task in gone remove holds[task];
	autokol_saveLifeMap("autokol_dangerHolds", holds);
}

// Whether task's hold still holds it.
boolean autokol_dangerHeld(string task)
{
	string[int] h = split_string(autokol_rec("autokol_dangerHolds", task), ";");
	return count(h) >= 11 && my_level() <= h[1].to_int()
		&& my_basestat($stat[Muscle]) - h[2].to_int() < h[7].to_int() - h[4].to_int()
		&& my_basestat($stat[Moxie]) - h[3].to_int() < h[8].to_int() - h[5].to_int()
		&& my_maxhp() < h[7].to_int() && my_buffedstat($stat[Moxie]) < h[8].to_int()
		&& (h[9].to_int() <= 0 || numeric_modifier("Initiative") < h[9].to_int());		// 0: initiative alone won't do
}

// The stat gate on a task is tested in the same place (user, 2026-12-25, moving it there from the task gate): the
// pre-adventure script compares our main stat without buffs, in the gear the task and autoscend have just put on, with
// what the zone wants (autokol_statNeededFor). Before that the task gate read a simulation without the quest's own gear:
// that day it gave autogrim 110-115 in the Black Forest where the gear worn gave 117-122, and held the zone (110) at 109.
// Too low: the task's hold is recorded with the stat worn, and the task gate only reads it. The simulation is still used
// there, but only for how far it has moved since the hold (levels, new gear, a loss worn off): once the stat worn plus
// that reaches what the zone wants, the hold goes and the pre-adventure script tests again. It goes too when the simulated
// stat alone reaches it, from the turn after the hold (once a turn, or a wrong simulation would repeat it for ever): the
// maximizer swaps gear as the MP we want changes, so that first simulation needn't be the gear that was worn. On
// 2026-12-25 the Hidden Apartment (165) was held at 144 in a military orb (+15) against a simulation of 174 in the beetle
// antenna (+55), and stayed held at turns when the antenna was the pick and gave 190.
// A hold: "<zone>;<stat worn>;<turn>;<simulated stat, added when the task gate first reads the hold>"
void autokol_holdForStat(string task, location loc)
{
	autokol_noteTaskZone(task, loc);
	autokol_setRec("autokol_statHolds", task, loc + ";" + autokol_gateStatNow() + ";" + my_turncount());
}

// The stat a held task would have in its zone now. A zone that wants no more than our stat with no gear needs no
// simulation (autokol_zoneGateStat).
int autokol_statHoldFigure(string task)
{
	string[int] h = split_string(autokol_rec("autokol_statHolds", task), ";");
	location zone = h[0].to_location();
	int bare = autokol_bareStat();
	if(autokol_statNeededFor(zone) <= bare) return bare;
	int sim = autokol_zoneGateStat(zone);
	int heldAt = count(h) > 2 ? h[2].to_int() : 0;
	int first = count(h) > 3 ? h[3].to_int() : sim;
	if(count(h) < 4) autokol_setRec("autokol_statHolds", task, h[0] + ";" + h[1] + ";" + heldAt + ";" + sim);
	int ours = h[1].to_int() + sim - first;
	return my_turncount() > heldAt ? max(ours, sim) : ours;
}

// A safety gate's figure as maximizer terms, for the re-dressing before a fight (autokol_pre_adv.ash) and a hold's need.
// Max HP asks for some Muscle as well, for every class: a point of Muscle is a point of max HP or more (autokol_itemHp)
// and makes the free melee attack hit harder (user, 2026-12-22: "even a caster can use a free melee attack to save
// spending mp, so hp is worse than mus"; autogrim, a Pastamancer, attacked 54 times that day to 117 Saucestorms).
string autokol_gateTerms(string kw, int need)
{
	return "10 " + kw + " " + need + "max" + (kw == "hp" ? ",1 mus" : "");
}

// When powerlevelling is next (user, 2026-12-22: "when a powerlevelling becomes due, that may be a time to make a pull or
// mall purchase"): a held task's gate becomes a need (autokol_addNeed), the gate with the smallest share left to reach
// (the gates are "or"s: one is enough). The need's terms go in the maximizer statement, so the upgrade check plans gear
// for it, and it gets one pull chance, which the gear pull spends on what helps the need most (autokol_gearPull). Gear
// that reaches the need releases the hold (autokol_dangerHeld). One hold a time, and once for the same terms; true when a
// need was added, so the next loop's upgrade check acts on it before any powerlevelling.
// The steel liver's task doesn't wait for powerlevelling (approved 2026-12-22): its hold becomes a need as soon as the
// task gate reads it (autokol_processTasks). autogrim's Dark Neck was held from turn 151 to 246 that day at about 23 max
// HP of the 38 it wanted, with other quests to do all the while and 14 pulls left at turn 182.
// only: the one task to look at, or "" for every held task; when: why now, for the log.
void autokol_addNeed(location loc, string task, string terms, string why);
boolean autokol_holdNeeds(string only, string when)
{
	string[string] needs = autokol_lifeMap("autokol_zoneNeedTerms");
	foreach task, hold in autokol_lifeMap("autokol_dangerHolds")
	{
		if(only != "" && task != only) continue;
		if(hold == "" || !autokol_dangerHeld(task)) continue;
		string[int] h = split_string(hold, ";");
		string[int] kw = {0: "hp", 1: "moxie", 2: "initiative"};
		string pick = "";
		int pickNeed = 0;
		float pickShare = 2.0;
		for i from 0 to 2
		{
			int best = h[4 + i].to_int();
			int need = h[7 + i].to_int();
			if(need <= 0) continue;
			float share = (need - best) / to_float(need);
			if(share < pickShare)
			{
				pick = kw[i];
				pickNeed = need;
				pickShare = share;
			}
		}
		if(pick == "") continue;
		string terms = autokol_gateTerms(pick, pickNeed);
		string zone = h[0];
		if((needs contains zone) && !needs[zone].starts_with(task + "@")) continue;		// a kit or stuck need of its own
		if(needs[zone] == task + "@" + terms.replace_string(",", ";")) continue;		// asked for already
		autokol_addNeed(zone.to_location(), task, terms, task + " waits behind " + zone + "'s " + h[10] + ", and " + when);
		return true;
	}
	return false;
}

// A quest whose next item costs more than our Meat (user, 2027-01-01: "two level fallback, quest elsewhere and then meat
// farm"). Out of Ronin vanilla autoscend buys what it would pull, and aborts when the mall price is over the Meat on hand
// ("Don't have enough meat to restock, big sad"): with the mall just opened, autogrim1's day stopped on its first turn over
// a 100 Meat eleven-foot pole. autokol_noteDearItem (autokol.ash) holds that quest until we have the price, so the other
// quests go on, and with none of them left the fallback farms Meat (autokol_shortOfMeat). A hold: "<price>;<item number>;
// <day>"; a price of 0 is one we couldn't tell, held for that day only.
boolean autokol_meatHeld(string hold)
{
	if(hold == "") return false;
	string[int] h = split_string(hold, ";");
	return h[0].to_int() > 0 ? h[0].to_int() > my_meat() : h[2] == today_to_string();
}

// The lowest price a held quest waits for, 0 when none does.
int autokol_meatHeldFor()
{
	int least = 0;
	foreach task, hold in autokol_lifeMap("autokol_meatHolds")
	{
		if(!autokol_meatHeld(hold)) continue;
		int price = split_string(hold, ";")[0].to_int();
		if(price > 0 && (least == 0 || price < least)) least = price;
	}
	return least;
}

string autokol_accessKey(location loc);
boolean autokol_taskAllowed(string task)
{
	if(autokol_inTower()) return true;
	string meatHold = autokol_rec("autokol_meatHolds", task);
	if(meatHold != "")
	{
		if(autokol_meatHeld(meatHold)) return false;		// said when it was held
		autokol_setRec("autokol_meatHolds", task, "");
		print("autokol: trying " + task + " again with " + my_meat() + " Meat.", "blue");
	}
	location loc = autokol_taskZone(task);
	string hold = autokol_rec("autokol_dangerHolds", task);
	if(hold != "")
	{
		string[int] h = split_string(hold, ";");
		if(autokol_dangerHeld(task))
		{
			return autokol_skipTask(task, "danger" + hold, h[0] + ", where a " + h[10] + " can kill us in one hit: it wants "
				+ h[7] + " max HP (the best gear there gave " + h[4] + "), or " + h[8] + " Moxie (" + h[5] + ")"
				+ (h[9].to_int() <= 0 ? "" : ", or " + h[9] + " initiative (" + h[6] + ")") + ".");
		}
		autokol_setRec("autokol_dangerHolds", task, "");		// a gate can be met: the pre-adventure check decides again
	}
	item ghostWeapon = autokol_ghostWeapon(task, loc);
	if(loc != $location[none] && !autokol_canHurtGhosts(loc, ghostWeapon))
	{
		return autokol_skipTask(task, "ghosts" + my_turncount(), loc + ", whose ghosts autoscend won't face"
			+ (ghostWeapon == $item[none] ? "" : " with the " + ghostWeapon + " it wields there")
			+ " without a spell or 10 elemental damage, and our gear doesn't reach that yet.");
	}
	string accessHold = autokol_rec("autokol_accessHolds", task);
	if(accessHold != "")
	{
		location shut = split_string(accessHold, ";")[0].to_location();
		if(accessHold == autokol_accessKey(shut)) return autokol_skipTask(task, "access" + accessHold, shut + ", which isn't open to us yet.");
		autokol_setRec("autokol_accessHolds", task, "");		// something moved: try it again
	}
	string statHold = autokol_rec("autokol_statHolds", task);
	if(statHold != "")
	{
		location zone = split_string(statHold, ";")[0].to_location();
		int ours = autokol_statHoldFigure(task);
		int needed = autokol_statNeededFor(zone);
		if(ours < needed)
		{
			string gated = get_property("_autokol_gatePullTasks");		// once a task a day, not on every refusal
			if(!contains_text("," + gated + ",", "," + task + ","))
			{
				set_property("_autokol_gatePullTasks", gated + (gated == "" ? "" : ",") + task);
				autokol_pullChance(task + " held back by " + zone + "'s stat gate");
			}
			return autokol_skipTask(task, "stat" + ours + "/" + needed, zone + ", which wants " + needed + " " + my_primestat()
				+ " and the gear for it gives " + ours + " without buffs.");
		}
		autokol_setRec("autokol_statHolds", task, "");		// the pre-adventure script tests it again, dressed
	}
	return true;
}

// ---- From the grimwiz fork of autoscend, so autokol runs on vanilla (user, 2026-11-22) ----
// Under autokol_ names, so they don't clash with the fork's own when autokol runs there.

// Trouble in a zone bumps its gate: its ML is cut while it has any (autokol_cutZoneMl), else its stat floor goes up
// (autokol_raiseStatFloor). death and restSet say which of the zone's counts an ML cut takes.
void autokol_bumpGate(location loc, string why, int seen, boolean death, boolean restSet)
{
	if(!autokol_cutZoneMl(loc, why, death, restSet)) autokol_raiseStatFloor(loc, why, seen);
	autokol_pullChance(loc + ": " + why);
}

// The same abort at the same turn isn't worked around twice: true the first time a key is seen.
boolean autokol_firstAbort(string key)
{
	if(get_property("_autokol_lastAbort") == key) return false;
	set_property("_autokol_lastAbort", key);
	return true;
}

// A lost fight: autoscend records the death (auto_beatenUpLocations) and autokol bumps the zone's gate.
void autokol_noteLostFight(location loc, string result, int seen)
{
	if(loc == $location[none] || result != "lost") return;
	autokol_bumpGate(loc, "we lost a fight there", seen, true, false);
	remove_property("_autokol_farmZones");		// the safe zones and their HP costs, worked out again (autokol_safeFarmZones)
}

// Single-hit kill zones (user, 2026-11-22: "if a zone is very easy, you can prioritise regen safely", very easy being a
// single-hit kill zone, done per zone): every monster there, none of them a boss, dies to our best attack's first round,
// by the fight model (autokol_bestPerRound) on our stats and gear now, so a zone is one again or no longer one as they
// change (user, 2026-12-10: "the one hit zone marking can be simplified if we can trivially recalculate"). Until then a
// zone was marked from 3 of its last 4 recorded fights (autokol_oneHitRecord, autokol_singleShotZones) and stayed marked.
// autokol_pre_adv.ash adds the regen terms for the zone actually being entered, never from the last one (user: gear
// picked for an easy zone could lose a fight in a harder one and bump its gate).

float autokol_bestPerRound(monster mob);
boolean autokol_oneHitZone(location loc)
{
	if(loc == $location[none]) return false;
	boolean any = false;
	foreach mob, rate in appearance_rates(loc, false)
	{
		if(mob == $monster[none] || rate <= 0) continue;
		if(mob.boss || monster_hp(mob) <= 0 || autokol_bestPerRound(mob) < monster_hp(mob)) return false;
		any = true;
	}
	return any;
}

// The hoverboard's daily count is shared with the other auto scripts (autokol_common.ash). Called by
// autokol_pre_adv.ash before autoscend's pre-adventure script picks the gear (before = true: kept off once spent) and
// after it (before = false: taken off once spent, else this adventure counted).
void autokol_hoverboardTurns(boolean before)
{
	if(before)
	{
		if(autokol_hoverboardSpent()) addToMaximize(autokol_hoverboardTerm());
		return;
	}
	if(!autokol_hoverboardOff()) autokol_hoverboardCount();
}

// Called by autokol_pre_adv.ash for the zone being entered. autoscend builds this turn's statement (auto_maximize_current)
// from the baseline before the task runs, so the regen goes in with its own addToMaximize, just before its pre-adventure
// script picks the gear; the next loop's resetMaximize takes it out again.
// On an HP-farming turn (autokol_lowHpTask) regen is what the turn is for, so all the regen gear goes on ahead of Monster
// Level (user, 2026-11-27: "in a hp farming zone i would expect all the regen equipment should be worn with a higher
// priority than ml"): HP regen at 20 a point, ML at 1. ML is still wanted while the monsters miss (user, 2026-11-27: "its
// not bad to have ml as long as they miss, more ml is more stats and meat"), so it is capped where the zone's hardest
// hitter still misses (autokol_missMlLimit). Naming ML also keeps autoscend's own ML term out (both versions add one
// only while the statement has none). On 2026-11-27 grimwiz farmed HP in Cobb's Knob Treasury with the fork's
// "5.0ml 123max" on: +72 ML raised the monsters' attack past our Moxie, so they no longer missed and the stall for the
// pet (autokol_stallCombat) never started.
// Since 2026-12-21 the regen itself is the baseline's, priced like every gear term (autokol_regenWeights; user: "regen and
// hp farm should be the same"), so an HP-farming turn adds only the ML cap and the HP pins.

// The most ML (all of it, as the maximizer's "ml" counts it) at which every monster there still misses: our Moxie less
// 10 less the hardest hitter's attack without ML (autokol_monstersMiss). Below 0, ML makes them hit and is unwanted.
int autokol_missMlLimit(location loc)
{
	int mox = my_buffedstat($stat[Moxie]);
	int ml = monster_level_adjustment();
	int top = 0;
	foreach mob, rate in appearance_rates(loc, false)
	{
		if(mob == $monster[none] || rate <= 0) continue;
		top = max(top, monster_attack(mob) - ml);
	}
	return mox - 10 - top;
}

// Whether this turn in loc is a farming turn for goal ("hp", "mp" or "item"), as autokol_farmTurn marked it.
boolean autokol_farmingFor(location loc, string goal)
{
	return get_property("_autokol_farmGoal") == goal + "@" + loc + "@" + my_turncount();
}

// Each item's modifiers, read from KoLmafia once and kept (user, 2026-12-10: "an array of values, one column for each
// maximiser weighting, calculated when a weighting is first seen. you can then see the value of what is worn vs
// possibilities and flip from one situation to another without recalculating"): a column per modifier, filled for an
// item the first time any statement asks for it, so scoring under any statement (a zone's, the baseline, a need's) is a
// sum over kept columns, and switching between them reads nothing again. Modifiers that grow with level (expressions
// such as [L]) make the columns stale, so they're dropped when the level changes; a stat's percent bonus is kept as a
// percent and scaled by the base stat when used.
float[item, string] autokol_modCol;
int autokol_modColLevel = -1;
float autokol_modValue(item it, string mod)
{
	if(autokol_modColLevel != my_level())
	{
		clear(autokol_modCol);
		autokol_modColLevel = my_level();
	}
	if((autokol_modCol contains it) && (autokol_modCol[it] contains mod)) return autokol_modCol[it, mod];
	float v = numeric_modifier(it, mod);
	autokol_modCol[it, mod] = v;
	return v;
}

// The max HP an item moves, on a base max HP: its own max HP and max HP percent, and the max HP that its Muscle, Muscle
// percent and all-stats percent move (max HP comes from Muscle: about 1.5 a point for Seal Clubbers and Turtle Tamers, 1 for
// the rest). The red shirt (+20 ML, -50% to all stats; grimwiz holds 65 in Hagnk's) halves Muscle, so it moves max
// HP about as much as the scrubs, the other way (user, 2026-11-23: "red shirt limits stats to 50%, big ml bonus ... can
// get worn when needing ml").
float autokol_itemHp(item it, float base)
{
	if(it == $item[none]) return 0;
	float perMuscle = ($classes[Seal Clubber, Turtle Tamer] contains my_class()) ? 1.5 : 1.0;
	float statPct = autokol_modValue(it, "Muscle Percent") + autokol_modValue(it, "All Attributes Percent");
	return autokol_modValue(it, "Maximum HP") + autokol_modValue(it, "Maximum HP Percent") * base / 100.0
		+ (autokol_modValue(it, "Muscle") + statPct * my_basestat($stat[Muscle]) / 100.0) * perMuscle;
}

// The HP farm's gear never has less max HP than the adventuring gear (user, 2026-12-12: "the hp farm gear must not reduce
// hp below adventuring gear", then "pin any +hp items worn when building the maximiser statement for doing the HP farm"):
// every worn item that adds max HP (autokol_itemHp) is pinned with +equip, and the regen gear fills the other slots. On
// grimwiz's turns 164-182 that day the regen gear took max HP from 116 to 77, so HP read full in it, every heal was lost,
// and back in the adventuring gear it was short again: 18 turns farmed with HP never rising.
string autokol_hpPins()
{
	string pins = "";
	foreach sl in $slots[hat, weapon, off-hand, back, shirt, pants, acc1, acc2, acc3]
	{
		item it = equipped_item(sl);
		if(it != $item[none] && autokol_itemHp(it, my_maxhp()) > 0 && !pins.contains_text("+equip " + it + ","))
			pins += ",+equip " + it;
	}
	return pins;
}

void autokol_addZoneRegen(location loc)
{
	if(autokol_farmingFor(loc, "hp"))
	{
		int limit = autokol_missMlLimit(loc);
		addToMaximize((limit > 0 ? "ml " + limit + "max" : "-1ml") + autokol_hpPins());
	}
}

// On every HP-farming turn, a familiar that restores HP, where its heal is part of the turn's value (autokol_lowHpTask,
// autokol_farmTurn's "hp" mark), and only then: low HP off a farming turn is an empty set (user, 2026-11-28: "when is there 'low
// hp but not farming', that should be an empty set"), as a turn under 75% either farms HP or is healed to 75% before
// the fight (autokol_healToThreshold). The old trigger below half HP (2026-11-23) ran before that heal, so it picked a
// pet for HP that was about to be restored. autoscend's "regen" list is tried first, in its order and with its conditions, then any other
// familiar KoLmafia marks as restoring HP in or after combat. Vanilla only picks from that list when MP and Meat are both short, or when nothing else fits.
// Called by autokol_pre_adv.ash before autoscend's pre-adventure script; a familiar a task already chose this loop
// (_auto_thisLoopHandleFamiliar), a 100% familiar run or disabled familiar changing come first.
boolean autokol_restoresHp(familiar fam)
{
	return fam.hp_during_combat || fam.hp_after_combat;
}

// The familiar that would restore HP for us, or none. One that heals round by round during the fight (KoLmafia's
// hp_during_combat, such as the Mosquito's blood drain) comes before one that heals after it (Pet Cheezling) (user,
// 2026-11-28: "for farming hp a sequential drain pet is what is needed"): the stall (autokol_stallCombat) weighs a
// fight's hits against what it has healed so far, and an after-combat heal has healed nothing until the fight is over.
familiar autokol_hpFamiliar()
{
	if(get_property("auto_disableFamiliarChanging").to_boolean() || is100FamRun() || !pathHasFamiliar()
		|| !pathAllowsChangingFamiliar())
	{
		return $familiar[none];
	}
	string[string,int,string] listed;
	boolean haveList = file_to_map("autoscend_familiars.txt", listed);
	foreach duringOnly in $booleans[true, false]
	{
		if(haveList)
		{
			foreach i, name, conds in listed["regen"]
			{
				familiar fam = name.to_familiar();
				if(fam != $familiar[none] && autokol_restoresHp(fam) && (!duringOnly || fam.hp_during_combat)
					&& auto_check_conditions(conds) && canChangeToFamiliar(fam))
				{
					return fam;
				}
			}
		}
		foreach fam in $familiars[]
		{
			if(autokol_restoresHp(fam) && (!duringOnly || fam.hp_during_combat) && canChangeToFamiliar(fam)) return fam;
		}
	}
	return $familiar[none];
}

void autokol_lowHpFamiliar()
{
	if(!autokol_farmingFor(my_location(), "hp") || get_property("_auto_thisLoopHandleFamiliar").to_boolean())
	{
		return;
	}
	familiar pick = autokol_hpFamiliar();
	if(pick != $familiar[none] && handleFamiliar(pick))
	{
		print("autokol: at " + my_hp() + "/" + my_maxhp() + " HP, farming HP in " + my_location()
			+ ", so " + pick + " this turn, to restore HP.", "blue");
		// On an HP-farming turn the pet is what the turn is for, so it's locked in (user, 2026-11-28: "apply the pet
		// lock"): autoscend's preAdvUpdateFamiliar, which runs after this, skips while auto_disableFamiliarChanging is
		// set, and its next loop's resetState clears it (as for a new account, autokol_pre_adv.ash). On 2026-11-27 and
		// 28 grimwiz's Treasury HP farm picked Pet Cheezling and autoscend swapped in the Leprechaun the same turn, so
		// the stall (autokol_stallCombat) never ran.
		if(my_familiar() == pick || use_familiar(pick)) set_property("auto_disableFamiliarChanging", true);
	}
}

// Times we were beaten up in a zone this life, from autoscend's own auto_beatenUpLocations. The fork also writes its
// no-damage fights there ("nodamage"); those are left out, since autokol counts them itself.
int autokol_zoneDeaths(location loc)
{
	int found = 0;
	foreach i, entry in split_string(get_property("auto_beatenUpLocations"), ",")
	{
		int at = entry.index_of("place:");
		if(at >= 0 && entry.substring(at + 6) == loc.to_string() && !entry.contains_text("nodamage"))
		{
			found += 1;
		}
	}
	return found;
}

// ---- A zone's ML cut before its gate (user, 2026-12-01) ----
// "if a zone is gated by mob dodge/death or other ml related issue, should we try reducing ml in that zone to make it
// easier rather than gating... each death maybe drop ml by 10 and increase 1 every 5 [turns], and if its still too hard
// at ml 0 then gate it by stat". ML adds 1:1 to a monster's attack and defence, so it is what makes a zone kill us or
// dodge us, and cutting it there costs no turns where a stat gate costs the zone. A lost fight, a no-damage fight against
// a defence over our hit stat, autoscend giving up a fight, or 5 rests for HP charged to the zone each cap that zone's ML
// 10 under the ML we had (or under its cap, if lower); the cap rises 1 every 5 turns from then. Only when the ML there is
// already 0 or less does the stat gate go up as before. Per ascension, by zone name (autokol_lifeMap):
// autokol_zoneMlCuts = "<ascension>|<zone name>=<cap>@<turn cut>@<deaths taken by cuts>@<rest sets taken by cuts>|...".
string[int] autokol_zoneMlCut(location loc)
{
	string[int] none = {0: "", 1: "0", 2: "0", 3: "0"};
	if(loc == $location[none]) return none;
	string[int] p = split_string(autokol_rec("autokol_zoneMlCuts", loc.to_string()), "@");
	return count(p) == 4 ? p : none;
}

// The zone's ML cap now, or -1 for none.
int autokol_zoneMlCap(location loc)
{
	string[int] p = autokol_zoneMlCut(loc);
	if(p[0] == "") return -1;
	return p[0].to_int() + max(0, my_turncount() - p[1].to_int()) / 5;
}

// What ML gear adds, the rest (effects, the MCD, passives) being what a cap has to cut without the maximizer.
int autokol_gearMl()
{
	int ml = 0;
	foreach sl in $slots[hat, back, shirt, weapon, off-hand, pants, acc1, acc2, acc3, familiar]
	{
		ml += numeric_modifier(equipped_item(sl), "Monster Level").to_int();
	}
	return ml;
}

// True if the zone's ML was cut, so the stat gate stays where it is. death and restSet say which count it takes off the
// gate (autokol_statNeededFor).
boolean autokol_cutZoneMl(location loc, string why, boolean death, boolean restSet)
{
	if(loc == $location[none]) return false;
	int cap = autokol_zoneMlCap(loc);
	int was = cap >= 0 ? min(cap, monster_level_adjustment()) : monster_level_adjustment();
	if(was <= 0) return false;
	string[int] p = autokol_zoneMlCut(loc);
	int to = max(0, was - 10);
	autokol_setRec("autokol_zoneMlCuts", loc.to_string(), to + "@" + my_turncount() + "@" + (p[2].to_int() + (death ? 1 : 0))
		+ "@" + (p[3].to_int() + (restSet ? 1 : 0)));
	print("autokol: " + why + ", so " + loc + "'s ML is capped at " + to + " (from " + was + "), rising 1 every 5 turns,"
		+ " before its stat gate goes up.", "red");
	return true;
}

// Called by autokol_pre_adv.ash for the zone being entered ($location[none] in the tower, autoscend's). autoscend's
// limit (auto_MLSafetyLimit: vanilla's own setting, the fork's per-zone safe ML, which auto_MLDynamicMax caps) is set to
// the cap for the turn, and what they were is kept in autokol_mlCapSaved and put back in a zone without one. A paid ML
// buff the cap doesn't leave room for is shrugged: the cap comes from trouble there (user, 2026-11-24: "if a mp buff is
// active then leave it active unless there is a death").
void autokol_restoreMlLimit()
{
	string saved = get_property("autokol_mlCapSaved");
	if(saved == "") return;
	string[int] p = split_string(saved, "#");
	set_property("auto_MLSafetyLimit", count(p) > 0 ? p[0] : "");
	set_property("auto_MLDynamicMax", count(p) > 1 ? p[1] : "");
	remove_property("autokol_mlCapSaved");
}

void autokol_applyZoneMlCap(location loc)
{
	int cap = autokol_zoneMlCap(loc);
	if(cap < 0)
	{
		autokol_restoreMlLimit();
		return;
	}
	if(get_property("autokol_mlCapSaved") == "")
	{
		set_property("autokol_mlCapSaved", get_property("auto_MLSafetyLimit") + "#" + get_property("auto_MLDynamicMax"));
	}
	string[int] p = split_string(get_property("autokol_mlCapSaved"), "#");
	int limit = (p[0] == "" || p[0].to_int() < 0) ? cap : min(cap, p[0].to_int());
	set_property("auto_MLSafetyLimit", limit);
	int dynMax = (count(p) < 2 || p[1] == "") ? 150 : p[1].to_int();
	set_property("auto_MLDynamicMax", min(cap, dynMax));
	foreach e in $effects[Ur-Kel\'s Aria of Annoyance, Drescher\'s Annoying Noise, Pride of the Puffin]
	{
		if(have_effect(e) == 0 || monster_level_adjustment() - autokol_gearMl() <= limit) continue;
		if(e != $effect[Ur-Kel\'s Aria of Annoyance] && item_amount($item[soft green echo eyedrop antidote]) <= 5) continue;
		uneffect(e);
	}
}

// Rests that cost a turn, charged to the zone of the adventure they came before (user, 2026-11-21: one point of the
// zone's bar per 5). autokol counts them from its turn reports, per ascension, by zone name (autokol_lifeMap):
// autokol_zoneRestCounts = "<ascension>|<zone name>=<count>|...".
int autokol_zoneRests(location loc)
{
	return autokol_rec("autokol_zoneRestCounts", loc.to_string()).to_int();
}

void autokol_noteRests(location loc, int rests, int seen)
{
	if(loc == $location[none] || rests <= 0) return;
	int before = autokol_zoneRests(loc);
	autokol_setRec("autokol_zoneRestCounts", loc.to_string(), to_string(before + rests));
	if((before + rests) / 5 > before / 5) autokol_bumpGate(loc, (before + rests) + " rests for HP charged to it", seen, false, true);
}

// A gate that acts as a gate (user, 2026-11-22): whatever triggers it (a lost fight, a no-damage fight, 5 rests for HP,
// a ghost zone we can't hurt) raises the zone's bar to our main stat + 1, buffs left out, so it waits until we've levelled. The
// stat is the higher of the one autoscend logged before the fight (seen) and now: a lost fight leaves us Beaten Up.
// Per ascension, by zone name (autokol_lifeMap): autokol_zoneFloors = "<ascension>|<zone name>=<stat>|...".
int autokol_zoneStatFloor(location loc)
{
	return autokol_rec("autokol_zoneFloors", loc.to_string()).to_int();
}

// Buffs don't count, setting the floor or testing it (user, 2026-11-24: "the gate setting and testing should ignore
// buffs. owned equipment for a zone will get re-worn but a buff is situational and pushed the gate far too high for a
// normal unlock in 5 turns-ish": on 2026-11-23 grimwiz, buffed to 358 Muscle, set the Arid Desert's floor at 359, and
// on 2026-11-24 never got above 321, so the desert and the pyramid after it waited all day). The gate stat is the main
// stat less what buffs add, flat and as a percent of the base stat; gear, passive skills and the familiar stay in. Losses
// count, as KoL counts them when it turns a zone away for low stats (user, 2026-12-10: "add the debuff figure to the gate
// calculation"): until then they were added back too, and autogrim, Thrice-Cursed (-30) and poisoned (-5), passed the
// gate at 138 Mysticality while KoL saw 104-115 and turned it away from The Oasis, the Hidden Apartment and the Castle,
// and autoscend's desert task aborted the day. A loss now holds the zones it puts out of reach until it wears off, and
// the fallback plays where KoL lets us in meanwhile (Beaten Up too: "a feature not a limit").
// What buffs add to a stat: the active effects that raise it, without the losses.
int autokol_buffStat(stat s)
{
	float sum = 0;
	foreach e in my_effects()
	{
		float v = numeric_modifier(e, s.to_string()) + my_basestat(s) * numeric_modifier(e, s.to_string() + " Percent") / 100;
		if(v > 0) sum += v;
	}
	return round(sum);
}

int autokol_gateStatNow(stat s)
{
	return my_buffedstat(s) - autokol_buffStat(s);
}

int autokol_gateStatNow()
{
	return autokol_gateStatNow(my_primestat());
}

// The gate reads the stat in the gear we'd wear in the zone (autokol_zoneGateStat), so the floor is set above that too: what
// the gate saw when it let this turn's task or zone through (_autokol_gateStat), else the billiards task's pool cue drops us
// below a floor that the next turn's gear clears again. seen is autoscend's buffed figure from before the fight, so the
// effects on us now come off it.
// A zone's floor raised to at least floor (never lowered).
void autokol_setStatFloor(location loc, int floor, string why, string how)
{
	if(floor <= autokol_zoneStatFloor(loc)) return;
	autokol_setRec("autokol_zoneFloors", loc.to_string(), floor.to_string());
	print("autokol: " + why + ", so " + loc + " now wants " + floor + " " + my_primestat() + " (" + how + ").", "red");
}

// A bump raises the floor to one over our stat without buffs (user, 2026-11-22), and never more than 5 over what the
// zone wanted before (autokol_statNeededFor) (user, 2026-11-28: "leaping up by 52 stat points is unreasonable", "cap
// gate increase at 3 points", "the raise by 3 means 3 more than it was, irrelevant to stats", "change 3 to 5"). seen, autoscend's figure from before the fight,
// had none of the effects the fight itself gave, so only the effects that raise the stat come off it: Beaten Up's
// -50% and a poison's loss, gained in the fight, were taken off as well and pushed it up. On 2026-11-26 autogrim lost
// to a black adder at 117 Muscle (105+12) and came away Beaten Up and Really Quite Poisoned; the Black Forest's floor
// went to 170, and held autogrim out of level 11 for two days (set back to 118 on 2026-11-28). The 2026-11-27 fix took
// only Beaten Up back out. The stat the gate saw before the task (_autokol_gateStat) and our stat now count as well.
// A zone KoL gives no recommendation (KoLmafia's recommended_stat 0, as for the Haert of the Cyrpt) has no figure for
// the cap to start from: there it was 0 plus a death, so on 2026-12-08 autogrim's loss to the Bonerdagon at 83
// Mysticality set the Haert's floor to 6, which held nothing, and the next session lost there again. Such a zone's
// floor goes to one over ours, uncapped (user, 2026-12-08: "1 is good").
void autokol_raiseStatFloor(location loc, string why, int seen)
{
	int ours = max(autokol_gateStatNow(), get_property("_autokol_gateStat").to_int());
	int seenGear = seen > 0 ? seen - autokol_buffStat(my_primestat()) : 0;
	int floor = min(max(seenGear, ours) + 1, autokol_floorCap(loc));
	autokol_setStatFloor(loc, floor, why, "one over ours, without buffs");
}

// The main stat a zone wants before autokol sends us in: KoL's recommendation, plus one for every death there this life
// (user, 2026-11-20), plus one for every 5 rests charged to it (user, 2026-11-21), and never
// less than its raised floor (autokol_raiseStatFloor), which is what normally decides. Deaths and rest sets that cut the
// zone's ML instead (autokol_cutZoneMl) don't count.
// The Hidden Apartment's boss needs Thrice-Cursed (-10 to each stat a curse), and KoL turns the zone away (135) when the
// curses take us under it: on 2026-12-10 autogrim (138 Mysticality) drank its three Cursed Punches and was refused at
// 104. So until the boss is beaten (hiddenApartmentProgress 7), the zone also wants the curses still to come, 10 each:
// the gate counts the ones on us already, and autoscend doesn't buy the punch (1,500 Meat) before they'll leave us in.
int autokol_cursesToCome()
{
	if(have_effect($effect[Thrice-Cursed]) > 0) return 0;
	if(have_effect($effect[Twice-Cursed]) > 0) return 1;
	if(have_effect($effect[Once-Cursed]) > 0) return 2;
	return 3;
}

int autokol_statNeededFor(location loc)
{
	string[int] cut = autokol_zoneMlCut(loc);
	int curses = loc == $location[The Hidden Apartment Building] && get_property("hiddenApartmentProgress").to_int() < 7
		? 10 * autokol_cursesToCome() : 0;
	return max(autokol_zoneStatFloor(loc), loc.recommended_stat + curses + max(0, autokol_zoneDeaths(loc) - cut[2].to_int())
		+ max(0, autokol_zoneRests(loc) / 5 - cut[3].to_int()));
}

// The gate tests the gear that would be worn in the zone, not what the last turn left on (user, 2026-12-24: "the gear check
// should test whats going to be worn in the zone, its no good making a decision on something which is irrelevant"). That
// day it read autogrim's stat in the Haunted Bedroom's experience gear to decide on the Castle Basement. It only reads:
// the gear itself isn't changed to get in (user: "an accuracy improvement", where forcing it on is "deadly poison").

// Our main stat with no gear or buffs, only the losses on us: a zone that wants no more needs no simulation.
int autokol_bareStat()
{
	stat s = my_primestat();
	float sum = my_basestat(s);
	foreach e in my_effects()
	{
		float v = numeric_modifier(e, s.to_string()) + my_basestat(s) * numeric_modifier(e, s.to_string() + " Percent") / 100;
		if(v < 0) sum += v;
	}
	return floor(sum);
}

// For zones autokol picks itself (farms, the fallback). A quest's task is tested by the pre-adventure script, in the gear
// it wears (autokol_holdForStat).
// Our main stat without buffs in the gear this turn's statement picks. One simulation serves every zone while the
// statement stands: the farm list asks for dozens of zones. What a task or the pre-adventure script adds to the statement
// later isn't in it.
int[string] autokol_gateStatCache;
int autokol_zoneGateStat(location loc)
{
	if(loc == $location[none] || autokol_inTower()) return autokol_gateStatNow();
	stat s = my_primestat();
	int bare = autokol_bareStat();
	if(autokol_statNeededFor(loc) <= bare) return bare;
	string key = my_turncount() + "|" + bare + "|" + autokol_buffStat(s) + "|" + get_property("auto_maximize_current");
	if(!(autokol_gateStatCache contains key))
	{
		clear(autokol_gateStatCache);
		simMaximize(loc);
		autokol_gateStatCache[key] = floor(my_basestat(s) * (1 + simValue(s + " Percent") / 100) + simValue(s.to_string()))
			- autokol_buffStat(s);
	}
	return autokol_gateStatCache[key];
}

boolean autokol_statsTooLowFor(location loc)
{
	return autokol_zoneGateStat(loc) < autokol_statNeededFor(loc);
}

// Whether the task just run tried to adventure and KoL turned it away: autokol's pre-adventure script ran for this turn
// at where we are (_autokol_preAdv), yet no turn went by and no encounter happened.
boolean autokol_refusedHere(int turnsBefore, string encounterBefore)
{
	return my_turncount() == turnsBefore && my_location() != $location[none]
		&& get_property("_autokol_preAdv") == my_turncount() + "@" + my_location()
		&& get_property("lastEncounter") == encounterBefore;
}

// The stat a refused zone really wants: its own recommendation, or the disguised version's when it has one (in the frat
// outfit, KoL's Wartime Hippy Camp is its "(Frat Disguise)" zone at 165, though KoLmafia's plain one recommends 0).
int autokol_refusedZoneStat(location loc)
{
	int need = loc.recommended_stat;
	string[int] suffixes = {0: " (Frat Disguise)", 1: " (Hippy Disguise)", 2: " (In Disguise)"};
	foreach i, suffix in suffixes
	{
		location v = (loc + suffix).to_location();
		if(v != $location[none] && v != loc) need = max(need, v.recommended_stat);
	}
	return need;
}

// A zone that isn't open to us ("You can't get to that area"): our stats are enough for it, so its stat floor stays as it
// is (user, 2026-12-30: "a 'you can't get there' error should not be counted as a death"; that day autogrim1's Haunted
// Kitchen went from 20 to 23 for a telegram it hadn't been sent). The task waits for what can open a zone: a quest
// moving, a level, or a new day (autokol_turnsSinceQuestMoved starts again each day). A hold: "<zone>;<level>;<turn the
// quests last moved>"
int autokol_turnsSinceQuestMoved();
string autokol_accessKey(location loc)
{
	return loc + ";" + my_level() + ";" + (my_turncount() - autokol_turnsSinceQuestMoved());
}

void autokol_holdForAccess(string task, location loc)
{
	autokol_noteTaskZone(task, loc);
	autokol_setRec("autokol_accessHolds", task, autokol_accessKey(loc));
	print("autokol: " + loc + " isn't open to us yet (turned away 3 times with enough " + my_primestat() + "), so "
		+ task + " waits for a quest to move, a level or a new day.", "blue");
}

// KoL turns a zone away when our stats are under its recommendation ("It is recommended that you have at least ...")
// and KoLmafia makes no adventure ("Your stats are too low for this location"). The zone goes on the task's record so
// the gate holds the task until we can do it (user, 2026-11-26: "add the gate code so the zone opens when it can be
// done"): at once when its recommendation is over our stat, as on 2026-11-26 when autogrim's L10_rainOnThePlains tried
// the Castle Basement (130) with 121 buffed Muscle thirty times; else after 3 refusals in a row, with its floor set to
// the disguised zone's recommendation when that is over our stat (else the zone isn't open: autokol_holdForAccess), as when autogrim's L12_islandWar tried to start the war in
// the Wartime Hippy Camp (165 in the frat outfit, 128 Muscle) thirty times, twice, and halted for no progress.
void autokol_noteRefusal(string task, location loc)
{
	if(autokol_gateStatNow() < autokol_statNeededFor(loc))
	{
		autokol_holdForStat(task, loc);
		remove_property("_autokol_refusals");
		return;
	}
	string key = task + "@" + loc;
	string[int] last = split_string(get_property("_autokol_refusals"), "#");
	int n = (count(last) == 2 && last[0] == key) ? last[1].to_int() + 1 : 1;
	set_property("_autokol_refusals", key + "#" + n);
	if(n < 3) return;
	remove_property("_autokol_refusals");
	if(my_buffedstat(my_primestat()) >= autokol_refusedZoneStat(loc))
	{
		autokol_holdForAccess(task, loc);
		return;
	}
	int ours = autokol_gateStatNow() + 1;		// over what the gate sees, or it lets us straight back
	int floor = max(autokol_refusedZoneStat(loc), ours);
	autokol_setStatFloor(loc, floor, "KoL turned " + task + " away from " + loc + " 3 times in a row",
		floor > ours ? "its recommendation in disguise" : "one over ours, without buffs (losses counted)");
	autokol_holdForStat(task, loc);
}

// An abort during a turn whose adventure autokol itself cancelled (autokol_pre_adv.ash's stat and safety gates): some
// autoscend code stops when an adventure doesn't happen, as L11_aridDesert does for The Oasis. The hold is recorded
// already, so autostart just runs again and plays elsewhere. autokol_noteRefusedAbort below doesn't see these when our
// buffed stat is over the zone's recommendation. _autokol_dangerStop is cleared when a cancelled task returns, so it's
// only still set here when the task stopped instead. The same abort at the same turn again isn't worked around.
boolean autokol_noteHeldAbort()
{
	string stop = my_turncount() + "@" + my_location();
	if(get_property("_autokol_dangerStop") != stop) return false;
	remove_property("_autokol_dangerStop");
	if(!autokol_firstAbort(stop + "@held")) return false;
	remove_property("_autokol_currentTask");
	print("autokol: autoscend stopped because autokol held it back from " + my_location() + "; the gate holds that task, and autokol plays on.", "blue");
	return true;
}

// An abort during a turn that KoL turned away for low stats ("Your stats are too low for this location": KoLmafia makes
// no adventure, and some autoscend code aborts on that, as L11_aridDesert does for The Oasis): autokol's pre-adventure
// script ran for this turn there (_autokol_preAdv), no turn went by, and our stat is under the zone's recommendation.
// It's a refusal like any other (autokol_noteRefusal: the zone goes on the task's record and the gate, which counts
// losses, holds the task), and autostart runs again, so autokol plays elsewhere until the stat is there (user,
// 2026-12-10: "it should not abort but hunt elsewhere"). The same abort at the same turn again isn't worked around.
boolean autokol_noteRefusedAbort()
{
	location loc = my_location();
	string[int] aborted = split_string(get_property("_autokol_abortedTask"), "\\|");
	string task = count(aborted) == 2 && aborted[0].to_int() == my_turncount() ? aborted[1] : "";
	if(task == "" || !autokol_refusedHere(my_turncount(), get_property("lastEncounter"))) return false;
	if(my_buffedstat(my_primestat()) >= autokol_refusedZoneStat(loc)) return false;
	if(!autokol_firstAbort(my_turncount() + "@refused@" + loc)) return false;
	print("autokol: KoL turned " + task + " away from " + loc + " (it wants " + autokol_refusedZoneStat(loc) + " "
		+ my_primestat() + ", we have " + my_buffedstat(my_primestat()) + ") and autoscend stopped; the gate holds it now.", "red");
	autokol_noteRefusal(task, loc);
	return true;
}

// The fork's Billiards pool drinks wait for The Ode to Booze, which costs 50 MP (billiardsOdeReady: it equips for max MP
// and casts when the task comes up). When even that can't reach the cost, it declines the task with
// _auto_billiardsWaitsForOde at the turn, and the delay is autokol's gate (user, 2026-12-02: "if we need to delay then
// bump the gate"): the Billiards Room becomes the task's zone and its floor goes up (one over our main stat, at most 5
// over what it wanted), so the task waits until we've levelled, and with that our MP grown. grimwiz's run 112 drank
// the 10 at level 5 on 30 max MP without Ode and lost 10 adventures.
void autokol_billiardsWaitsForOde(string task)
{
	location loc = $location[The Haunted Billiards Room];
	remove_property("_auto_billiardsWaitsForOde");
	autokol_raiseStatFloor(loc, "the pool drinks wait for The Ode to Booze (" + my_maxmp() + " max MP, even in gear for MP)", 0);
	autokol_holdForStat(task, loc);		// it never gets as far as the pre-adventure script
}

// An adventure autokol chose, marked for the choice script and the fork's failure handler.
// No turn limit here: autostart turns off autoscend's 50-turns-in-a-zone abort for the session (autokol_play).
// A zone that played no turn with adventures in hand is one the game refuses: left out of autokol_bestZone for the
// rest of this start (kept in memory only, so the next start asks again). KoLmafia's can_adventure and autoscend's
// zone_isAvailable can both say yes to a zone the game won't let us into: on 2026-12-29 grimwiz, with nothing for the
// quests at level 13, was sent to fight for experience in Endless Hell Labyrinth (a Crimbo zone), the game answered
// "You can't get to that area", and autoscend ended its run with 26 adventures in hand.
boolean[location] autokol_zoneRefused;

boolean autokol_fallbackAdventure(location loc, string combat)
{
	set_property("_auto_fallbackZone", loc + "@" + my_turncount());
	set_property("_autokol_gateStat", autokol_zoneGateStat(loc));	// what the zone gate saw (autokol_raiseStatFloor)
	int turn = my_turncount();
	boolean played = autoAdv(loc, combat);		// "" is autoscend's own combat
	if(!played && my_turncount() == turn && my_adventures() > 0)
	{
		autokol_zoneRefused[loc] = true;
		print("autokol: " + loc + " played no turn with " + my_adventures() + " adventures in hand, so it's left out of the zone choice for the rest of this start.", "blue");
	}
	return played;
}

boolean autokol_fallbackAdventure(location loc)
{
	return autokol_fallbackAdventure(loc, "");
}

// ---- The Daily Dungeon, for its fat loot token (user, 2026-12-30: "add the daily dungeon step to both, though it should be
// a shared function so that autodread and autohobo also do it... There is an autoscend option to turn doing the daily on
// each day so tie into that") ----
// auto_forceFatLootToken is that option. In a run autoscend does the dungeon itself every day with it (LX_fatLootToken);
// after the King nothing did, so autokol and the other auto scripts call this at the start of their turns. A token a day,
// 27 for a Gelatinous Cubeling at the vending machine (wiki_cache Gelatinous_Cubeling.md). autoscend's own turn is played
// (LX_dailyDungeonToken): it buys the pole, ring and lockpicks (about 100 Meat each), starts only with the adventures to
// finish, and its choice handler, through autokol_choice.ash, takes each room. About 4 turns with the kit.
boolean autokol_dailyDungeonWanted()
{
	return get_property("auto_forceFatLootToken").to_boolean() && !get_property("dailyDungeonDone").to_boolean() && can_interact()
		&& my_inebriety() <= inebriety_limit();
}

// Plays the day's dungeon to its end, if it's wanted and fits in maxTurns (-1: no limit). Returns the turns it spent.
int autokol_dailyDungeon(string script, int maxTurns)
{
	if(!autokol_dailyDungeonWanted()) return 0;
	item ring = $item[ring of Detect Boring Doors];
	foreach it in $items[eleven-foot pole, ring of Detect Boring Doors, Pick-O-Matic lockpicks]
	{
		if(available_amount(it) == 0) auto_buyUpTo(1, it);
	}
	int need = 1 + ceil(estimateDailyDungeonAdvNeeded());
	if(my_adventures() < need || (maxTurns >= 0 && maxTurns < need))
	{
		autokol_info(script, "The Daily Dungeon takes about " + need + " turns and there are "
			+ (maxTurns >= 0 ? min(maxTurns, my_adventures()) : my_adventures()) + ", so it waits.");
		return 0;
	}
	int start = my_turncount();
	int tokens = item_amount($item[fat loot token]);
	autokol_info(script, "Doing the Daily Dungeon for its fat loot token (auto_forceFatLootToken), about " + need + " turns.");
	string choices = get_property("choiceAdventureScript");
	set_property("choiceAdventureScript", "scripts/autokol/autokol_choice.ash");
	try
	{
		autokol_maximize("mainstat, spell damage percent, moxie, 0.5 hp, 3 dr" + (available_amount(ring) > 0 ? ", +equip " + ring : ""), false);
		for i from 1 to 20		// 15 rooms
		{
			if(get_property("dailyDungeonDone").to_boolean() || (maxTurns >= 0 && my_turncount() - start >= maxTurns)) break;
			if(have_effect($effect[Beaten Up]) > 0)
			{
				autokol_warn(script, "Beaten Up in the Daily Dungeon, so leaving it for today.");
				break;
			}
			autokol_recover(0.9, 100, 150, false);
			int turn = my_turncount();
			string room = get_property("_lastDailyDungeonRoom");
			LX_dailyDungeonToken();
			if(my_turncount() == turn && get_property("_lastDailyDungeonRoom") == room && !get_property("dailyDungeonDone").to_boolean())
			{
				autokol_warn(script, "The Daily Dungeon didn't move on from room " + room + ", so leaving it.");
				break;
			}
		}
	}
	finally
	{
		set_property("choiceAdventureScript", choices);
	}
	autokol_info(script, "The Daily Dungeon took " + (my_turncount() - start) + " turns: "
		+ (item_amount($item[fat loot token]) > tokens ? "a fat loot token, " + item_amount($item[fat loot token]) + " held." : "no token."));
	return my_turncount() - start;
}

// One farming turn, for HP or for an item (user, 2026-12-03: "farming for hp vs items can have a similar path but the
// zones and maximiser and exit strategies will have their sub-paths"). The shared path is here: the turn is marked with
// its goal and played as a fallback adventure, without healing first when skipHeal says so (_auto_lowHpZone, which
// the fork's pre-adventure script and autokol_healToThreshold honour). The goal's own parts stay with the goal: the
// zone and when to stop are the caller's (autokol_lowHpDecide for "hp", the upgrade check's farm target for "item"),
// and the gear and familiar are the pre-adventure script's (autokol_addZoneRegen,
// autokol_lowHpFamiliar), which only an "hp" turn gets. Before this, _auto_lowHpZone was the mark for both, so by the
// code an item turn that skipped the heal also got the HP turn's regen gear and ML cap.
boolean autokol_farmTurn(location zone, string goal, boolean skipHeal, string combat)
{
	set_property("_autokol_farmGoal", goal + "@" + zone + "@" + my_turncount());
	if(skipHeal) set_property("_auto_lowHpZone", zone + "@" + my_turncount());
	return autokol_fallbackAdventure(zone, combat);
}

// ---- Needs: what a bump showed we're short of (user, 2026-11-22) ----
// When we're bumped for lacking something the maximizer can supply, its terms are kept for the zone and added to
// autoscend's baseline statement (auto_maximize_baseline) until the zone is done. autoscend then wears it, and autokol's
// upgrade check, which scores gear with that statement, buys or makes gear for it. For now only the ghost abort says
// what's missing: vanilla's auto_ghost_prep wants more than 9 damage of the elements the ghosts aren't immune to.
// A zone is done when the task that needed it goes on to another zone, or has nothing more to do there.
//   autokol_zoneNeeds = "<ascension>|<location id>:<task>@<terms, with ; for ,>,..."

// The terms vanilla's auto_ghost_prep adds for a zone's ghosts.
string autokol_ghostTerms(location loc)
{
	int[string] m = {"hot": 1, "cold": 1, "spooky": 1, "sleaze": 1, "stench": 1};
	foreach mob, rate in appearance_rates(loc, true)
	{
		if(mob == $monster[none] || rate <= 0 || mob.physical_resistance < 80) continue;
		switch(monster_element(mob))
		{
		case $element[hot]: m["hot"] = 0; m["sleaze"] = 2; m["stench"] = 2; break;
		case $element[cold]: m["cold"] = 0; m["hot"] = 2; m["spooky"] = 2; break;
		case $element[spooky]: m["spooky"] = 0; m["hot"] = 2; m["stench"] = 2; break;
		case $element[sleaze]: m["sleaze"] = 0; m["cold"] = 2; m["spooky"] = 2; break;
		case $element[stench]: m["stench"] = 0; m["sleaze"] = 2; m["cold"] = 2; break;
		}
	}
	string terms = "";
	foreach el in $strings[hot, cold, spooky, sleaze, stench]
	{
		if(m[el] != 0) terms += (terms == "" ? "" : ",") + (10 * m[el]) + el + " dmg";
	}
	return terms;
}

// Whether autoscend's pre-adventure ghost check (vanilla's auto_ghost_prep) would let us into a zone, asked before a task
// goes back there. That check aborts the adventure unless we can hurt the zone's ghosts: one of its iconic damage spells,
// elemental darts, or more than 9 elemental damage, of the elements the ghosts aren't immune to, from the best gear we
// own. Raising the zone's stat gate after each abort didn't stop the retries: autogrim hit the abort 77 times on
// 2026-11-22, once each time its Muscle passed the new gate, with no more elemental damage than before. Same order and
// terms as auto_ghost_prep (autokol_ghostTerms); for a spell, enough max MP to cast it, since it first restores MP.
// weapon: the one autoscend insists on for the quest, if any (autokol_ghostWeapon).
boolean autokol_canHurtGhosts(location loc, item weapon)
{
	if(loc == $location[none] || !is_ghost_in_zone(loc) || in_plumber() || get_property("youRobotBottom").to_int() == 2)
	{
		return true;
	}
	foreach sk in $skills[Saucestorm, Saucegeyser, Fist of the Mummy, Boil, Bilious Burst, Heroic Belch, Smoke Break,
		Fireball Toss, Chill of the Tomb, Lavafava, Pungent Mung, Beanstorm, Hot Foot, Emmental Elemental, Sax of Violence,
		Bacon Ray, Spicy Meatball]
	{
		if(auto_have_skill(sk) && my_maxmp() >= mp_cost(sk))
		{
			return true;
		}
	}
	if(auto_haveDarts() && dartEleDmg())
	{
		return true;
	}
	string terms = autokol_ghostTerms(loc);
	simMaximizeWith(loc, "," + (weapon == $item[none] ? "" : "+equip " + weapon + ",") + terms);
	float bonus = 0;
	foreach el in $strings[hot, cold, spooky, sleaze, stench]
	{
		if(contains_text(terms, el + " dmg")) bonus += simValue(el + " damage");
	}
	return bonus > 9;
}

boolean autokol_canHurtGhosts(location loc)
{
	return autokol_canHurtGhosts(loc, $item[none]);
}

// The weapon autoscend insisted on when it last stopped over a zone's ghosts on this quest ("<zone>;<item number>", kept
// by autokol_noteAbortedTurn). On 2027-01-01 autogrim1 beat the Haunted Billiards Room's ghosts with its best gear, won
// the pool cue, and autoscend then wielded the cue there: under 10 elemental damage with it, while this check, without it,
// kept sending the quest back (user, the same day: yes to counting the weapon autoscend insists on).
item autokol_ghostWeapon(string task, location loc)
{
	string[int] r = split_string(autokol_rec("autokol_ghostWeapons", task), ";");
	return count(r) == 2 && r[0] == loc.to_string() ? r[1].to_int().to_item() : $item[none];
}

void autokol_addNeed(location loc, string task, string terms, string why)
{
	string[string] needs = autokol_lifeMap("autokol_zoneNeedTerms");
	needs[loc.to_string()] = task + "@" + terms.replace_string(",", ";");
	autokol_saveLifeMap("autokol_zoneNeedTerms", needs);
	set_property("_autokol_needAdded", why);
	print("autokol: " + why + ", so " + terms + " goes in the maximizer statement until " + loc + " is done.", "blue");
	// one pull to try to meet it (user, 2026-12-09: "if an addneed fails, do one pull to try and solve it")
	autokol_pullChance(why, terms);
}

// Stuck needs (user, 2026-11-28: "the code that was added to prioritise magic damage needs to be a generic 'stuck
// needing something, acquire it' modifier"): an autoscend quest check that refuses us for want of something gear can
// give names it in the log, and its terms become a need like the ghosts' elemental damage above, so autoscend wears it
// and the upgrade check buys or makes gear for it. Each entry is a log line, the zone, what it wants and the progress
// property that ends the need when it changes (the check is then made again, and refuses again with what's left if
// anything is). The need's task is "stuck:<property>=<value>", which no task's noteNeedProgress matches.
//   - Twin Peak's lodge (prepareForTwinPeak, "Can't complete any task at the Great Overlook Lodge"): +50% item drop not
//     from the familiar for the pantry, 4 stench resistance, and 40% initiative once the other three are done. On
//     2026-11-28 autogrim, at 0% item drop, was left there with only autoscend's stench terms.
//   - A-Boo Peak (L9_aBooPeak, "Nevermind, that peak is too scary!"): a clue's cold and spooky damage against our HP;
//     autogrim was 40 HP short on 2026-11-28.
//   - Sonofa Beach (L12_sonofaBeach and L12_sonofaPrefix, "Something is keeping us from getting a suitable combat rate
//     for [Lobsterfrogmen]"): autoscend goes there only with some +combat (anything over 0), and its Battlefield waits
//     for the Lighthouse, so with none the war stands still. On 2026-12-29 grimwiz, in its first hardcore run without
//     Musk of the Moose or Carlweather's Cantata (softcore perms), reached level 13 with the war at no kills and spent
//     23 turns fighting for experience. User: "farm for a +combat item": the need makes the upgrade check make, buy or
//     farm one (monster bait is 20 red and 15 white pixels at the Crackpot Mystic's Shed). The need is +5, the least a
//     piece gives; more would only save turns. The ninja snowmen's line of the same kind needs no entry: autoscend
//     takes the eXtreme slope instead.
// progress: the zone's progress property (Twin Peak's twinPeakProgress bits).
// HELD BACK: the weights here only say what matters more within a need. What they count for is worked out each time they
// go into a statement (autokol_balancedTerms): every term gets a cap, and all of them together are worth no more than a
// turn, nor than 40% of the statement's score. So a need saved in an earlier version is held to today's rule too.
// Without that one need outweighs everything else (user, 2026-12-15: "prioritising one thing will make compramises that
// break the goal in different ways"; 2026-12-29: "align autokol's stuck needs with this method").
string AUTOKOL_STUCK_LOBSTER = "Something is keeping us from getting a suitable combat rate for [Lobsterfrogmen] in [Sonofa Beach]";
string autokol_stuckTerms(string line, int p)
{
	if(line == "Can't complete any task at the Great Overlook Lodge")
	{
		string terms = "";
		if((p & 2) == 0) terms += ",10item 50max";
		if((p & 1) == 0) terms += ",10stench resistance 4max";
		if(p == 7) terms += ",10initiative 40max";
		return terms == "" ? "" : terms.substring(1);
	}
	if(line == "Nevermind, that peak is too scary!") return "10cold resistance,10spooky resistance,1hp";
	if(line == AUTOKOL_STUCK_LOBSTER) return "10combat 5max";
	return "";
}

// Twin Peak's pantry, unlocked for autoscend (user, 2026-11-30: "add that, light touch to unlock autoscend's path").
// prepareForTwinPeak counts item drop plus food drop without the familiar, as worn when it checks, takes the friars'
// food blessing (+30%) only from 20% up, and buys nothing. So after it refuses the lodge with the pantry still to do,
// use the cheapest potion that brings us to 20% (50% when the blessing is gone) for its next try. On 2026-11-30
// autogrim was at 5-10% with the blessing unused, and a lavender candy heart (+10% item) was 100 Meat in the mall.
void autokol_unlockLodgePantry()
{
	int progress = get_property("twinPeakProgress").to_int();
	if((progress & 2) != 0 || progress == 7) return;		// the pantry is done, or only the initiative test is left
	boolean friars = friars_available() && !get_property("friarsBlessingReceived").to_boolean();
	float target = friars ? 20 : 50;
	float have = item_drop_modifier() + numeric_modifier("Food Drop") - auto_famModifiers("Item Drop");
	if(have >= target) return;
	item best = $item[none];
	int bestPrice = 0;
	foreach it in $items[]
	{
		effect e = effect_modifier(it, "Effect");
		if(e == $effect[none] || item_type(it) != "potion" || have_effect(e) > 0) continue;
		if(numeric_modifier(e, "Item Drop") + numeric_modifier(e, "Food Drop") < target - have || !auto_is_valid(it)) continue;
		int price = item_amount(it) > 0 ? 0 : npc_price(it) > 0 ? npc_price(it) : can_interact() && it.tradeable ? historical_price(it) : 0;
		if(price <= 0 && item_amount(it) == 0) continue;
		if(best == $item[none] || price < bestPrice)
		{
			best = it;
			bestPrice = price;
		}
	}
	if(best == $item[none] || bestPrice > my_meat())
	{
		print("autokol: Twin Peak's pantry needs " + target.to_int() + "% item and food drop, we have " + have.to_int() + "%, and no potion in reach covers it.", "blue");
		return;
	}
	print("autokol: Twin Peak's pantry needs " + target.to_int() + "% item and food drop for autoscend's next try, we have " + have.to_int() + "%, so using a " + best + " (" + bestPrice + " Meat).", "blue");
	if(item_amount(best) == 0) buy(1, best);
	if(item_amount(best) > 0) use(1, best);
}

void autokol_noteStuck(string turnLog)
{
	if(contains_text(turnLog, "Can't complete any task at the Great Overlook Lodge")) autokol_unlockLodgePantry();
	string[string] zoneOf = {"Can't complete any task at the Great Overlook Lodge": "Twin Peak",
		"Nevermind, that peak is too scary!": "A-Boo Peak"};
	zoneOf[AUTOKOL_STUCK_LOBSTER] = "Sonofa Beach";
	string[string] propOf = {"Twin Peak": "twinPeakProgress", "A-Boo Peak": "booPeakProgress",
		"Sonofa Beach": "sidequestLighthouseCompleted"};
	string[string] needs = autokol_lifeMap("autokol_zoneNeedTerms");
	boolean changed = false;
	foreach key, v in needs		// a stuck need ends when its progress property moves
	{
		if(!v.starts_with("stuck:")) continue;
		string[int] f = split_string(v.substring(6, v.index_of("@")), "=");
		if(count(f) == 2 && get_property(f[0]) != f[1])
		{
			remove needs[key];
			changed = true;
			print("autokol: " + key + " has moved on (" + f[0] + " is " + get_property(f[0]) + "), so its maximizer terms come out.", "blue");
		}
	}
	if(changed) autokol_saveLifeMap("autokol_zoneNeedTerms", needs);
	foreach line, zone in zoneOf
	{
		if(!contains_text(turnLog, line)) continue;
		string terms = autokol_stuckTerms(line, get_property(propOf[zone]).to_int());
		string task = "stuck:" + propOf[zone] + "=" + get_property(propOf[zone]);
		if(terms == "" || needs[zone] == task + "@" + terms.replace_string(",", ";")) continue;
		autokol_addNeed(zone.to_location(), task, terms, "autoscend is stuck at " + zone + " (\"" + line + "\")");
	}
}

// One maximizer term ("10cold resistance 5max", "-1ml", "1hp"), as the upgrade check's statementWeights and the needs'
// code read them: an optional sign and weight, the keyword, and an optional cap (max) or floor (min).
record autokol_term
{
	boolean ok;
	float weight;
	string key;
	boolean capped;
	float cap;
};

autokol_term autokol_parseTerm(string raw)
{
	autokol_term t;
	matcher m = create_matcher("^\\s*(-)?([0-9.]+)?\\s*([a-z ]+?)(?:\\s+(-?[0-9.]+)(max|min))?\\s*$", raw.to_lower_case());
	if(!m.find()) return t;
	t.ok = true;
	t.weight = (m.group(1) == "-" ? -1.0 : 1.0) * (m.group(2) == "" ? 1.0 : m.group(2).to_float());
	t.key = m.group(3);
	t.capped = m.group(5) == "max";
	t.cap = t.capped ? m.group(4).to_float() : 0.0;
	return t;
}

// Needs' terms as one list: a modifier more than one need names is kept once, at the largest weight and cap (uncapped
// if any is), so two needs for cold resistance don't add up in the maximizer.
string autokol_mergeTerms(string terms)
{
	string[int] order;
	float[string] weight;
	int[string] cap;
	foreach i, raw in split_string(terms, ",")
	{
		autokol_term t = autokol_parseTerm(raw);
		if(!t.ok) continue;
		string kw = t.key;
		float w = t.weight;
		int c = t.capped ? t.cap.to_int() : -1;
		if(!(weight contains kw))
		{
			order[count(order)] = kw;
			weight[kw] = w;
			cap[kw] = c;
			continue;
		}
		if(w > weight[kw]) weight[kw] = w;
		if(cap[kw] >= 0 && (c < 0 || c > cap[kw])) cap[kw] = c;
	}
	string out = "";
	foreach i, kw in order
	{
		float w = weight[kw];
		string ws = w == w.to_int() ? w.to_int().to_string() : w.to_string();
		out += (out == "" ? "" : ",") + ws + kw + (cap[kw] >= 0 ? " " + cap[kw] + "max" : "");
	}
	return out;
}

// The kit (user, 2026-11-29: "is there a minimum set of equipment that autokol should get in the inventory, item drop
// being one contender", then "do it"): the quest tests autoscend refuses on, from the moment the quest can be reached
// rather than after a refusal, so the upgrade check gets the gear before we arrive (acquire kit when the need is
// known). The kit steers what's acquired, not what's worn: its terms go only into the upgrade check's weights and the
// maximizer question it asks (_autokol_kitTerms, read by autokol_upgrade.ash), as autoscend's own quest code adds them to
// what it wears in those zones. In the baseline they'd be worn everywhere, resistance over Muscle at level 3.
//   - Twin Peak: the lodge's tests (autokol_stuckTerms): +50% item drop not from the familiar, 4 stench resistance,
//     40% initiative. On 2026-11-28 autogrim reached the pantry at 0% item drop.
//   - Mist-Shrouded Peak: 5 cold resistance for the Trapper's climb.
//   - The Feeding Chamber: +5% item drop from gear, from level 12 until the orchard is done (user, 2026-11-30:
//     "prioritise a +5 item drop at the level where this quest opens if its not available in gear"). Each gland must
//     drop before the last one's 10-turn stench runs out or the chain starts again; autogrim went through at +5%.
// The kit's terms in the order the quests come: the Trapper, Twin Peak's tests in the lodge's order, then the orchard.
// Not A-Boo Peak (user, 2026-12-03: "remove the duplicate a-boo requirements"): the kit had cold and spooky resistance
// at 5 each, but autoscend's test there is a clue's damage against our HP, with no resistance that passes it. Its one
// list is autokol_stuckTerms' (resistance without a cap, and HP), from the first refusal, which costs no turn.
// Not the Haunted Kitchen: its 9 hot and 9 stench only put it off, and autoscend goes in without them when nothing else
// is left (autogrim did its 10 Kitchen turns at 0/0).
// Each entry is "<zone>|<one term>". allPending lists every test as if no quest were done yet, as at the
// start of an ascension (for tests/test_autokol_kit.ash).
string[int] autokol_kitNeeds(boolean allPending)
{
	string[int] kit;
	if(allPending || (my_level() >= 8 && internalQuestStatus("questL08Trapper") >= 0 && get_property("questL08Trapper") != "finished"))
	{
		kit[count(kit)] = "Mist-Shrouded Peak|10cold resistance 5max";
	}
	boolean highlands = allPending || (my_level() >= 9 && internalQuestStatus("questL09Topping") >= 0 && get_property("questL09Topping") != "finished");
	int tp = allPending ? 0 : get_property("twinPeakProgress").to_int();
	if(highlands && tp < 15)
	{
		foreach i, t in split_string(autokol_stuckTerms("Can't complete any task at the Great Overlook Lodge", tp), ",")
		{
			if(t != "") kit[count(kit)] = "Twin Peak|" + t;
		}
		if(allPending) kit[count(kit)] = "Twin Peak|" + autokol_stuckTerms("Can't complete any task at the Great Overlook Lodge", 7);
	}
	if(allPending || (my_level() >= 12 && internalQuestStatus("questL12War") >= 0 && get_property("questL12War") != "finished"
		&& get_property("sidequestOrchardCompleted") == "none"))
	{
		kit[count(kit)] = "The Feeding Chamber|10item 5max";
	}
	return kit;
}

int autokol_termCap(string term)
{
	return autokol_parseTerm(term).cap.to_int();
}

// Whether the gate a kit entry is for would pass: what autoscend's own speculative provider for it says we can reach
// with the gear we have and the buffs it can get, as its quest code tests (the lodge leaves the familiar's item drop
// out). A gate an earlier ascension passed with buffs needs no more gear.
float autokol_kitReaches(string entry)
{
	location loc = entry.substring(0, entry.index_of("|")).to_location();
	string term = entry.substring(entry.index_of("|") + 1);
	autokol_term t = autokol_parseTerm(term);
	if(!t.ok) return 0;
	string kw = t.key;
	int cap = t.cap.to_int();
	if(kw == "item") return provideItem(cap, loc, true, true) - auto_famModifiers("Item Drop");
	if(kw == "initiative") return provideInitiative(cap, loc, true, true);
	if(kw == "meat") return provideMeat(cap, loc, true, true);
	matcher el = create_matcher("^(hot|cold|spooky|stench|sleaze) resistance$", kw);
	if(el.find())
	{
		element e = el.group(1).to_element();
		int [element] goal;
		goal[e] = cap;
		return provideResistances(goal, loc, true, true, true)[e];
	}
	return 0;
}

// One stat at a time (user, 2026-11-29: "we cant ask for everything at once or you end up with nothing, get each stat
// one at a time"), over every blocker (the same day: "you need to not stop at one but check all blockers"): each gate
// that wouldn't pass yet (autokol_kitReaches) is listed, and each upgrade check is given the next of them in turn, so
// one the check can't get gear for (Twin Peak's +50% item drop on autogrim, gear reaching 5) doesn't hold the others
// back. Run when the upgrade check is due, just before it.
string[int] autokol_kitBlockers(boolean allPending)
{
	string[int] blockers;
	foreach i, entry in autokol_kitNeeds(allPending)
	{
		float reach = autokol_kitReaches(entry);
		if(reach < autokol_termCap(entry.substring(entry.index_of("|") + 1)))
		{
			blockers[count(blockers)] = entry + "|" + reach.to_int();
		}
	}
	return blockers;
}

void autokol_noteKit()
{
	string[int] blockers = autokol_kitBlockers(false);
	string pick = "";
	string list = "";
	if(count(blockers) > 0)
	{
		int n = get_property("_autokol_kitNext").to_int();
		set_property("_autokol_kitNext", n + 1);
		pick = blockers[n % count(blockers)];
		foreach i, b in blockers
		{
			string[int] f = split_string(b, "\\|");
			list += (list == "" ? "" : "; ") + f[0] + " " + f[1] + " (reach " + f[2] + ")";
		}
	}
	string terms = pick == "" ? "" : split_string(pick, "\\|")[1];
	boolean same = terms == get_property("_autokol_kitTerms");
	set_property("_autokol_kitTerms", terms);
	set_property("_autokol_kitGate", pick);		// with its zone and what we reach, for autokol_gateGear
	if(terms == "")
	{
		if(!same) print("autokol: every quest gate ahead would pass, so the upgrade check scores as autoscend wears.", "blue");
		return;
	}
	print("autokol: the kit's blockers: " + list + ". This check goes for " + terms + ".", "blue");
}

// A figure autoscend's providers ask for and don't reach ("Trying to provide 850 initiative") is not a need (user,
// 2026-12-25: "Saving time is not a need, it's a like", "Likes can be acquired based on their benefit"). From 2026-11-29 it
// was recorded as one, and grimwiz farmed infernal insoles and a worn tophat for about 57 turns ahead of its quests for the
// Defiled Alcove's initiative, a zone it was already fighting in. A need is what stops a quest: a refusal
// (autokol_stuckTerms), ghosts we can't hurt, a hold. The upgrade check weighs the rest with the statement's own weights.

// After a task ran: a zone it needed something for is done once it goes on elsewhere or has nothing more there.
void autokol_noteNeedProgress(string task, boolean spent, boolean result)
{
	string[string] needs = autokol_lifeMap("autokol_zoneNeedTerms");
	boolean changed = false;
	foreach key, v in needs
	{
		if(v.substring(0, max(0, v.index_of("@"))) != task) continue;
		location loc = key.to_location();
		if((spent && my_location() != loc) || (!spent && !result))
		{
			remove needs[key];
			changed = true;
			print("autokol: " + task + " is done with " + loc + ", so its maximizer terms come out.", "blue");
		}
	}
	if(changed) autokol_saveLifeMap("autokol_zoneNeedTerms", needs);
}

// Every zone's need in force, as one list of terms (autokol_zoneNeedTerms holds "<task>@<terms with ; for ,>" a zone).
string autokol_needTerms()
{
	string terms = "";
	foreach key, v in autokol_lifeMap("autokol_zoneNeedTerms")
	{
		terms += (terms == "" ? "" : ",") + v.substring(v.index_of("@") + 1).replace_string(";", ",");
	}
	return terms;
}

// autokol's MP and HP regen terms (user, 2026-12-20: "try regen mp at 10 and hp at 1 by default"; autokol_regenWeights
// overrides), each capped at what there is to regenerate (user: "measure the current stat versus max"): with now, max
// less current, and for HP less what our HP-restoring familiar gives back in a fight, if it's the one out
// (autokol_petHealPerFight); regen past that is wasted this turn. Without now, the cap is the whole max, for valuing gear
// for the run (the upgrade check and the gear pull), not the moment. The maximizer takes no cap on "mp regen" (it is two
// modifiers: "max must follow a modifier", which stopped grimwiz's run on 2026-12-20), so each goes in as its min and
// max halves at half the weight, each capped: their average, the regen a turn, is then capped too.
float autokol_petHealPerFight();
float autokol_meatPerHp();
float autokol_meatPerMp();
string autokol_regenWeights(boolean now)
{
	// priced like every other gear term (autokol_gearStatement): an MP at the cheapest MP we can buy, an HP at the cheapest
	// heal, and the HP farm's the same (user, 2026-12-21: "regen and hp farm should be the same"); autokol_regenWeights
	// still overrides
	string regen = get_property("autokol_regenWeights");
	if(regen == "") regen = to_string(max(0.01, autokol_meatPerMp()), "%.2f") + "mp regen," + to_string(max(0.01, autokol_meatPerHp()), "%.2f") + "hp regen";
	float pet = (now && my_familiar() == autokol_hpFamiliar()) ? max(0.0, autokol_petHealPerFight()) : 0.0;
	string out = "";
	foreach i, raw in split_string(regen, ",")
	{
		autokol_term t = autokol_parseTerm(raw);
		if(!t.ok) continue;
		float room = -1;
		if(t.key == "mp regen") room = my_maxmp() - (now ? my_mp() : 0);
		if(t.key == "hp regen") room = my_maxhp() - (now ? my_hp() + pet : 0);
		if(room < 0 && t.key != "mp regen" && t.key != "hp regen")
		{
			out += (out == "" ? "" : ",") + raw;
			continue;
		}
		int cap = max(0, round(room));
		if(t.capped) cap = min(cap, round(t.cap));
		string half = to_string(t.weight / 2, "%.2f");
		out += (out == "" ? "" : ",") + half + t.key + " min " + cap + "max," + half + t.key + " max " + cap + "max";
	}
	return out;
}

// A statement with autokol's regen terms (autokol_regenWeights) in place of its own MP and HP regen terms.
string autokol_withRegen(string stmt, boolean now)
{
	string out = "";
	foreach i, raw in split_string(stmt, ",")
	{
		autokol_term t = autokol_parseTerm(raw);
		if(t.ok && $strings[mp regen, hp regen, mp regen min, mp regen max, hp regen min, hp regen max] contains t.key) continue;
		out += (out == "" ? "" : ",") + raw;
	}
	return out + "," + autokol_regenWeights(now);
}

// autoscend's default statement with autokol's regen terms. The fork's 8 MP regen (12 under 2,000 Meat, 3 for Saucerors
// and Pastamancers) and no HP regen ranked the grubby wool gloves (3-5 HP and MP a turn) under a hoverboard on life 118's
// day 1, which bought 16,830 Meat of tonics; the gear pull's Meat prices (MP regen 42.5, HP regen 9.34, uncapped, against
// a point worth 0.20 Meat a turn) made regen outweigh everything else (user: "maximising one thing at the cost of
// everything"). Dark Gyffte, where HP is the resource, keeps autoscend's.
string autokol_defaultStatement(boolean now)
{
	string base = defaultMaximizeStatement();
	return in_darkGyffte() ? base : autokol_withRegen(base, now);
}

// The baseline statement autokol sets (now: this turn's regen caps), or "" when the player's own stands: autokol's
// default (autokol_defaultStatement) while the player's own is autoscend's default, with the needs added. The player's
// own baseline (or "" for autoscend's default) is kept in autokol_baselineUser and put back in the tower, when it's
// "disabled", or when it's their own and there are no needs.
string autokol_balancedTerms(string base, string terms);
string autokol_baselineFor(boolean now)
{
	string user = get_property("autokol_baselineUser");
	string extras = autokol_needTerms();
	boolean mine = user == "" || user.to_lower_case() == "default";
	if((extras == "" && !mine) || user.to_lower_case() == "disabled" || autokol_inTower()) return "";
	string base = mine ? autokol_defaultStatement(now) : user;
	// the needs' terms are hints, each kept within the balance cap against the statement (autokol_balancedTerms)
	return base + (extras == "" ? "" : "," + autokol_balancedTerms(base, autokol_mergeTerms(extras)));
}

// autoscend's baseline statement, kept up to date each turn (autokol_baselineFor).
void autokol_applyNeeds()
{
	string set = get_property("autokol_baselineSet");
	string cur = get_property("auto_maximize_baseline");
	if(cur != set) set_property("autokol_baselineUser", cur);
	string stmt = autokol_baselineFor(true);
	if(stmt == "")
	{
		if(set != "" && cur == set) set_property("auto_maximize_baseline", get_property("autokol_baselineUser"));
		remove_property("autokol_baselineSet");
		return;
	}
	set_property("auto_maximize_baseline", stmt);
	set_property("autokol_baselineSet", stmt);
}

// A turn that stopped before its fight: vanilla's pre-adventure script (auto_ghost_prep) aborts the run in a zone of
// ghosts we can't hurt. The zone's bar goes to our main stat + 1 (user, 2026-11-22), and the zone becomes the task's,
// so the task waits behind it until we've levelled. autostart calls this when autoscend stops during a turn.
// An abort during a turn that autokol works around, true if it was one (autostart restarts only then): autoscend's ghost
// check stopped before a zone whose ghosts we can't hurt. The zone goes on the task's record, so autokol_taskAllowed
// skips the task until we can hurt them (autokol_canHurtGhosts), its gate goes up, and the elemental damage they need
// goes in the statement. The same abort again at the same turn means the workaround didn't work, so it isn't one.
boolean autokol_noteAbortedTurn()
{
	location loc = my_location();
	string task = get_property("_autokol_currentTask");
	remove_property("_autokol_currentTask");
	if(loc == $location[none] || !is_ghost_in_zone(loc)) return false;
	item weapon = get_property("_auto_maximize_equip_weapon").to_item();
	if(!autokol_firstAbort(my_turncount() + "@" + loc + (weapon == $item[none] ? "" : "@" + weapon))) return false;
	if(task != "") autokol_noteTaskZone(task, loc);
	if(task != "") autokol_setRec("autokol_ghostWeapons", task, weapon == $item[none] ? "" : loc + ";" + weapon.to_int());
	autokol_raiseStatFloor(loc, "autoscend stopped before going into " + loc + " because we can't hurt its ghosts", 0);
	if(task != "") autokol_addNeed(loc, task, autokol_ghostTerms(loc).replace_string(" dmg", " dmg 10max"), "we can't hurt the ghosts in " + loc);
	return true;
}

// A fingerprint of quest progress: KoLmafia's quest steps and progress counters, as the fork's auto_questFingerprint
// (b9a98516, "abort a zone only when stuck, not when slow"). A change means a quest moved.
string autokol_questFingerprint()
{
	string fp = "";
	foreach prop in $strings[
		blackForestProgress, booPeakProgress, chasmBridgeProgress, controlRoomUnlock, currentExtremity,
		cyrptAlcoveEvilness, cyrptCrannyEvilness, cyrptNicheEvilness, cyrptNookEvilness, cyrptTotalEvilness,
		desertExploration, fratboysDefeated, gnasirProgress, hiddenApartmentProgress, hiddenBowlingAlleyProgress,
		hiddenHospitalProgress, hiddenOfficeProgress, hiddenTavernUnlock, hippiesDefeated, lowerChamberUnlock,
		manorDrawerCount, middleChamberUnlock, oilPeakProgress, palindomeDudesDefeated, pyramidPosition,
		questG01Meatcar, questG02Whitecastle, questG03Ego, questG04Nemesis, questG05Dark, questG06Delivery,
		questG07Myst, questG08Moxie, questG09Muscle, questL02Larva, questL03Rat, questL04Bat, questL05Goblin,
		questL06Friar, questL07Cyrptic, questL08Trapper, questL09Topping, questL10Garbage, questL11Black,
		questL11Business, questL11Curses, questL11Desert, questL11Doctor, questL11MacGuffin, questL11Manor,
		questL11Palindome, questL11Pyramid, questL11Ron, questL11Shen, questL11Spare, questL11Worship,
		questL12HippyFrat, questL12War, questL13Final, questL13Warehouse, questM01Untinker, questM02Artist,
		questM03Bugbear, questM05Toot, questM06Gourd, questM07Hammer, questM08Baker, questM09Rocks, questM10Azazel,
		questM11Postal, questM12Pirate, questM13Escape, questM14Bounty, questM15Lol, questM16Temple, questM17Babies,
		questM18Swamp, questM19Hippy, questM20Necklace, questM21Dance, questM22Shirt, questM23Meatsmith, questM24Doc,
		questM25Armorer, questM26Oracle, sidequestArenaCompleted, sidequestFarmCompleted, sidequestJunkyardCompleted,
		sidequestLighthouseCompleted, sidequestNunsCompleted, sidequestOrchardCompleted, spookyravenRecipeUsed,
		twinPeakProgress, warProgress, zeppelinProtestors]
	{
		fp += get_property(prop) + "|";
	}
	return fp;
}

// The turn a quest last moved (_autokol_questProgressTurn), kept before each turn by autokol_betweenTurns and again
// when a turn stops, so that turn's own progress counts.
int autokol_turnsSinceQuestMoved()
{
	string fp = autokol_questFingerprint();
	if(fp != get_property("_autokol_questFingerprint") || get_property("_autokol_questProgressTurn") == "")
	{
		set_property("_autokol_questFingerprint", fp);
		set_property("_autokol_questProgressTurn", my_turncount());
	}
	return my_turncount() - get_property("_autokol_questProgressTurn").to_int();
}

// autoscend's quest code has a few turn caps of its own, outside adventureFailureHandler (which autokol already
// overrides): L11_palindome aborts after its turn once Inside the Palindome has had over 30 turns ("spent too many
// turns in the Palindome"). It's a fuse against being stuck, but it fires while the quest is moving: on 2026-11-29
// grimwiz's 32nd Palindome turn found the photograph of a dog, the last one it needed, and the day stopped there (user:
// "teach it about quests progressing, its a known autoscend bug. work around it"). The abort's text never reaches the
// session log, so the cap is told by its zone and turn count. Worked around (run again) while a quest has moved within
// auto_stuckTurns turns (25, the fork's fuse); past that it's taken as stuck and the day stops. The Black Forest (30)
// and Cobb's Knob Laboratory (20) caps abort before their turn, so a run again can't get past them, and they aren't
// listed. The same stop at the same turn again isn't worked around.
boolean autokol_noteQuestTurnCap()
{
	location loc = my_location();
	boolean capped = loc == $location[Inside the Palindome] && loc.turns_spent > 30;
	if(!capped) return false;
	int since = autokol_turnsSinceQuestMoved();
	int stuck = get_property("auto_stuckTurns") == "" ? 25 : get_property("auto_stuckTurns").to_int();
	if(since >= stuck)
	{
		print("autokol: autoscend stopped for too many turns in " + loc + " (" + loc.turns_spent
			+ "), and no quest has moved for " + since + " turns, so it's stuck.", "blue");
		return false;
	}
	if(!autokol_firstAbort(my_turncount() + "@" + loc + "@turncap")) return false;
	print("autokol: autoscend stopped for too many turns in " + loc + " (" + loc.turns_spent + "), but a quest moved "
		+ (since == 0 ? "this turn" : since + " turns ago") + ", so it plays on.", "blue");
	return true;
}

// HP (hp true) or MP a paid rest gives: the dwelling's (autoscend_restoration.txt) plus Bonus Resting HP or MP.
float autokol_restGives(boolean hp)
{
	__RestorationMetadata[string] known = __restoration_methods();
	string dwelling = get_dwelling().to_string().to_lower_case();
	if(!(known contains dwelling)) dwelling = "big rock";
	return hp ? known[dwelling].hp_restored + numeric_modifier("Bonus Resting HP")
		: known[dwelling].mp_restored + numeric_modifier("Bonus Resting MP");
}

float autokol_restHp()
{
	return autokol_restGives(true);
}

// Out of Ronin, everything in Hagnk's is free to use (autokol_emptyStorage, autokol_common.ash). That's at turn 1000 or,
// far more often, when the King is freed (runs 94 and 96 passed turn 1000 first; run 100 ended with it all still in
// Hagnk's). Moved out of the fork (user, 2026-11-22: "emptying hagnk when ronin ends looks like it's also an autokol task").
void autokol_emptyStorageWhenFree()
{
	autokol_emptyStorage("autokol");
}

// The Misshapen Animal Skeleton, a long-term goal: its bone piles are opened for parts, not sold.
boolean autokol_wantBonePet()
{
	return !have_familiar($familiar[Misshapen Animal Skeleton]) && item_amount($item[misshapen animal skeleton]) == 0
		&& auto_is_valid($item[pile of dusty animal bones]);
}

// What a drop is worth when sold: its autosell, or its mall price once we sell in the mall (auto_mallSelling) and it
// would sell there (above 100 Meat and at least twice its autosell).
int autokol_dropSaleValue(item it)
{
	int sell = autosell_price(it);
	if(it == $item[pile of dusty animal bones] && autokol_wantBonePet())
	{
		return sell;
	}
	if(it == $item[rat whisker] && get_property("questM02Artist") == "finished")
	{
		return 50;			// the Pretentious Artist buys them for 50 Meat each once his quest is done
	}
	if(get_property("auto_mallSelling").to_boolean() && is_tradeable(it))
	{
		int mall = historical_price(it);
		if(mall > 100 && mall >= 2 * sell)
		{
			return mall;
		}
	}
	return sell;
}

// Per turn in a zone, from KoL's appearance rates: the monsters' attack, which stat gains follow, and what they're
// worth in Meat (base Meat with our Meat drop bonus, plus ordinary drops with our item drop bonus at sale value, or
// food and drink at the adventures they add, autokol_consumableDropValue).
float autokol_zoneExpScore(location loc)
{
	float score = 0;
	foreach mob, rate in appearance_rates(loc, false)
	{
		if(mob != $monster[none] && rate > 0)
		{
			score += rate / 100.0 * monster_attack(mob);
		}
	}
	return score;
}

// What a turn is worth in Meat with `meat` on hand, as the grimwiz fork's auto_turnValue (auto_acquire.ash) has it, so
// autokol has it on vanilla too: a tenth of the Meat on hand and at least 500 in a run, 800 once the King is freed.
float autokol_turnValue(int meat)
{
	if(get_property("auto_turnValue") != "") return get_property("auto_turnValue").to_float();
	if(can_interact()) return 800.0;
	return max(500.0, meat / 10.0);
}

// Food and drink a zone drops count in its value for the adventures they add (user, 2026-11-23: "add drops to a zone's
// value"). The cheapest fill an NPC sells gives about 1 adventure per stomach or liver point (day-old beer, fortune
// cookie, pickled egg), and on 2026-11-23 autogrim's liver went 10 points of 14 on day-old beer. So a drop is worth its
// adventures beyond its size at a turn's value (autokol_turnValue), or its sale value if that's more, while today's
// stomach or liver has room that food or drink on hand doesn't already fill.
// It's never worth more than buying the same adventures (user, 2026-11-25: "apply the ceiling, so dropped food is
// priced no more than bought"): autogrim fills its liver with overpriced beer, 2 adventures for 100 Meat, so a bottle
// of popskull (3 adventures) is worth at most 150, not the 500 of its 1 extra adventure at the turn value.

// Whether today's stomach ("food") and liver ("booze") have room that what's on hand doesn't fill.
boolean[string] autokol_organsOpen()
{
	boolean[string] open;
	int food = 0;
	int booze = 0;
	foreach it, n in get_inventory()
	{
		if(it.fullness > 0) food += n * it.fullness;
		if(it.inebriety > 0) booze += n * it.inebriety;
	}
	if(fullness_limit() - my_fullness() > food) open["food"] = true;
	if(inebriety_limit() - my_inebriety() > booze) open["booze"] = true;
	return open;
}

// Meat an adventure costs from the cheapest food ("food") or drink ("booze") an NPC sells us now, 0 if none does. Worked
// out once a turn, since a zone's value asks for it for every drop.
float[string] autokol_boughtAdvCache;
int autokol_boughtAdvTurn = -1;
float autokol_meatPerBoughtAdventure(string organ)
{
	if(autokol_boughtAdvTurn != my_turncount())
	{
		clear(autokol_boughtAdvCache);
		autokol_boughtAdvTurn = my_turncount();
	}
	if(autokol_boughtAdvCache contains organ) return autokol_boughtAdvCache[organ];
	float best = 0;
	foreach it in $items[]
	{
		if((organ == "food" ? it.fullness : it.inebriety) <= 0 || it.levelreq > my_level() || npc_price(it) <= 0
			|| isSpeakeasyDrink(it) || !auto_is_valid(it))
		{
			continue;
		}
		float adv = autokol_avgAdventures(it);
		if(adv <= 0) continue;
		float per = npc_price(it) / adv;
		if(best == 0 || per < best) best = per;
	}
	autokol_boughtAdvCache[organ] = best;
	return best;
}

// The HP or MP a food or drink restores, from KoLmafia's notes on it ("8-10 MP, BEER, CANNED" for Imp Ale): the average,
// 0 if it restores none.
float autokol_consumableRestores(item it, string what)
{
	matcher m = create_matcher("(\\d+)(?:-(\\d+))?\\s*" + what + "\\b", it.notes);
	if(!m.find()) return 0;
	float low = m.group(1).to_float();
	float high = m.group(2) == "" ? low : m.group(2).to_float();
	return (low + high) / 2;
}

// Meat a turn of an effect costs from the cheapest item that gives it, at its NPC price or else the mall's last price;
// 0 if nothing sold gives it. Built once a run (every item is looked at).
float[effect] autokol_effectTurnCosts;
boolean autokol_effectTurnCostsBuilt = false;
float autokol_effectTurnPrice(effect e)
{
	if(!autokol_effectTurnCostsBuilt)
	{
		foreach it in $items[]
		{
			effect gives = effect_modifier(it, "Effect");
			if(gives == $effect[none]) continue;
			float turns = numeric_modifier(it, "Effect Duration");
			if(turns <= 0) continue;
			int price = npc_price(it);
			if(price <= 0 && it.tradeable) price = historical_price(it);
			if(price <= 0) continue;
			float per = price / turns;
			if(!(autokol_effectTurnCosts contains gives) || per < autokol_effectTurnCosts[gives]) autokol_effectTurnCosts[gives] = per;
		}
		autokol_effectTurnCostsBuilt = true;
	}
	return (autokol_effectTurnCosts contains e) ? autokol_effectTurnCosts[e] : 0;
}

// What a food or drink gives beyond its adventures, in Meat (user, 2026-11-26: "improve the food/drink code to consider
// effects", after Imp Ale's 8-10 MP came out worth about as much as the liver space a bought beer would use): the HP
// and MP it restores at the cheapest an NPC sells them (autokol_meatPerHp, autokol_meatPerMp), and its effect's turns at
// what that effect costs to buy (autokol_effectTurnPrice).
float autokol_consumableExtras(item it)
{
	float value = autokol_consumableRestores(it, "HP") * autokol_meatPerHp()
		+ autokol_consumableRestores(it, "MP") * autokol_meatPerMp();
	effect e = effect_modifier(it, "Effect");
	if(e != $effect[none]) value += numeric_modifier(it, "Effect Duration") * autokol_effectTurnPrice(e);
	return value;
}

float autokol_consumableDropValue(item it, boolean[string] open)
{
	int size = it.fullness > 0 ? it.fullness : it.inebriety;
	if(size <= 0 || !(open contains (it.fullness > 0 ? "food" : "booze")) || it.levelreq > my_level() || !auto_is_valid(it))
	{
		return 0;
	}
	float extra = autokol_avgAdventures(it) - size;
	float value = max(0.0, extra) * autokol_turnValue(my_meat());
	float bought = autokol_meatPerBoughtAdventure(it.fullness > 0 ? "food" : "booze");
	if(bought > 0) value = min(value, autokol_avgAdventures(it) * bought);
	value += autokol_consumableExtras(it);		// its HP, MP and effect
	// never worth more than the mall charges for one
	int mall = it.tradeable ? historical_price(it) : 0;
	return mall > 0 ? min(value, mall.to_float()) : value;
}

// The chance one fight gives a drop, at our item drop bonus: ordinary drops ("") scale with it, "n" ones don't, and the
// rest (pickpocket-only, conditional or otherwise special) count as 0. Shared by the Meat value of a zone and the
// upgrade check's drop zones (bestDropZone).
// KoLmafia's drop types (data/monsters.txt): "" and "n" (can't be pickpocketed) are scaled by item drop, "f" is a fixed
// rate that item drop doesn't change; "c" (conditional), "p" (pickpocket only) and the rest count as 0. Until
// 2026-12-17 "n" was taken as fixed and "f" as 0, undervaluing most drops (sea plan, PLAN_UNIFIED_GOALS.md).
float autokol_dropChance(float rate, string type, float itemBonus)
{
	if(type == "f") return min(1.0, rate / 100.0);
	if(type != "" && type != "n") return 0;
	return min(1.0, rate / 100.0 * itemBonus);
}

float autokol_zoneMeatPerTurn(location loc)
{
	float meatBonus = 1.0 + numeric_modifier("Meat Drop") / 100.0;
	float itemBonus = 1.0 + numeric_modifier("Item Drop") / 100.0;
	boolean[string] open = autokol_organsOpen();
	float value = 0;
	foreach mob, rate in appearance_rates(loc, false)
	{
		if(mob == $monster[none] || rate <= 0)
		{
			continue;
		}
		float perFight = meat_drop(mob) * meatBonus;
		foreach i, d in item_drops_array(mob)
		{
			float chance = autokol_dropChance(d.rate, d.type, itemBonus);
			if(chance > 0) perFight += chance * max(autokol_dropSaleValue(d.drop), autokol_consumableDropValue(d.drop, open));
		}
		value += rate / 100.0 * perFight;
	}
	return value;
}

// ---- Side quests, from the grimwiz fork (user, 2026-11-22: moved out of autoscend so autokol works on vanilla) ----
boolean autokol_sideQuestHandIns();

// Side quests instead of powerlevelling. A character with no scaling zone, Chateau or free fights (a first life, any
// bare account) has nothing to powerlevel with, and LX_attemptPowerLevel used to give up and end the day with turns
// left. Low-level side quests pay in items, Meat and a familiar while their fights still give the experience, so
// adventure where the most of them are open: zones are ranked by open goals, then by recommended stat (more
// experience), then by name.

int autokol_sideQuestGoals(location loc)
{
	int goals = 0;
	boolean artist = internalQuestStatus("questM02Artist") == 0;
	boolean gourd = internalQuestStatus("questM06Gourd") == 0 && get_property("gourdItemCount").to_int() <= 5
		&& item_amount(autokol_gourdItem()) < get_property("gourdItemCount").to_int();
	switch(loc)
	{
	case $location[The Outskirts of Cobb's Knob]:
		if(artist && item_amount($item[pretentious paintbrush]) == 0) goals += 1;
		if(gourd && autokol_gourdItem() == $item[Knob Goblin firecracker]) goals += 1;
		break;
	case $location[The Haunted Pantry]:
		if(artist && item_amount($item[pretentious palette]) == 0) goals += 1;
		if(gourd && autokol_gourdItem() == $item[razor-sharp can lid]) goals += 1;
		break;
	case $location[The Sleazy Back Alley]:
		if(artist && item_amount($item[pail of pretentious paint]) == 0) goals += 1;
		if(gourd && autokol_gourdItem() == $item[spider web]) goals += 1;
		break;
	case $location[The Skeleton Store]:
		if(internalQuestStatus("questM23Meatsmith") == 0 && item_amount($item[Check to the Meatsmith]) == 0) goals += 1;
		break;
	// The Haunted Conservatory isn't one: the bone pet is a background goal (user, 2026-11-19). Its 100 random parts take
	// about 500 piles, so as a side quest it would hold the Conservatory for ~800 turns at ~5 Meat a turn. Piles are
	// still opened whenever the Conservatory comes up for other reasons.
	case $location[Madness Bakery]:
		if(internalQuestStatus("questM25Armorer") >= 0 && internalQuestStatus("questM25Armorer") < 4) goals += 1;
		break;
	case $location[The Degrassi Knoll Garage]:
		if(internalQuestStatus("questM01Untinker") == 0 && item_amount($item[rusty screwdriver]) == 0) goals += 1;
		break;
	}
	return goals;
}

// Presses the button of the first form on a page, sending its hidden fields. The Artist and the Captain of the Gourd
// first tell you about the job, and only the button takes it. "" if the page has no form.
string autokol_pressPageButton(string page)
{
	matcher form = create_matcher("(?s)<form action=\"?([^\" >]+)\"?[^>]*>(.*?)</form>", page);
	if(!form.find())
	{
		return "";
	}
	string url = form.group(1);
	matcher field = create_matcher("<input type=\"?hidden\"? name=\"?([^\" >]+)\"? value=\"?([^\" >]+)\"?", form.group(2));
	while(field.find())
	{
		url += (url.contains_text("?") ? "&" : "?") + field.group(1) + "=" + field.group(2);
	}
	return visit_url(url);
}

// start the side quests that are open, and hand in whatever is complete. True if a hand-in happened.
boolean autokol_sideQuestsStartAndFinish()
{
	if(internalQuestStatus("questM02Artist") == -1)
	{
		visit_url("place.php?whichplace=town_wrong&action=townwrong_artist_noquest&getquest=1");
	}
	// KoLmafia only follows the Gourd at its old address (town_right.php), so it never sees the quest start at the Gourd
	// Tower. The tower is Noisy while the job is on offer and Quiet once it's taken: record that the way KoLmafia would.
	if(internalQuestStatus("questM06Gourd") == -1 && !get_property("_auto_gourdLooked").to_boolean())
	{
		string town = visit_url("place.php?whichplace=town_right");
		if(town.contains_text("townright_gourd_loud"))
		{
			autokol_pressPageButton(visit_url("place.php?whichplace=town_right&action=townright_gourd_loud"));
			town = visit_url("place.php?whichplace=town_right");
		}
		if(town.contains_text("townright_gourd_quiet"))
		{
			set_property("questM06Gourd", "started");
			set_property("gourdItemCount", 5);
		}
		else
		{
			set_property("_auto_gourdLooked", true);	// no Gourd Tower job today
		}
	}
	startMeatsmithSubQuest();
	startArmorySubQuest();

	return autokol_sideQuestHandIns();
}

// Handing in a finished side quest costs no turn, so autokol does it every loop (autokol_sideQuestHandInsTask) rather than waiting for a quiet moment.
boolean autokol_sideQuestHandIns()
{
	boolean done = false;
	// The guild's meatcar quest stays "started" after the meatcar is built until Paco sees it, and his next quest opens
	// Whitey's Grove. Both are free visits; autoscend otherwise waits for the Palindome to open the Grove (it only visits
	// Paco in its Monkey's Paw bedtime branch), so a slow character gets white snake skin and the stew's parts much
	// earlier this way (user, 2026-11-19).
	if(guild_store_available() && item_amount($item[bitchin' meatcar]) > 0 && internalQuestStatus("questG01Meatcar") == 0)
	{
		auto_log_info("Showing Paco the meatcar to finish the guild's meatcar quest.", "blue");
		visit_url("guild.php?place=paco");
		done = true;
	}
	if(guild_store_available() && get_property("questG01Meatcar") == "finished" && internalQuestStatus("questG02Whitecastle") < 0)
	{
		auto_log_info("Taking Paco's next quest, which opens Whitey's Grove.", "blue");
		// his offer is a choice (930, Another Errand I Mean Quest): left open, it blocks every page after it. Option 1
		// takes the quest, as autoscend's Monkey's Paw bedtime branch does.
		visit_url("guild.php?place=paco");
		run_choice(1);
		done = true;
	}
	if(internalQuestStatus("questM02Artist") == 0 && item_amount($item[pretentious paintbrush]) > 0
		&& item_amount($item[pretentious palette]) > 0 && item_amount($item[pail of pretentious paint]) > 0)
	{
		auto_log_info("Taking the Pretentious Artist his tools.", "blue");
		string page = visit_url("place.php?whichplace=town_wrong&action=townwrong_artist_quest");
		if(internalQuestStatus("questM02Artist") == 0)
		{
			autokol_pressPageButton(page);		// in case he asks first, as he does when offering the job
		}
		done = true;
	}
	if(internalQuestStatus("questM06Gourd") == 0 && get_property("gourdItemCount").to_int() <= 5
		&& item_amount(autokol_gourdItem()) >= get_property("gourdItemCount").to_int())
	{
		auto_log_info("Taking the Captain of the Gourd his " + autokol_gourdItem() + "s.", "blue");
		string page = visit_url("place.php?whichplace=town_right&action=townright_gourd_quiet");
		if(!page.contains_text("You acquire"))
		{
			page = autokol_pressPageButton(page);
		}
		if(page.contains_text("You acquire"))
		{
			set_property("gourdItemCount", get_property("gourdItemCount").to_int() + 1);	// as KoLmafia does for a trade
		}
		done = true;
	}
	if(item_amount($item[rusty screwdriver]) > 0)
	{
		auto_log_info("Taking the Untinker his screwdriver.", "blue");
		visit_url("place.php?whichplace=forestvillage&action=fv_untinker");
		done = true;
	}
	if(finishMeatsmithSubQuest())
	{
		done = true;
	}
	if(finishArmorySideQuest())
	{
		done = true;
	}
	if(autokol_wantBonePet())
	{
		if(item_amount($item[pile of dusty animal bones]) > 0)
		{
			use(item_amount($item[pile of dusty animal bones]), $item[pile of dusty animal bones]);	// parts go to the Bag of Animal Bones
		}
		if(item_amount($item[dusty animal skull]) == 0 && item_amount($item[dusty animal cranium]) > 0 && item_amount($item[dusty animal jawbone]) > 0)
		{
			create(1, $item[dusty animal skull]);
		}
		// the skull only hatches the skeleton once every other part is collected, so try it once a day
		if(item_amount($item[dusty animal skull]) > 0 && !get_property("_auto_triedDustySkull").to_boolean())
		{
			set_property("_auto_triedDustySkull", true);
			use(1, $item[dusty animal skull]);
			if(item_amount($item[misshapen animal skeleton]) > 0)
			{
				auto_log_info("Assembled a Misshapen Animal Skeleton.", "blue");
				use(1, $item[misshapen animal skeleton]);
				done = true;
			}
		}
	}
	return done;
}

// ---- The fallback: "there is always something useful to do" (user, 2026-11-22) ----
// When autoscend's quests have nothing (its last resort, LX_attemptPowerLevel, once its softblocks are released), in
// this order: side quests already started, then the farm target, then starting the side quests on offer and doing them,
// then Meat while we're short of it, then experience. The zones are the dynamic list of those we can farm with impunity
// (autokol_safeFarmZones, rechecked as stats and gear change), not a fixed set (user, 2026-11-23: "we removed the 13
// zones in favour of a dynamic list"), that pass autokol's stat gate. There's no turn limit on them
// (autokol_fallbackAdventure). If nothing passes, the easiest of them, or the Noob Cave.
boolean[location] autokol_safeFarmZones();
float[location] autokol_farmZoneCost;	// each safe zone's HP lost a turn, from its record (autokol_safeFarmZones)
string autokol_farmZoneRec = "-";		// the record autokol_farmZoneCost was read from

// During an upgrade check (craftAndPlanUpgrades turns autokol_zoneCacheOn on) each zone is asked once, not once per
// candidate (user, 2026-12-03: "Remove the repeated check"): with 25 candidates autogrim's check made 21 passes over every
// zone, each zone_isAvailable call logging a line, and one check took minutes. The answers are dropped if a turn passes.
boolean autokol_zoneCacheOn;
boolean[location] autokol_zoneOpenSeen;
int autokol_zoneCacheTurn = -1;

// The clan areas (KoLmafia's adventures.txt: the Clan Basement's Slime Tube, Hobopolis, Dreadsylvania) only open inside a
// clan. KoLmafia's can_adventure and autoscend's zone_isAvailable both said true for all of them on autogrim, which has no
// clan (get_clan_id -1), so the staff planner offered parts from the Slime Tube (2026-12-15; user: "without a guild the
// zone never opens, and isnt open now so should be excluded because the zone is inaccessible").
boolean autokol_zoneOpen(location loc)
{
	if(loc == $location[none] || autokol_clanAreaClosed(loc)) return false;
	if(!autokol_zoneCacheOn) return can_adventure(loc) && zone_isAvailable(loc);
	if(autokol_zoneCacheTurn != my_turncount())
	{
		clear(autokol_zoneOpenSeen);
		autokol_zoneCacheTurn = my_turncount();
	}
	if(!(autokol_zoneOpenSeen contains loc)) autokol_zoneOpenSeen[loc] = can_adventure(loc) && zone_isAvailable(loc);
	return autokol_zoneOpenSeen[loc];
}

// The Battlefield is the war's, never a farm zone while the war is on (user, 2026-12-13: "blacklist the battlefield from
// farming whilst the quest is underway"): autogrim farmed a battered hubcap there with 999 hippies dead, the 1000th
// ended the Wossname route.
boolean autokol_warBattlefield(location loc)
{
	return (loc == $location[The Battlefield (Frat Uniform)] || loc == $location[The Battlefield (Hippy Uniform)])
		&& internalQuestStatus("questL12War") >= 0 && internalQuestStatus("questL12War") < 9999;
}

// A zone autokol may send us to: open, and we can fight there.
boolean autokol_zoneOk(location loc)
{
	return autokol_zoneOpen(loc) && !autokol_statsTooLowFor(loc) && !autokol_warBattlefield(loc);
}

// The side quests' goals count only quests already started (autokol_sideQuestGoals), so with start false this continues
// those; with start true it first starts the ones on offer.
boolean autokol_sideQuestStep(boolean start)
{
	if(start && autokol_sideQuestsStartAndFinish())
	{
		return true;
	}
	location best = $location[none];
	int bestGoals = 0;
	foreach loc in $locations[The Outskirts of Cobb's Knob, The Haunted Pantry, The Sleazy Back Alley, The Skeleton Store,
		Madness Bakery, The Degrassi Knoll Garage]
	{
		int goals = autokol_sideQuestGoals(loc);
		if(goals == 0 || !autokol_zoneOk(loc))
		{
			continue;
		}
		if(best == $location[none] || goals > bestGoals
			|| (goals == bestGoals && (loc.recommended_stat > best.recommended_stat
			|| (loc.recommended_stat == best.recommended_stat && loc.to_string() < best.to_string()))))
		{
			best = loc;
			bestGoals = goals;
		}
	}
	if(best == $location[none])
	{
		return false;
	}
	print("autokol: nothing for the quests, so doing side quests: " + best + " (" + bestGoals + " goal(s) open there).", "blue");
	return autokol_fallbackAdventure(best);
}

boolean autokol_shortOfMeat()
{
	return my_meat() < max(get_property("auto_permanentReserve").to_int(), autokol_meatHeldFor());
}

float autokol_lowHpFightCost(location loc, int hp);
float autokol_bestPerRound(monster mob);

// Where monsters miss us: our Moxie at least 10 over every monster's attack there (KoL's monsters miss when you out-Moxie
// their attack by that much). HP farming goes only to such zones (user, 2026-11-26: "farming for hp should be in zones
// where monsters miss"): on 2026-11-26 grimwiz farmed HP in the Goatlet for 13 of 20 turns and autogrim on the eXtreme
// Slope at about 2 HP a turn, both zones that pay well but hit back.
boolean autokol_monstersMiss(location loc)
{
	boolean any = false;
	foreach mob, rate in appearance_rates(loc, false)
	{
		if(mob == $monster[none] || rate <= 0) continue;
		if(mob.boss || autokol_monsterHitChance(mob) >= 0.01) return false;
		any = true;
	}
	return any;
}

// HP a turn there loses us beyond our HP regen: what its hits cost a turn (autokol_lowHpFightCost) less the gear's
// regen; above 0, the monsters out-hit the regen.
// The cost comes from the safe-zone record (autokol_farmZoneCost); our regen is read now, as gear changes it.
float autokol_hpLossOverRegen(location loc)
{
	boolean[location] safe = autokol_safeFarmZones();
	if(!(safe contains loc)) return 999999.0;
	return autokol_farmZoneCost[loc] - (numeric_modifier("HP Regen Min") + numeric_modifier("HP Regen Max")) / 2;
}

// Our gear's HP regen a turn.
float autokol_hpRegenPerTurn()
{
	return (numeric_modifier("HP Regen Min") + numeric_modifier("HP Regen Max")) / 2;
}

float autokol_zonePetHeal(location loc);
float autokol_zoneHitsPerFight(location loc);
float autokol_fightShare = 0;		// set by autokol_lowHpFightCost (below)

// The HP an HP-farming turn there gives: the healing pet's heal for the rounds that zone's fights give it
// (autokol_zonePetHeal, with the stall), plus our regen. No Meat in it (user, 2026-11-28: "separate meat and hp
// farming"): the Meat the farm makes still buys restores as it comes in (autokol_buyFarmedHp), but doesn't pick the
// zone. Only for zones where we can't be hit (autokol_monstersMiss), so there are no hits to take off.
// -1 where autokol_lowHpFightCost rules the zone out; it also sets the share of turns there that are fights.
float autokol_hpFarmHp(location loc)
{
	if(autokol_lowHpFightCost(loc, my_maxhp()) < 0) return -1;
	float petHp = autokol_hpFamiliar() != $familiar[none] ? autokol_zonePetHeal(loc) * autokol_fightShare : 0.0;
	return petHp + autokol_hpRegenPerTurn();
}

// The best zone to farm for a goal, among the zones we fight safely in (autokol_safeFarmZones): the highest score, ties
// by name; none when no zone scores. A zone's score for each goal (autokol_zoneNone leaves it out):
//   "meat": its Meat a turn (autokol_zoneMeatPerTurn). Monsters there may hit, but for less than our regen (user,
//     2026-11-26: "farming for meat they can hit but do less than the regen"); only if no zone is like that, the best
//     of all, so such zones rank over every other. autokol_bestZone goes down the zones by Meat and stops at the first
//     open one under our regen, as every zone below it pays less (user, 2026-12-04: "zones easier then the best zone to
//     use can be ignores as we wont go to a worse zone").
//   "hp": the HP a turn gives (autokol_hpFarmHp), not its Meat, and only where we can't be hit (autokol_monstersMiss;
//     user, 2026-11-28: "separate meat and hp farming, hp farming must be a zone where you cant be hit, meat farming
//     allows taking some damage"). Never a zone of ghosts (autoscend's is_ghost_in_zone): a draining pet heals by the
//     damage it deals, and a ghost takes 1 a hit (user, 2026-11-29: "aboo peak with ghosts is useless for a regen pet,
//     dont fight ghosts when hp farming"). grimwiz's turn 872 there stalled 17 rounds for 10 HP.
//   "mp": the MP a turn gives (autokol_mpFarmMp), only where we can't be hit and the free weapon attack kills everything
//     within 20 rounds, as there's no MP to cast with.
//   "xp": its monsters' attack (autokol_zoneExpScore).
//   "easiest": the open zone that asks least of us, whatever the gates say.
float autokol_zoneNone = -1000000000.0;

int autokol_freeAttackRounds(monster mob);

// The MP a Meat-farming turn there gives when we're out of it: the Meat its monsters drop at what an NPC's MP costs, plus
// our MP regen. Only Meat, not what its item drops would sell for: those may be kept, and MP is bought with Meat.
// -1 where the free weapon attack can't kill something there within 20 rounds.
float autokol_mpFarmMp(location loc)
{
	float meat = 0;
	foreach mob, rate in appearance_rates(loc, false)
	{
		if(mob == $monster[none] || rate <= 0) continue;
		int rounds = autokol_freeAttackRounds(mob);
		if(rounds < 0 || rounds > 20) return -1;
		meat += rate / 100.0 * meat_drop(mob);
	}
	meat = meat * (1.0 + numeric_modifier("Meat Drop") / 100.0);
	float per = autokol_meatPerMp();		// 0 if no NPC sells an MP restore: the Meat buys none
	return (per > 0 ? meat / per : 0.0) + (numeric_modifier("MP Regen Min") + numeric_modifier("MP Regen Max")) / 2;
}

float autokol_zoneScore(location loc, string goal)
{
	if(goal == "easiest")
	{
		return autokol_zoneOpen(loc) ? -1.0 * autokol_statNeededFor(loc) : autokol_zoneNone;
	}
	if(!autokol_zoneOk(loc)) return autokol_zoneNone;
	if(goal == "xp") return autokol_zoneExpScore(loc);
	if(goal == "hp")
	{
		if(!autokol_monstersMiss(loc) || autokol_zoneHitsPerFight(loc) > 20 || is_ghost_in_zone(loc)) return autokol_zoneNone;
		float hp = autokol_hpFarmHp(loc);
		return hp < 0 ? autokol_zoneNone : hp;
	}
	if(goal == "mp")
	{
		if(!autokol_monstersMiss(loc) || is_ghost_in_zone(loc)) return autokol_zoneNone;
		float mp = autokol_mpFarmMp(loc);
		return mp < 0 ? autokol_zoneNone : mp;
	}
	return autokol_zoneNone;
}

// skip: zones left out, such as one that said "Nothing more to do here today" this run (autokol_play's after-King farm)
location autokol_bestZone(string goal, boolean[location] skip)
{
	location best = $location[none];
	if(goal == "meat")
	{
		float[location] meat;
		location[int] order;
		foreach loc in autokol_safeFarmZones()
		{
			if((skip contains loc) || (autokol_zoneRefused contains loc)) continue;
			meat[loc] = autokol_zoneMeatPerTurn(loc);
			order[count(order)] = loc;
		}
		sort order by -meat[value];
		foreach i, loc in order
		{
			if(!autokol_zoneOk(loc)) continue;
			if(autokol_hpLossOverRegen(loc) <= 0) return loc;
			if(best == $location[none]) best = loc;		// none under our regen: the best Meat of all
		}
		return best;
	}
	float bestScore = autokol_zoneNone;
	foreach loc in autokol_safeFarmZones()
	{
		if((skip contains loc) || (autokol_zoneRefused contains loc)) continue;
		float score = autokol_zoneScore(loc, goal);
		if(score == autokol_zoneNone) continue;
		if(score > bestScore || (score == bestScore && loc.to_string() < best.to_string()))
		{
			best = loc;
			bestScore = score;
		}
	}
	return best;
}

location autokol_bestZone(string goal)
{
	boolean[location] none;
	return autokol_bestZone(goal, none);
}

// The easiest zone, or the Noob Cave if none is open.
location autokol_easiestZone()
{
	location z = autokol_bestZone("easiest");
	return z == $location[none] ? $location[Noob Cave] : z;
}

// Where the Meat or experience step would go now: what autokol's upgrade check weighs farming against.
location autokol_fallbackZone()
{
	location z = autokol_bestZone(autokol_shortOfMeat() ? "meat" : "xp");
	return z == $location[none] ? autokol_easiestZone() : z;
}

// ---- Marty's Quest (user, 2026-12-30: "it seems a good piece, can you add it to autokol") ----
// Marty in Little Canadia (a Platypus, Opossum or Marmot sign) carves one weapon an ascension: the hand-carved bokken, bow
// or staff, power 130 at 30 in a stat, untradeable, so nothing else gives them. grimwiz's runs have put the bow and the
// staff on over 1,000 times since it earned them. The quest (wiki_cache Marty's_Quest.md), its zones easiest first:
//   1. The Edge of the Swamp: Stick a Fork In It (696) twice, once for each way on;
//   2. The Dark and Spooky Swamp: Sophie's Choice (697) twice;  3. The Wildlife Sanctuarrrrrgh: From Bad to Worst (698) twice;
//   4. The Ruined Wizard Tower: the shrunken navigator head, which 5 needs;
//   5. Swamp Beaver Territory: the maze (702), then the conservationist hippy for the branch from the Great Tree;
//   6. The Weird Swamp Village: a swamp skunk for the bouquet;  7. The Corpse Bog: the ghost of Phil Bunion for his axe.
// The choices are answered by autokol_choice.ash. Each of those ten encounters took 9 to 10 turns in its zone on grimwiz's
// playthrough (2025-04-15, turns 1816-1914), whatever the zone's combat rate.
// Planned like a farmed part (bestDropZone), behind anything quicker to farm: a run has only 13 to 27 spare turns (both
// accounts, December 2026), so it's finished after the King, once the Nemesis is done and before the sea (autokol_play).
int[item] AUTOKOL_MARTY = {$item[hand-carved bokken]: 1, $item[hand-carved bow]: 2, $item[hand-carved staff]: 3};
float AUTOKOL_MARTY_TURNS = 9.5;		// turns an encounter

boolean autokol_martyDone()
{
	return get_property("autokol_martyDone") == my_ascensions().to_string();
}

// Marty's house: his first visit starts the quest; with want, the three things are handed over and want is picked (the
// buttons are read by their text). No turn. True when want is ours.
boolean autokol_martyVisit(item want)
{
	string page = visit_url("place.php?whichplace=canadia&action=lc_marty");
	if(page.contains_text("DO NOT DISTURB")) set_property("autokol_martyDone", my_ascensions());		// already done this life
	string[int] says = {0: "Not yet", 1: "Um..."};
	if(want != $item[none]) says = {0: "branch", 1: "axe", 2: "swamp roses", 3: "last of it", 4: "Pick the " + (AUTOKOL_MARTY[want] == 1 ? "sword" : AUTOKOL_MARTY[want] == 2 ? "bow" : "staff")};
	for i from 1 to 8
	{
		if(!handling_choice() || last_choice() != 699) break;
		int pick = 0;
		foreach j, say in says
		{
			foreach opt, text in available_choice_options()
			{
				if(pick == 0 && text.contains_text(say)) pick = opt;
			}
		}
		if(pick == 0) break;
		run_choice(pick);
	}
	if(want == $item[none] || available_amount(want) == 0) return false;
	set_property("autokol_martyDone", my_ascensions());
	print("autokol: Marty's Quest: he carved us a " + want + ".", "blue");
	return true;
}

// The zone of the step we're on, or none when he isn't reachable or has nothing for us. The first call in an ascension
// goes to see him, which opens the swamp.
location autokol_martyZone()
{
	if(!canadia_available() || autokol_martyDone()) return $location[none];
	if(get_property("autokol_martySeen") != my_ascensions().to_string())
	{
		set_property("autokol_martySeen", my_ascensions());
		autokol_martyVisit($item[none]);
		if(autokol_martyDone()) return $location[none];
	}
	boolean open(string way) { return get_property("marais" + way + "Unlock").to_boolean(); }
	if(!open("Dark") || !open("Wildlife")) return $location[The Edge of the Swamp];
	if(!open("Corpse") || !open("Wizard")) return $location[The Dark and Spooky Swamp];
	if(!open("Beaver") || !open("Village")) return $location[The Wildlife Sanctuarrrrrgh];
	if(item_amount($item[branch from the Great Tree]) == 0)
	{
		return item_amount($item[shrunken navigator head]) == 0 ? $location[The Ruined Wizard Tower] : $location[Swamp Beaver Territory];
	}
	if(item_amount($item[bouquet of swamp roses]) == 0) return $location[The Weird Swamp Village];
	return $location[The Corpse Bog];
}

boolean autokol_martyReady()
{
	return !autokol_martyDone() && item_amount($item[branch from the Great Tree]) > 0 && item_amount($item[bouquet of swamp roses]) > 0
		&& item_amount($item[Phil Bunion's axe]) > 0;
}

float autokol_martyTurnsLeft()
{
	int left = 0;
	foreach way in $strings[Dark, Wildlife, Corpse, Wizard, Beaver, Village]
	{
		if(!get_property("marais" + way + "Unlock").to_boolean()) left += 1;
	}
	if(item_amount($item[branch from the Great Tree]) == 0) left += item_amount($item[shrunken navigator head]) == 0 ? 2 : 1;
	if(item_amount($item[bouquet of swamp roses]) == 0) left += 1;
	if(item_amount($item[Phil Bunion's axe]) == 0) left += 1;
	return max(1.0, left * AUTOKOL_MARTY_TURNS);
}

// After the King: the weapon to ask him for, or none when he isn't reachable or we own all three: the next life's main
// stat first (autokol_ascendClass), then this one's.
item autokol_martyWant()
{
	if(!canadia_available() || autokol_martyDone()) return $item[none];
	item[int] order;
	foreach i, st in stat[int] {0: get_property("autokol_ascendClass").to_class().primestat, 1: my_primestat()}
	{
		order[i] = st == $stat[Muscle] ? $item[hand-carved bokken] : st == $stat[Moxie] ? $item[hand-carved bow] : $item[hand-carved staff];
	}
	foreach it in AUTOKOL_MARTY order[count(order)] = it;
	foreach i, it in order
	{
		if(autokol_heldAnywhere(it) == 0) return it;
	}
	return $item[none];
}

// One turn of the quest, or the hand-in (no turn). False when it can't go on: a zone not open, or too tough for us.
boolean autokol_martyTurn(item want)
{
	if(autokol_martyReady()) return autokol_martyVisit(want);
	location zone = autokol_martyZone();
	if(zone == $location[none] || !autokol_zoneOk(zone))
	{
		if(zone != $location[none]) print("autokol: Marty's Quest: " + zone + " isn't open or is too tough for us now.", "red");
		return false;
	}
	print("autokol: Marty's Quest for a " + want + ": " + zone + ", about " + round(autokol_martyTurnsLeft()) + " turns left.", "blue");
	return autokol_fallbackAdventure(zone);
}

// The farm target (auto_farmZone and auto_farmItem, set by autokol's upgrade check), when we can go there.
boolean autokol_farmTargetOpen()
{
	location zone = get_property("auto_farmZone").to_location();
	item want = get_property("auto_farmItem").to_item();
	if((AUTOKOL_MARTY contains want) && available_amount(want) == 0)		// its zone moves on with the quest, between checks too
	{
		if(autokol_martyReady()) autokol_martyVisit(want);
		zone = autokol_martyZone();
		set_property("auto_farmZone", zone);
	}
	return zone != $location[none] && want != $item[none] && available_amount(want) == 0 && autokol_zoneOk(zone);
}

// ---- VeracityMeatFarm for autokol's Meat turns (user, 2026-12-04: "autokol calls autoscend. calling vmf can be considered
// similarly, this may beat the homegrown meat farming when the mall is open"; "Whenever the mall is open") ----
// A Meat-farming turn (short of Meat in the fallback, or Meat until a purchase fits) goes to VMF in blocks of
// AUTOKOL_VMF_UNIT turns, in the zone autokol picked (its stat gate), through autokol_vmf.ash. Gated until
// VMF's prerequisites are met (user: "gate vmf until the pre-requisites are met"): VMF's settings check aborts the whole
// day on a missing one, as it turned autogrim's trial down on 2026-12-04 (no Meat or item familiar, no "Meat Drop" or
// "Item Drop" outfit, no hat for the tea party). The unit is 20 turns (user: "down the rabbit hole suggests a 20 turn
// unit"): the tea party's DRINK ME and buffs bought once a day should be used up in one unbroken block, since quest turns
// in between count them down too.
int AUTOKOL_VMF_UNIT = 20;

// What VMF still lacks, or "" when it can farm.
string autokol_vmfMissing()
{
	if(!can_interact()) return "the mall opens";
	if(!git_exists("Veracity0-meat-farm")) return "VeracityMeatFarm is installed";
	if(my_adventures() < AUTOKOL_VMF_UNIT) return AUTOKOL_VMF_UNIT + " adventures are left for a block";
	int stopAt = get_property("_autokol_stopAtTurn").to_int();
	if(stopAt > 0 && stopAt - my_turncount() < AUTOKOL_VMF_UNIT) return "the run's turn limit leaves a whole block of " + AUTOKOL_VMF_UNIT;
	familiar meat = get_property("VMF.MeatFamiliar").to_familiar();
	if(meat != $familiar[none] ? !have_familiar(meat)
		: !have_familiar($familiar[Trick-or-Treating Tot]) && !have_familiar($familiar[Hobo Monkey]) && !have_familiar($familiar[Leprechaun]))
	{
		return "there is a Meat familiar (VMF.MeatFamiliar, else a Trick-or-Treating Tot, Hobo Monkey or Leprechaun)";
	}
	familiar drops = get_property("VMF.ItemFamiliar").to_familiar();
	if(drops != $familiar[none] ? !have_familiar(drops)
		: !have_familiar($familiar[Trick-or-Treating Tot]) && !have_familiar($familiar[Jumpsuited Hound Dog]) && !have_familiar($familiar[Baby Gravy Fairy]))
	{
		return "there is an item familiar (VMF.ItemFamiliar, else a Trick-or-Treating Tot, Jumpsuited Hound Dog or Baby Gravy Fairy)";
	}
	boolean[string] outfits;
	foreach i, o in get_custom_outfits() outfits[o] = true;
	string[string] wanted;
	wanted["VMF.DefaultOutfit"] = "Meat Drop";
	wanted["VMF.ItemDropOutfit"] = "Item Drop";
	foreach prop, fallback in wanted
	{
		string want = get_property(prop) == "" ? fallback : get_property(prop);
		if(!(outfits contains want)) return "there is a saved outfit named \"" + want + "\" (" + prop + ")";
	}
	string buff = get_property("VMF.HatterBuff");
	if(buff == "" || buff.to_effect() == $effect[Dances with Tweedles])
	{
		boolean hat = false;	// the tea party reads a hat's name without its spaces: 22 for Dances with Tweedles
		foreach it in get_inventory()
		{
			if(to_slot(it) == $slot[hat] && can_equip(it) && length(create_matcher("\\s", it.name).replace_all("")) == 22) hat = true;
		}
		if(!hat && to_slot(equipped_item($slot[hat])) == $slot[hat] && length(create_matcher("\\s", equipped_item($slot[hat]).name).replace_all("")) == 22) hat = true;
		if(!hat) return "there is a hat for the tea party's Dances with Tweedles (22 letters), or VMF.HatterBuff is none";
	}
	return "";
}

// One block of VMF farming in zone; false when VMF isn't ready (the turn stays autokol's) or played no turn.
// Off (user, 2026-12-28: "vmf generally doesn't have a place in autokol at the moment as I think more money is earned
// collecting pearls"): every caller falls through to its own Meat zone. autokol_vmf.ash still runs by hand.
boolean AUTOKOL_VMF = false;

boolean autokol_vmfFarm(location zone)
{
	if(!AUTOKOL_VMF) return false;
	string missing = autokol_vmfMissing();
	if(missing != "")
	{
		if(get_property("_autokol_vmfWhy") != missing)
		{
			print("autokol: Meat farming stays autokol's own until " + missing + ".", "blue");
			set_property("_autokol_vmfWhy", missing);
		}
		return false;
	}
	// a call that never came back (VMF aborted, which ends the day's run) isn't repeated today
	if(get_property("_autokol_vmfInCall").to_boolean())
	{
		if(get_property("_autokol_vmfWhy") != "aborted")
		{
			print("autokol: VeracityMeatFarm stopped the run earlier today (its reason is in that run's log), so Meat farming stays autokol's own today.", "red");
			set_property("_autokol_vmfWhy", "aborted");
		}
		return false;
	}
	set_property("_autokol_vmfInCall", true);	// VMF's daily setup runs inside autokol_vmf.ash (autokol_vmfSetup)
	string oldZone = get_property("VMF.FarmLocation");
	set_property("VMF.FarmLocation", zone.to_string());
	int before = total_turns_played();
	int meat = my_meat();
	print("autokol: farming Meat with VeracityMeatFarm in " + zone + " for " + AUTOKOL_VMF_UNIT + " turns.", "blue");
	try
	{
		cli_execute("call autokol/autokol_vmf.ash " + AUTOKOL_VMF_UNIT);
	}
	finally
	{
		set_property("VMF.FarmLocation", oldZone);
	}
	remove_property("_autokol_vmfInCall");
	int turns = total_turns_played() - before;
	print("autokol: VeracityMeatFarm played " + turns + " turns, Meat " + meat + " to " + my_meat() + ".", "blue");
	return turns > 0;
}

// A fallback adventure in the best zone for a goal; when the game refuses the zone (autokol_zoneRefused), the next best
// one in the same step, so a refused zone doesn't leave autoscend with nothing done and end its run.
boolean autokol_fallbackBest(string goal, location zone)
{
	boolean played = autokol_fallbackAdventure(zone);
	while(!played && (autokol_zoneRefused contains zone))
	{
		location next = autokol_bestZone(goal);
		if(next == $location[none] || next == zone) break;
		zone = next;
		print("autokol: the next best zone instead: " + zone + ".", "blue");
		played = autokol_fallbackAdventure(zone);
	}
	return played;
}

// viaAutoscend: try autoscend's own power-levelling (free fights, scaling zones) before autokol's experience zone.
boolean autokol_fallbackTask(boolean viaAutoscend)
{
	// a side quest already started is worth continuing before farming (user, 2026-11-22)
	if(autokol_sideQuestStep(false))
	{
		return true;
	}
	if(autokol_farmTargetOpen())
	{
		location zone = get_property("auto_farmZone").to_location();
		print("autokol: nothing for the quests, so farming " + get_property("auto_farmItem") + " in " + zone + ".", "blue");
		return autokol_fallbackAdventure(zone);
	}
	if(autokol_sideQuestStep(true))
	{
		return true;
	}
	if(autokol_shortOfMeat())
	{
		location zone = autokol_bestZone("meat");
		if(zone != $location[none])
		{
			int held = autokol_meatHeldFor();
			print("autokol: nothing for the quests and short of Meat (" + my_meat() + " of the "
				+ (held > 0 ? held + " a held quest's item costs" : get_property("auto_permanentReserve") + " kept for permanent purchases")
				+ "), so farming Meat in " + zone
				+ " (about " + round(autokol_zoneMeatPerTurn(zone)) + " a turn).", "blue");
			if(autokol_vmfFarm(zone)) return true;
			return autokol_fallbackBest("meat", zone);
		}
	}
	if(autokol_holdNeeds("", "powerlevelling is next"))		// a held task's gate as a need: a pull or purchase before powerlevelling
	{
		return true;
	}
	if(viaAutoscend && LX_attemptPowerLevel())
	{
		return true;
	}
	location zone = autokol_bestZone("xp");
	if(zone == $location[none])
	{
		zone = autokol_easiestZone();
		print("autokol: nothing for the quests and no zone that passes the gates, so the easiest open one: " + zone + ".", "blue");
	}
	else
	{
		print("autokol: nothing for the quests, so fighting for experience in " + zone + ".", "blue");
	}
	return autokol_fallbackBest("xp", zone);
}

// ---- HP farming (user, 2026-11-22: "move HP farming into autokol"; from the grimwiz fork: 5ff12b62, 360f618e,
// 116e8ad6, 5a9511b1, 23a2c80f, 1b377306) ----
// HP recovery when the only HP left costs turns (user, 2026-11-20). With the free rests gone and no restore we can
// afford, the fork rests in the campground before an adventure: a turn for the dwelling's HP (autokol_restHp: 9 in the
// Newbiesport tent, up to 250 in the Getaway), so a 50 HP gap is six turns. A turn in a zone we can fight in at our HP
// with impunity (autokol_lowHpFightCost) instead earns its Meat, which buys HP at the cheapest price an NPC charges
// (autokol_meatPerHp), and stats, which resting doesn't. So when that Meat's HP, less the hits taken there, is at least a
// rest's, adventure there without healing first. Stats come on top and aren't counted; a level gained refills HP as well.
// The fork's pre-adventure script goes into the zone without healing (_auto_lowHpZone, its auto_lowHpZoneNow).
// The decision comes before any Meat is spent on restores (user, 2026-11-23: "move the farm or buy decision earlier"):
// the pre-adventure heal buys restores until the Meat runs out and only then rests, so waiting until nothing was
// affordable spent the Meat first, on HP a farming turn would have paid for. Only a free rest still comes first. By
// vanilla's code its pre-adventure script heals in the farm zone too (it has no way to skip that), with Meat that turn
// has just earned.


// ---- The fight model (user, 2026-12-10: "the logs should drive a fight model that is in autokol, so that you can input
// the monsters stats and the player's stats and know how things will happen without having to parse anything on the
// fly"; "when a stat changes, and it does regularly, the old data is mostly worthless") ----
// KoL's own combat formulas, from the wiki (wiki_cache: Hit_Chance, Weapon_Damage, Calculating_Spell_Damage,
// Critical_Hit_Chance, Fumble_Chance, Elements, Lunge_Smack, Saucestorm, Saucegeyser), on the monster's stats as KoLmafia
// gives them (its ML included) and ours now; checked against the session logs at design time (autokol/fight_check.py).
// Until then every estimate walked a record of past rounds (autokol_attackSeen, 22 KB on grimwiz, kept from each turn's
// log) for every monster of every zone, and the farm-zone scan took about 38 seconds.

// The chance a regular attack lands. KoL's roll: X = our hit stat - its defence, H = X + rand(-R, R) with R = 5 + one
// for every 20 of defence over 200, T = rand(-5, 5); a hit when H >= T, else a glancing blow, which a critical hit
// turns into a hit. A fumble (1 in 22 unless we never fumble) misses outright. "Regular Attacks Can't Miss" skips the
// comparison (KoLmafia's buffed_hit_stat() is then out of range).
float autokol_critChance()
{
	return min(1.0, (9.0 + autokol_mod("Critical Hit Percent")) / 100.0);
}

float autokol_fumbleChance()
{
	return boolean_modifier("Never Fumble") ? 0.0 : 1.0 / 22;
}

// statBonus: points a skill adds to the hit stat for the roll (the smacks, below)
float autokol_attackHitChance(monster mob, float statBonus)
{
	float lands = 1.0;
	if(buffed_hit_stat() < 100000)
	{
		int def = autokol_monDefense(mob);
		float p = autokol_rollHits(buffed_hit_stat() + round(statBonus) + round(autokol_modDelta[current_hit_stat().to_string()]) - def, 5 + max(0, def - 200) / 20);
		lands = p + (1 - p) * autokol_critChance();
	}
	return (1 - autokol_fumbleChance()) * lands;
}

float autokol_attackHitChance(monster mob)
{
	return autokol_attackHitChance(mob, 0);
}

// A smack's chance to land (wiki_cache Lunge_Smack, Thrust-Smack, Lunging_Thrust-Smack): a Seal Clubber wielding a club
// always hits, whatever the monster's defence (not while QWOPped Up); otherwise the roll with the skill's bonus to the
// hit stat. Until 2026-12-22 every skill had the plain attack's chance: with a sea-worn candlestick, a club, the model
// gave grimwiz's Lunge Smack 18% where it landed 6 of 6, and the session logs (both accounts since 2026-11-21, clubs other
// than the legendary one) have Lunge Smack landing 98% and Lunging Thrust-Smack 100% with the hit stat 15 or more under
// the defence, where plain attacks landed 10-48%.
float autokol_smackHitChance(monster mob, float statBonus)
{
	if(my_class() == $class[Seal Clubber] && item_type(equipped_item($slot[weapon])) == "club" && have_effect($effect[QWOPped Up]) == 0)
	{
		return 1 - autokol_fumbleChance();
	}
	return autokol_attackHitChance(mob, statBonus);
}

// autokol_rollHits and autokol_monsterHitChance: autokol_common.ash (the danger check of every script uses them)

// What damage of an element does to this monster, as a share: double against the two elements it's weak to, almost
// nothing (1 a hit) against its own, else all of it.
float autokol_elementFactor(element dmg, monster mob)
{
	element mon = monster_element(mob);
	if(dmg == $element[none] || mon == $element[none]) return 1.0;
	if(dmg == mon) return 0.0;
	string weak = dmg == $element[hot] ? "spooky cold" : dmg == $element[spooky] ? "cold sleaze" : dmg == $element[cold] ? "sleaze stench"
		: dmg == $element[sleaze] ? "stench hot" : "hot spooky";
	return contains_text(weak, mon.to_string()) ? 2.0 : 1.0;
}

// A weapon hit's damage, critical hits averaged in. Melee: Muscle less its defence; ranged: three quarters of Moxie less
// its defence; barehanded: a quarter of Muscle; the stat being whichever KoL hits with now. Then the weapon's roll (10-20% of its power, 1 barehanded) times the
// attack's weapon multiplier, doubled on a critical, plus flat Weapon Damage (and Ranged Damage), all times the percent
// bonus and cut by the monster's physical resistance; elemental weapon damage on top, by element. statMult and wdMult
// are a skill's multipliers (Lunging Thrust-Smack: 1.25 or 1.3 and 3), extra its flat damage (Lunge Smack's 5).
float autokol_weaponHitDamage(monster mob, float statMult, float wdMult, float extra, float crit)
{
	item w = equipped_item($slot[weapon]);
	boolean ranged = w != $item[none] && weapon_type(w) == $stat[Moxie];
	float factor = w == $item[none] ? 0.25 : (ranged ? 0.75 : 1.0);
	// the stat KoL hits with now (KoLmafia's current_hit_stat): Muscle or a ranged weapon's Moxie, or another where a
	// class or effect says so (Spirit of Rigatoni's Mysticality)
	stat s = current_hit_stat();
	float statPart = max(0, floor(autokol_stat(s) * statMult * factor) - autokol_monDefense(mob));
	float roll = w == $item[none] ? 1.0 : max(1.0, get_power(w) * 0.15);
	float phys = (statPart + roll * wdMult * (1 + crit) + autokol_mod("Weapon Damage")
		+ (ranged ? autokol_mod("Ranged Damage") : 0.0) + extra) * max(0.0, 1 + autokol_mod("Weapon Damage Percent") / 100.0);
	phys *= max(0.0, 1 - mob.physical_resistance / 100.0);
	float elemental = 0;
	foreach el in $elements[hot, cold, spooky, stench, sleaze]
	{
		float d = numeric_modifier(el + " Damage");
		if(d > 0) elemental += max(1.0, d * autokol_elementFactor(el, mob));
	}
	return max(1.0, phys) + elemental;
}

// the same with critical hits at their usual chance
float autokol_weaponHitDamage(monster mob, float statMult, float wdMult, float extra)
{
	return autokol_weaponHitDamage(mob, statMult, wdMult, extra, autokol_critChance());
}

// A spell's damage a cast: autokol_skillDamage (autokol_common.ash), the one spell table every script uses.

// What an action of ours takes off this monster in an average round: a weapon attack's damage times its chance to land,
// a spell's whole damage. -1 for an action the model doesn't know.
float autokol_actionPerRound(string act, monster mob)
{
	float hit = autokol_attackHitChance(mob);
	boolean clubber = my_class() == $class[Seal Clubber];
	switch(act)
	{
	case "attack": return hit * autokol_weaponHitDamage(mob, 1, 1, 0);
	case "Lunge Smack": return autokol_smackHitChance(mob, 0) * autokol_weaponHitDamage(mob, 1, 1, 5);
	// Thrust-Smack rolls as if the stat were 20 higher; Lunging Thrust-Smack 30% higher (25% off-class) or 30, the greater
	case "Thrust-Smack": return autokol_smackHitChance(mob, 20) * autokol_weaponHitDamage(mob, 1, 2, 0);
	case "Lunging Thrust-Smack": return autokol_smackHitChance(mob, max(30.0, autokol_stat(current_hit_stat()) * (clubber ? 0.3 : 0.25)))
		* autokol_weaponHitDamage(mob, clubber ? 1.3 : 1.25, 3, 0);
	case "Northern Explosion": return hit * autokol_weaponHitDamage(mob, 1.3, 3, 0);
	// a regular attack that is always a critical hit, for a gallon of Fury (wiki_cache Furious_Wallop); a critical lands
	case "Furious Wallop": return (1 - autokol_fumbleChance()) * autokol_weaponHitDamage(mob, 1, 1, 0, 1.0);
	}
	float d = autokol_skillDamage(act.to_skill(), mob);
	return d > 0 ? d : -1;
}

// The weapon action that does the most to this monster a round, with the weapon on now: a plain attack or a weapon skill
// we know and can pay for (MP at our max, as the spell model plans). Not Furious Wallop: Fury comes a gallon a fight won
// (wiki_cache Fury), so it's a one-off, not a rate; counted every round it made a sea-worn candlestick's outfit read 115 a
// round where its Thrust-Smacks do 32-50. The fight itself still uses it when it's the best action (autokol_fightAction). Until
// 2026-12-22 weapon gear was valued on a plain attack alone, so spell gear won for grimwiz, a Seal Clubber (Muscle 361,
// Mysticality 277), in every pearl zone, and its fights went from its Lunging Thrust-Smack's 1,260 a hit to Saucegeyser's
// 211 (user: "We have a model for weapons and spells so that we can work out what is best now").
string autokol_bestWeaponAction(monster mob)
{
	string best = "attack";
	float bestDmg = autokol_actionPerRound("attack", mob);
	foreach act in $strings[Lunge Smack, Thrust-Smack, Lunging Thrust-Smack, Northern Explosion]
	{
		skill sk = act.to_skill();
		if(!auto_have_skill(sk) || my_maxmp() < mp_cost(sk)) continue;
		float d = autokol_actionPerRound(act, mob);
		if(d > bestDmg)
		{
			best = act;
			bestDmg = d;
		}
	}
	return best;
}

// our weapon's damage a round, for the shared rounds model in autokol_common.ash (autokol_damagePerRound)
float autokol_weaponPerRound(monster mob)
{
	return max(0.0, autokol_actionPerRound(autokol_bestWeaponAction(mob), mob));
}
autokol_weaponDamageFn = "autokol_weaponPerRound";

// The most an action we have takes off this monster in an average round, with the weapon on now.
float autokol_bestPerRound(monster mob)
{
	float best = autokol_actionPerRound("attack", mob);
	foreach act in $strings[Lunge Smack, Thrust-Smack, Lunging Thrust-Smack, Northern Explosion, Saucestorm, Saucegeyser, Saucecicle,
		Stream of Sauce, Wave of Sauce, Salsaball, Spaghetti Spear, Ravioli Shurikens, Candyblast, Cannelloni Cannon,
		Stringozzi Serpent, Stuffed Mortar Shell]
	{
		if(auto_have_skill(act.to_skill())) best = max(best, autokol_actionPerRound(act, mob));
	}
	return best;
}

// The rounds the free weapon attack needs to kill this monster, -1 if it does nothing.
int autokol_freeAttackRounds(monster mob)
{
	float e = autokol_actionPerRound("attack", mob);
	if(e <= 0 || monster_hp(mob) <= 0) return -1;
	return ceil(autokol_killRounds(monster_hp(mob), e));	// the shared rounds model
}

// A monster here that can't cost us HP: KoLmafia expects its hits to do nothing, or it almost never lands one (the fight
// model, autokol_monsterHitChance). Until 2026-12-10 the zone's last long fights decided it too (autokol_freeFights),
// which went stale as our stats changed.
boolean autokol_hitsCostNothing(location loc, monster mob)
{
	return autokol_monsterDamage(mob) <= 0 || autokol_monsterHitChance(mob) < 0.01;
}

// ---------------------------------------------------------------- gear value: one function for every script
// User, 2026-12-21: "put this into a shared autokol function and remove the 11-ish specific tunings, replacing them with
// hints given to the shared function"; "there should never be such a high score for one aspect of a maximiser ...
// unless there are very special situations such as us being invulnerable there must never be such an overwhelming
// bias". That day autosea's pearl term (383 a point of hot resistance against 1.75 a % of spell damage) put a Saturday
// Night Special (+2 hot resistance) on autogrim over Staff of Frozen Lard (+200% spell damage): Saucegeyser hit 298, not
// about 900, and it lost its first Marinara Trench fight.
//
// A turn's value V in Meat, from the fight model on the gear and stats now (autokol_modDelta tries changes):
//   V = chance to win x gain - recovery - chance to lose x (the turn's value and curing Beaten Up)
// recovery being the HP its hits take at the cheapest heal (autokol_meatPerHp) and our spell's MP at the cheapest MP
// (autokol_meatPerMp). A maximizer weight is what a point of a modifier adds to V, in Meat a turn:
//  - survival (Moxie, max HP, DR, initiative): the change in V for a few more points;
//  - damage: what a point of damage is worth on average from the attack's damage without its % bonus up to a one-hit
//    kill, times what the modifier adds to that attack, so a % bonus counts as that share of the attack's damage (user:
//    "10% damage bonus scores the same as a +5 damage item when 50hp damage is expected as +20 damage when 200 damage
//    is usually done ... cap this to one hit kills");
//  - a hint's gain (Meat a turn a point on a won fight, as the caller prices it) times the chance to win; resistance at
//    most 20 a point (user: "no resist weighting above 20");
//  - regen: autokol_regenWeights (an HP at the cheapest heal, an MP at the cheapest MP, capped at what will be missing
//    after the fight, as V counts it: autokol_regenCounts);
//  - a hint's need (no price: wanted, such as -combat for a noncombat or item drop for a quest drop): 40% of the score;
// and no term may then make up more than 40% of the gear's score on the gear worn, unless no monster there can hurt us.
// Spell gear and weapon gear are both tried where we know a damage spell, each maximized and valued by V, and the better
// worn (user: "when this class of weapon is available it generally takes over and even clubbers become casters").
//
// Hints, comma separated: "gain <Meat a point> <keyword> [<n>max] [<n>step]" (step: the gain counts in whole steps of
// n), "<weight> <keyword> [<n>max]" for a need, rules
// passed on as they are ("+equip X", "-equip X", "+outfit X", "sea", "-tie", "effective", "melee", "-familiar", or
// "rule <term>" for a weird fight's own weighted term), and
// the flags "defensive" (survival only: no gains), "spellonly" and "weapononly".
float autokol_absf(float x)
{
	return x < 0 ? 0 - x : x;
}

record autokol_hint
{
	string kind;	// "gain", "need", "rule" or "flag"
	float weight;
	string key;		// the maximizer keyword ("item", "hot resistance")
	boolean capped;
	float cap;
	float step;		// "3step": the gain counts in whole steps of 3 (0 = every point counts)
	string raw;
};

autokol_hint[int] autokol_parseHints(string hints)
{
	autokol_hint[int] out;
	foreach i, raw in split_string(hints, ",")
	{
		string tok = trim(raw);
		string low = tok.to_lower_case();
		if(tok == "") continue;
		autokol_hint h;
		h.raw = tok;
		if($strings[defensive, spellonly, weapononly] contains low)
		{
			h.kind = "flag";
			out[count(out)] = h;
			continue;
		}
		if(low.starts_with("rule "))	// a weird fight's own rule, weight and all (the Slime Tube's slime resistance)
		{
			h.kind = "rule";
			h.raw = tok.substring(5);
			out[count(out)] = h;
			continue;
		}
		string body = tok;
		h.kind = "need";
		if(low.starts_with("gain "))
		{
			h.kind = "gain";
			body = tok.substring(5);
		}
		matcher st = create_matcher("\\s+([0-9.]+)step\\b", body.to_lower_case());
		if(h.kind == "gain" && st.find())
		{
			h.step = st.group(1).to_float();
			body = body.substring(0, st.start()) + body.substring(st.end());
		}
		autokol_term t = autokol_parseTerm(body);
		boolean weighted = create_matcher("^\\s*-?[0-9.]", body).find();
		if(tok.starts_with("+") || !t.ok || !weighted || low.contains_text("equip") || low.contains_text("outfit"))
		{
			h.kind = "rule";
			out[count(out)] = h;
			continue;
		}
		h.weight = t.weight;
		h.key = t.key;
		h.capped = t.capped;
		h.cap = t.cap;
		out[count(out)] = h;
	}
	return out;
}

// the modifier a maximizer keyword reads ("hot resistance" is "Hot Resistance")
string autokol_hintModifier(string key)
{
	switch(key)
	{
	case "item": case "item drop": return "Item Drop";
	case "meat": case "meat drop": return "Meat Drop";
	case "exp": return "Experience";
	case "ml": return "Monster Level";
	case "hp": return "Maximum HP";
	case "mp": return "Maximum MP";
	case "dr": return "Damage Reduction";
	case "da": return "Damage Absorption";
	case "combat": return "Combat Rate";
	case "mainstat": return my_primestat().to_string();
	case "mus": return "Muscle";
	case "mys": case "myst": return "Mysticality";
	case "mox": return "Moxie";
	case "hp regen": case "hp regen min": return "HP Regen Min";
	case "hp regen max": return "HP Regen Max";
	case "mp regen": case "mp regen min": return "MP Regen Min";
	case "mp regen max": return "MP Regen Max";
	}
	string out = "";
	foreach i, w in split_string(key.replace_string(" dmg", " damage"), " ")
	{
		if(w == "") continue;
		if(w == "res") w = "resistance";		// "hot res", "all res"
		out += (out == "" ? "" : " ") + w.substring(0, 1).to_upper_case() + w.substring(1);
	}
	return out;
}

// what the gear and buffs on now give of a keyword's modifier
// In the maximizer's own units: the buffed stat, and for "hp" and "mp" the total (KoLmafia's maximizer scores those two
// keywords as buffed max HP and MP, not the gear's bonus). Until 2026-12-28 HP was read as the bonus (numeric_modifier),
// so a cap such as "hp 150max" sat under any total, the HP term was the same for every outfit, and no outfit gained by
// more HP: autogrim fought the sea at 185 to 259 max HP while owning sea salt scrubs (+400), and was beaten twice.
float autokol_modNow(string mod)
{
	if($strings[Muscle, Mysticality, Moxie] contains mod) return my_buffedstat(mod.to_stat());
	if(mod == "Maximum HP") return my_maxhp();
	if(mod == "Maximum MP") return my_maxmp();
	return numeric_modifier(mod);
}

float autokol_hintNow(string key)
{
	return autokol_modNow(autokol_hintModifier(key));
}

// What gear can reach of a term: one simulated maximize of it alone, kept for 50 turns (user, 2026-12-21: every weight
// needs a generic stop to runaway breakage; "what's worn or 20" let a 491-a-point DR weight through in the Briny Deeps).
float[string] autokol_reachCache;
int autokol_reachAt = -1;
float autokol_reachValue(string key, boolean negative);
float autokol_reach(string key, boolean negative)
{
	if(autokol_reachAt < 0 || my_turncount() - autokol_reachAt >= 50 || my_turncount() < autokol_reachAt)
	{
		clear(autokol_reachCache);
		autokol_reachAt = my_turncount();
	}
	string ck = (negative ? "-" : "") + key;
	if(autokol_reachCache contains ck) return autokol_reachCache[ck];
	float raw = autokol_reachValue(key, negative);
	float r = max(autokol_absf(raw), autokol_absf(autokol_hintNow(key)));
	autokol_reachCache[ck] = r;
	return r;
}

// The amount of a term the simulated maximize of it alone reaches (of minus it, for negative): the most, or the least,
// gear can make it. What's on now when KoLmafia has no modifier for it.
float[string] autokol_reachValueCache;
float autokol_reachValue(string key, boolean negative)
{
	if(autokol_reachAt < 0 || my_turncount() - autokol_reachAt >= 50 || my_turncount() < autokol_reachAt)
	{
		clear(autokol_reachCache);
		clear(autokol_reachValueCache);
		autokol_reachAt = my_turncount();
	}
	string ck = (negative ? "-" : "") + key;
	if(autokol_reachValueCache contains ck) return autokol_reachValueCache[ck];
	string mod = autokol_hintModifier(key);
	float r = 0;
	// only a real modifier: an unknown maximizer keyword fails, and a failed command leaves ASH's error state behind
	if(mod.to_modifier() != $modifier[none] && maximize(ck, true))
	{
		if($strings[Muscle, Mysticality, Moxie] contains mod)
		{
			stat st = mod.to_stat();
			r = my_basestat(st) * (1 + numeric_modifier("Generated:_spec", mod + " Percent") / 100) + numeric_modifier("Generated:_spec", mod);
		}
		else if(mod == "Maximum HP") r = numeric_modifier("Generated:_spec", "Buffed HP Maximum");	// totals, as autokol_modNow
		else if(mod == "Maximum MP") r = numeric_modifier("Generated:_spec", "Buffed MP Maximum");
		else r = numeric_modifier("Generated:_spec", mod);
	}
	else r = autokol_hintNow(key);
	autokol_reachValueCache[ck] = r;
	return r;
}

// A term's share of a gear score: its weight times what gear can reach of it (autokol_reach), up to its cap; a need, its
// cap when it has one. A term KoLmafia has no modifier for counts 20 points, or its cap.
float autokol_termScore(float weight, string key, boolean capped, float cap, boolean need)
{
	float amount = autokol_reach(key, weight < 0);
	if(amount <= 0) amount = capped ? autokol_absf(cap) : 20.0;
	if(capped) amount = need ? autokol_absf(cap) : min(amount, autokol_absf(cap));
	return autokol_absf(weight) * amount;
}

// the monsters a fight here can be with, by how often each turns up (combats only), summing to 1
float[monster] autokol_gearMonsters(location loc, monster mon)
{
	float[monster] out;
	if(mon != $monster[none])
	{
		out[mon] = 1;
		return out;
	}
	float total = 0;
	foreach m, rate in appearance_rates(loc)
	{
		if(m == $monster[none] || rate <= 0 || autokol_lossAccepted(m)) continue;	// an accepted loss isn't dressed for
		out[m] = rate;
		total += rate;
	}
	foreach m in out out[m] = out[m] / total;
	return out;
}

// our damage a round in an attack mode, with autokol_modDelta's changes; autokol_gearSpellMp is the spell's MP
int autokol_gearSpellMp = 0;
float autokol_modeDamage(monster m, string mode)
{
	autokol_gearSpellMp = 0;
	if(mode == "weapon")
	{
		string act = autokol_bestWeaponAction(m);		// the best the weapon does: a skill's MP counts as a spell's does
		if(act != "attack") autokol_gearSpellMp = mp_cost(act.to_skill());
		return max(0.0, autokol_actionPerRound(act, m));
	}
	autokol_spell sp = autokol_pickSpell(m, autokol_monHp(m), false);
	if(sp.sk == $skill[none]) return 0;
	autokol_gearSpellMp = mp_cost(sp.sk);
	return autokol_spellDamage(sp, m);
}

// the chance n rounds of hits that land with chance p, hit each, take hp
float autokol_loseChance(int n, float p, float hit, float hp)
{
	if(hit <= 0 || p <= 0 || n <= 0) return 0;
	if(hp <= 0) return 1;
	int need = max(1, ceil(hp / hit));	// at least one hit, so the count below never runs from 1 down to 0
	if(need > n) return 0;
	float total = 0;
	for x from need to n
	{
		float ways = 1;
		for j from 1 to x ways = ways * (n - x + j) / j;
		total += ways * (p ** x) * ((1 - p) ** (n - x));
	}
	return min(1.0, total);
}

record autokol_gearCtx
{
	float hpPrice;
	float mpPrice;
	float turnValue;
	float lossCost;		// what a lost fight costs besides its gain and the HP its hits took (autokol_lossCost)
	float gain;
	string mode;
	float hpMissing;	// HP and MP short of full now, HP less what the healing pet gives back (autokol_regenCounts)
	float mpMissing;
};

// The regen a turn that counts, in the fight model and in the gear weights alike (user, 2027-01-02: "align gear weights
// with hp regen, a mismatch can cause one thing to get bought and another worn"): up to what is missing once the fight is
// over, which is what's missing now and what the fight takes. Until then the weights stopped at what was missing now, so
// at full HP regen was worth nothing however hard the zone hit (22 of autogrim's 44 gear choices on 2026-12-30), and the
// model counted no HP regen at all and MP regen only up to the spells cast.
float autokol_regenCounts(float regen, float missing, float taken)
{
	return min(max(0.0, regen), max(0.0, missing) + max(0.0, taken));
}

// What losing a fight costs besides the gain it didn't bring and the HP its hits took, which autokol_fightValue charges at
// the flat price of an HP however the fight ends: the turn, and getting rid of Beaten Up, by Tongue of the Walrus's MP
// when we know it, else by a turn's rest. Never by our max HP (user, 2026-12-23: "the max hp charging for a full heal is
// complete madness, cost per hp is pretty much flat"): that charged the HP twice, and more of it the more HP we had, so
// max HP came out with a negative weight.
float autokol_lossCost(float turnValue, float mpPrice)
{
	skill sk = $skill[Tongue of the Walrus];
	if(auto_have_skill(sk) && mp_cost(sk) <= my_maxmp()) return turnValue + mp_cost(sk) * mpPrice;
	return 2 * turnValue;
}

// one fight's V. autokol_dmgOverride, when 0 or more, is our damage a round instead of the model's.
// The stun cast when a weapon fight takes more than a round (as SimpleSmack did: "stun if you got 'em"; autokol_fightAction now), with
// its cost in MP (Soulsauce at Soul Food's rate, 5 for 15 MP) and the rounds it holds the monster (the wiki's lower
// figure). none when there's none to cast now.
record autokol_stun
{
	skill sk;
	float mp;
	int rounds;
};
autokol_stun autokol_stunNow()
{
	autokol_stun out;
	if(have_skill($skill[Soul Bubble]) && my_soulsauce() >= 5) return new autokol_stun($skill[Soul Bubble], 15.0, 3);
	return out;
}

// The action for a round of a fight, for the shared filter (autokol_spellFilter, autokol_common.ash): what the fight
// model says is best now, on the weapon in hand and the MP and Fury we have (user, 2026-12-22: "We have a model for
// weapons and spells so that we can work out what is best now"). In spell gear, the spell autokol_pickSpell chooses, and
// a weapon action only with no spell to cast. In weapon gear, every weapon action we can pay for and that spell compete:
// against a monster that can hit us, the cheapest that kills it this round, else the one that does the most; against one
// that can't, the cheapest that finishes by round 30. The moves autokol_fightValue counts are made here too: Soul Blaze at
// 100 Soulsauce, and the stun first when the pick won't kill.
record autokol_act
{
	string macro;
	float dmg;
	int mp;
};

string autokol_fightAction(int round, monster mob)
{
	boolean weaponGear = autokol_attackMode == "weapon";
	autokol_spell sp = autokol_pickSpell(mob, monster_hp(), true);
	if(!weaponGear && sp.sk != $skill[none]) return "skill " + sp.sk;
	if(weaponGear && have_skill($skill[Soul Blaze]) && my_soulsauce() >= 100) return "skill Soul Blaze";
	autokol_act[int] acts;
	foreach act in $strings[attack, Lunge Smack, Thrust-Smack, Lunging Thrust-Smack, Northern Explosion, Furious Wallop]
	{
		int mp = 0;
		if(act != "attack")
		{
			skill sk = act.to_skill();
			mp = act == "Furious Wallop" ? 0 : mp_cost(sk);
			if(!have_skill(sk) || my_mp() < mp || (act == "Furious Wallop" && my_fury() < 1)) continue;
		}
		float d = autokol_actionPerRound(act, mob);
		if(d > 0) acts[count(acts)] = new autokol_act(act == "attack" ? "attack" : "skill " + act, d, mp);
	}
	if(sp.sk != $skill[none]) acts[count(acts)] = new autokol_act("skill " + sp.sk, autokol_spellDamage(sp, mob), mp_cost(sp.sk));
	if(count(acts) == 0) return "attack";
	float hp = monster_hp();
	boolean hitter = autokol_canHitUs(mob);
	int left = max(1, 30 - round);
	int best = 0;
	// the HP figure has run out and it still stands: the most damage for the round's cost, as autokol_pickSpellWith does
	boolean ranOut = hp <= 0;
	float mpPrice = ranOut ? max(1.0, autokol_meatPerMpBought()) : 0.0;
	float hits = ranOut ? max(1.0, autokol_roundHpCost(mob)) : 0.0;
	foreach i, a in acts
	{
		autokol_act b = acts[best];
		boolean better;
		if(ranOut)
		{
			better = a.dmg / (a.mp * mpPrice + hits) > b.dmg / (b.mp * mpPrice + hits);
		}
		else if(hitter)
		{
			boolean ak = a.dmg >= hp;
			boolean bk = b.dmg >= hp;
			better = ak != bk ? ak : (ak ? a.mp < b.mp : a.dmg > b.dmg);
		}
		else
		{
			boolean af = a.dmg * left >= hp;
			boolean bf = b.dmg * left >= hp;
			better = af != bf ? af : (af ? (a.mp < b.mp || (a.mp == b.mp && a.dmg > b.dmg)) : a.dmg > b.dmg);
		}
		if(better) best = i;
	}
	autokol_act pick = acts[best];
	autokol_stun st = autokol_stunNow();
	if(weaponGear && st.sk != $skill[none] && hitter && pick.dmg < hp
		&& !contains_text(get_property("_lastCombatActions"), "sk" + st.sk.to_int() + ";"))
	{
		return "skill " + st.sk;
	}
	return pick.macro;
}
autokol_fightActionFn = "autokol_fightAction";

// A monster's hit with the changes being tried (autokol_modDelta): KoLmafia's hit at the gear on now
// (autokol_monsterDamage) moved as KoL's formula moves it. Attack over Moxie, the quarter of the attack and Damage
// Reduction all sit inside the formula's bracket, so absorption takes its share of a change in any of them. Until
// 2026-12-28 they came off the hit after absorption: at 700 Damage Absorption, where 26% of a hit gets through, a point
// of Damage Reduction, Moxie or Monster Level was priced at about four times its worth (user: "fix the overvalue, its
// the same risk of unbalancing"). The Moxie is what pressure leaves of it (autokol_guardMoxie): where that is nothing,
// more Moxie changes nothing.
float autokol_hitTried(monster m)
{
	float overNow = max(0.0, monster_attack(m) - autokol_guardMoxie(m, my_buffedstat($stat[Moxie])));
	float overTry = max(0.0, autokol_monAttack(m) - autokol_guardMoxie(m, autokol_stat($stat[Moxie])));
	float change = overTry - overNow + autokol_modDelta["Monster Level"] * 0.25 - autokol_modDelta["Damage Reduction"];
	return max(0.0, autokol_monsterDamage(m) + change * (1 - autokol_absorbShare()));
}

float autokol_dmgOverride = -1;
float autokol_lastLose = 0;
float autokol_lastHurt = 0;		// the chance the last fight valued costs HP: a hit lands before it ends
float autokol_lastHpTaken = 0;	// the HP it takes on average, and the MP we cast
float autokol_lastMpUsed = 0;

// a fight's HP and MP in Meat, less the regen that counts; it also keeps them for the gear weights' caps
float autokol_recoveryCost(float hpTaken, float mpUsed, autokol_gearCtx c)
{
	autokol_lastHpTaken = hpTaken;
	autokol_lastMpUsed = mpUsed;
	float hpRegen = (autokol_mod("HP Regen Min") + autokol_mod("HP Regen Max")) / 2;
	float mpRegen = (autokol_mod("MP Regen Min") + autokol_mod("MP Regen Max")) / 2;
	return (hpTaken - autokol_regenCounts(hpRegen, c.hpMissing, hpTaken)) * c.hpPrice
		+ (mpUsed - autokol_regenCounts(mpRegen, c.mpMissing, mpUsed)) * c.mpPrice;
}

float autokol_fightValue(monster m, autokol_gearCtx c)
{
	if(autokol_flees(m))
	{
		// fled by the zone's rule: nothing gained, a hit if it moves first, never lost
		autokol_lastLose = 0;
		autokol_lastHurt = autokol_monsterHitChance(m) > 0 && autokol_monsterDamage(m) > 0 ? 1 - autokol_jumpChance(m) : 0;
		return 0 - autokol_recoveryCost(autokol_hitExposure(m, 1) * autokol_monsterHitChance(m) * autokol_hitTried(m), 0, c);
	}
	if(m == $monster[wild seahorse])
	{
		// tamed with 3 cowbells and the lasso (autokol_tamingSeahorse): the quest's gain, less its opening hit
		float tameActs = autokol_hitExposure(m, AUTOKOL_TAME_ROUNDS);
		autokol_lastLose = 0;
		autokol_lastHurt = 1 - autokol_jumpChance(m);
		return c.gain - autokol_recoveryCost(tameActs * autokol_monsterHitChance(m) * autokol_hitTried(m), 0, c);
	}
	float d = autokol_modeDamage(m, c.mode);
	if(autokol_dmgOverride >= 0) d = autokol_dmgOverride;
	float hpM = max(1, autokol_monHp(m));
	float k = autokol_killRounds(hpM, d);		// the shared rounds model (autokol_common.ash)
	float jump = autokol_jumpChance(m);
	float acts = autokol_hitExposure(m, k);
	float rounds = min(30.0, k);
	float mpUsed = k * autokol_gearSpellMp;
	// with 100 Soulsauce the shared filter finishes a weapon fight with Soul Blaze (autokol_fightAction): 100 Soulsauce, 300 MP at Soul Food's
	// rate (user, 2026-12-21: "price up soul blaze, that cost 2 turns of meat"; autogrim spent it on a pumped-up bass that
	// plain attacks were killing)
	if(c.mode == "weapon" && have_skill($skill[Soul Blaze]) && my_soulsauce() >= 100)
	{
		mpUsed += 300;
		k = 1;
		acts = 1 - jump;
		rounds = 1;
	}
	// a weapon fight of more than a round gets the stun (autokol_fightAction): its cost, its round, and the rounds it holds
	else if(c.mode == "weapon" && k > 1)
	{
		autokol_stun st = autokol_stunNow();
		if(st.sk != $skill[none])
		{
			mpUsed += st.mp;
			acts = (1 - jump) + max(0.0, k - st.rounds);	// a hit before our first move still lands
			rounds += 1;
		}
	}
	float p = autokol_monsterHitChance(m);
	float hit = autokol_hitTried(m);
	float hp = my_maxhp() + autokol_modDelta["Maximum HP"];
	// KoL ends a fight as a loss at round 30: an attack that can't kill by then loses (no damage at all included, so the
	// value of damage counts the whole kill even where the monsters barely hit), and the count below never runs past 30
	float lose = (d <= 0 || k > 30 || acts > 30) ? 1.0 : autokol_loseChance(min(30, ceil(acts)), p, hit, hp);
	// The count above is on the average hit, which can't see a kill by the top of the roll: at turn 1584 on 2026-12-28 a
	// decent white shark's 195 beat autogrim with its first move, in "win 100%" spell gear whose max HP its hits of 157 and
	// 168 had fitted inside. The danger check's first-move kill (autokol_instaKillChance) is a chance to lose here too, so
	// max HP is worth having up to the biggest hit.
	lose = max(lose, autokol_instaKillChance(m));
	autokol_lastLose = lose;
	autokol_lastHurt = (hit <= 0 || p <= 0) ? 0 : 1 - (1 - min(1.0, p)) ** min(30.0, acts);
	// every round after the first costs a little (1% of a turn's value): a faster kill is slightly better, and a slope
	// leads up to the round-30 loss (user, 2026-12-21: "it's rude to the kol servers to make them work harder than they need")
	// HP and MP the gear regenerates in a turn cost nothing (user, 2026-12-21: the Staff of Frozen Lard's 15-20 MP a turn)
	return (1 - lose) * c.gain - autokol_recoveryCost(acts * p * hit, mpUsed, c)
		- max(0.0, rounds - 1) * 0.01 * c.turnValue
		- lose * c.lossCost;
}

float autokol_zoneFightValue(float[monster] mobs, autokol_gearCtx c)
{
	float v = 0;
	foreach m, w in mobs v += w * autokol_fightValue(m, c);
	return v;
}

// what a point of damage a round is worth against this monster: on average from the attack's damage without its %
// bonus up to a one-hit kill, nothing past that
float autokol_damagePointValue(monster m, autokol_gearCtx c, string pctMod)
{
	autokol_modDelta[pctMod] = 0 - numeric_modifier(pctMod);
	float d0 = autokol_modeDamage(m, c.mode);
	remove autokol_modDelta[pctMod];
	// the average over the whole kill, from no damage up to a one-hit kill: the attack's stat and damage bonuses are worth
	// their share of the kill even when we already one-hit kill (user, 2026-12-21: "for a caster [Mysticality is] always
	// high, but can be capped at the point it's not needed higher"); the cap is the term's ceiling (autokol_valueCeiling)
	float hpM = max(1.0, autokol_monHp(m));
	autokol_dmgOverride = 0;
	float low = autokol_fightValue(m, c);
	autokol_dmgOverride = hpM;
	float high = autokol_fightValue(m, c);
	autokol_dmgOverride = -1;
	return max(0.0, (high - low) / hpM);
}

// what a point of a modifier adds to the attack's damage; a % bonus from none of it, so it counts as that share of the
// attack's damage without it
float autokol_damageSlope(monster m, string mode, string mod, float step, boolean fromNone)
{
	float start = fromNone ? 0 - numeric_modifier(mod) : 0;
	autokol_modDelta[mod] = start;
	float a = autokol_modeDamage(m, mode);
	autokol_modDelta[mod] = start + step;
	float b = autokol_modeDamage(m, mode);
	remove autokol_modDelta[mod];
	return max(0.0, (b - a) / step);
}

float autokol_gearWin = 1;	// the chance to win a fight here in the gear the last statement was built on

// Where more of a modifier stops being needed, as a change from what's on now, looked for over the whole range gear can
// move it: from now up to reach, the most a simulated maximize of it alone gets (autokol_reachValue). When the top of that
// range is worth more than now, the cap is the least of it that gives all but 2% of that gain. When it isn't (we already
// one-hit kill, hits already do nothing), the cap is how far down it can go before the value falls at all, so gear can
// trade only what's above the point it's needed to. A weight applies only up to there (its Nmax): damage at a one-hit
// kill, DR once hits do nothing, initiative at a sure first move.
// Until 2026-12-28 the look upward was one fixed step (50 for HP): at 184 max HP against an ice skate's 302, 50 more
// still died, more HP read as worthless, and the HP term was capped at 34 exactly when it was needed (user: "the 50hp
// limit is arbitrary and poor, with +400hp items available it's barely tickling the edges"). The look downward was by
// the same fixed steps; both are now a search of the range itself.
// Not by a margin downward (user, 2026-12-22: a gain "can only go as high as it not costing recovery meat"): until then
// it was 2% of a turn's value, about 25 Meat, which small hits healed cheaply stay under, so Muscle and weapon damage
// were capped far below a one-hit kill and the maximizer traded grimwiz's legendary seal-clubbing club (attacks 247-325 a
// round, can't miss) for a sea-worn candlestick's +25% Meat (16 a round, landing 18%): 9-20 round fights for about 40
// Meat of drops.
float autokol_ceilingGain = 0;		// what the last ceiling's rise adds to V (0 where more adds nothing)
float autokol_valueCeiling(float[monster] mobs, autokol_gearCtx c, string mod, float reach)
{
	autokol_ceilingGain = 0;
	float base = autokol_zoneFightValue(mobs, c);
	float now = autokol_modNow(mod);
	float span = reach - now;
	float top = base;
	float d = 0;
	if(span > 0)
	{
		autokol_modDelta[mod] = span;
		top = autokol_zoneFightValue(mobs, c);
	}
	if(top > base + 0.01)
	{
		float target = top - 0.02 * (top - base);
		float under = 0;
		float over = span;
		for i from 1 to 8
		{
			float mid = (under + over) / 2;
			autokol_modDelta[mod] = mid;
			if(autokol_zoneFightValue(mobs, c) >= target) over = mid;
			else under = mid;
		}
		d = over;
		autokol_modDelta[mod] = d;
		autokol_ceilingGain = autokol_zoneFightValue(mobs, c) - base;
	}
	else if(now > 0)
	{
		float tol = 0.01;
		float safe = 0;		// this much less costs nothing
		float costs = now;
		autokol_modDelta[mod] = 0 - now;
		if(autokol_zoneFightValue(mobs, c) >= base - tol) safe = now;
		else
		{
			for i from 1 to 8
			{
				float mid = (safe + costs) / 2;
				autokol_modDelta[mod] = 0 - mid;
				if(autokol_zoneFightValue(mobs, c) >= base - tol) safe = mid;
				else costs = mid;
			}
		}
		d = 0 - safe;
	}
	remove autokol_modDelta[mod];
	return d;
}

// A survival term's weight, from the search that caps it (autokol_valueCeiling): what the term adds up to its cap, a
// point, so the weight times the points up to the cap is the gain itself, and the weight and the cap come from one look.
// Until 2026-12-28 it was the gain of one fixed step (50 HP, 10 Moxie, 5 DR, 20 initiative): at 193 max HP against an eye
// in the darkness's 317, 50 more still died, the step read as worthless, and HP was left with its gain spread over the
// whole 600 points gear could reach, 1 to 2 Meat a point, which spell damage outbid (user: "you knew earlier that a 50hp
// slope was wrong, align it with the gear choosing").
float autokol_ceilingSlope(float[monster] mobs, autokol_gearCtx c, string key)
{
	float d = autokol_valueCeiling(mobs, c, autokol_hintModifier(key), autokol_reachValue(key, false));
	return d > 0 ? max(0.0, autokol_ceilingGain / d) : 0.0;
}

// A fight term's value a point over the whole range gear can move it: from now up to the most a simulated maximize of it
// reaches, and down to the least (of minus it); whichever matters more, sign kept. So a loss gear can cause is priced at
// what it costs: losing 400 stats to a red shirt costs the kills and hits it loses, not 400 times a slope measured
// upward from gear that already one-hit kills (user, 2026-12-21: "losing 400 stats should have killed the red shirt").
float autokol_rangeSlope(float[monster] mobs, autokol_gearCtx c, string key)
{
	string mod = autokol_hintModifier(key);
	float now = autokol_hintNow(key);
	float hi = autokol_reachValue(key, false);
	float lo = autokol_reachValue(key, true);
	float base = autokol_zoneFightValue(mobs, c);
	float up = 0;
	float down = 0;
	if(hi > now + 0.5)
	{
		autokol_modDelta[mod] = hi - now;
		up = (autokol_zoneFightValue(mobs, c) - base) / (hi - now);
	}
	if(lo < now - 0.5)
	{
		autokol_modDelta[mod] = lo - now;
		down = (base - autokol_zoneFightValue(mobs, c)) / (now - lo);
	}
	remove autokol_modDelta[mod];
	// Only Monster Level can cost us by going up. More of anything else read as worth less than nothing when, out of a
	// monster's reach, the model switches to its MP-saving spell and counts the extra rounds: on 2026-12-23 that gave
	// Moxie -0.015 a point, so the maximizer wore a Drip harness and a Time Bandit Badge of Courage, which cap stats.
	if(key != "ml") return max(0.0, max(up, down));
	return autokol_absf(down) > autokol_absf(up) ? down : up;
}

// Gear we have that caps a stat below our own (KoLmafia's "Muscle Limit" and the like), left out of every outfit unless
// the caller asks for the piece by name: it belongs to special places (the Drip harness to The Drip, the G. E. M. to
// FantasyRealm), and no term of a statement shows what it costs. As "-equip" rules.
boolean autokol_capsStats(item it, string hints)
{
	foreach st in $stats[Muscle, Mysticality, Moxie]
	{
		float lim = numeric_modifier(it, st + " Limit");
		if(lim > 0 && lim < my_basestat(st)) return !hints.to_lower_case().contains_text("+equip " + it.to_string().to_lower_case());
	}
	return false;
}
string autokol_statCapRules(string hints)
{
	string out = "";
	foreach it in $items[]
	{
		if(to_slot(it) == $slot[none] || available_amount(it) == 0 || !autokol_capsStats(it, hints)) continue;
		out += (out == "" ? "" : ", ") + "-equip " + it;
	}
	return out;
}

// ---- Needs as priced, capped gains ----
// WHY EXCESS WEIGHTS ARE HELD BACK. A need hint ("-25combat", "5 item") carries a priority, not a price, and often no
// cap. The gear value gives the needs of a statement a share of its whole score, all of it where fights can't hurt,
// spread over the cap or over 20 points when there is none. So one uncapped need outweighed everything else together:
// on 2026-12-29 autosea's "-25combat" for The Mer-Kin Outpost's stashbox came out at -517, then -985, then -14,930 a
// point against 19.7 for a point of Mysticality. autogrim went from 637 HP and 378 Mysticality to 379 and 349, the zone
// was then too dangerous to enter and 50 turns went elsewhere; the upgrade check, scoring by the same statement, bought
// a 239,999 Meat shirt for its -5. The user's rule, broken again: "prioritising one thing will make compramises that
// break the goal in different ways" (2026-12-15); "they all need something to stop runaway breakage, generically,
// across every weight" (2026-12-21); "the root problem might be the -25 combat. that seems unbalanced" (2026-12-29).
// So a script asks for what a step wants as a gain with a price and a cap, built here, and never as a bare need.
// The one rule for all of them: a hunt is worth so much a turn at the best rate gear and the game allow, and each
// point is worth its share of that best rate, up to the cap. The whole term is then never worth more than the hunt.
// This prices a point at its worth near the cap, the least it is worth: the first points of a hunt save more turns
// than the last, so a hunt far from its cap is under-priced, never over-priced.

// "gain <price> <key> <cap>max", the key with a leading "-" for a modifier wanted down (as "-combat").
string autokol_needGain(string key, float price, float cap)
{
	if(price <= 0 || cap <= 0) return "";
	boolean less = key.starts_with("-");
	return "gain " + (less ? "-" : "") + to_string(price, "%.2f") + " " + (less ? key.substring(1) : key) + " " + to_string(cap, "%.0f") + "max";
}

// A zone's non-combats (or, with combats, its fights) come sooner. The game takes a non-combat when a roll of 1 to 100
// is over the zone's combat rate plus our modifier, counts a modifier in full only up to 25 either way, and can only
// take a non-combat from a 100% zone with a modifier (wiki: Combat Frequency). So the best non-combat chance is 100
// less the zone's rate plus the cap, the cap being 25 or the zone's rate if that is less; a turn of the hunt at that
// best chance is worth a turn, and a point its share. HELD BACK: see "Needs as priced, capped gains" above.
string autokol_huntGain(location loc, boolean combats)
{
	float rate = loc.combat_percent;
	float turn = autokol_turnValue(my_meat());
	if(combats)
	{
		// more fights; in a zone already at 100% (the Mer-kin Gymnasium's locker) the wiki says more combat still helps and
		// gives no rate, so the same share is used there
		float cap = 25;
		return autokol_needGain("combat", turn / (rate + cap), cap);
	}
	float cap = min(25.0, rate);
	if(cap <= 0) return "";
	return autokol_needGain("-combat", turn / (100 - rate + cap), cap);
}

// A drop comes sooner. Drops come at 100 + item drop + the zone's penalty (0 or less; an underwater zone's pressure
// less Better Diver) percent of their normal rate, so a point of item drop adds one percent of normal. worth: what a
// turn of the hunt is worth at the best rate our gear reaches (autokol_reach); a point is its share of that best rate,
// up to that reach. "" when the penalty leaves no drops even then. HELD BACK: see "Needs as priced, capped gains".
string autokol_dropGain(float worth, float penalty)
{
	float reach = autokol_reach("item", false);
	float best = 100 + reach + min(0.0, penalty);
	if(best <= 0 || reach <= 0) return "";
	return autokol_needGain("item", worth / best, reach);
}

// Any bare need left in a script's hints, as a priced, capped gain: autokol_wearFor passes every hint through here, so a
// term the user saved in a setting years ago (autosea_maximize, autosea_dropMaximize, autohobo_maximize,
// autoslime_maximize) is held to the same rule as the scripts' own (user, 2026-12-29: "their historical settings won't
// use techniques developed later"). HELD BACK: see "Needs as priced, capped gains" above.
//   - All the bare needs together are worth one turn, at their caps, shared by their weights: a lone need comes out as
//     autokol_huntGain or autokol_dropGain would price it.
//   - The cap is the term's own, or what gear reaches when that is less or it has none (combat: 25, the game's limit).
//   - Survival, damage and regen terms are dropped: the fight model prices them in every outfit already, and a second
//     price on top is the same excess weight. Experience is never a need.
//   - A modifier the script already asks for as a gain or a rule is dropped too: the script's own price stands.
// Flags, rules, "+equip", "-equip", "+outfit", "sea" and the like go through as they are, each once.
boolean[string] AUTOKOL_FIGHT_MODS = $strings[Muscle, Mysticality, Moxie, Maximum HP, Damage Reduction, Damage Absorption,
	Initiative, Spell Damage, Spell Damage Percent, Weapon Damage, Weapon Damage Percent, HP Regen Min, HP Regen Max,
	MP Regen Min, MP Regen Max];
boolean[string] autokol_droppedSaid;
string autokol_pricedHints(location loc, string hints)
{
	boolean[string] asked;		// modifiers the script prices or rules on itself
	foreach i, h in autokol_parseHints(hints)
	{
		if(h.kind == "gain") asked[autokol_hintModifier(h.key)] = true;
		if(h.kind != "rule") continue;
		autokol_term t = autokol_parseTerm(h.raw);
		if(t.ok && create_matcher("^\\s*-?[0-9.]", h.raw).find()) asked[autokol_hintModifier(t.key)] = true;
	}
	string out = "";
	boolean[string] seen;
	string[int] key;
	float[int] weight;
	float[int] cap;
	float[int] span;		// what the term's price is shared over: its cap, or the zone's best rate for a hunt
	float total = 0;
	foreach i, raw in split_string(hints, ",")
	{
		string tok = trim(raw);
		string low = tok.to_lower_case();
		if(tok == "" || (seen contains low)) continue;
		seen[low] = true;
		autokol_term t = autokol_parseTerm(tok);
		string mod = t.ok ? autokol_hintModifier(t.key) : "";
		boolean plain = !t.ok || tok.starts_with("+") || low.starts_with("gain ") || low.starts_with("rule ")
			|| low.contains_text("equip") || low.contains_text("outfit") || ($strings[defensive, spellonly, weapononly] contains low);
		if(!plain && mod.to_modifier() == $modifier[none] && !create_matcher("^\\s*-?[0-9.]", tok).find()) plain = true;	// "sea", "melee"
		if(plain)
		{
			out += (out == "" ? "" : ", ") + tok;
			continue;
		}
		if(t.weight == 0 || (asked contains mod)) continue;
		if((AUTOKOL_FIGHT_MODS contains mod) || (mod.contains_text("Experience") && mod != "Familiar Experience"))
		{
			if(!(autokol_droppedSaid contains low)) print("autokol: gear term \"" + tok + "\" left out: "
				+ (mod.contains_text("Experience") ? "experience is never a need." : "the fight model prices it already."), "blue");
			autokol_droppedSaid[low] = true;
			continue;
		}
		asked[mod] = true;
		boolean less = t.weight < 0;
		float c;
		float over;
		if(mod == "Combat Rate")
		{
			c = min(t.capped ? autokol_absf(t.cap) : 25.0, 25.0);
			float rate = loc.combat_percent;
			if(less) c = min(c, rate);
			over = less ? 100 - rate + c : rate + c;
		}
		else
		{
			c = autokol_reach(t.key, less);
			if(c <= 0) c = 20;		// nothing we own moves it, or KoLmafia has no modifier for it
			if(t.capped) c = min(c, autokol_absf(t.cap));
			over = c;
			if(mod == "Item Drop" && !less)
			{
				over = 100 + c + min(0.0, numeric_modifier("Loc:" + loc, "Item Drop Penalty") + max(0.0, numeric_modifier("Better Diver")));
			}
		}
		if(c <= 0 || over <= 0) continue;
		int n = count(key);
		key[n] = (less ? "-" : "") + t.key;
		weight[n] = autokol_absf(t.weight);
		cap[n] = c;
		span[n] = over;
		total += weight[n] * over;
	}
	foreach n, k in key
	{
		string g = autokol_needGain(k, autokol_turnValue(my_meat()) * weight[n] / total, cap[n]);
		if(g != "") out += (out == "" ? "" : ", ") + g;
	}
	return out;
}

// Hints as terms KoLmafia's maximizer and statementWeights read, for a script that hands the upgrade check its hints
// rather than a finished statement: "gain " and "rule " off the front, flags and steps out. A finished statement comes
// back as it was.
string autokol_plainTerms(string hints)
{
	string out = "";
	foreach i, raw in split_string(hints, ",")
	{
		string tok = trim(raw);
		string low = tok.to_lower_case();
		if(tok == "" || ($strings[defensive, spellonly, weapononly] contains low)) continue;
		if(low.starts_with("gain ") || low.starts_with("rule ")) tok = create_matcher("\\s+[0-9.]+step\\b", tok.substring(5)).replace_all("");
		out += (out == "" ? "" : ", ") + tok;
	}
	return out;
}

autokol_gearCtx autokol_gearContext(autokol_hint[int] hs, string mode)
{
	boolean defensive = false;
	foreach i, h in hs if(h.kind == "flag" && h.raw.to_lower_case() == "defensive") defensive = true;
	autokol_gearCtx c;
	c.hpPrice = max(0.0, autokol_meatPerHp());
	c.mpPrice = max(0.0, autokol_meatPerMp());
	c.turnValue = autokol_turnValue(my_meat());
	c.lossCost = autokol_lossCost(c.turnValue, c.mpPrice);
	float gain = 0;
	boolean gains = false;
	if(!defensive)
	{
		foreach i, h in hs
		{
			if(h.kind != "gain") continue;
			gains = true;
			float now = autokol_hintNow(h.key);
			// a gain wanted down ("gain -32 combat 25max") counts down to minus its cap
			if(h.capped) now = h.weight < 0 ? max(now, 0 - h.cap) : min(now, h.cap);
			// a gain that only pays in whole steps (pearl progress: a sixtieth for each 3 resistance) is valued in whole
			// steps: priced a point at a time, cold resistance 17 looked two thirds of a step better than 15 and is none
			if(h.step > 0) now = floor(now / h.step) * h.step;
			gain += h.weight * now;
		}
	}
	// Hints with gains: the turn is worth those gains, with no floor. A floor at the turn value made every outfit under
	// it score the same, so a step of pearl resistance was worth nothing until it passed the floor (autogrim 2026-12-29:
	// 48 Briniest Deepests fights at the least pearl progress, each gear line "asking for 0% of the gains").
	c.gain = gains ? gain : c.turnValue;
	c.mode = mode;
	float pet = my_familiar() == autokol_hpFamiliar() ? max(0.0, autokol_petHealPerFight()) : 0.0;
	c.hpMissing = max(0.0, my_maxhp() - my_hp() - pet);
	c.mpMissing = max(0.0, to_float(my_maxmp() - my_mp()));
	return c;
}

// The maximizer statement for a zone (or one monster) and an attack mode, from the hints: every weight in Meat a turn.
// autokol_gainScale and autokol_fightScale are the shares of the hints' gains and of the fight terms the statement asks
// for (autokol_wearFor's walk from generic gear, fight terms only, to specialised gear, gains only). They scale the
// finished weights, after the needs and the balance cap; the value of an outfit (autokol_gearValueNow) always counts
// both in full.
float autokol_gainScale = 1.0;
float autokol_fightScale = 1.0;
string autokol_gearStatement(location loc, monster mon, string hints, string mode)
{
	autokol_hint[int] hs = autokol_parseHints(hints);
	boolean defensive = false;
	foreach i, h in hs if(h.kind == "flag" && h.raw.to_lower_case() == "defensive") defensive = true;
	autokol_gearCtx c = autokol_gearContext(hs, mode);
	float[monster] mobs = autokol_gearMonsters(loc, mon);
	float[string] w;
	boolean[string] capped;
	float[string] cap;
	float hurt = 0;			// the chance a fight here costs HP
	float hpTaken = 0;		// what a fight here takes on average, for the regen caps
	float mpUsed = 0;
	boolean[string] fightTerm;	// survival, damage and regen terms; the rest (gains, needs) are non-combat
	boolean[string] gainTerm;
	autokol_gearWin = 1;
	if(count(mobs) > 0)
	{
		float win = 0;
		foreach m, rate in mobs
		{
			autokol_fightValue(m, c);
			win += rate * (1 - autokol_lastLose);
			hpTaken += rate * autokol_lastHpTaken;
			mpUsed += rate * autokol_lastMpUsed;
			if(!autokol_hitsCostNothing(loc, m)) hurt += rate * autokol_lastHurt;
		}
		autokol_gearWin = win;
		w["moxie"] += autokol_ceilingSlope(mobs, c, "moxie");
		w["hp"] += autokol_ceilingSlope(mobs, c, "hp");
		w["dr"] += autokol_ceilingSlope(mobs, c, "dr");
		w["initiative"] += autokol_ceilingSlope(mobs, c, "initiative");
		stat hs2 = current_hit_stat();
		foreach m, rate in mobs
		{
			if(mode == "spell")
			{
				float vpd = autokol_damagePointValue(m, c, "Spell Damage Percent");
				if(vpd <= 0) continue;
				w["spell damage percent"] += rate * vpd * autokol_damageSlope(m, mode, "Spell Damage Percent", 10, true);
				w["mysticality"] += rate * vpd * autokol_damageSlope(m, mode, "Mysticality", 10, false);
				w["spell damage"] += rate * vpd * autokol_damageSlope(m, mode, "Spell Damage", 10, false);
			}
			else
			{
				float vpd = autokol_damagePointValue(m, c, "Weapon Damage Percent");
				if(vpd <= 0) continue;
				w["weapon damage percent"] += rate * vpd * autokol_damageSlope(m, mode, "Weapon Damage Percent", 10, true);
				w[hs2.to_string().to_lower_case()] += rate * vpd * autokol_damageSlope(m, mode, hs2.to_string(), 10, false);
				w["weapon damage"] += rate * vpd * autokol_damageSlope(m, mode, "Weapon Damage", 10, false);
			}
		}
	}
	// each fight term priced over the range gear can move it (autokol_rangeSlope), ML included: more of it makes every
	// fight harder, so its weight is what that costs (negative where it does)
	if(count(mobs) > 0)
	{
		w["ml"] += 0;
		foreach k, v in w
		{
			float rs = autokol_rangeSlope(mobs, c, k);
			string rss = rs.to_string().to_lower_case();
			if(rss.contains_text("nan") || rss.contains_text("infinity")) continue;
			if(autokol_absf(rs) > autokol_absf(v)) w[k] = rs;
		}
	}
	// each fight term only up to where it stops adding value (autokol_valueCeiling)
	if(count(mobs) > 0)
	{
		boolean[string] ceilinged = $strings[moxie, mysticality, muscle, spell damage percent, spell damage, weapon damage percent, weapon damage, hp, dr, initiative];
		foreach k, v in w
		{
			fightTerm[k] = true;
			if(v <= 0 || !(ceilinged contains k)) continue;
			float more = autokol_valueCeiling(mobs, c, autokol_hintModifier(k), autokol_reachValue(k, false));
			capped[k] = true;
			cap[k] = autokol_hintNow(k) + more;
		}
	}
	// gains, on a won fight
	foreach i, h in hs
	{
		if(h.kind != "gain" || defensive) continue;
		// at the chance to win in the gear on; in gear that can't win at all the gain keeps its whole weight, or it would
		// drop out of every step built on that gear and nothing would ask for it (autogrim, 2026-12-29: The Mer-Kin
		// Outpost's "-32 combat" was in no statement of the walk, whose first step had put on an outfit that loses, and
		// the outfit kept had no -combat in a zone that is all fights without it). The model still values each step whole.
		float g = h.weight * (autokol_gearWin > 0 ? autokol_gearWin : 1.0);
		w[h.key] += g;
		gainTerm[h.key] = true;
		if(h.capped) { capped[h.key] = true; cap[h.key] = h.cap; }
	}
	// regen, priced the same way, up to what will be missing after a fight here, as the model counts it
	// (autokol_regenCounts): autokol_regenWeights caps it at what's missing now, and the fight takes the rest
	foreach i, raw in split_string(autokol_regenWeights(true), ",")
	{
		autokol_term t = autokol_parseTerm(raw);
		if(!t.ok) continue;
		w[t.key] += t.weight;
		fightTerm[t.key] = true;
		if(t.capped) { capped[t.key] = true; cap[t.key] = t.cap + round(t.key.starts_with("mp") ? mpUsed : hpTaken); }
	}
	// a weight that isn't a number (a model edge case) is left out
	boolean[string] bad;
	foreach k, v in w if(v.to_string().to_lower_case().contains_text("nan") || v.to_string().to_lower_case().contains_text("infinity")) bad[k] = true;
	foreach k in bad remove w[k];
	// share limits: a fight term at most 40% of the score; a non-combat term (gain, need) more the less fights hurt, with
	// no limit where none can (user, 2026-12-21: "if you never get hit you can be flexible about non-combat weights")
	float ncLimit = 0.4 + 0.6 * (1 - min(1.0, hurt));
	// needs: their limit's share of the score so far, in proportion to each other
	float total = 0;
	foreach k, v in w total += autokol_termScore(v, k, capped contains k, cap[k], false);
	float biggest = 0;
	foreach i, h in hs if(h.kind == "need") biggest = max(biggest, autokol_absf(h.weight));
	foreach i, h in hs
	{
		if(h.kind != "need") continue;
		float reach = h.capped ? autokol_absf(h.cap) : max(autokol_absf(autokol_hintNow(h.key)), 20.0);
		float nw = total > 0 ? min(1.0, ncLimit) * total * (autokol_absf(h.weight) / biggest) / reach : autokol_absf(h.weight);
		w[h.key] += (h.weight < 0 ? -1 : 1) * nw;
		if(h.capped) { capped[h.key] = true; cap[h.key] = h.cap; }
	}
	// the balance cap: no term over its limit's share of the score, each on what gear can reach of it (autokol_termScore)
	if(count(w) > 1)
	{
		boolean[string] isNeed;
		foreach i, h in hs if(h.kind == "need") isNeed[h.key] = true;
		float all = 0;
		float[string] score;
		foreach k, v in w
		{
			score[k] = autokol_termScore(v, k, capped contains k, cap[k], isNeed contains k);
			all += score[k];
		}
		foreach k, v in w
		{
			if((fightTerm contains k) && v < 0) continue;	// a cost (ML where fights get harder) stays whole
			float lim = (fightTerm contains k) ? 0.4 : ncLimit;
			if(lim >= 0.999) continue;
			float others = all - score[k];
			if(score[k] > 0 && score[k] > others * (lim / (1 - lim))) w[k] = v * others * (lim / (1 - lim)) / score[k];
		}
	}
	string out = "";
	foreach i, h in hs if(h.kind == "rule") out += (out == "" ? "" : ", ") + h.raw;
	string caps = autokol_statCapRules(hints);
	if(caps != "") out += (out == "" ? "" : ", ") + caps;
	foreach k, v0 in w
	{
		float v = v0 * ((fightTerm contains k) ? autokol_fightScale : (gainTerm contains k) ? autokol_gainScale : 1.0);
		if(autokol_absf(v) < 0.001) continue;
		out += (out == "" ? "" : ", ") + to_string(v, "%.3f") + " " + k + (capped contains k ? " " + to_string(cap[k], "%.0f") + "max" : "");
	}
	return out;
}

// V for the gear on now
float autokol_gearValueNow(location loc, monster mon, string hints, string mode)
{
	autokol_gearCtx c = autokol_gearContext(autokol_parseHints(hints), mode);
	float[monster] mobs = autokol_gearMonsters(loc, mon);
	return count(mobs) == 0 ? c.gain : autokol_zoneFightValue(mobs, c);
}

// Wear the best gear for a zone (or one monster) from the hints: each attack mode's statement maximized and valued, the
// better kept; chosen again after 10 turns, a level, or new hints. Sets autokol_attackMode. False if a maximize failed.
// Whether the gear on now meets the hints' rules (+outfit, +equip, -equip, sea), so it could be kept instead.
boolean autokol_rulesMet(string hints)
{
	foreach sl in $slots[hat, weapon, off-hand, back, shirt, pants, acc1, acc2, acc3]
	{
		if(autokol_capsStats(equipped_item(sl), hints)) return false;		// never kept (autokol_statCapRules)
	}
	foreach i, h in autokol_parseHints(hints)
	{
		if(h.kind != "rule") continue;
		string r = h.raw.to_lower_case();
		string rest = h.raw.substring(min(h.raw.length(), h.raw.index_of(" ") + 1));
		if(r.starts_with("+outfit ") && !is_wearing_outfit(rest)) return false;
		if(r.starts_with("+equip ") && !have_equipped(rest.to_item())) return false;
		if(r.starts_with("-equip ") && have_equipped(rest.to_item())) return false;
		if(r == "sea" && !boolean_modifier("Adventure Underwater") && have_effect($effect[Fishy]) == 0) return false;
	}
	return true;
}

// What the gear on now scores on a statement's need terms (the hints' needs, at the statement's weights, up to their caps),
// so the model check doesn't throw away an outfit for a quest need it meets.
float autokol_needScore(string stmt, string hints)
{
	boolean[string] needs;
	foreach i, h in autokol_parseHints(hints) if(h.kind == "need") needs[h.key] = true;
	float out = 0;
	foreach i, raw in split_string(stmt, ",")
	{
		autokol_term t = autokol_parseTerm(raw);
		if(!t.ok || !(needs contains t.key)) continue;
		float now = autokol_hintNow(t.key);
		if(t.capped) now = t.weight >= 0 ? min(now, t.cap) : max(now, 0 - t.cap);
		out += t.weight * now;
	}
	return out;
}

string[string] autokol_gearChosen;
item[string, slot] autokol_gearOutfit;	// the items of each choice: what the model valued is what is worn (autokol_wearOutfit)
int[string] autokol_gearChosenAt;
string[string] autokol_gearChosenMode;
string[string] autokol_gearStmtOf;	// the statement each choice was valued on, kept outfits too (autokol_castGearBuffs)
location autokol_lastGearLoc;		// the zone and statement autokol_wearFor last dressed for
string autokol_lastGearStmt;
// The outfit on now, and putting one back on item for item. An outfit the model has valued is worn as it was valued:
// maximizing its statement again does not give the same outfit (autogrim, 2026-12-29: the step valued at 1,109 Meat had a
// shark jumper and scale-mail underwear, and two more maximizes of that statement ended on Hellish harness, Pantaloons of
// Hatred and wax face; user: "There's no point calculating if you ignore it"). False when a piece is no longer to hand.
item[slot] autokol_outfitNow()
{
	item[slot] o;
	foreach sl in $slots[hat, weapon, off-hand, back, shirt, pants, acc1, acc2, acc3] o[sl] = equipped_item(sl);
	return o;
}

boolean autokol_wearOutfit(item[slot] o)
{
	if(count(o) == 0) return false;
	foreach sl, it in o
	{
		if(it != $item[none] && equipped_item(sl) != it && item_amount(it) == 0 && equipped_amount(it) == 0) return false;
	}
	foreach sl in $slots[weapon, off-hand, hat, back, shirt, pants, acc1, acc2, acc3]
	{
		if((o contains sl) && equipped_item(sl) != o[sl] && !equip(sl, o[sl])) return false;
	}
	foreach sl, it in o if(equipped_item(sl) != it) return false;
	return true;
}

// What the model makes of the outfit on now, for comparing outfits: the turn's value plus the statement's need terms,
// and far below everything when it breaks one of the hints' rules or has no number.
float autokol_mixScore(location loc, monster mon, string hints, string mode, string stmt)
{
	if(!autokol_rulesMet(hints)) return -999999;
	float v = autokol_gearValueNow(loc, mon, hints, mode);
	string vs = v.to_string().to_lower_case();
	if(vs.contains_text("nan") || vs.contains_text("infinity")) return -999999;	// ASH ranks NaN above every number
	return v + autokol_needScore(stmt, hints);
}

// Mixes the walk's outfits. KoLmafia's maximizer rates every piece on its own and puts forward the best one a slot
// (Evaluator.java: maxUseful is 1 a slot, 3 for accessories), so one statement never finds an outfit whose pieces pay
// off together, and a minimum on a term makes it fail where outfits exist (autogrim, 2026-12-29: The Briniest Deepests
// with "cold resistance 12 min" failed and with 15 it reached 20; The Dive Bar failed at every minimum while a
// hand-picked outfit with sleaze resistance 15 scored 409 on the model against the walk's 184). The maximizer still
// names the pieces: each step's outfit is its best piece a slot at that step's weights. Starting from the outfit on
// (the best step), this tries the other steps' pieces a slot at a time (weapon and off-hand as the pair a step wore)
// and keeps a swap the model values higher, twice over at most. User, 2026-12-29: no "convoluted duplicate of
// something which already exists": the pieces and what can be worn stay KoLmafia's, the valuing is the model's.
// Returns the number of swaps kept; the mixed outfit is on.
// Three accessory slots take the best three of more than three (user, 2026-12-29: "checking the top 6 for the best
// three may make sense"): "more" holds the next accessories each step's statement put forward
// (autokol_nextAccessories). Without them the piece that mattered was never offered: in The Briniest Deepests ghost of a
// necklace ranked fourth at the last two steps, and wearing it for the diving muff took the outfit from 987 Meat a turn
// at cold resistance 17 to 1,137 at 18.
boolean[item] autokol_nextAccessories(string stmt)
{
	boolean[item] out;
	boolean[item] on;
	string ex = "";
	foreach sl in $slots[acc1, acc2, acc3]
	{
		item it = equipped_item(sl);
		if(it == $item[none] || (on contains it)) continue;
		on[it] = true;
		ex += ", -equip " + it;
	}
	if(ex == "") return out;
	// simulated: the same statement without the accessories on; nothing is worn, bought or made
	foreach i, r in maximize(stmt + ex, 0, 0, true, true)
	{
		if(r.item != $item[none] && to_slot(r.item) == $slot[acc1] && item_amount(r.item) + equipped_amount(r.item) > 0) out[r.item] = true;
	}
	return out;
}

int autokol_mixTried;
int autokol_mixOutfits(item[int, slot] seen, boolean[item] more, location loc, monster mon, string hints, string mode, string stmt)
{
	item[slot] top = autokol_outfitNow();
	float cur = autokol_mixScore(loc, mon, hints, mode, stmt);
	int kept = 0;
	autokol_mixTried = 0;
	boolean[item] accs;
	foreach n in seen foreach sl in $slots[acc1, acc2, acc3] accs[seen[n, sl]] = true;
	foreach it in more accs[it] = true;
	foreach pass in $ints[1, 2]
	{
		int keptBefore = kept;
		boolean[string] hands;
		hands[top[$slot[weapon]] + "|" + top[$slot[off-hand]]] = true;
		foreach n in seen
		{
			item w = seen[n, $slot[weapon]];
			item o = seen[n, $slot[off-hand]];
			if(hands contains (w + "|" + o)) continue;
			hands[w + "|" + o] = true;
			item wasW = top[$slot[weapon]];
			item wasO = top[$slot[off-hand]];
			top[$slot[weapon]] = w;
			top[$slot[off-hand]] = o;
			autokol_mixTried += 1;
			float s = autokol_wearOutfit(top) ? autokol_mixScore(loc, mon, hints, mode, stmt) : -999999.0;
			if(s > cur) { cur = s; kept += 1; }
			else { top[$slot[weapon]] = wasW; top[$slot[off-hand]] = wasO; }
		}
		foreach sl in $slots[hat, back, shirt, pants, acc1, acc2, acc3]
		{
			boolean acc = $slots[acc1, acc2, acc3] contains sl;
			boolean[item] pieces;
			if(acc) pieces = accs;
			else foreach n in seen pieces[seen[n, sl]] = true;
			foreach it in pieces
			{
				if(it == top[sl]) continue;
				if(acc && (it == top[$slot[acc1]] || it == top[$slot[acc2]] || it == top[$slot[acc3]])) continue;
				item was = top[sl];
				top[sl] = it;
				autokol_mixTried += 1;
				float s = autokol_wearOutfit(top) ? autokol_mixScore(loc, mon, hints, mode, stmt) : -999999.0;
				if(s > cur) { cur = s; kept += 1; }
				else top[sl] = was;
			}
		}
		if(kept == keptBefore) break;
	}
	autokol_wearOutfit(top);
	return kept;
}

boolean autokol_wearFor(string who, location loc, monster mon, string hints)
{
	string key = loc + "|" + mon + "|" + hints + "|" + my_level();		// the hints as given: prices move with our Meat
	hints = autokol_pricedHints(loc, hints);
	if((autokol_gearChosen contains key) && my_turncount() - autokol_gearChosenAt[key] < 10)
	{
		if(autokol_wearOutfit(autokol_gearOutfit[key]))
		{
			autokol_attackMode = autokol_gearChosenMode[key];
			autokol_lastGearLoc = loc;
			autokol_lastGearStmt = autokol_gearStmtOf[key];
			return true;
		}
		remove autokol_gearChosen[key];		// a piece of it is gone: chosen again
	}
	string low = hints.to_lower_case();
	string[int] modes;
	if(!low.contains_text("weapononly") && autokol_strongestSpell($monster[none], false) != $skill[none]) modes[count(modes)] = "spell";
	if(!low.contains_text("spellonly") || count(modes) == 0) modes[count(modes)] = "weapon";
	// the outfit on now, valued by the model with its real stats, ML and penalties, in its better mode
	item[slot] before = autokol_outfitNow();
	float vBefore = 0;
	string modeBefore = "";
	float winBefore = 1;
	if(autokol_rulesMet(hints))
	{
		foreach i, md in modes
		{
			float v = autokol_gearValueNow(loc, mon, hints, md);
			string vs = v.to_string().to_lower_case();
			if(vs.contains_text("nan") || vs.contains_text("infinity")) continue;
			if(modeBefore == "" || v > vBefore)
			{
				vBefore = v;
				modeBefore = md;
				autokol_gearStatement(loc, mon, hints, md);
				winBefore = autokol_gearWin;
			}
		}
	}
	string[string] stmts;
	float[string] needBefore;
	foreach i, md in modes
	{
		stmts[md] = autokol_gearStatement(loc, mon, hints, md);
		needBefore[md] = autokol_needScore(stmts[md], hints);
	}
	// From generic gear to specialised gear, a step at a time (user, 2026-12-28: "starting with generic gear and gradually
	// morphing it into specialised gear let's you see how specialised you go whilst maintaining effectiveness"). Each step
	// asks for more of the hints' gains and less of the fight terms, in six steps of a fifth from none and all to all and
	// none (four steps until 2026-12-29: The Dive Bar's answer lay between the third and the last, where nothing was
	// tried), on weights worked out in the outfit the step before put on, and the model values the whole outfit with both
	// in full. With the fight terms kept whole at every step, the full gains still moved no gear: on
	// 2026-12-29 autogrim's four steps for The Briniest Deepests all scored 171 Meat at cold resistance 3 of a reachable
	// 24. Every step is tried and the best
	// kept (user, 2026-12-29: "it was designed to test all 4, stopping soon is a flaw": a step that changed no gear scored
	// the same and ended the walk at none of the gains, 48 pearl fights at the least progress). Until 2026-12-28 there was
	// one statement with the gains in full, taken or dropped whole:
	// on 2026-12-28 autogrim's Dive Bar outfit with sleaze resistance scored 100 against 675 for the one that was on, and
	// the pearl was farmed at resistance 5 of a reachable 20. Hints with no gains have nothing to walk: one step.
	boolean gains = false;
	foreach i, h in autokol_parseHints(hints)
	{
		if(h.kind == "gain") gains = true;
		if(h.kind == "flag" && h.raw.to_lower_case() == "defensive") { gains = false; break; }
	}
	float[int] steps;
	if(gains) { steps[0] = 0.0; steps[1] = 0.2; steps[2] = 0.4; steps[3] = 0.6; steps[4] = 0.8; steps[5] = 1.0; }
	else steps[0] = 1.0;
	string best = "";
	string bestMode = "";
	float bestV = 0;
	float bestWin = 1;
	float bestScale = 1;
	item[slot] bestOutfit;
	item[string, int, slot] seen;	// every step's outfit, by mode: the pieces autokol_mixOutfits tries
	boolean[string, item] more;		// and the next accessories each step's statement put forward
	int nSeen = 0;
	string walk = "";		// each step's value, for the log
	foreach i, md in modes
	{
		foreach j, sc in steps
		{
			string stmt = stmts[md];
			if(gains)
			{
				autokol_gainScale = sc;
				autokol_fightScale = 1 - sc;
				stmt = autokol_gearStatement(loc, mon, hints, md);
				autokol_gainScale = 1.0;
				autokol_fightScale = 1.0;
			}
			if(!autokol_maximize(stmt, false)) break;
			foreach sl, it in autokol_outfitNow() seen[md, nSeen, sl] = it;
			nSeen += 1;
			if(gains) foreach it in autokol_nextAccessories(stmt) more[md, it] = true;
			float v = autokol_gearValueNow(loc, mon, hints, md);
			autokol_gearStatement(loc, mon, hints, md);		// sets autokol_gearWin for this mode
			float win = autokol_gearWin;
			string vs = v.to_string().to_lower_case();
			if(vs.contains_text("nan") || vs.contains_text("infinity")) v = -999999;	// ASH ranks NaN above every number
			if(gains) walk += (walk == "" ? "" : ", ") + md + " " + round(100 * sc) + "%=" + round(v);
			if(best == "" || v > bestV)
			{
				best = stmt;
				bestMode = md;
				bestV = v;
				bestWin = win;
				bestScale = sc;
				bestOutfit = autokol_outfitNow();
			}
		}
	}
	if(best == "") return false;
	if(!autokol_wearOutfit(bestOutfit)) return false;		// the step the model valued, not its statement maximized again
	if(gains)
	{
		float walkV = bestV;
		int kept = autokol_mixOutfits(seen[bestMode], more[bestMode], loc, mon, hints, bestMode, best);
		if(kept > 0)
		{
			bestOutfit = autokol_outfitNow();
			bestV = autokol_gearValueNow(loc, mon, hints, bestMode);
			autokol_gearStatement(loc, mon, hints, bestMode);
			bestWin = autokol_gearWin;
		}
		walk += "; " + kept + " of " + autokol_mixTried + " swaps with other steps' pieces kept, " + round(walkV) + " to " + round(bestV);
	}
	// the model checks the result: an outfit worth less than the one that was on is never kept (the weights are slopes;
	// the model sees the whole outfit, as a red shirt's -50% stats and +20 ML)
	float needAfter = autokol_needScore(best, hints);
	if(modeBefore != "" && bestV + needAfter < vBefore + needBefore[bestMode] - 0.01 * autokol_absf(vBefore))
	{
		autokol_wearOutfit(before);
		foreach sl, it in before autokol_gearOutfit[key, sl] = it;
		print("AUTOKOL_GEAR " + who + " " + (mon != $monster[none] ? mon.to_string() : loc.to_string()) + ": kept the outfit that was on ("
			+ modeBefore + ", a turn worth about " + round(vBefore) + " Meat, win " + round(100 * winBefore) + "%); the new one was worth "
			+ round(bestV) + (gains ? " (steps: " + walk + ")" : "") + " | " + best, "blue");
		autokol_gearChosen[key] = "";
		autokol_gearChosenAt[key] = my_turncount();
		autokol_gearChosenMode[key] = modeBefore;
		autokol_gearStmtOf[key] = stmts[modeBefore];
		autokol_lastGearLoc = loc;
		autokol_lastGearStmt = stmts[modeBefore];
		autokol_attackMode = modeBefore;
		return true;
	}
	// buffs and the upgrade check work on the whole statement (fight terms and gains in full), as before the walk: on
	// 2026-12-29 they were given the walk's "none of the gains" step
	string whole = gains ? autokol_gearStatement(loc, mon, hints, bestMode) : best;
	autokol_gearChosen[key] = best;
	foreach sl, it in bestOutfit autokol_gearOutfit[key, sl] = it;
	autokol_gearChosenAt[key] = my_turncount();
	autokol_gearChosenMode[key] = bestMode;
	autokol_gearStmtOf[key] = whole;
	autokol_lastGearLoc = loc;
	autokol_lastGearStmt = whole;
	autokol_attackMode = bestMode;
	print("AUTOKOL_GEAR " + who + " " + (mon != $monster[none] ? mon.to_string() : loc.to_string()) + ": " + bestMode
		+ " gear, a turn worth about " + round(bestV) + " Meat, win " + round(100 * bestWin) + "%"
		+ (gains ? ", " + round(100 * bestScale) + "% of the way to specialised gear (steps: " + walk + ")" : "") + " | " + best, "blue");
	return true;
}

// Buff skills for the zone just dressed for, on the same statement the gear was valued on (autokol_wearFor): survival,
// damage and the zone's gains as the fight model weighs them, so a buff is chosen the way a piece of gear is (user,
// 2026-12-22: autosea's own "meat drop, 0.5 exp" for its buffs "affects survivability and is unique, fold it into the
// shared"). Nothing when the last dressing was for another zone. autokol_castBuffs keeps its limits (songs, expressions,
// thralls) and mpSpare.
void autokol_castGearBuffs(string script, location loc, int mpSpare)
{
	if(autokol_lastGearStmt == "" || autokol_lastGearLoc != loc) return;
	autokol_castBuffs(script, autokol_lastGearStmt, mpSpare, false, false, "", 0);
}

// autoscend's baseline statement in a run, or its default
string autokol_runStatement()
{
	string s = get_property("auto_maximize_baseline");
	if(s == "" || s.to_lower_case() == "default" || s.to_lower_case() == "disabled") s = defaultMaximizeStatement();
	return s;
}

// Base Meat a fight's hundredth where we adventure: what a point of the statement is worth a turn.
float autokol_pointMeatPerTurn()
{
	float meat = 0;
	float fights = 0;
	foreach mob, rate in appearance_rates(my_location(), false)
	{
		if(mob == $monster[none] || rate <= 0) continue;
		meat += rate * meat_drop(mob);
		fights += rate;
	}
	return max(20.0, fights > 0 ? meat / fights : 0.0) / 100.0;
}

// Terms added to autoscend's own statement (it wears the gear in a run), pins and rules as they are. HELD BACK, by the
// same rule as the scripts' needs ("Needs as priced, capped gains" above; user, 2026-12-29: "align autokol's stuck needs
// with this method"): each term has a cap, its own or what gear reaches; and together, at those caps, they are worth no
// more than a turn (in the statement's points, autokol_pointMeatPerTurn) and no more than 40% of the statement's score.
// The price is a ceiling: terms worth less than it keep their weights. Until that day each term was held to 40% on its
// own, so a zone's four ghost terms could come to more than the rest of the statement, and a term with no cap had none.
string autokol_balancedTerms(string base, string terms)
{
	float baseScore = 0;
	foreach i, raw in split_string(base, ",")
	{
		autokol_term t = autokol_parseTerm(raw);
		if(t.ok && !raw.contains_text("+") && !raw.contains_text("equip")) baseScore += autokol_termScore(t.weight, t.key, t.capped, t.cap, false);
	}
	string out = "";
	autokol_term[int] held;
	float score = 0;
	foreach i, raw in split_string(terms, ",")
	{
		string tok = trim(raw);
		if(tok == "") continue;
		autokol_term t = autokol_parseTerm(tok);
		if(!t.ok || tok.starts_with("+") || tok.contains_text("equip") || baseScore <= 0)
		{
			out += (out == "" ? "" : ",") + tok;
			continue;
		}
		if(!t.capped)
		{
			t.cap = autokol_reach(t.key, t.weight < 0);
			if(t.cap <= 0) t.cap = 20;
			t.capped = true;
		}
		held[count(held)] = t;
		score += autokol_absf(t.weight * t.cap);
	}
	float most = min(0.4 * baseScore, autokol_turnValue(my_meat()) / autokol_pointMeatPerTurn());
	float share = score > most ? most / score : 1.0;
	foreach i, t in held
	{
		out += (out == "" ? "" : ",") + to_string(t.weight * share, "%.3f") + t.key + " " + to_string(autokol_absf(t.cap), "%.0f") + "max";
	}
	return out;
}

// The item drop that makes this item's drop certain in a zone (100% / its best rate - 100%), as a need term; "" if
// nothing there drops it.
string autokol_itemFarmTerm(item it, location loc)
{
	float best = 0;
	foreach m, rate in appearance_rates(loc)
	{
		if(m == $monster[none] || rate <= 0) continue;
		foreach i, d in item_drops_array(m)
		{
			if(d.drop == it && d.rate > best) best = d.rate;
		}
	}
	if(best <= 0) return "";
	return "1item " + max(0, ceil(100 * (100 / best - 1))) + "max";
}

// HP an HP-restoring familiar gave back in each of its last 10 fights this life (in-combat HP gains from the session log,
// autostart's parseTurn, while it was out), 0s included, each with the rounds it had to act in: the rounds the monster
// lived through our attack, one less than the rounds we hit it in (a one-hit kill leaves the pet none).
//   autokol_petHeal = "<ascension>|<familiar>=<hp>:<rounds>,<hp>:<rounds>,...|..." (older entries have no ":<rounds>")
void autokol_notePetHeal(familiar fam, string result, int healed, int hitRounds)
{
	if(result == "" || !autokol_restoresHp(fam)) return;
	string mine = autokol_rec("autokol_petHeal", fam.to_string());
	string entry = healed + ":" + max(0, hitRounds - 1);
	string[int] vals = split_string(mine == "" ? entry : mine + "," + entry, ",");
	string out = "";
	for(int i = max(0, count(vals) - 10); i < count(vals); i++) out += (out == "" ? "" : ",") + vals[i];
	autokol_setRec("autokol_petHeal", fam.to_string(), out);
}

// The HP our HP-restoring familiar gives back in an average fight, from at least 5 recorded, or -1.
float autokol_petHealPerFight()
{
	familiar fam = autokol_hpFamiliar();
	if(fam == $familiar[none]) return -1;
	string mine = autokol_rec("autokol_petHeal", fam.to_string());
	if(mine == "") return -1;
	string[int] vals = split_string(mine, ",");
	if(count(vals) < 5) return -1;
	int sum = 0;
	foreach j, v in vals sum += split_string(v, ":")[0].to_int();
	return sum.to_float() / count(vals);
}

// The HP our HP-restoring familiar gives back for each round it gets (autokol_notePetHeal), from at least 3 recorded
// fights that gave it a round, or -1.
float autokol_petHealPerRound()
{
	familiar fam = autokol_hpFamiliar();
	if(fam == $familiar[none]) return -1;
	string mine = autokol_rec("autokol_petHeal", fam.to_string());
	if(mine == "") return -1;
	int healed = 0;
	int rounds = 0;
	int fights = 0;
	foreach j, v in split_string(mine, ",")
	{
		string[int] f = split_string(v, ":");
		if(count(f) < 2 || f[1].to_int() <= 0) continue;
		healed += f[0].to_int();
		rounds += f[1].to_int();
		fights += 1;
	}
	return fights >= 3 ? healed.to_float() / rounds : -1;
}

// How many rounds we hit a monster in, in an average fight there, from the fight model (autokol_bestPerRound against
// each monster), 1 when it can't be told.
float autokol_zoneHitsPerFight(location loc)
{
	float hits = 0;
	float share = 0;
	foreach mob, rate in appearance_rates(loc, false)
	{
		if(mob == $monster[none] || rate <= 0) continue;
		float perRound = autokol_bestPerRound(mob);
		hits += rate / 100.0 * (perRound > 0 && monster_hp(mob) > 0 ? ceil(autokol_killRounds(monster_hp(mob), perRound)) : 1);
		share += rate / 100.0;
	}
	return share > 0 ? max(1.0, hits / share) : 1.0;
}

// The stall's rounds and item (autokol_stallCombat, below).
int autokol_stallRounds = 14;

// autokol_stallItem is in autokol_common.ash

// What our HP-restoring familiar gives back in a fight there: its heal a round (autokol_petHealPerRound) for each round
// the monster lives through our attack (user, 2026-11-27: "multi hits would give regen pet a chance"; "score each zone
// as heals per turn"), else its average a fight while the rounds aren't on record yet.
float autokol_zonePetHeal(location loc)
{
	float perRound = autokol_petHealPerRound();
	// where monsters miss, a stall item gives it the stall's rounds whatever our kill speed (autokol_stallCombat)
	float rounds = max(0.0, autokol_zoneHitsPerFight(loc) - 1);
	if(autokol_stallItem() != $item[none] && autokol_monstersMiss(loc)) rounds = max(rounds, autokol_stallRounds);
	if(perRound >= 0) return perRound * rounds;
	return max(0.0, autokol_petHealPerFight());
}

// The cheapest restore with a fixed amount of HP (hp true) or MP that an NPC sells us now, by Meat a point; none if no
// NPC sells one. autokol_restoreAmount is what it restores.
// With mall true, mall items count too (at mall_price, where we can buy there), and so do the ones that restore all or
// half, at our max (user, 2026-12-05: "add other restore options such as scrolls to the recovery": a scroll of drastic
// healing, a full heal for about 214 Meat in the mall, against about 3,500 Meat of soda water for Tongue of the Walrus).
float autokol_restoreAmount = 0;
item autokol_cheapestRestore(boolean hp, boolean mall)
{
	item best = $item[none];
	float bestPer = 0;
	autokol_restoreAmount = 0;
	boolean mallOk = mall && can_interact() && get_property("autoSatisfyWithMall").to_boolean();
	foreach name, m in __restoration_methods()
	{
		float amount = hp ? m.hp_restored : m.mp_restored;
		string variable = hp ? m.restores_variable_hp : m.restores_variable_mp;
		int most = hp ? my_maxhp() : my_maxmp();
		if(mall && variable == __RESTORE_ALL) amount = most;
		else if(mall && variable == __RESTORE_HALF) amount = most / 2;
		else if(variable == __RESTORE_ALL || variable == __RESTORE_HALF || variable == __RESTORE_SCALING) continue;
		if(m.type != "item" || amount <= 0)
		{
			continue;
		}
		item it = name.to_item();
		int price = npc_price(it) > 0 ? npc_price(it) : (mallOk && is_tradeable(it) ? mall_price(it) : 0);
		if(it == $item[none] || !auto_is_valid(it) || price <= 0)
		{
			continue;
		}
		float per = price / amount;
		if(best == $item[none] || per < bestPer)
		{
			best = it;
			bestPer = per;
			autokol_restoreAmount = amount;
		}
	}
	return best;
}
item autokol_cheapestRestore(boolean hp)
{
	return autokol_cheapestRestore(hp, false);
}

// Meat an HP (hp true) or MP costs from the cheapest restore with a fixed amount that an NPC sells us now, 0 if none.
float autokol_meatPerRestored(boolean hp)
{
	item it = autokol_cheapestRestore(hp);
	return it == $item[none] ? 0.0 : npc_price(it) / autokol_restoreAmount;
}

// HP also from a healing skill's MP at what MP costs (Disco Nap 8 MP for 20 HP; a full heal counts up to max HP) when
// that's cheaper (user, 2026-12-10: "consider where recovery is paid for"): grimwiz's run 114 healed mostly with Disco
// Nap on bought MP.
float autokol_meatPerHp()
{
	float best = autokol_meatPerRestored(true);
	float mp = autokol_meatPerMp();
	if(mp <= 0) return best;
	foreach name, m in __restoration_methods()
	{
		if(m.type != "skill" || m.hp_restored <= 0) continue;
		skill sk = name.to_skill();
		if(sk == $skill[none] || !auto_have_skill(sk) || mp_cost(sk) <= 0) continue;
		float per = mp_cost(sk) * mp / min(m.hp_restored, max(1, my_maxhp()));
		if(best <= 0 || per < best) best = per;
	}
	return best;
}

float autokol_meatPerMp()
{
	return autokol_meatPerRestored(false);
}

// HP lost a turn in a zone we can fight in at this HP with impunity, or -1 if it isn't one: no boss, and no single hit of
// theirs can drop us. Each monster dies to one hit, or to two when an HP-restoring familiar gives back at least what they
// hit for (user, 2026-11-23: "if a regen pet is available then 2 hit kills when no net damage is taken are allowed").
// Kills and hits come from the fight model (autokol_bestPerRound, autokol_monsterHitChance) on our stats and gear now. A
// one-hit monster may still hit once before we act; a two-hit one twice, both before the familiar's heal
// (autokol_petHealPerFight), which the caller counts as the turn's value. And a monster whose hits
// cost us nothing (autokol_hitsCostNothing) costs nothing however long the fight, so long as the free weapon attack
// kills it within 20 rounds (user, 2026-11-24: "farm zones extend to where we can adventure without cost (mp or hp) -
// not just kill in two hits"); the fork's combat finishes such a monster with that attack (auto_cheapestKill), while
// vanilla's may still spend MP on a skill. autokol_fightShare is the share of the last zone's turns that are fights,
// where that familiar heals (declared above, with autokol_hpFarmHp).

float autokol_lowHpFightCost(location loc, int hp)
{
	autokol_fightShare = 0;
	float petHeal = -2;		// looked up only when a monster needs two hits
	float cost = 0;
	boolean anyFight = false;
	foreach mob, rate in appearance_rates(loc, false)
	{
		if(mob == $monster[none] || rate <= 0)
		{
			continue;
		}
		if(mob.boss || autokol_monsterDamage(mob) >= hp)
		{
			return -1;
		}
		// From the fight model (2026-12-10; the zone's recorded kills decided it before, and went stale as our stats
		// changed): the rounds our best attack needs, and the HP its hits cost, each landing at its chance against our
		// Moxie (one that can't land costs nothing: user, 2026-12-04, "A monster that can't hit does no damage"), in the
		// rounds it gets: one before each of ours after the first, and one before our first if it wins initiative
		// (KoLmafia's jump_chance is ours to win it).
		float perRound = autokol_bestPerRound(mob);
		boolean canDamage = perRound > 0 && monster_hp(mob) > 0;
		int rounds = canDamage ? ceil(autokol_killRounds(monster_hp(mob), perRound)) : 99;	// the shared rounds model
		float hitLoss = autokol_monsterHitChance(mob) * autokol_monsterDamage(mob);
		if(rounds <= 1)
		{
			cost += rate / 100.0 * autokol_hitExposure(mob, 1) * hitLoss;
		}
		else if(autokol_hitsCostNothing(loc, mob) && autokol_freeAttackRounds(mob) > 0 && autokol_freeAttackRounds(mob) <= 20)
		{
			// a long fight, but a free one: its hits do nothing or almost never land, and our free weapon attack finishes
			// it within 20 of the 30 rounds
		}
		else
		{
			if(rounds > 2) return -1;
			if(petHeal == -2) petHeal = autokol_petHealPerFight();
			float lost = autokol_hitExposure(mob, rounds) * hitLoss;
			if(petHeal < 0 || lost > petHeal || 2 * autokol_monsterDamage(mob) >= hp) return -1;
			cost += rate / 100.0 * lost;
		}
		autokol_fightShare += rate / 100.0;
		anyFight = true;
	}
	return anyFight ? cost : -1;
}

// ---- Farmable zones (user, 2026-11-23: "it should include any farmable zone recalculated regularly to know what can be
// farmed safely as stats and equipment improves. consider, later we will be farming the sea and its a generic problem,
// not an initial fixed set") ----
// Every zone KoLmafia knows is checked, at most once every 10 turns and again after a level: kept if we can adventure
// there now and it could be fought with impunity at full HP (autokol_lowHpFightCost): it has fights, no boss, every
// monster dies to one hit (or two, with an HP-restoring familiar that out-heals them) and none of their hits could drop us. Quest zones count like any other. Clan dungeons count
// too, unless autokol_excludeClanDungeons is true (user, 2026-11-23: "you must not exclude clan dungeons unless a variable
// is set to exclude them"), for an account the clan's rules keep out of them. The Slime Tube never counts: its fights
// coat you in slime, a debuff that hits harder every fight, anywhere (user, 2026-12-01: "leave farming the slime tube
// out of the farm zone, as it's got a debuff, the others should be OK"). Nor do the CyberRealm's zones: its monsters
// resist all damage but CyberRealm skills, and autoscend never fights there (user, 2026-12-09: "follow autoscend's advice
// and avoid combats in there until we learn how to damage the monsters"; grimwiz cast spells at a null container in
// Cyberzone 1 for 18 rounds without hurting it). Whether a zone is safe at our HP now,
// passes autokol's gates, and pays, is decided when it's used.
// Each zone's HP lost a turn (autokol_lowHpFightCost) is kept with it (autokol_farmZoneCost), so the Meat zone's test of
// its hits against our regen (autokol_hpLossOverRegen) reads it instead of working it out for every zone every turn
// (user, 2026-12-04: "if each zone records if its safe then that doesnt need to be recalculated"; autogrim took about
// 25 seconds a turn re-ranking 63 zones, "it may take more than a day to run a day's turns"). A lost fight rebuilds it
// (autokol_noteLostFight).
//   _autokol_farmZones = "<turn>:<level>|zone=cost|zone=cost|..."
boolean[location] autokol_safeFarmZones()
{
	boolean[location] zones;
	string stamp = my_turncount() + ":" + my_level();
	string rec = get_property("_autokol_farmZones");
	string[int] cached = split_string(rec, "\\|");
	string[int] at = split_string(cached[0], ":");
	string was = "";
	boolean costed = true;		// a record from before the costs were kept is rebuilt
	foreach i, entry in cached
	{
		if(i == 0 || entry == "") continue;
		int eq = last_index_of(entry, "=");
		if(eq < 0) costed = false;
		was += (eq < 0 ? entry : substring(entry, 0, eq)) + "|";
	}
	if(costed && count(at) == 2 && at[1].to_int() == my_level() && my_turncount() - at[0].to_int() < 10)
	{
		if(rec != autokol_farmZoneRec)
		{
			clear(autokol_farmZoneCost);
			foreach i, entry in cached
			{
				int eq = last_index_of(entry, "=");
				if(i > 0 && eq > 0) autokol_farmZoneCost[substring(entry, 0, eq).to_location()] = substring(entry, eq + 1).to_float();
			}
			autokol_farmZoneRec = rec;
		}
		foreach loc in autokol_farmZoneCost zones[loc] = true;
		return zones;
	}
	string out = stamp + "|";
	string names = "";
	clear(autokol_farmZoneCost);
	boolean noClan = get_property("autokol_excludeClanDungeons").to_boolean();
	foreach loc in $locations[]
	{
		if(!can_adventure(loc) || loc == $location[The Slime Tube] || loc.zone == "Server Room"
			|| (noClan && (loc.zone == "Clan Basement" || loc.parent == "Clan Basement"))) continue;
		float cost = autokol_lowHpFightCost(loc, my_maxhp());
		if(cost < 0) continue;
		zones[loc] = true;
		autokol_farmZoneCost[loc] = cost;
		out += loc + "=" + cost + "|";
		names += loc + "|";
	}
	set_property("_autokol_farmZones", out);
	autokol_farmZoneRec = out;
	if(was != names)
	{
		print("autokol: zones we can farm with impunity at full HP: " + (count(zones) == 0 ? "none" : names), "blue");
	}
	return zones;
}

// HP regen we can bring to a fight: an HP-restoring familiar (autokol_hpFamiliar), or HP regen from what we have on or
// could put on (the baseline's regen terms, autokol_regenWeights).
boolean autokol_haveHpRegen()
{
	if(autokol_hpFamiliar() != $familiar[none] || numeric_modifier("HP Regen Min") > 0)
	{
		return true;
	}
	foreach it in get_inventory()
	{
		if(numeric_modifier(it, "HP Regen Min") > 0 && can_equip(it) && auto_is_valid(it)) return true;
	}
	return false;
}

// The pre-adventure heal stops at 75% (user, 2026-11-23: "the buy hp restores should only have come to 75%, leaving 30hp
// short. it shouldnt have spent to 100%"). autoscend's pre-adventure script heals to full whenever HP is at or below 75%
// (vanilla and the fork alike), so on 2026-11-23 a second rest was taken for the last 3 HP. Called by autokol_pre_adv.ash
// just before it, this heals to one HP over 75%, so its check finds nothing to do: autoscend's own acquireHP first, with
// its restore-failure abort off for the call (vanilla's _auto_ignoreRestoreFailureToday) since the Meat may not cover it,
// then a paid rest while still at or under 75%, up to 3 (the fork's f8417bbd lesson: with no Meat and no free rest,
// vanilla aborted the day at 2/38 HP). autokol_lowHpTask has already farmed instead where a regen method allows it, so a
// rest here means there's no regen, no safe zone, or 3 farming turns in a row. Not on an HP-farming turn
// (_auto_lowHpZone), where the point is not to spend. Max HP is the one before autoscend picks this turn's gear; gear that
// raises it can still leave us under its 75%.
//
// The 75% is of the max HP the HP decision (autokol_lowHpDecide) saw this turn, so a gear change between the decision
// and the heal can't turn "no heal needed" into a rest (2026-11-24: grimwiz decided at 364/460 HP that no heal was
// needed, then an orchard task's gear raised max HP to 507 and the heal rested a turn for 17 HP; autoscend's own gear
// for the fight gave 463). Off a decided turn (bedtime's free fights), the max HP now.
int autokol_hpBase()
{
	string[int] f = split_string(get_property("_autokol_lowHpMaxHp"), ":");
	if(count(f) == 2 && f[0].to_int() == my_turncount()) return f[1].to_int();
	return my_maxhp();
}

void autokol_healToThreshold()
{
	int goal = min(my_maxhp(), floor(autokol_hpBase() * 0.75) + 1);
	if(autokol_inTower() || my_hp() >= goal || get_property("_auto_lowHpZone") == my_location() + "@" + my_turncount())
	{
		return;
	}
	string ignore = get_property("_auto_ignoreRestoreFailureToday");
	set_property("_auto_ignoreRestoreFailureToday", true);
	acquireHP(goal);
	set_property("_auto_ignoreRestoreFailureToday", ignore);
	// acquireHP counts a goal under max HP as met at 95% of it and returns without healing, so only a shortfall below that
	// means nothing affordable was left: within it, no rest (2026-11-24: grimwiz at 364/507 HP, goal 381, rested a turn
	// with 13,000 Meat on hand; autogrim at 88/122, goal 92, the same).
	for(int rests = 0; rests < 3 && my_hp() < goal * 0.95 && my_adventures() > 0 && have_effect($effect[Beaten Up]) == 0; rests++)
	{
		int before = get_property("timesRested").to_int();
		print("autokol: at " + my_hp() + "/" + my_maxhp() + " HP with nothing affordable left to heal, so resting.", "blue");
		doRest();
		if(get_property("timesRested").to_int() <= before) break;
	}
}

// How many times a farming turn counts against buying or resting (user, 2026-11-29: "make the farm ratio be 1x, changing
// to 3x when less than 9k meat owned"). It was 3 always (2026-11-19/23), and in life 111 that made 111 turns of HP
// farming instead of buying restores, most of a day: with Meat on hand, a turn is worth more than what it saves.
float autokol_farmBias()
{
	return my_meat() < 9000 ? 3.0 : 1.0;
}


// The decision is made once a loop, near the start of autokol_doTasks (autokol_lowHpDecide), and the HP heal to 75% made
// there too when it isn't to farm: autoscend calls its pre-adventure script directly for some fights (autoAdvBypass: the
// science tent's free fight at bedtime on 2026-11-23), which skips autokol_pre_adv.ash and healed to full. The farm
// itself is a task (autokol_lowHpTask), after the autokol tasks ahead of it.
location autokol_lowHpPick = $location[none];
string autokol_lowHpNote = "";

boolean autokol_lowHpDecide()
{
	autokol_lowHpPick = $location[none];
	autokol_lowHpNote = "";
	set_property("_autokol_lowHpMaxHp", my_turncount() + ":" + my_maxhp());	// the heal's 75% is of this (autokol_hpBase)
	// After autoscend stopped for want of a restore (autokol_noteRestoreFailure): farm until full, whatever the usual
	// tests say: the best Meat zone where monsters miss us (autokol_bestZone("hp"); user, 2026-11-26: "farming for hp should
	// be in zones where monsters miss"), else the best farm location (user, same day: "it should farm in the best farm
	// location not the safest"): the upgrade check's farm target when it's open, else where the Meat or experience step
	// would go (autokol_fallbackZone, which always has one: the easiest open zone, or the Noob Cave). autokol_lowHpTask marks it an
	// HP-farming turn, so the pre-adventure script adds the regen terms (autokol_addZoneRegen) and brings the regen pet
	// (autokol_lowHpFamiliar; the Mosquito, from the larva quest, if nothing better).
	if(get_property("_autokol_hpFarmToFull").to_boolean())
	{
		if(my_hp() >= my_maxhp() || autokol_inTower())
		{
			remove_property("_autokol_hpFarmToFull");
		}
		else
		{
			// only where we can't be hit (autokol_bestZone("hp"); user, 2026-11-28: "hp farming must be a zone where you cant
			// be hit"): with no such zone there's no HP farm, and the heal to 75% rests (autokol_healToThreshold)
			location pick = autokol_bestZone("hp");
			if(pick == $location[none])
			{
				print("autokol: at " + my_hp() + "/" + my_maxhp() + " HP after autoscend found no restore it would use, but no zone we "
					+ "can farm is one where monsters can't hit us, so no HP farm.", "blue");
				remove_property("_autokol_hpFarmToFull");
				return false;
			}
			autokol_lowHpPick = pick;
			autokol_lowHpNote = "autokol: at " + my_hp() + "/" + my_maxhp() + " HP after autoscend found no restore it would use, "
				+ "farming HP in " + pick + ", where monsters can't hit us, with regen gear and the regen pet until we're full.";
			return true;
		}
	}
	if(autokol_inTower() || my_hp() > my_maxhp() * 0.75 || have_effect($effect[Beaten Up]) > 0 || haveFreeRestAvailable())
	{
		return false;		// the pre-adventure script won't heal (it does at 75%), or a free rest heals for nothing
	}
	// No limit on farming turns in a row: the "three" of 2026-11-23 was meant for the tent's paid rests (user, 2026-11-26:
	// "remove the cap, i dont think i meant that in context... tent rests were the ones capped"), which
	// autokol_healToThreshold still caps at 3.
	float restHp = autokol_restHp();
	float meatPerHp = autokol_meatPerHp();		// 0 if no NPC sells an HP restore: the Meat buys no HP
	boolean pet = autokol_hpFamiliar() != $familiar[none];
	location best = autokol_bestZone("hp");		// where we can't be hit, by HP a turn (autokol_hpFarmHp)
	float bestHp = best == $location[none] ? 0.0 : autokol_hpFarmHp(best);		// sets autokol_fightShare for best
	float bestPetHp = best == $location[none] || !pet ? 0.0 : autokol_zonePetHeal(best) * autokol_fightShare;
	// A farming turn also gives Meat and experience, so its HP counts autokol_farmBias() times against a rest's,
	// the same bias as farming over buying in autokol_upgrade (user, 2026-11-19: "factor a 2x benefit to farming, it
	// gives meat and xp. maybe 3x or 4x"; 2026-11-23: "remember the factor of 3 preference over farming").
	// Where the Meat on hand can't buy back to 75%, the heal would end in a paid rest: with a regen method, farm instead
	// (user, 2026-11-23: "only a paid rest if there is no regen method").
	float bias = autokol_farmBias();
	int gap = floor(my_maxhp() * 0.75) + 1 - my_hp();
	boolean shortOfMeat = meatPerHp <= 0 || (my_meat() - meatReserve()) / meatPerHp < gap;
	boolean regen = autokol_haveHpRegen();
	if(best == $location[none] || (bestHp * bias < restHp && !(shortOfMeat && regen)))
	{
		return false;
	}
	string why = bestHp * bias >= restHp ? "farming HP before buying it" : "short of Meat for the " + gap + " HP to 75% and we have regen, so farming HP rather than resting";
	autokol_lowHpPick = best;
	autokol_lowHpNote = ("autokol: at " + my_hp() + "/" + my_maxhp() + " HP with " + my_meat() + " Meat, " + why + ": a turn in " + best
		+ ", where monsters can't hit us, heals about " + round(bestHp) + " HP ("
		+ (pet ? round(bestPetHp) + " from " + autokol_hpFamiliar() + "'s heal, " : "") + round(autokol_hpRegenPerTurn())
		+ " regen), counted " + to_string(bias, "%.1f") + " times for the farm, against " + round(restHp)
		+ " HP for a turn's rest, so adventuring there without healing.");
	return true;
}

// The HP an HP-farming turn farms to: full after a restore failure, else one over 75%, both of the max HP the HP decision
// saw (autokol_hpBase), never over the max HP the farm's gear gives. Of the max HP now, the farm's gear moved the target
// under us: on 2026-11-28 grimwiz decided at 341/532 HP and the regen gear made it 341/354, and at 392/537 and then
// 392/514, both over 75%, so the stall (autokol_stallCombat) stopped at once (user, 2026-11-28: "trace why hp farming
// sometimes didnt work").
int autokol_hpFarmTarget()
{
	int base = autokol_hpBase();
	int target = get_property("_autokol_hpFarmToFull").to_boolean() ? base : floor(base * 0.75) + 1;
	return min(my_maxhp(), target);
}

// Restores bought with the Meat gained since this stretch of HP farming began (Meat on hand over startMeat, so what was
// already bought comes off it), the cheapest an NPC sells, each only if it fits under the HP we farm to: full after a
// restore failure, else one over the 75% the pre-adventure heal works to.
void autokol_buyFarmedHp(int startMeat)
{
	item r = autokol_cheapestRestore(true);
	if(r == $item[none]) return;
	float amount = autokol_restoreAmount;
	int price = npc_price(r);
	int target = autokol_hpFarmTarget();
	int bought = 0;
	while(my_meat() - startMeat >= price && my_hp() + amount <= target && bought < 50)
	{
		if(item_amount(r) == 0 && !buy(1, r)) break;
		if(!use(1, r)) break;
		bought += 1;
	}
	if(bought > 0)
	{
		print("autokol: " + bought + " " + r + " bought with the Meat this HP farming has made (" + (my_meat() - startMeat + bought * price)
			+ " since it began), now " + my_hp() + "/" + my_maxhp() + " HP.", "blue");
	}
}

// ---- Stalling HP-farm fights for the pet (user, 2026-11-27: "build it") ----
// A pet heals only in rounds the monster lives through, and where monsters miss us we kill in one hit, so it got none:
// Pet Cheezling's last 10 fights healed 0, 14, 0, 22, 21, 0, 0, 0, 0, 0. On an HP-farming turn autokol fights with its
// own filter (autokol_stallCombat): a combat-reusable item that does about 1 damage (a seal tooth, or spices) each round
// while the pet heals, then autoscend's own combat (auto_combatHandler) to finish. It kills at once, so a fight never
// runs long enough to lose (user: "dont let the combat go so long that we lose"), when:
//   - the monster can hit us (our Moxie under its attack + 10, as autokol_monstersMiss), or is a boss
//   - the HP lost this fight isn't under 20% of what this fight has healed (minor hits are ignored)
//   - the stall has had autokol_stallRounds rounds (14, so the kill comes by round 15 of the 30)
//   - HP is at the farm's target (autokol_hpFarmTarget: full after a restore failure, else one over 75%, of the
//     decision's max HP)
//   - the familiar out isn't one that heals HP, or there's no stall item
// autokol_getStallItem (a seal tooth from the Hermit) is in autokol_common.ash


string autokol_stallCombat(int round, monster enemy, string text)
{
	if(round == 0)
	{
		set_property("_autokol_stallHp", my_hp());		// HP at the last round
		set_property("_autokol_stallHealed", 0);
		set_property("_autokol_stallLost", 0);
		remove_property("_autokol_stallDone");
	}
	// The HP gained and lost in this fight, round by round. Minor hits are ignored (user, 2026-11-28: "some creatures
	// have minor aoe damage, if its less than 20% of the healing received in that fight from regen then ignore it"): the
	// HP lost this fight against what this fight has healed so far. With nothing healed yet, any loss stops the stall.
	int change = my_hp() - get_property("_autokol_stallHp").to_int();
	int healed = get_property("_autokol_stallHealed").to_int() + max(0, change);
	int lost = get_property("_autokol_stallLost").to_int() + max(0, -change);
	set_property("_autokol_stallHp", my_hp());
	set_property("_autokol_stallHealed", healed);
	set_property("_autokol_stallLost", lost);
	item tooth = autokol_stallItem();
	boolean stall = !get_property("_autokol_stallDone").to_boolean() && tooth != $item[none] && !enemy.boss
		&& autokol_restoresHp(my_familiar()) && round < autokol_stallRounds
		&& my_buffedstat($stat[Moxie]) >= monster_attack() + 10
		&& (lost == 0 || lost < 0.2 * healed) && my_hp() < autokol_hpFarmTarget();
	if(stall)
	{
		set_property("_autokol_stalledFight", true);		// its rounds aren't our kill speed (autokol_betweenTurns)
		if(round == 0) auto_combatInitialize(round, enemy, text);		// what autoscend resets for a new fight
		return "item " + tooth;
	}
	set_property("_autokol_stallDone", true);		// once it kills, it keeps killing
	return auto_combatHandler(round, enemy, text);
}

boolean autokol_lowHpTask()
{
	location best = autokol_lowHpPick;
	if(best == $location[none])
	{
		return false;
	}
	autokol_lowHpPick = $location[none];
	print(autokol_lowHpNote, "blue");
	// The Meat this stretch of HP farming has made buys restores as it comes in (user, 2026-11-26: "the meat gained whilst
	// farming hp into hp whilst the farming happens (ensuring no over-healing)"; "measure against meat gained since
	// starting to hp farm - it may take multiple turns to make as much money as one restore item"). _autokol_hpFarmBase
	// is "<turn>:<Meat>": the turn the last farming turn ended on and the Meat on hand when the stretch began; a stretch
	// carries on while each farming turn follows the last.
	string[int] base = split_string(get_property("_autokol_hpFarmBase"), ":");
	int startMeat = (count(base) == 2 && base[0].to_int() == my_turncount()) ? base[1].to_int() : my_meat();
	// autoscend's after-fight heal finds nothing to use at this HP (no Meat over its reserve, no free rest) and aborts
	// with a restore failure, which cost a restart on each of autogrim's farming turns on 2026-11-27. A farming turn is
	// the heal, so its own override is on for the turn (user, 2026-11-27: "set _auto_ignoreRestoreFailureToday when hp
	// farming"), as for autokol_healToThreshold's call.
	string ignore = get_property("_auto_ignoreRestoreFailureToday");
	set_property("_auto_ignoreRestoreFailureToday", true);
	boolean done = false;
	// the pet's heal comes in the rounds the stall gives it (autokol_stallCombat), where there's a pet and a stall item
	string combat = autokol_hpFamiliar() != $familiar[none] && autokol_getStallItem() != $item[none] ? "autokol_stallCombat" : "";
	try
	{
		done = autokol_farmTurn(best, "hp", true, combat);
	}
	finally
	{
		set_property("_auto_ignoreRestoreFailureToday", ignore);
	}
	set_property("_autokol_hpFarmBase", my_turncount() + ":" + startMeat);
	autokol_buyFarmedHp(startMeat);
	return done;
}

// Out of MP (user, 2026-12-31: "it should have been able to recover in a variety of ways... 1. new day, new pulls, get a
// pearl and drink 2. meat farm in a safe spot 3. rest in the house. all these should have been options instead of
// stopping"): vanilla autoscend wants 32 MP before a fight and aborts when it can't restore it, which ended autogrim1's
// day at turn 149 with 4/45 MP, 11 Meat and 39 adventures. After such a stop _autokol_mpShort is the MP it wanted
// (autokol_noteRestoreFailure), and until we have it, in this order:
//   1. autokol_pullForMeat has already pulled something to sell at the start of the loop, where Hagnk's has it, so
//      autoscend's own restores are tried first, with the Meat on hand and any free rest;
//   2. a turn farming Meat where monsters can't hit us and the weapon kills them (autokol_bestZone("mp")), when its MP
//      (autokol_mpFarmMp), counted autokol_farmBias() times as for HP, is at least a rest's;
//   3. a turn's rest in the house.
// One turn a call, so the choice is made again as Meat comes in. It runs ahead of the farm target's task, whose
// adventure would stop on the same MP.
// On vanilla the MP is checked every loop, not only after a stop (user, 2026-12-31, yes to "check MP before each quest turn
// instead of waiting for a stop"): with some Meat on hand vanilla picks a mall restore it doesn't hold (tonic water),
// fails to use it and fights on, and autogrim1 fought the Boss Bat's bodyguards at 6-7 MP for 1-4 a hit, against its
// spell's 30, and lost. autokol buys the MP itself then (autokol_mpCheapest), when that costs no more than the rests
// would in turns (autokol_turnValue). Under 32 max MP vanilla doesn't ask for it, and nor do we.
int AUTOKOL_VANILLA_MP = 32;	// auto_pre_adv.ash's mpNeeded

// Whether the autoscend installed is loathers' own, not the grimwiz fork.
boolean autokol_onVanilla()
{
	return git_info("autoscend").url.contains_text("loathers/autoscend");
}

// Vanilla aborts when it can't cure Beaten Up ("We failed to remove beaten up"); the fork rests it off, and on vanilla
// this does, just before that check (user, 2026-12-31, yes to "if there's no cure, rest in the house until it clears"):
// autogrim1 stopped so at turn 189 with 13 adventures. Not after Dr. Awkward, whose Beaten Up vanilla plays on with.
void autokol_restOffBeatenUp()
{
	if(have_effect($effect[Beaten Up]) == 0 || !autokol_onVanilla() || get_property("lastEncounter") == "Dr. Awkward") return;
	uneffect($effect[Beaten Up]);
	while(have_effect($effect[Beaten Up]) > 0 && my_adventures() > 0)
	{
		print("autokol: nothing we have cures Beaten Up, so resting it off.", "blue");
		int before = get_property("timesRested").to_int();
		if(doRest() <= before) return;
	}
}

boolean autokol_lowMpTask()
{
	int wanted = get_property("_autokol_mpShort").to_int();
	if(my_maxmp() >= AUTOKOL_VANILLA_MP && my_mp() < AUTOKOL_VANILLA_MP && autokol_onVanilla()) wanted = max(wanted, AUTOKOL_VANILLA_MP);
	int goal = min(my_maxmp(), wanted);
	if(goal <= 0) return false;
	string ignore = get_property("_auto_ignoreRestoreFailureToday");
	set_property("_auto_ignoreRestoreFailureToday", true);		// these turns are the restore, as in autokol_lowHpTask
	boolean done = false;
	try
	{
		if(my_mp() < goal) acquireMP(goal, 0);
		if(my_mp() < goal)
		{
			float cost = autokol_mpCost(goal - my_mp());
			int rests = ceil((goal - my_mp()) / max(1.0, autokol_restGives(false)));
			if(autokol_mpPick != $item[none] && cost <= my_meat() && cost <= rests * autokol_turnValue(my_meat()))
			{
				print("autokol: at " + my_mp() + "/" + my_maxmp() + " MP of the " + goal + " autoscend wants, buying " + autokol_mpUses + " "
					+ autokol_mpPick + " for " + round(cost) + " Meat rather than resting " + rests + " turn(s).", "blue");
				autokol_mpCheapest(goal);
			}
		}
		if(my_mp() >= goal)
		{
			remove_property("_autokol_mpShort");
			print("autokol: " + my_mp() + "/" + my_maxmp() + " MP, enough for autoscend's " + goal + ", so back to the quests.", "blue");
		}
		else
		{
			string at = "autokol: at " + my_mp() + "/" + my_maxmp() + " MP of the " + goal + " autoscend wants, with " + my_meat() + " Meat: ";
			float rest = autokol_restGives(false);
			location zone = have_effect($effect[Beaten Up]) > 0 ? $location[none] : autokol_bestZone("mp");
			float farm = zone == $location[none] ? 0.0 : autokol_mpFarmMp(zone);
			string sums = "a turn's rest gives " + round(rest) + " MP, farming "
				+ (zone == $location[none] ? "has no safe zone" : "in " + zone + " about " + to_string(farm, "%.1f") + " (counted "
				+ to_string(autokol_farmBias(), "%.1f") + " times)");
			if(zone != $location[none] && farm > 0 && farm * autokol_farmBias() >= rest)
			{
				print(at + sums + ", so farming Meat there.", "blue");
				done = autokol_farmTurn(zone, "mp", true, "");
			}
			if(!done)
			{
				print(at + sums + ", so resting.", "blue");
				int before = get_property("timesRested").to_int();
				done = doRest() > before;
				if(!done) remove_property("_autokol_mpShort");		// it can't rest either: nothing left to try
			}
		}
	}
	finally
	{
		set_property("_auto_ignoreRestoreFailureToday", ignore);
	}
	return done;
}

// ---- autokol's own tasks, ahead of autoscend's quests ----
// A farm target autokol's upgrade check marks as first (auto_farmFirst, with auto_farmZone and auto_farmItem): the
// parts of a better dwelling (user, 2026-11-21: "Farming house instead of resting seems the priority"). The fallback
// marker lets autokol_choice.ash take the farm's non-combat pick there.
boolean autokol_farmFirstTask()
{
	if(!get_property("auto_farmFirst").to_boolean() || !autokol_farmTargetOpen() || have_effect($effect[Beaten Up]) > 0)
	{
		return false;
	}
	location zone = get_property("auto_farmZone").to_location();
	item want = get_property("auto_farmItem").to_item();
	// Where no monster there can take more than a third of our HP in a hit, go in without healing first: the farm is
	// what saves the rests. The fork's pre-adventure script honours _auto_lowHpZone; vanilla heals as usual.
	boolean safe = true;
	foreach mob, rate in appearance_rates(zone, false)
	{
		if(mob != $monster[none] && rate > 0 && autokol_monsterDamage(mob) * 3 > my_hp()) safe = false;
	}
	print("autokol: farming " + want + " in " + zone + " before the quests" + (safe ? ", without healing first" : "") + ".", "blue");
	return autokol_farmTurn(zone, "item", safe, "");
}

// Hagnk's emptied as soon as Ronin ends (autokol_emptyStorageWhenFree): no turn, so the loop goes on.
boolean autokol_emptyStorageTask()
{
	autokol_emptyStorageWhenFree();
	return false;
}

// A finished side quest's reward costs no turn, so collect it every loop, whatever else is going on.
boolean autokol_sideQuestHandInsTask()
{
	autokol_sideQuestHandIns();
	return false;
}

// ---- In-run Nemesis (user, 2026-11-22: "move in-run nemesis to autokol"; from the grimwiz fork: 657c8692, 6db5da58,
// 68b08d25, 5227c5ad, bff0edd3) ----
// Vanilla has LX_NemesisQuest (guild unlock and the epic weapon) but no task calls it. autokol runs autokol_nemesisTask
// where the fork's task order had it, straight after LX_guildUnlock (autokol_tasksAfter). The setting keeps the fork's
// name, auto_nemesisInRun, so a character that had it on still does.
// With auto_nemesisInRun, finish the Legendary Epic Weapon and the Nemesis Cave during the run. Beating your
// Nemesis in the cave starts the four assassins, who then turn up as wandering monsters (as your unbuffed
// mainstat reaches 45, 60, 75 and 90) while the run carries on. The last one drops the volcano map, so by
// the time the King is freed only the volcano island is left for aftercore (and its Instant Karma).
boolean autokol_nemesisInRun()
{
	return get_property("auto_nemesisInRun").to_boolean() && isGuildClass();
}

void autokol_nemesisVisitGuild()
{
	visit_url("guild.php?place=scg");
	visit_url("guild.php?place=scg");	// the quest only advances on the second visit
	cli_execute("refresh quests");
}

// clown gear in the order to pull it: 50s first (a clown wig and a clownskin harness is the usual pair), the
// 75 bow tie for when there's no shirt, then the 25s
static item[int] autokol_nemesisClownGear = {
	$item[clown wig], $item[clownskin harness], $item[polka-dot bow tie], $item[clown whip], $item[balloon sword],
	$item[clownskin buckler], $item[clownskin belt], $item[big red clown nose], $item[clown shoes],
	$item[balloon helmet], $item[foolscap fool's cap], $item[bloody clown pants]
};

// the Clowniness we could wear from what we hold: KoLmafia's own total, from trying on (nothing is worn) the term the Fun
// House turn dresses with (user, 2026-12-23: "remove autokol's duplicated count"). The count kept here before took two
// noses for 50; KoLmafia counts each kind once, so grimwiz wore 75 that day while this said 100.
int autokol_nemesisWearableClowniness()
{
	maximize("100clowniness 100max", true);
	return numeric_modifier("Generated:_spec", "Clowniness").to_int();
}

// Get what is short of the 100 Clowniness Beelzebozo wants, once his door is near (user, 2026-12-30: "i don't think the
// clown gear should be bought on entry to the zone, you need it before the door and that takes some turns"). On 40 fresh
// visits in both accounts' 2026 logs the door (Adventurer, $1.99) never came before the 13th encounter, and comes back
// about 11 turns after one we aren't dressed for. Until AUTOKOL_CLOWN_TURNS the clowns' own drops are left to come: at the
// door they alone gave 100 in 7 of 43. Then clown skins are made up, and the rest is pulled.
int AUTOKOL_CLOWN_TURNS = 10;

boolean autokol_clownDoorNear()
{
	return $location[The "Fun" House].turns_spent >= AUTOKOL_CLOWN_TURNS;
}

// Pull the fewest clown items that reach 100: each time the piece worth most that we can wear now (that day autogrim, at 9
// Mysticality, pulled a belt that needs 10, and then a third piece) and that beats what we hold for its slot.
void autokol_pullClowniness(int have)
{
	boolean[item] tried;
	while (have < 100 && pulls_remaining() > 0)
	{
		item pick = $item[none];
		foreach i, it in autokol_nemesisClownGear
		{
			if ((tried contains it) || available_amount(it) > 0 || storage_amount(it) == 0 || !auto_can_equip(it)
				|| (it == $item[clownskin harness] && !hasTorso()))
			{
				continue;
			}
			float worth = numeric_modifier(it, "Clowniness");
			boolean beaten = false;
			foreach j, other in autokol_nemesisClownGear
			{
				if (to_slot(other) == to_slot(it) && to_slot(it) != $slot[acc1] && available_amount(other) > 0 && auto_can_equip(other)
					&& numeric_modifier(other, "Clowniness") >= worth) beaten = true;
			}
			if (!beaten && (pick == $item[none] || worth > numeric_modifier(pick, "Clowniness"))) pick = it;
		}
		if (pick == $item[none])
		{
			return;
		}
		tried[pick] = true;
		pullXWhenHaveY(pick, 1, 0);
		have = autokol_nemesisWearableClowniness();
	}
}

boolean autokol_nemesisGetClowniness()
{
	if (autokol_nemesisWearableClowniness() >= 100)
	{
		return true;
	}
	if (!autokol_clownDoorNear())
	{
		return false;
	}
	// make clown-skin gear (each 50) from what we hold, while each one raises what we could wear (user, 2026-11-30:
	// "clown skin makes clowniness clothes, were they checked", then "try all five"). That day grimwiz spent 63 turns in
	// the Fun House at 75 holding 6 clown skin, 6 noses and a hammer, with no pulls left. creatable_amount checks the
	// parts, the hammer and the smithing skill each recipe needs. Ordered to miss the Fun House's own drops (user: "minimise
	// overlap with dropped items, such as hat"): its clowns drop a hat (fool's cap), pants and accessories (nose, shoes, bow
	// tie), so shirt, off-hand and weapon first, then the belt (three accessory slots), the wig last.
	int before = autokol_nemesisWearableClowniness();
	foreach it in $items[clownskin harness, clownskin buckler, clown whip, clownskin belt, clown wig]
	{
		if (it == $item[clownskin harness] && !hasTorso())
		{
			continue;
		}
		while (before < 100 && creatable_amount(it) > 0 && create(1, it))
		{
			int now = autokol_nemesisWearableClowniness();
			if (now <= before)
			{
				break;
			}
			before = now;
		}
	}
	autokol_pullClowniness(before);
	return autokol_nemesisWearableClowniness() >= 100;
}

boolean autokol_nemesisLegendaryEpicWeapon(int status)
{
	item lew = epicWeapons[my_class()];
	if (status == 5)	// defeat Beelzebozo in the Fun House, which needs 100 Clowniness
	{
		boolean clownish = autokol_nemesisGetClowniness();
		if (!clownish)
		{
			// the Clownlord's door is a superlikely, so -combat doesn't help; item drop finds the clown gear sooner
			auto_log_info("Nemesis: only " + autokol_nemesisWearableClowniness() + " Clowniness to wear; looking for clown gear in the Fun House.", "blue");
			addToMaximize(autokol_balancedTerms(autokol_runStatement(), "1item 300max"));	// an item farm, within the balance cap
		}
		auto_log_info("Nemesis: hunting the Clownlord Beelzebozo for the Legendary Epic Weapon's missing piece.", "blue");
		if (clownish || autokol_clownDoorNear()) addToMaximize("100clowniness 100max");
		return autoAdv($location[The "Fun" House]);
	}
	if (status == 6 || status == 8)
	{
		autokol_nemesisVisitGuild();
		return true;
	}
	if (status == 7)	// meatsmith the two halves together (KoLmafia buys the tenderizing hammer)
	{
		if (!retrieve_item(1, lew))
		{
			auto_log_warning("Nemesis: couldn't meatsmith the " + lew + "; skipping the in-run nemesis quest.", "red");
			set_property("auto_nemesisInRun", false);
			return false;
		}
		return true;
	}
	return false;
}

boolean autokol_nemesisCave(int status)
{
	// the cave quest is offered at 23 base mainstat; its mushrooms and your Nemesis are best met from level 8
	if (my_level() < 8 || my_basestat(my_primestat()) < 25 || get_property("_auto_nemesisCaveBlocked").to_boolean())
	{
		return false;
	}
	if (status == 9)
	{
		autokol_nemesisVisitGuild();
		return internalQuestStatus("questG04Nemesis") > 9;
	}
	if (status == 10 || status == 11)	// the door opens to your class's guild skill
	{
		skill[class] doorSkill = {
			$class[Seal Clubber] : $skill[Wrath of the Wolverine],
			$class[Turtle Tamer] : $skill[Amphibian Sympathy],
			$class[Pastamancer] : $skill[Entangling Noodles],
			$class[Sauceror] : $skill[Stream of Sauce],
			$class[Disco Bandit] : $skill[Disco State of Mind],
			$class[Accordion Thief] : $skill[Accordion Bash]
		};
		string[class] doorText = {
			$class[Seal Clubber] : "Freak",
			$class[Turtle Tamer] : "Sympathize",
			$class[Pastamancer] : "Entangle",
			$class[Sauceror] : "Shoot",
			$class[Disco Bandit] : "Focus",
			$class[Accordion Thief] : "Bash"
		};
		skill sk = doorSkill[my_class()];
		if (!have_skill(sk))
		{
			auto_log_info("Nemesis: buying " + sk + " from the guild to open the cave door.", "blue");
			visit_url("guild.php?action=buyskill&skillid=" + (sk.to_int() % 1000));
			if (!have_skill(sk))
			{
				auto_log_warning("Nemesis: couldn't buy " + sk + " (meat?); the cave waits.", "red");
				return false;
			}
		}
		// Opening the door is a two-page choice: the class option ("Freak the hell out..."), then "Enter the doorway."
		// Run 99 stopped after the first page and sat on the second, so keep choosing until the chain ends. Visiting
		// the door while that page is pending just shows it again, which also resumes a half-finished entry.
		visit_url("place.php?whichplace=mountains&action=mts_caveblocked");
		for (int page = 0; page < 4; page++)
		{
			int pick = 0;
			foreach option, text in available_choice_options()
			{
				if (text.contains_text(doorText[my_class()]) || text.contains_text("Enter the doorway"))
				{
					pick = option;
					break;
				}
			}
			if (pick == 0)
			{
				break;
			}
			run_choice(pick);
		}
		cli_execute("refresh quests");
		if (internalQuestStatus("questG04Nemesis") > status)
		{
			return true;
		}
		// Mafia sets step 11 on seeing the door and step 12 only once you're inside, so an open door still reads as
		// 11 (and offers no choice any more). Go on to the Fungal Nethers: adventuring there gets us inside.
		status = 12;
	}
	if (status >= 12 && status <= 14)	// six fizzing spore pods from the Fungal Nethers blow up the rubble
	{
		if (item_amount($item[fizzing spore pod]) < 6)
		{
			// we're well over-powered here by now, so trade fighting power for item drop: the angry mushroom guy's 70%
			// spore pod drop caps at +43%. The fork also sniffed him and banished the other mushroom guy; vanilla's monster data can't be added to.
			auto_log_info("Nemesis: collecting fizzing spore pods (" + item_amount($item[fizzing spore pod]) + "/6).", "blue");
			provideItem(50, $location[The Fungal Nethers], true);
			addToMaximize(autokol_balancedTerms(autokol_runStatement(), autokol_itemFarmTerm($item[fizzing spore pod], $location[The Fungal Nethers])));
			if (autoAdv($location[The Fungal Nethers]))
			{
				return true;
			}
			// never report success without a turn or a quest step, or the task list repeats this forever
			auto_log_warning("Nemesis: couldn't get into the Fungal Nethers; leaving the cave until tomorrow.", "red");
			set_property("_auto_nemesisCaveBlocked", true);
			return false;
		}
		visit_url("place.php?whichplace=nemesiscave&action=nmcave_rubble");
		run_choice(1);
		cli_execute("refresh quests");
		return true;
	}
	if (status == 15)
	{
		auto_log_info("Nemesis: fighting your Nemesis in the cave.", "blue");
		return autoAdvBypass("place.php?whichplace=nemesiscave&action=nmcave_boss");
	}
	if (status == 16)
	{
		autokol_nemesisVisitGuild();	// the assassins start after this
		return true;
	}
	return false;
}

boolean autokol_nemesisTask()
{
	if(!autokol_nemesisInRun())
	{
		return false;
	}
	if(LX_NemesisQuest())	// vanilla's: the guild unlock, then the epic weapon
	{
		return true;
	}
	int status = internalQuestStatus("questG04Nemesis");
	if (status < 5 || status > 16)
	{
		return false;	// not started, or the assassins are already on their way (they find you as wanderers)
	}
	return autokol_nemesisLegendaryEpicWeapon(status) || autokol_nemesisCave(status);
}

// ---- The Order of the Silver Wossname: the island war won with both armies dead ----
// User, 2026-11-26: "if the island is killed with both sides dead it gives a better reward. if that reward has not been
// collected then that is an override goal compared to autoscend just wanting to finish asap"; "not collected means ever".
// The wiki's rules: exactly 999 of each army must die, then a Battlefield adventure in either war outfit brings The Last
// Stand against that side's boss, and a flaregun used in that fight earns the Wossname (without one it's the usual
// medal); then the council. A side pushed past 999 loses it. A Battlefield fight kills 2^n, n being the sidequests done
// for the side whose outfit is worn.
// autokol plays one side at a time: autoscend's own side first, then auto_hippyInstead flipped, and autoscend's sidequest
// and outfit code follows that setting, so it does the second side's quests in the second outfit. Each side does only
// its own three sidequests (the frat boys' Arena, Junkyard and Lighthouse; the hippies' Orchard, Nuns and Farm), so the
// second side still has three to speed its 999. Before a sidequest task runs, the kills must be ones that land exactly
// on 999 at the faster rate; one Battlefield fight at the current rate always gets there. autokol fights the
// Battlefield itself (no Stuffing Fluffer, which kills 36-46 of both sides at random) and stops each side at 999.

// ---- Hagnk's ----

// In Ronin: a pull is limited and Hagnk's purchases need one. pulls_remaining() is -1 without a limit (out of Ronin, or
// an account that has never ascended, which reports can_interact() false all the same) and 0 in hardcore.
boolean inRonin()
{
	return !can_interact() && pulls_remaining() >= 0 && !in_hardcore();
}

// What Hagnk's can give a plan of an item today. In Ronin that's one of each item a day (KoL's daily limit since 2022),
// and none once it's been pulled today (vanilla's pulledToday, as the pearl pull uses): on 2026-11-26 grimwiz's plans
// for 100 handfuls of sand (a Sandcastle) and 8 snailmail bits (a snailmail hauberk) each got one and failed.
int autokol_pullableToday(item it)
{
	if(in_hardcore()) return 0;
	if(!inRonin()) return storage_amount(it);
	return pulledToday(it) ? 0 : min(1, storage_amount(it));
}


// The hero key lime pies, by the key each gives. speedprep and prevalhalla buy them before ascending for the speed run's
// diet; autoscend pulls and eats them itself for the keys it still needs (its auto_dontConsumeKeyLimePies, false on its
// config page), so autokol doesn't pull them (user, 2026-12-16: "autoscend has a config for using pies, don't
// duplicate"; the `autokol speedrun` command and its pulls were removed).
item[item] autokol_heroPies()
{
	return item[item] {
		$item[Boris\'s Key] : $item[Boris\'s Key Lime Pie],
		$item[Jarlsberg\'s Key] : $item[Jarlsberg\'s Key Lime Pie],
		$item[Sneaky Pete\'s Key] : $item[Sneaky Pete\'s Key Lime Pie]
	};
}

// Whether a property holding an ascension number marks this life: only when it's set. An unset one reads as 0, which is
// a first life's my_ascensions(), so on autogrim's first life (0 ascensions) autokol_wossnameGaveUp read as "given up
// this life" from the start and the Wossname route never ran (found 2026-12-02, after its war ended the usual way).
boolean autokol_thisLife(string prop)
{
	return get_property(prop) != "" && get_property(prop).to_int() == my_ascensions();
}

boolean autokol_wossnameOwned()
{
	item w = $item[Order of the Silver Wossname];
	return get_property("autokol_wossnameCollected").to_boolean() || item_amount(w) + equipped_amount(w) + closet_amount(w)
		+ storage_amount(w) + display_amount(w) > 0;
}

string autokol_wossnameEnemyProp(string side)
{
	return side == "hippy" ? "fratboysDefeated" : "hippiesDefeated";
}

string autokol_wossnameOtherSide(string side)
{
	return side == "hippy" ? "fratboy" : "hippy";
}

// With the Wossname gone, the war goes on from what's left (user, 2026-12-13: "if the quest is invalidated then pivot to
// what's left"): autoscend fights for the side that has killed more. autokol flips auto_hippyInstead for its second
// side; left flipped, autogrim was dressed as a hippy for the boss with 1000 hippies dead, and autoscend aborted
// "Failing to complete the war" every run.
void autokol_wossnamePivot()
{
	if(internalQuestStatus("questL12War") != 1) return;
	int frats = get_property("fratboysDefeated").to_int();
	int hippies = get_property("hippiesDefeated").to_int();
	boolean hippy = frats > hippies;
	if(frats == hippies || get_property("auto_hippyInstead").to_boolean() == hippy) return;
	set_property("auto_hippyInstead", hippy);
	print("autokol: the war goes on as " + (hippy ? "hippy" : "fratboy") + " (" + hippies + " hippies, " + frats
		+ " frat boys dead).", "blue");
}

// The chance is gone for this ascension (a side past 999, or a part we can't get): the war goes back to autoscend.
void autokol_wossnameGiveUp(string why)
{
	set_property("autokol_wossnameGaveUp", my_ascensions());
	print("autokol: giving up on the Order of the Silver Wossname this ascension: " + why
		+ ". The war is autoscend's again.", "red");
	autokol_wossnamePivot();
}

boolean autokol_wossnameOn()
{
	if(autokol_inTower() || autokol_wossnameOwned()) return false;
	if(autokol_thisLife("autokol_wossnameGaveUp"))
	{
		autokol_wossnamePivot();
		return false;
	}
	// paths whose war autoscend plays its own way (Low Key Summer's task calls the sidequests directly, past the gate),
	// and Sneaky Pete's rocket launcher (+3 kills a fight breaks the sums)
	if(in_koe() || in_pokefam() || in_lowkeysummer() || get_property("peteMotorbikeCowling") == "Rocket Launcher") return false;
	int status = internalQuestStatus("questL12War");
	if(status > 1) return false;
	if(status == 1)
	{
		foreach side in $strings[fratboy, hippy]
		{
			int kills = get_property(autokol_wossnameEnemyProp(side)).to_int();
			if(kills > 999)
			{
				autokol_wossnameGiveUp(kills + " " + (side == "hippy" ? "frat boys" : "hippies") + " are dead");
				return false;
			}
		}
	}
	return true;
}

// The side each war sidequest task belongs to: a side only does its own three.
string autokol_wossnameQuestSide(string task)
{
	switch(task)
	{
	case "L12_flyerFinish":
	case "L12_flyerBackup":
	case "L12_lastDitchFlyer":
	case "L12_gremlins":
	case "L12_Gremlins":
	case "L12_sonofaPrefix":
	case "L12_sonofaBeach":
	case "L12_sonofaFinish":
		return "fratboy";
	case "L12_filthworms":
	case "L12_orchardFinalize":
	case "L12_themtharHills":
	case "L12_farm":
		return "hippy";
	}
	return "";
}

// The sidequest a task works on, as KoLmafia's sidequest<name>Completed names it.
string autokol_wossnameQuestName(string task)
{
	if(task.contains_text("flyer") || task.contains_text("Flyer")) return "Arena";
	if(task.contains_text("remlins")) return "Junkyard";
	if(task.contains_text("sonofa")) return "Lighthouse";
	if(task == "L12_filthworms" || task == "L12_orchardFinalize") return "Orchard";
	if(task == "L12_themtharHills") return "Nuns";
	if(task == "L12_farm") return "Farm";
	return "";
}

// A sidequest of the side we're on that autoscend plans and hasn't done yet. Its Battlefield fights wait for it, as
// autoscend's L12_clearBattlefield waits for its planned sidequests, so they're fought at the faster rate: the fastest
// way is a fight before each of the three quests (1, 2 and 4 kills) and then 124 at 8 (user, 2026-11-26: "one fight
// with no quests, then one after one quest, then one after two quests, then finish after three quests").
boolean autokol_wossnameQuestPending()
{
	string side = auto_warSide();
	WarPlan plan = auto_bestWarPlan();
	boolean[string] planned;
	if(side == "hippy")
	{
		planned["Orchard"] = plan.do_orchard;
		planned["Nuns"] = plan.do_nuns;
		planned["Farm"] = plan.do_farm;
	}
	else
	{
		planned["Arena"] = plan.do_arena;
		planned["Junkyard"] = plan.do_junkyard;
		planned["Lighthouse"] = plan.do_lighthouse;
	}
	foreach quest, want in planned
	{
		if(want && get_property("sidequest" + quest + "Completed") == "none") return true;
	}
	return false;
}

// A war outfit's pieces, as autokol_getSet takes them ("|" between names).
string autokol_outfitItems(string side)
{
	return side == "hippy" ? "reinforced beaded headband|bullet-proof corduroys|round purple sunglasses"
		: "beer helmet|distressed denim pants|bejeweled pledge pin";
}

// Whether every item of a set (names separated by "|") is held: in inventory or worn.
boolean autokol_setHeld(string items)
{
	foreach i, name in split_string(items, "\\|")
	{
		item it = name.to_item();
		if(item_amount(it) + equipped_amount(it) == 0) return false;
	}
	return true;
}

// The Wossname's outfit and flaregun come through autokol_getSet (autokol_upgrade.ash: bought once Meat covers what's
// missing, farmed for until then), called by name since this file is also imported without that one. True when this
// turn went to it; false when the set is held, or when it can't be had today (setHeld says which, and
// autokol_setWaitsForPulls whether tomorrow's pulls can get it).
boolean autokol_wossnameSet(string items, string what)
{
	if(autokol_setHeld(items)) return false;
	string getSet = "autokol_getSet";
	return call boolean getSet(items, what);
}

// Whether autokol_getSet left this set for tomorrow's pulls (today's are used up): not a reason to give up on it.
boolean autokol_setWaitsForPulls(string what)
{
	return get_property("_autokol_setWaitsForPulls") == what;
}

location autokol_wossnameBattlefield()
{
	return auto_warSide() == "hippy" ? $location[The Battlefield (Hippy Uniform)] : $location[The Battlefield (Frat Uniform)];
}

// The boss fight at The Last Stand: the flaregun first, then autoscend's own combat.
string autokol_wossnameCombat(int round, monster enemy, string text)
{
	if($monsters[The Big Wisniewski, The Man] contains enemy && item_amount($item[flaregun]) > 0
		&& get_property("_autokol_flaregunTurn") != my_turncount().to_string())
	{
		set_property("_autokol_flaregunTurn", my_turncount());
		return "item flaregun";
	}
	return auto_combatHandler(round, enemy, text);
}

// One Battlefield fight for the side we're on, unless it would push that side past 999.
boolean autokol_wossnameFight()
{
	string side = auto_warSide();
	int kills = get_property(autokol_wossnameEnemyProp(side)).to_int();
	int step = auto_warKillsPerBattle();
	if(kills + step > 999)
	{
		autokol_wossnameGiveUp("a fight would kill " + step + " with " + kills + " dead, past 999");
		return false;
	}
	print("autokol: Battlefield for the Wossname as " + side + ": " + kills + " dead, " + step + " a fight.", "blue");
	equipWarOutfit();
	return autoAdv(1, autokol_wossnameBattlefield());
}

// The Battlefield, the switch of sides at 999, and the boss with both at 999.
boolean autokol_wossnameBattle()
{
	if(internalQuestStatus("questL12War") != 1) return false;
	string side = auto_warSide();
	string other = autokol_wossnameOtherSide(side);
	if(get_property(autokol_wossnameEnemyProp(side)).to_int() < 999)
	{
		if(autokol_wossnameQuestPending()) return false;	// autoscend does something else until it's done
		return autokol_wossnameFight();
	}
	if(get_property(autokol_wossnameEnemyProp(other)).to_int() < 999)
	{
		string outfit = other == "hippy" ? "War Hippy Fatigues" : "Frat Warrior Fatigues";
		if(autokol_wossnameSet(autokol_outfitItems(other), outfit)) return true;
		if(autokol_setWaitsForPulls(outfit)) return false;
		if(!autokol_setHeld(autokol_outfitItems(other)))
		{
			autokol_wossnameGiveUp("we can't get the " + outfit);
			return false;
		}
		print("autokol: 999 " + (side == "hippy" ? "frat boys" : "hippies") + " are dead: changing sides to fight for the "
			+ other + " side.", "blue");
		set_property("auto_hippyInstead", other == "hippy");
		return true;
	}
	if(autokol_wossnameSet("flaregun", "flaregun for the pirates")) return true;
	if(autokol_setWaitsForPulls("flaregun for the pirates")) return false;
	if(!autokol_setHeld("flaregun"))
	{
		autokol_wossnameGiveUp("we can't get a flaregun");
		return false;
	}
	int tries = get_property("_autokol_lastStandTries").to_int() + 1;
	if(tries > 5)
	{
		autokol_wossnameGiveUp("five Battlefield adventures with both armies at 999 didn't end the war");
		return false;
	}
	set_property("_autokol_lastStandTries", tries);
	print("autokol: 999 of each army are dead: The Last Stand, with a flaregun for the pirates.", "blue");
	equipWarOutfit();
	acquireHP();
	boolean ok = autoAdv(1, autokol_wossnameBattlefield(), "autokol_wossnameCombat");
	visit_url("council.php");	// the reward comes from the council
	cli_execute("refresh quests");
	if(item_amount($item[Order of the Silver Wossname]) > 0)
	{
		set_property("autokol_wossnameCollected", true);
		print("autokol: the Order of the Silver Wossname is ours.", "blue");
	}
	else if(internalQuestStatus("questL12War") != 1)
	{
		autokol_wossnameGiveUp("the war ended without one");
	}
	return ok;
}

// What to run in place of an autoscend task while the Wossname is on: "" skips it, the task itself runs it.
string autokol_wossnameTask(string task)
{
	if(!autokol_wossnameOn()) return task;
	if(task == "L12_islandWar") return "autokol_wossnameIslandWar";
	if(task == "L12_clearBattlefield" || task == "L12_finalizeWar") return "autokol_wossnameBattle";
	string home = autokol_wossnameQuestSide(task);
	if(home == "") return task;
	if(home != auto_warSide()) return "";		// the other side's quest: it waits for the change of sides
	if(internalQuestStatus("questL12War") != 1) return task;
	if(get_property("sidequest" + autokol_wossnameQuestName(task) + "Completed") != "none") return task;	// done: it does nothing
	// A quest done now makes each fight kill twice as many, so the dead must already be a multiple of that short of 999.
	int kills = get_property(autokol_wossnameEnemyProp(home)).to_int();
	if((999 - kills) % auto_warKillsPerBattle(auto_warSideQuestsDone() + 1) == 0) return task;
	return "autokol_wossnameFight";
}

// The island by the junk junk from the Old Landfill (vanilla's LX_hippyBoatman: the hippy boatman's quest, turns in the
// landfill) or the Shore (three trips, 3 turns and 500 Meat each). User, 2026-11-26: "i prefer junkyard to spending 1500
// on shore trips" (autogrim); 2026-12-01: "choose junkyard when total owned meat < 100k, or if powerlevelling looks
// likely, buy otherwise" (grimwiz spent 17 landfill turns with millions in Hagnk's). Powerlevelling looks likely when
// autoscend has already levelled at this level or we're under the war's level 12: the landfill's fights give stats.
// The Shore also when the landfill can't be done yet (it wants 25 in our main stat).
boolean autokol_islandAccess()
{
	if(get_property("lastIslandUnlock").to_int() == my_ascensions()) return false;
	boolean landfill = my_meat() + my_storage_meat() + my_closet_meat() < 100000 || isAboutToPowerlevel() || my_level() < 12;
	if(landfill && LX_hippyBoatman()) return true;
	return LX_islandAccess();
}

// Island access in autoscend's order goes through autokol_islandAccess: LX_islandAccess itself, and L12_islandWar
// before the war, which does nothing but LX_islandAccess while the island is shut. With the island open and the war not
// yet started, the war outfit goes through autokol_warOutfitTask (autokol_upgrade.ash: bought once Meat covers the
// missing pieces, farmed for until then) before autoscend's L12_getOutfit would buy or pull it.
string autokol_islandTask(string task)
{
	boolean warTask = $strings[L12_islandWar, L12_getOutfit, L12_preOutfit] contains task;
	if(get_property("lastIslandUnlock").to_int() != my_ascensions())
	{
		if(task == "LX_islandAccess") return "autokol_islandAccess";
		if(task == "L12_islandWar" && internalQuestStatus("questL12War") == 0) return "autokol_islandAccess";
		return task;
	}
	if(warTask && internalQuestStatus("questL12War") == 0 && !autokol_setHeld(autokol_outfitItems(auto_warSide())))
	{
		return "autokol_warOutfitTask";
	}
	return task;
}

// The Palindome's wet stunt nut stew (user, 2026-12-02, choosing the quest state as the signal): from step 3, with no
// Mega Gem and no stew held, L11_palindome goes to autokol_palindomeStew (autokol_upgrade.ash: the stew crafted like a
// wanted upgrade). autoscend buys a wet stew outright or goes without, and without one aborts ("We have made too much
// progress in the Palindome"). Out of Ronin from 2026-12-02; in Ronin and hardcore too from 2026-12-10 (user: "add the
// palindrome fix for wet stew (autoscend vanilla often aborts)"): the getter pulls a stored stew or makes one, and once
// one part drops in Whitey's Grove buys the other (where it can).
string autokol_palindomeTask(string task)
{
	if(task != "L11_palindome") return task;
	int step = internalQuestStatus("questL11Palindome");
	if(step < 3 || step >= 9999 || possessEquipment($item[Mega Gem]) || available_amount($item[wet stunt nut stew]) > 0) return task;
	return "autokol_palindomeStew";
}

// The pyramid on a first ascension (user, 2026-12-03: "Fix autogrim's first ascention in autokol"). On an account's first
// ascension tomb ratchets don't drop until the Lower Chambers are open (wiki, Tomb rat), yet L11_unlockEd sends us to
// the Middle Chamber for them: on 2026-12-03 autogrim (no ascensions) spent 46 turns there and won 21 tomb rats, no
// ratchet, at +47% item. Its wheels come from the Upper Chamber's "A Wheel -- How Fortunate!" (the 3rd and 8th turns
// there and every 7th after, more often with -combat: wiki, The Upper Chamber). So until 10 wheels and ratchets are held,
// L11_unlockEd goes to autokol_pyramidWheels; from 10 autoscend's own task turns the wheel. Its tavern and underground
// reserve checks still come first.
string autokol_pyramidTask(string task)
{
	if(task != "L11_unlockEd" || my_ascensions() > 0) return task;
	int step = internalQuestStatus("questL11Pyramid");
	if(step < 0 || step > 3 || get_property("pyramidBombUsed").to_boolean() || isActuallyEd()) return task;
	if(!get_property("middleChamberUnlock").to_boolean() || internalQuestStatus("questL03Rat") < 2 || auto_reserveUndergroundAdventures()) return task;
	if(item_amount($item[crumbling wooden wheel]) + item_amount($item[tomb ratchet]) >= 10) return task;
	return "autokol_pyramidWheels";
}

boolean autokol_pyramidWheels()
{
	auto_log_info("First ascension: tomb ratchets don't drop yet, so wheels from the Upper Chamber (W:"
		+ item_amount($item[crumbling wooden wheel]) + ").", "blue");
	providePlusNonCombat(auto_combatModCap(), $location[The Upper Chamber], true);
	return autoAdv(1, $location[The Upper Chamber]);
}

// L12_islandWar with autokol's gate on each sidequest and its own Battlefield.
boolean autokol_wossnameIslandWar()
{
	if(internalQuestStatus("questL12War") == 0 && get_property("lastIslandUnlock").to_int() != my_ascensions())
	{
		return autokol_islandAccess();
	}
	if(robot_delay("outfit")) return false;
	if(get_property("auto_delayWar").to_boolean())
	{
		set_property("auto_delayWar", false);
		return false;
	}
	if(internalQuestStatus("questL12War") == 0 && !autokol_setHeld(autokol_outfitItems(auto_warSide())))
	{
		string outfitTask = "autokol_warOutfitTask";		// autokol_upgrade.ash, by name (autokol_islandTask)
		if(call boolean outfitTask()) return true;
	}
	if(L12_preOutfit() || L12_getOutfit() || L12_startWar())
	{
		return true;
	}
	string[int] quests = {0: "L12_filthworms", 1: "L12_orchardFinalize", 2: "L12_gremlins", 3: "L12_flyerFinish",
		4: "L12_sonofaBeach", 5: "L12_sonofaFinish", 6: "L12_themtharHills", 7: "L12_farm"};	// L12_islandWar's order
	foreach i, quest in quests
	{
		string run = autokol_wossnameTask(quest);
		if(run != "" && call boolean run()) return true;
	}
	return autokol_wossnameBattle();
}

// Tasks autokol runs inside autoscend's order, each straight after the task named (user, 2026-11-22: moved out of the
// fork's task order). Melvign's shirt quest is vanilla's LX_melvignShirt, which no vanilla task calls: it learns Torso
// Awareness, so a character without it can wear shirts and perm it, and does nothing once it's known (fork 444329fc).
// The last two are turns the run has to play anyway, before any powerlevelling (user, 2026-12-24: "its stat farming when
// useful choices are open", "add the useful choices"): the hippy boatman's boat to the island (the level 12 war needs it,
// and autoscend waits for that war to ask) and the 8-bit points for the digital key (which autoscend leaves to the
// tower). That day autogrim, its Castle gated, farmed stats in the Haunted Bedroom for 74 turns with both open. They run
// only once autoscend has nothing left and has released its softblocks (isAboutToPowerlevel).
string[string] autokol_tasksAfter()
{
	return {"LX_guildUnlock": "autokol_nemesisTask", "LX_fatLootToken": "LX_melvignShirt",
		"auto_softBlockHandler": "LX_hippyBoatman,LX_getDigitalKey"};
}

// autokol's tasks, run in this order before the task file's.
string[int] autokol_ownTasks()
{
	return {0: "autokol_emptyStorageTask", 1: "autokol_sideQuestHandInsTask", 2: "autokol_lowMpTask",
		3: "autokol_farmFirstTask", 4: "autokol_lowHpTask"};
}

// The Typical Tavern's cellar is entered by autoAdvBypass, which calls autoscend's pre-adventure script directly, so
// autokol's (autokol_pre_adv.ash: no familiar, the stat gate, the safety gates) never ran there. On 2026-12-30 autogrim1
// stopped in it for having no familiar, straight after losing to a drunken rat there with 8 Mysticality against the 9 the
// loss had set. So autokol's script runs first, for the cellar (user, 2026-12-30), and if it cancels the adventure the
// task's hold is recorded and the tavern waits. Only when L3_tavern would go in: autoscend puts it off on days 1 and 2
// until powerlevelling is next, unless we have 20 damage of each element.
boolean autokol_tavern()
{
	int status = internalQuestStatus("questL03Rat");
	boolean goes = my_daycount() > 2 || my_level() > 11 || isAboutToPowerlevel() || get_property("auto_forceTavern").to_boolean()
		|| (numeric_modifier("cold damage") >= 20 && numeric_modifier("hot damage") >= 20
			&& numeric_modifier("spooky damage") >= 20 && numeric_modifier("stench damage") >= 20);
	if(goes && (status == 0 || status == 1))
	{
		location cellar = $location[The Typical Tavern Cellar];
		set_property("nextAdventure", cellar);		// as autoAdvBypass does
		cli_execute("try; call scripts/autokol/autokol_pre_adv.ash");
		remove_property("_autokol_preAdv");		// L3_tavern going without a turn isn't KoL refusing us (autokol_refusedHere)
		if(get_property("_autokol_dangerStop") == my_turncount() + "@" + cellar) return false;
	}
	return L3_tavern();
}

// process_tasks() with autokol's tasks first, autokol's gate on each of autoscend's, and autokol's fallback in place of
// autoscend's last resort once that has released its softblocks (it returns true without a turn while releasing them).
boolean autokol_processTasks()
{
	boolean tower = autokol_inTower();	// autoscend's own task list, untouched (autokol_inTower)
	foreach i, task in autokol_ownTasks()
	{
		if(!tower && call boolean task()) return true;
	}
	string [string,int,string] task_order;
	if(!file_to_map("autoscend_task_order.txt", task_order))
	{
		abort("Could not load /data/autoscend_task_order.txt");
	}
	string task_path = my_path().name;
	if(!(task_order contains task_path))
	{
		task_path = "default";
	}
	string[int] functions;
	string[int] conditions;
	string[string] after = autokol_tasksAfter();
	foreach i, f, c in task_order[task_path]
	{
		functions[count(functions)] = f;
		conditions[count(conditions)] = c;
		if(after contains f && !tower)
		{
			foreach j, own in split_string(after[f], ",")
			{
				functions[count(functions)] = own;
				conditions[count(conditions)] = f == "auto_softBlockHandler" ? "isAboutToPowerlevel" : "";
			}
		}
	}
	foreach i, task_function in functions
	{
		string condition_function = conditions[i];
		auto_log_debug("Attempting to execute task " + i + " " + task_function);
		if(condition_function != "" && !(call boolean condition_function()))
		{
			continue;
		}
		if(!autokol_taskAllowed(task_function))
		{
			// the steel liver held for danger: its pull or purchase now, at the next loop's upgrade check
			if(task_function == "LX_steelOrgan" && !tower && autokol_holdNeeds(task_function, "the steel liver is worth a pull now")) return true;
			continue;
		}
		if(task_function == "L13_towerNSNagamar")		// the getter before autoscend's pulls (autokol_upgrade.ash)
		{
			string prefetch = "autokol_prefetchWand";
			call void prefetch();
		}
		if(task_function == "LX_attemptPowerLevel" && isAboutToPowerlevel() && !tower)
		{
			return autokol_fallbackTask(true);
		}
		string run = tower ? task_function : autokol_wossnameTask(task_function);	// the Wossname's war (above)
		if(run == task_function && !tower) run = autokol_islandTask(run);		// the island by the Old Landfill
		if(run == task_function && !tower) run = autokol_palindomeTask(run);	// Mr. Alarm's stew, crafted
		if(run == task_function && !tower) run = autokol_pyramidTask(run);		// wheels on a first ascension
		if(run == "L3_tavern" && !tower) run = "autokol_tavern";		// autokol's pre-adventure checks first
		if(run == "")
		{
			continue;
		}
		int turns = my_turncount();
		string encounter = get_property("lastEncounter");		// for autokol_refusedHere
		remove_property("_autokol_preAdv");		// set again only if this task tries to adventure
		set_property("_autokol_currentTask", task_function);	// for autokol_noteAbortedTurn
		set_property("_autokol_gateStat", autokol_gateStatNow());	// until the pre-adventure script tests it (autokol_raiseStatFloor)
		boolean result = call boolean run();
		remove_property("_autokol_currentTask");
		if(my_turncount() > turns)
		{
			set_property("_autokol_lastTask", task_function);	// for a lost fight's zone (autokol_deathZone)
			autokol_noteTaskZone(task_function, my_location());
			remove_property("_autokol_refusals");		// a turn played breaks a run of refusals
		}
		else if(get_property("_autokol_dangerStop") == my_turncount() + "@" + my_location())
		{
			remove_property("_autokol_dangerStop");		// the safety gate cancelled it (autokol_pre_adv.ash), not KoL
		}
		else if(autokol_refusedHere(turns, encounter))
		{
			autokol_noteRefusal(task_function, my_location());
		}
		else if(get_property("_auto_billiardsWaitsForOde") == turns.to_string())
		{
			autokol_billiardsWaitsForOde(task_function);
		}
		autokol_noteNeedProgress(task_function, my_turncount() > turns, result);
		if(result)
		{
			return true;
		}
	}
	if(tower) return false;		// as autoscend's process_tasks
	return autokol_fallbackTask(false);		// a path whose list has no LX_attemptPowerLevel
}

// ---- The grimwiz fork's loop steps, moved into autokol (user, 2026-11-23: "move the rest into autokol") ----
// The fork's doTasks() called these each loop. autokol runs vanilla's doTasks() (autokol_doTasks), so from 2026-11-21 none
// of them ran: no level-up pull at grimwiz's levels 7-11 although 17-20 pulls a day were left, no tonic water from the
// still, no garnishes. They live here now so they also run on vanilla autoscend. The gear pulls (auto_levelUpPull and
// auto_familiarEquipPull) became one check in autokol's upgrade check (autokol_gearPull in autokol_upgrade.ash).

// The items runs collect to sell for Meat, the only ones a Meat pull takes (user, 2026-12-10: "include pearls, steins,
// bowling balls, trophies that are collected for selling purposes each run. we dont want to sell a spellbook or
// expensive/unique item"). Gold wedding rings too: 96 dropped and banked for this (8 sold this way by 2026-12-09).
// Gear such as the heart of the volcano (regen, user: "i thought heart of the volcano was being worn") isn't listed.
boolean autokol_meatPullItem(item it)
{
	return $items[unblemished pearl, gold wedding ring, solid gold bowling ball, commemorative war stein,
		Argarggagarg's fang, Safari Jack's moustache, Yakisoba's hat, Heimandatz's heart, Jocko Homo's head,
		The Mariachi's guitar case] contains it;
}

// Pull one of those from Hagnk's and autosell it (user, 2026-11-23: "auto pearl should be a generic pull and sell
// expensive item in autokol"; from the fork's auto_pullForMeat): the one that autosells for most (a pearl 11,037, a
// ring 11,000, a bowling ball 5,000, a trophy 4,000, a stein 1,000; pulling Meat itself is 1,000 a pull), leaving
// auto_pullForMeatKeep (0, user 2026-12-11: "keep numbers set to 0"; was 3) of each, held and in Hagnk's together.
// auto_pearlForMeat = false turns it off. The fork's settings keep their names, so tuned values carry over.
// In and out of Ronin (user, 2026-12-11: "sell for meat had no instruction to limit to ronin only"): out of Ronin
// autokol_emptyStorageWhenFree has moved Hagnk's into the inventory, and autogrim stopped at turn 1101 with 30 Meat
// holding an unblemished pearl. A held one is sold first, as it costs no pull.
boolean autokol_pullItemForMeat(string why)
{
	if(get_property("auto_pearlForMeat") == "false" || in_hardcore())
	{
		return false;
	}
	int keep = get_property("auto_pullForMeatKeep") == "" ? 0 : get_property("auto_pullForMeatKeep").to_int();
	boolean[item] seen;
	foreach it in get_inventory() seen[it] = true;
	foreach it in get_storage() seen[it] = true;
	item best = $item[none];
	foreach it in seen
	{
		boolean held = item_amount(it) > 0;
		if(!autokol_meatPullItem(it) || item_amount(it) + storage_amount(it) <= keep
			|| (!held && (pulls_remaining() == 0 || pulledToday(it) || !canPull(it)))
			|| (best != $item[none] && autosell_price(it) <= autosell_price(best)))
		{
			continue;
		}
		best = it;
	}
	if(best == $item[none])
	{
		return false;
	}
	if(item_amount(best) > 0)
	{
		print("autokol: " + why + ", so autoselling a " + best + " for " + autosell_price(best) + ".", "blue");
	}
	else
	{
		if(!pullXWhenHaveY(best, 1, 0) || item_amount(best) == 0)
		{
			return false;
		}
		print("autokol: " + why + ", so pulled a " + best + " from Hagnk's to autosell for " + autosell_price(best) + ".", "blue");
	}
	return autosell(1, best);
}

// When low on Meat: below auto_pearlMeatBelow (5,000) x the run's day (user, 2026-12-10: "set each day's meat
// pull minimum to 5k x <day>"; it was a flat 10,000 from 2026-11-29, 2,000 before).
boolean autokol_pullForMeat()
{
	int below = (get_property("auto_pearlMeatBelow") == "" ? 5000 : get_property("auto_pearlMeatBelow").to_int()) * max(1, my_daycount());
	if(my_meat() >= below) return false;
	if(autokol_pullItemForMeat("only " + my_meat() + " Meat")) return true;
	// nothing worth more to pull: 1,000 Meat itself, a pull's worth (user, 2026-12-05: "it can pull 1000 meat if it
	// needs meat", when autogrim's second life spent its first day under 100 Meat with 13,097 in Hagnk's), only under
	// 1,000 on hand (user: "if pulling meat, only trigger if below 1000")
	if(my_meat() >= 1000 || get_property("auto_pearlForMeat") == "false" || in_hardcore() || can_interact() || pulls_remaining() <= 0 || my_storage_meat() < 1000)
	{
		return false;
	}
	int before = my_meat();
	cli_execute("pull 1000 meat");
	if(my_meat() <= before) return false;
	print("autokol: only " + before + " Meat, so pulled 1,000 Meat from Hagnk's (" + my_storage_meat() + " left there).", "blue");
	return true;
}

// A caster's attack spell (user, 2026-12-05: "autokol needs to be taught how to be a caster, its trying to be a melee and
// failing"). autoscend's fight code casts its class's Sauce or pasta spell when one is known (auto_combat_default_stage5,
// the Sauceror and Pastamancer cases) and gears for spell damage, but it buys Saucestorm only from 4,000 Meat on hand
// and never Stream of Sauce, and autokol's guild picker leaves combat skills alone: autogrim's level 6 Sauceror knew no
// spell, hit for 1-9 with Muscle 12 and lost 14 fights in 46 turns. So the best spell autoscend casts that the level
// allows is bought as soon as it's learnable, ahead of anything else, with Meat pulled from Hagnk's for the
// difference in Ronin. Best first; a spell already known ends the search. Not after the King (guild skills).
void autokol_buyAttackSpell()
{
	if(get_property("kingLiberated").to_boolean() || !guild_store_available()) return;
	skill[int] spells;
	if(my_class() == $class[Sauceror]) spells = {0: $skill[Saucegeyser], 1: $skill[Wave of Sauce], 2: $skill[Saucestorm], 3: $skill[Stream of Sauce]};
	else if(my_class() == $class[Pastamancer]) spells = {0: $skill[Weapon of the Pastalord], 1: $skill[Cannelloni Cannon]};
	else return;
	foreach i, sk in spells
	{
		if(have_skill(sk)) return;
		if(sk.level > my_level() || sk.traincost <= 0) continue;
		// Meat from Hagnk's for the difference, a pull per 1,000
		while(my_meat() < sk.traincost && !in_hardcore() && !can_interact() && pulls_remaining() > 0 && my_storage_meat() >= 1000)
		{
			int before = my_meat();
			cli_execute("pull 1000 meat");
			if(my_meat() <= before) break;
			print("autokol: pulled 1,000 Meat from Hagnk's towards " + sk + " (" + sk.traincost + " Meat).", "blue");
		}
		if(my_meat() < sk.traincost)
		{
			print("autokol: " + sk + ", our attack spell, costs " + sk.traincost + " Meat and we have " + my_meat() + "; waiting for it.", "blue");
			return;
		}
		print("autokol: buying " + sk + " from the guild for " + sk.traincost + " Meat: the attack spell autoscend casts.", "blue");
		visit_url("guild.php?action=buyskill&skillid=" + (sk.to_int() % 1000), true);
		if(!have_skill(sk)) print("autokol: the guild didn't sell " + sk + ".", "red");
		return;
	}
}

// Pulls don't carry over, so what's left after bedtime goes the same way, until no kind is left (one pull of each item a
// day). Runs 100-107 ended with 4-16 pulls unused while 91 gold wedding rings sat in Hagnk's by run 108.
void autokol_sparePullsForMeat()
{
	while(pulls_remaining() > 0 && autokol_pullItemForMeat("a spare pull at bedtime"))
	{
	}
}

// MP to keep for combat and the next heal (the fork's auto_combatMpNeeded): Seal Clubbers and Turtle Tamers fight with
// cheap skills; others keep 5 Saucestorms; from 400 max HP, Cannelloni Cocoon's MP too.
int autokol_combatMpNeeded()
{
	int heal = 0;
	if(auto_have_skill($skill[Cannelloni Cocoon]) && my_maxhp() >= 400)
	{
		heal = mp_cost($skill[Cannelloni Cocoon]);
	}
	if($classes[Seal Clubber, Turtle Tamer] contains my_class())
	{
		return 10 + heal;
	}
	return max(32, 12 + heal);
}

// A cocktailcrafting kit makes mixed drinks possible. Bought like the oven: General Store, with 1,000 Meat to spare.
boolean autokol_cocktailKitHandle()
{
	item kit = $item[Queue Du Coq cocktailcrafting kit];
	if(!get_property("hasCocktailKit").to_boolean() && auto_is_valid(kit) && my_meat() >= npc_price(kit) + 1000
		&& isGeneralStoreAvailable())
	{
		print("autokol: buying a cocktailcrafting kit so drinks can be mixed.", "blue");
		auto_buyUpTo(1, kit);
		use(1, kit);
	}
	return get_property("hasCocktailKit").to_boolean();
}

// A bartender-in-the-box makes fancy mixing free; it lasts 80-100 uses and goes at ascension, so a run uses one up. Once
// the kit is in, install one, pulled from Hagnk's if need be; the clockwork one only as the fallback.
void autokol_bartenderHandle()
{
	if(in_hardcore() || can_interact() || get_property("hasBartender").to_boolean() || !get_property("hasCocktailKit").to_boolean()
		|| !can_drink())
	{
		return;
	}
	foreach box in $items[bartender-in-the-box, clockwork bartender-in-the-box]
	{
		if(!auto_is_valid(box))
		{
			continue;
		}
		if(available_amount(box) == 0)
		{
			if(storage_amount(box) == 0 || !canPull(box))
			{
				continue;
			}
			print("autokol: pulling a " + box + " so mixing drinks costs no turns.", "blue");
			if(!pullXWhenHaveY(box, 1, 0))
			{
				continue;
			}
		}
		use(1, box);
		return;
	}
}

// What the next ascension should find in Hagnk's, got once the King is freed (Hagnk's emptied first), through the getter
// (autokol_getNow: made or bought, whichever is cheapest). The whole shop spends at most a tenth of all our Meat (user,
// 2026-12-10: "cap 10% spend limit when doing the shop"; auto_shoppingListBuyMax overrides it), and never the Meat past
// autoscend's reserve: the stock first, then the wish list with what's left. auto_shoppingListBuy = false turns it off.
//   - The wish list (autokol_buyWishes, autokol_upgrade.ash): gear this run would have worn if it had owned it, captured
//     through the run. It replaces the fork's zone-by-zone file (autoscend_shopping_<name>.txt).
//   - The stock: one each of the items a run otherwise makes from two pulled parts, kept where the next ascension can pull
//     it whole (inventory, closet or Hagnk's) (user, 2026-12-10: "craft a cottage and other things which can be crafted to
//     save a pull. this is the whole list that you found. maybe with ND too"; "you have an approved list of things to
//     ensure are in stock"): a cottage, a wet stew and WA, which the fork's auto_craftInsteadOfPull made from pulled parts
//     in runs up to 114, ND, the Wand's other half, and a bartender-in-the-box, which a run uses up (user: "bartender
//     function should also have been obsoleted").
int AUTOKOL_CUBELING_KEEP = 20000;	// as AUTOKOL_SEA_MEAT: under it the turns farm Meat instead of the sea

void autokol_buyShoppingList()
{
	// once the King is freed, not merely out of Ronin (user, 2026-12-10: "it may have levelled so slowly that ronin has
	// ended, which is ok for buying things but before the king is freed the updates happen not the shopping list"):
	// autogrim, past 1,000 turns, ran the shop mid-run and cleared its wish list with 7 of 9 items unbought
	if(!can_interact() || !get_property("kingLiberated").to_boolean() || get_property("auto_shoppingListBuy") == "false"
		|| autokol_thisLife("auto_shoppingListBought"))
	{
		return;
	}
	// A new account setting up (autokol_upgrade.ash, "Setting up a new account"): nothing until its farm has paid for the
	// store and the sea, then all Meat over the sea's, at every start until the list is bought (user, 2027-01-01).
	string setting = "autokol_settingUp";
	boolean setup = call boolean setting();
	if(setup)
	{
		string now = my_turncount() + ":" + my_meat();
		if(!autokol_thisLife("autokol_setupSea") || get_property("_autokol_setupShopAt") == now) return;
		set_property("_autokol_setupShopAt", now);
	}
	else set_property("auto_shoppingListBought", my_ascensions());
	int budget = setup ? max(0, my_meat() - AUTOKOL_CUBELING_KEEP)
		: get_property("auto_shoppingListBuyMax") == "" ? (my_meat() + my_closet_meat() + my_storage_meat()) / 10
		: get_property("auto_shoppingListBuyMax").to_int();
	int spent = 0;
	int short = 0;		// what the setup's list still needs
	if(setup)
	{
		string pearls = "autokol_pearlGear";		// the pearl zones' gear first: it pays for the rest
		int had = my_meat();
		short += call int pearls(budget);
		spent += max(0, had - my_meat());
		if(short > 0)		// nothing else until it's bought
		{
			string waits = "autokol_setupDone";
			call void waits(short);
			return;
		}
	}
	string getNow = "autokol_getNow";		// autokol_upgrade.ash
	foreach it in $items[cottage, wet stew, WA, ND, bartender-in-the-box]
	{
		if(item_amount(it) + closet_amount(it) + storage_amount(it) > 0) continue;
		string allows = "autokol_nextLifeAllows";		// autokol_upgrade.ash: the next life's Standard must allow it
		boolean allowed = call boolean allows(it);
		if(!allowed) continue;
		int before = my_meat();
		boolean got = call boolean getNow(it, min(budget - spent, my_meat() - meatReserve()), it + " for the next ascension's stock");
		spent += max(0, before - my_meat());
		if(setup && !got)
		{
			string cost = "autokol_waitCost";		// autokol_upgrade.ash
			short += call int cost(it, budget - spent);
		}
	}
	string buyWishes = "autokol_buyWishes";
	short += call int buyWishes(budget - spent);
	string done = "autokol_setupDone";
	if(setup) call void done(short);
}

// The Skeleton of Crimbo Past's knucklebones into its shop's food and drink (user, 2026-12-02: "with 2k stock we should
// fill up the inventory"): 5 each for a prize turkey (2 fullness, epic, 10-12 adventures, Tryptofan +100% Meat) or a
// Smoking Pope (2 drunkenness, epic, 10-12 adventures, Ordained +50% item). autoscend buys one at a time for the buff
// (auto_providers.ash), from the knucklebones the run itself earns; the stock in Hagnk's (grimwiz: 2,116 on
// 2026-12-02) is stuck there in Ronin, where a pull takes one item and one knucklebone is worth nothing. Out of Ronin
// (after the King, once Hagnk's is emptied) the day's turkey and Pope are bought, kept for aftercore and, in Hagnk's
// after the ascension, as pulls worth 10-12 adventures each. The shop sells each item once a day (KoLmafia's
// _crimboPastPrizeTurkey and _crimboPastSmokingPope): on 2026-12-12 buying 262 turkeys at once was refused, which ended
// autokol before grimwiz's Nemesis.
void autokol_knucklebonesToDiet()
{
	if(!can_interact() || !have_familiar($familiar[Skeleton of Crimbo Past])) return;
	int bones = item_amount($item[knucklebone]);
	int t0 = item_amount($item[prize turkey]);
	int p0 = item_amount($item[Smoking Pope]);
	if(bones >= 5 && !get_property("_crimboPastPrizeTurkey").to_boolean())
	{
		buy($coinmaster[Skeleton of Crimbo Past], 1, $item[prize turkey]);
		bones = item_amount($item[knucklebone]);
	}
	if(bones >= 5 && !get_property("_crimboPastSmokingPope").to_boolean()) buy($coinmaster[Skeleton of Crimbo Past], 1, $item[Smoking Pope]);
	if(item_amount($item[prize turkey]) == t0 && item_amount($item[Smoking Pope]) == p0) return;
	print("autokol: knucklebones into " + (item_amount($item[prize turkey]) - t0) + " prize turkey and "
		+ (item_amount($item[Smoking Pope]) - p0) + " Smoking Pope (" + item_amount($item[knucklebone]) + " left).", "blue");
}

// A Gelatinous Cubeling before the next ascension (user, 2026-12-31: "can you put the cubeling acquisition as a
// pre-ascention goal, it's shown to be meaningful"). Each life it drops the eleven-foot pole, the ring of Detect Boring
// Doors and the Pick-O-Matic lockpicks (6, 9 and 12 fights won with it; autoscend brings it out for them), three day-1
// pulls: on 2026-12-30 grimwiz got all three by turn 16 while autogrim pulled them and then had no pull left for a drink,
// about 30 adventures' difference. Got once the King is freed, whenever it can be paid for, so the sea's pearls count
// towards it: with 27 fat loot tokens at the Vending Machine, else from the mall up to autokol_cubelingMaxPrice (300,000;
// it was 280,000 that day), keeping AUTOKOL_CUBELING_KEEP on hand. Tried at every start after the King, and by
// `autokol ascend` before the jump. It isn't held to the shop's tenth of our Meat.
void autokol_getCubeling()
{
	familiar cubeling = $familiar[Gelatinous Cubeling];
	item cube = $item[dried gelatinous cube];
	if(have_familiar(cubeling) || !can_interact() || !get_property("kingLiberated").to_boolean()) return;
	if(!autokol_fetch("autokol", 1, cube, false))
	{
		int most = get_property("autokol_cubelingMaxPrice") == "" ? 300000 : get_property("autokol_cubelingMaxPrice").to_int();
		int tokens = item_amount($item[fat loot token]);
		if(tokens >= 27)
		{
			print("autokol: 27 of our " + tokens + " fat loot tokens for a " + cube + " (" + cubeling + ").", "blue");
			buy($coinmaster[Vending Machine], 1, cube);
		}
		else
		{
			int price = mall_price(cube);
			if(price <= 0 || price > most || my_meat() - price < AUTOKOL_CUBELING_KEEP)
			{
				print("autokol: before the next ascension we want a " + cubeling + " (three pulls saved a life): " + (price <= 0 ? "no mall price for it."
					: price + " Meat in the mall, and we have " + my_meat() + (price > most ? "; over our limit of " + most + "."
					: ", keeping " + AUTOKOL_CUBELING_KEEP + ".")) + " Tokens: " + tokens + " of 27.", "blue");
				return;
			}
			print("autokol: buying a " + cube + " (" + cubeling + ") for " + price + " Meat, to save three pulls every life.", "blue");
			buy(1, cube, min(most, price * 11 / 10));
		}
	}
	if(item_amount(cube) > 0) use(1, cube);
	print("autokol: " + (have_familiar(cubeling) ? "the " + cubeling + " is ours." : "no " + cubeling + " yet; the CLI output above says why."), "blue");
}

void autokol_outOfRoninTasks()
{
	if(!can_interact())
	{
		return;
	}
	// Hagnk's first, so its Meat pays for what follows: wherever out-of-Ronin tasks run. On 2026-12-06 grimwiz freed the
	// King in a 30-turn run; doTasks ran these tasks but the emptying only ran after the turn loop, which a turn limit's
	// halt skips, so the shopping list was paid from Meat on hand and Hagnk's stayed full (user: "Fix the code that
	// empties hagnk, I guess it didn't fire")
	autokol_emptyStorageWhenFree();
	autokol_getCubeling();		// before the shop, whose budget is a tenth of what's left
	autokol_buyShoppingList();
	autokol_knucklebonesToDiet();
}

// KoLmafia reads the still's uses from its page once a login and records 0 when the page doesn't say (run 102's day 2
// logged in to 0 with all 10 unspent), so when it says 0, look at the still once a day to recount.
int autokol_stillsAvailable()
{
	if(stills_available() == 0 && stillReachable() && !get_property("_auto_stillRecounted").to_boolean())
	{
		set_property("_auto_stillRecounted", true);
		visit_url("shop.php?whichshop=still");
	}
	return stills_available();
}

// Hold at least qty of a still-improved ingredient, distilling one more from its NPC-store origin if short.
boolean autokol_stillMake(item target, int qty)
{
	if(item_amount(target) >= qty)
	{
		return true;
	}
	if(item_amount(target) < qty - 1)
	{
		return false;	// one at a time: the caller asks again for the next
	}
	item origin = still_targetToOrigin(target);
	if(item_amount(origin) == 0 && (npc_price(origin) == 0 || my_meat() < meatReserve() + npc_price(origin) || !auto_buyUpTo(1, origin)))
	{
		return false;
	}
	return distill(target);
}

// The still-made parts held for a base cocktail that a garnish on hand would finish: tonic water is both a gin and tonic
// part and an MP restore, and on run 102 the restore drank it as soon as it was made.
int autokol_cocktailPartsReserved(item part)
{
	if(!get_property("hasCocktailKit").to_boolean() || !can_drink())
	{
		return 0;
	}
	item[item] garnishFor = {
		$item[gin and tonic]: $item[little paper umbrella],
		$item[whiskey bittersweet]: $item[little paper umbrella],
		$item[tequila sunset]: $item[magical ice cubes],
		$item[parisian cathouse]: $item[magical ice cubes],
		$item[vodka gibson]: $item[coconut shell]
	};
	int reserved = 0;
	foreach cocktail, garnish in garnishFor
	{
		int[item] parts = get_ingredients(cocktail);
		if(!(parts contains part))
		{
			continue;
		}
		int sets = item_amount(garnish);
		foreach other in parts
		{
			if(other != part)
			{
				sets = min(sets, item_amount(other));
			}
		}
		reserved += sets;
	}
	return min(reserved, item_amount(part));
}

// The Advanced Cocktailcrafting drinks give 14-18 adventures for 4 drunkenness: a still-improved booze and mixer mixed
// together, plus a garnish the skill summons daily. With a cocktailcrafting kit, distil the pair for each garnish held;
// the diet planner then weighs making the drinks against pulling them.
void autokol_stillCocktailBases()
{
	if(!get_property("hasCocktailKit").to_boolean() || !can_drink())
	{
		return;
	}
	item[item, int] base;		// garnish : the base cocktails it finishes
	base[$item[little paper umbrella], 0] = $item[gin and tonic];
	base[$item[little paper umbrella], 1] = $item[whiskey bittersweet];
	base[$item[magical ice cubes], 0] = $item[tequila sunset];
	base[$item[magical ice cubes], 1] = $item[parisian cathouse];
	base[$item[coconut shell], 0] = $item[vodka gibson];
	foreach garnish in $items[little paper umbrella, magical ice cubes, coconut shell]
	{
		int want = item_amount(garnish);
		foreach i, cocktail in base[garnish]
		{
			want -= item_amount(cocktail);
		}
		foreach i, cocktail in base[garnish]
		{
			int[item] parts = get_ingredients(cocktail);
			int planned = 999;		// sets of parts already held count as made
			foreach part in parts
			{
				planned = min(planned, item_amount(part));
			}
			want -= planned;
			while(want > 0 && stills_available() >= 2)
			{
				boolean made = true;
				foreach part in parts
				{
					made = made && autokol_stillMake(part, planned + 1);
				}
				if(!made)
				{
					break;
				}
				print("autokol: distilled the makings of a " + cocktail + " to finish with a " + garnish + ".", "blue");
				planned += 1;
				want -= 1;
			}
		}
	}
}

// Tonic water restores 40 MP for a soda water (66 Meat) and a still use; Doc Galaktik's tonic restores 10 for 55-90. So
// once the still is reachable, make tonic water whenever none is spare, from Meat above the reserve, leaving the uses
// bedtime wants for improved booze from bottles already held.
void autokol_stillTonicWater()
{
	if(!stillReachable() || autokol_stillsAvailable() == 0 || can_interact())
	{
		return;
	}
	autokol_stillCocktailBases();
	if(stills_available() == 0 || item_amount($item[tonic water]) > autokol_cocktailPartsReserved($item[tonic water])
		|| !isGeneralStoreAvailable())
	{
		return;
	}
	int keep = 0;
	foreach it in $items[bottle of Calcutta Emerald, bottle of Lieutenant Freeman, bottle of Jorge Sinsonte, bottle of Definit, bottle of Domesticated Turkey, boxed champagne]
	{
		if(item_amount(it) == 0 && item_amount(still_targetToOrigin(it)) > 0)
		{
			keep += 1;
		}
	}
	int price = max(1, npc_price($item[soda water]));
	int make = min(stills_available() - keep, (my_meat() - meatReserve()) / price);
	if(make <= 0 || !auto_buyUpTo(make, $item[soda water]))
	{
		return;
	}
	int made = 0;
	while(made < make && item_amount($item[soda water]) > 0 && distill($item[tonic water]))
	{
		made += 1;
	}
	print("autokol: made " + made + " tonic water in Nash Crosby's Still for MP (40 each, against 10 from a Doc Galaktik's tonic).", "blue");
}

// The day's cooking and mixing ingredients: garnishes (Advanced Cocktailcrafting), dry noodles (Pastamastery) and
// reagents (Advanced Saucecrafting). Autoscend's routine summons wait for 50-90 spare MP, so runs 101 and 102 cast none on
// day 1. Cast each once there's the kit or oven to use what it makes, from MP above the combat reserve.
void autokol_summonIngredient(skill sk, boolean useful)
{
	if(!useful || !auto_have_skill(sk) || !auto_is_valid(sk))
	{
		return;
	}
	int casts = min(sk.dailylimit - sk.timescast, (my_mp() - autokol_combatMpNeeded()) / max(1, mp_cost(sk)));
	if(casts > 0)
	{
		use_skill(casts, sk);
	}
}

void autokol_summonGarnishes()
{
	autokol_summonIngredient($skill[Advanced Cocktailcrafting], get_property("hasCocktailKit").to_boolean() && can_drink());
	autokol_summonIngredient($skill[Pastamastery], get_property("auto_haveoven").to_boolean() && can_eat());
	autokol_summonIngredient($skill[Advanced Saucecrafting], get_property("auto_haveoven").to_boolean());
}

// True once the account owns any familiar: a new account starts with none, and has one within its first turns. A
// familiar stays owned for good (ascending keeps them), so once one is seen autokol_ownsFamiliar records it and this
// goes quiet: no more scanning the familiar list before each adventure.
boolean autokol_ownsAnyFamiliar()
{
	if(my_familiar() != $familiar[none] || get_property("autokol_ownsFamiliar").to_boolean()) return true;
	foreach fam in $familiars[]
	{
		if(have_familiar(fam))
		{
			set_property("autokol_ownsFamiliar", true);
			return true;
		}
	}
	return false;
}

// The first familiar: the level 2 council quest pays 500 Meat and lets you keep the mosquito larva, but hatching it
// needs a Familiar-Gro Terrarium (General Store, 500 Meat), which autoscend doesn't buy. Anyone who owns a familiar
// already has a terrarium. Tried each loop (user, 2026-12-30): once a day, at the start, missed the larva that autogrim1
// earned at turn 36 of its first day, and it played on without a familiar.
boolean autokol_terrariumWaitSaid;
void autokol_hatchFirstFamiliar()
{
	if(item_amount($item[mosquito larva]) == 0 || have_familiar($familiar[Mosquito])) return;
	if(get_property("questL02Larva") != "finished") return;		// the council still wants the larva
	if(!autokol_ownsAnyFamiliar())
	{
		item terrarium = $item[Familiar-Gro&trade; Terrarium];
		if(item_amount(terrarium) == 0)
		{
			if(my_meat() < npc_price(terrarium))
			{
				if(!autokol_terrariumWaitSaid) print("autokol: can't afford a terrarium (" + npc_price(terrarium) + " Meat) to hatch the mosquito larva yet.", "blue");
				autokol_terrariumWaitSaid = true;
				return;
			}
			print("autokol: buying a terrarium to hatch the mosquito larva.", "blue");
			buy(1, terrarium);
		}
		use(1, terrarium);
	}
	print("autokol: hatching the mosquito larva.", "blue");
	use(1, $item[mosquito larva]);
}

// Lady Spookyraven's telegram opens the Haunted Kitchen. A new player is mailed it on reaching level 5; once you have
// ascended it comes with entering the Manor (the wiki). autoscend's initializeDay, finding no telegram, marks the quest
// started, which on a first life isn't so: on 2026-12-30 autogrim1, level 3-4, was turned away from the Kitchen ("You can't
// get to that area") and autokol raised the Kitchen's stat floor for it, twice. So on a first life that guess is taken
// back (before: the quest's status before initializeDay, or "telegram" when it had one to read), and autoscend leaves the Manor alone.
void autokol_undoTelegramGuess(string before)
{
	if(my_ascensions() > 0 || get_property("questM20Necklace") != "started") return;
	if(before != "telegram" && (my_level() < 5 || before == "unstarted")) set_property("questM20Necklace", "unstarted");
}

// The telegram read, looked for once at each level from 5 (user, 2026-12-30: "check every level from 5+"): autoscend only
// looks when a run starts. The stat floor and hold the refusals above left go with it.
void autokol_readTelegram()
{
	if(my_ascensions() > 0 || my_level() < 5 || get_property("questM20Necklace") != "unstarted") return;
	item telegram = $item[telegram from Lady Spookyraven];
	if(item_amount(telegram) == 0) cli_execute("refresh inv");		// it comes by mail, which KoLmafia doesn't see
	if(item_amount(telegram) == 0) return;
	print("autokol: reading Lady Spookyraven's telegram, which opens the Haunted Kitchen.", "blue");
	if(!use(1, telegram)) return;
	set_property("questM20Necklace", "started");
	autokol_setRec("autokol_zoneFloors", "The Haunted Kitchen", "");
	autokol_setRec("autokol_statHolds", "LX_spookyravenManorFirstFloor", "");
}

// What is only worth checking when we level up (user, 2026-12-30: "sometimes hundreds of turns go past without
// levelling"): once at each level of a life, never again until the next.
void autokol_levelUpTasks()
{
	string level = my_level().to_string();
	if(autokol_rec("autokol_levelUps", "level") == level) return;
	autokol_setRec("autokol_levelUps", "level", level);
	autokol_readTelegram();
}

// Each loop, where the fork's doTasks() ran them: Meat from Hagnk's when short, tonic water from the still, then the
// oven and cocktailcrafting kit as soon as there's 1,000 Meat to spare beyond each (cooked food and mixed drinks then
// compete with pulled ones), the bartender, and the day's ingredient summons.
void autokol_loopUpkeep()
{
	autokol_levelUpTasks();
	autokol_hatchFirstFamiliar();
	autokol_outOfRoninTasks();
	autokol_pullForMeat();
	autokol_buyAttackSpell();
	autokol_stillTonicWater();
	ovenHandle();
	autokol_cocktailKitHandle();
	autokol_bartenderHandle();
	autokol_summonGarnishes();
}

// ---- autoscend's doTasks(), vanilla, ending in autokol_processTasks() ----
boolean autokol_doTasks()
{
	//this is the main loop for autoscend. returning true will restart from the begining. returning false will quit the loop and go on to do bedtime

	auto_settingsFix();		//check and correct invalid configuration inputs made by users
	if(!auto_unreservedAdvRemaining())
	{
		auto_log_warning("No more unreserved adventures left", "red");
		autokol_healToThreshold();	// autokol: bedtime's free fights call autoscend's pre-adventure script directly
		return false;	//we are out of adventures
	}
	if(get_property("_auto_doneToday").to_boolean())
	{
		auto_log_warning("According to property _auto_doneToday I am done for today", "red");
		return false;
	}
	if(my_familiar() == $familiar[Stooper] && pathAllowsChangingFamiliar())
	{
		auto_log_info("Avoiding stooper stupor...", "blue");
		familiar fam = (is100FamRun() ? get_property("auto_100familiar").to_familiar() : findNonRockFamiliarInTerrarium());
		use_familiar(fam);
	}
	if(my_inebriety() > inebriety_limit())
	{
		auto_log_warning("I am overdrunk", "red");
		return false;
	}
	if(inAftercore())
	{
		autokol_outOfRoninTasks();	// autokol: the King being freed is what usually ends Ronin (the fork's doTasks did this)
		auto_log_warning("I am in aftercore", "red");
		return false;
	}
	// Check if rollover's coming up soon
	if(almostRollover())
	{
		print("Rollover's coming!  Gotta consume what we can and go to bed!", "red");
		// How much organ space left?  If none, go to bed
		float organ_space = consumptionProgress();
		auto_log_debug(`{organ_space} organ space`, "blue");
		if(organ_space >= 0.999)
		{
		  return false;
		}
		// How much organ space was available the last time we were here?
		float previous_space = get_property("_auto_organSpace").to_float();
		float organ_space_change = organ_space - previous_space;
		auto_log_debug(`{previous_space} previous space`, "blue");
		auto_log_debug(`{organ_space_change} organ space change`, "blue");
		set_property("_auto_organSpace", organ_space);
		// If no space used the last time consumption was done, don't bother trying again
		if(organ_space_change < 0.001)
		{
		  return false;
		}
		// There's space left to fill, but let's continue only if we don't have enough adventures
		return needToConsumeForEmergencyRollover();
	}
	
	casualCheck();
	
	print_header();

	auto_interruptCheck(false);

	int delay = get_property("auto_delayTimer").to_int();
	if(delay > 0)
	{
		auto_log_info("Delay between adventures... beep boop... ", "blue");
		wait(delay);
	}

	int paranoia = get_property("auto_paranoia").to_int();
	boolean is_april_fools = today_to_string().substring(4) == "0401";
	if (is_april_fools)
	{
		auto_log_info("Salad april fools, so we paranoid salad.");
		cli_execute("refresh quests");
	}
	else if(paranoia != -1)
	{
		int paranoia_counter = get_property("auto_paranoia_counter").to_int();
		if(paranoia_counter >= paranoia)
		{
			auto_log_info("I think I'm paranoid and complicated", "blue");
			auto_log_info("I think I'm paranoid, manipulated", "blue");
			cli_execute("refresh quests");
			set_property("auto_paranoia_counter", 0);
		}
		else
		{
			set_property("auto_paranoia_counter", paranoia_counter + 1);
		}
	}
	if(get_property("auto_inv_paranoia").to_boolean())
	{
		cli_execute("refresh inv");
	}
	if (in_wereprof()) {
		// wereprof doesn't update wereProfessorTransformTurns unless you hit the charpane
		visit_url("charpane.php", false);
	}

	// actually doing stuff should start from here onwards.
	resetState();

	basicAdjustML();

	if (zoo_GraftFam()) { return true; }

	finishBuildingSmutOrcBridge();
	councilMaintenance();
	autokol_loopUpkeep();	// autokol: the fork's loop steps (pulls for Meat, still, oven, kit, bartender, summons)
	auto_buySkills();		// formerly picky_buyskills() now moved here
	awol_buySkills();
	awol_useStuff();
	aosol_unCurse();
	aosol_buySkills();
	theSource_buySkills();
	jarlsberg_buySkills();
	boris_buySkills();
	pete_buySkills();
	zombieSlayer_buySkills();
	pokefam_getHats();
	auto_refreshQTFam();
	lol_buyReplicas();
	iluh_buyEquiq();
	ht_equip_hats(); //equip hats in Hat Trick

	oldPeoplePlantStuff();
	use_barrels();
	auto_latteRefill();
	auto_buyCrimboCommerceMallItem();
	houseUpgrade();

	//This just closets stuff so G-Lover does not mess with us.
	if(LM_glover())						return true;
	//This just closets stuff that bees don't like
	if(LM_bhy())						return true;

	tophatMaker();
	deck_useScheme("");
	// No autosellCrap(): it sold every blue, green and white pixel each loop (keeping only black and red), and much else
	// that goes into gear, food and potions. autokol's sellDrops does the selling, keeping every ingredient of anything
	// useful plus 20 spare (user, 2026-11-26; 20 from 2026-11-27).
	asdonAutoFeed();
	LX_craftAcquireItems();
	auto_spoonTuneMoon();
	auto_chapeau();
	auto_buyFireworksHat();
	auto_CMCconsult();
	auto_checkTrainSet();
	prioritizeGoose();
	auto_useWardrobe();
	auto_MayamClaimAll();
	auto_defaultBurnLeaves();
	auto_waveTheZone();
	
	ocrs_postCombatResolve();
	autokol_restOffBeatenUp();	// autokol: vanilla's next line aborts when nothing cures it
	beatenUpResolution();
	if(!autokol_lowHpDecide()) autokol_healToThreshold();	// autokol: farm HP this loop, or heal to 75% now
	lar_safeguard();
	
	auto_useLeprecondoDrops();

	if (LX_zootoFight()) { return true; }


	//Early adventure options that we probably want
	if(dna_startAcquire())				return true;
	if(LM_boris())						return true;
	if(LM_pete())						return true;
	if(LM_gnoob())						return true;
	if(LM_nuclear())					return true;
	if(LM_lar())						return true;
	if(LM_batpath()) 					return true;
	if(heavyrains_buySkills())			return true;
	if(LM_canInteract()) 				return true;
	if(LM_kolhs()) 						return true;
	if(LM_jarlsberg())					return true;
	if(LM_robot())						return true;
	if(LM_plumber())					return true;
	if(LM_zombieSlayer())				return true;
	if(LM_adventurerMeatsWorld())		return true;

	{
		cheeseWarMachine(0, 0, 0, 0);

		int turnGoal = 0;
		if (isActuallyEd() && !possessEquipment($item[The Crown Of Ed The Undying]))
		{
			turnGoal = 15;
		}

		if(my_turncount() >= turnGoal)
		{
			switch(my_daycount())
			{
			case 1:		loveTunnelAcquire(true, $stat[none], true, 1, true, 3);		break;
			case 2:		loveTunnelAcquire(true, $stat[none], true, 3, true, 1);		break;
			default:	loveTunnelAcquire(true, $stat[none], true, 2, true, 1);		break;
			}
		}
	}

	if(theSource_oracle())				return true;
	if(LX_theSource())					return true;
	if(LX_ghostBusting())				return true;
	if(witchessFights())				return true;

	//
	//Adventuring actually starts here.
	//

	if(LA_grey_goo_tasks())
	{
		return true;
	}
	if(in_ggoo())
	{
		abort("Should not have gotten here, aborted LA_grey_goo_tasks method allowed return to caller. Uh oh.");
	}

	auto_voteSetup(0,0,0);
	auto_setSongboom();
	if (auto_juneCleaverAdventure()) { return true; }
	if(LX_ForceNC())					return true;
	if(LX_dronesOut())					return true;
	if(LM_bond())						return true;
	if(LX_calculateTheUniverse(false))	return true;
	rockGardenEnd();
	adventureFailureHandler();
	dna_sorceressTest();
	dna_generic();
	if(LA_wildfire())					return true;
	if(LA_robot())						return true;
	if(auto_autumnatonQuest())			return true;
	if(auto_smallCampgroundGear())		return true;
	auto_lostStomach(false);
	autoCleanse(); //running turbo only
	if(auto_doPhoneQuest())				return true;
	
	if(auto_doTempleSummit())		return true;
	if(L8_mountainManSummon())		return true;
	
	if (autokol_processTasks()) return true;	// autokol: its own task list (above), not process_tasks()

	meatReserveMessage();
	auto_log_info("I should not get here more than once because I pretty much just finished all my in-run stuff. Beep", "blue");
	return false;
}

