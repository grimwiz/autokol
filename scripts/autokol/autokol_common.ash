// Helpers shared by autokol and the other auto scripts (autosea first), so a trap found by one is handled by all of
// them (user, 2026-12-16: "we're having to duplicate things and fall for traps multiple times"). Plain ASH only: no
// autoscend import, so a script that doesn't run autoscend can import it.

// ---------------------------------------------------------------- messages and settings, by script
// Each auto script passes its own name ("autosea", "autohobo", ...): messages read "[<script>] ...", its settings are the
// properties "<script>_<name>", and its debug lines show while "<script>_debug" is true. Moved from autosea, which
// autohobo, autodread and autoslime had copied with their own prefix (user, 2026-12-17: "the autosea, autohobo
// autoslime, autodread should remove their duplicate functions and use them from autokol").

void autokol_info(string script, string msg)
{
	print("[" + script + "] " + msg, "blue");
}

void autokol_warn(string script, string msg)
{
	print("[" + script + "] " + msg, "red");
}

void autokol_debug(string script, string msg)
{
	if(get_property(script + "_debug").to_boolean())
	{
		print("[" + script + " debug] " + msg, "gray");
	}
}

string autokol_setting(string script, string name, string fallback)
{
	string value = get_property(script + "_" + name);
	return value == "" ? fallback : value;
}

// KoLmafia properties a script takes over for its run; autokol_restoreOverrides puts back the values they had first.
string[string] autokol_savedPrefs;

void autokol_override(string prop, string value)
{
	if(!(autokol_savedPrefs contains prop))
	{
		autokol_savedPrefs[prop] = get_property(prop);
	}
	set_property(prop, value);
}

void autokol_restoreOverrides()
{
	foreach prop, value in autokol_savedPrefs
	{
		set_property(prop, value);
	}
	clear(autokol_savedPrefs);
}

// ---------------------------------------------------------------- what HP and MP cost
// Recovery priced in Meat (user, 2026-12-20: "healing at worst is 200g for a heal scroll"): on 2026-12-20 autogrim cast
// Tongue of the Walrus (10 MP for 30-40 HP) 883 times in 103 turns, about 8,800 MP of magical mystery juices (about
// 25,000 Meat, 0.8 Meat an HP), while its kill spells took about 2,500 MP. KoLmafia's restore_hp picks by MP, not by
// what the MP costs. The restorers and what they give come from autoscend's data/autoscend_restoration.txt, which
// autoscend installs beside KoLmafia's data (read here, so the auto scripts need no autoscend import).
record autokol_restorer
{
	string type;	// item or skill
	string name;
	string hp;		// a number, "all", "half" or "scaling"
	string mp;
};
autokol_restorer[int] autokol_restorers;

void autokol_loadRestorers()
{
	if(count(autokol_restorers) > 0) return;
	string[string, string, string, string, string, string, string, string] raw;
	file_to_map("autoscend_restoration.txt", raw);
	foreach type in $strings[item, skill]
	{
		foreach idx, name, hp, mp, soft, hard, removes, gives in raw[type]
		{
			autokol_restorer r;
			r.type = type;
			r.name = name;
			r.hp = hp.to_lower_case();
			r.mp = mp.to_lower_case();
			autokol_restorers[count(autokol_restorers)] = r;
		}
	}
}

// What one use gives of HP (hp) or MP, as autoscend reckons it: all, half, the scaling juices, Disco Nap's 40 with
// Adventurer of Leisure; never more than the maximum.
float autokol_restorerGives(autokol_restorer r, boolean hp)
{
	string v = hp ? r.hp : r.mp;
	float most = hp ? my_maxhp() : my_maxmp();
	float n = v.to_float();
	if(v == "all") n = most;
	else if(v == "half") n = floor(most / 2);
	else if(v == "scaling") n = r.name == "magical mystery juice" ? my_level() * 1.5 + 5 : r.name == "generic mana potion" ? my_level() * 2.5 : 0;
	if(hp && r.name.to_lower_case() == "disco nap" && have_skill($skill[Adventurer of Leisure])) n = 40;
	return min(n, most);
}

// What one more of an item costs us: a store's price, else the mall's (tradeable), else 0 (we can't buy it).
int autokol_restorerPrice(item it)
{
	if(npc_price(it) > 0) return npc_price(it);
	return is_tradeable(it) ? max(0, mall_price(it)) : 0;
}

// n more of a restorer at autokol_restorerPrice: straight from the NPC store that sells it to us, else from the mall. A
// price limit on buy() sends KoLmafia through a mall search out of Ronin, store items included, and an account whose mall
// search comes back empty gets nothing: on 2026-12-31 autogrim1, the Galaktik quest done, was due a tonic at Doc
// Galaktik's 60 Meat (KoLmafia's npc_price has the quest's third off), bought none and paid 100 for a mystery juice
// (user: "ensure that when the galaktik quest is complete the prices for his shop reflect that correctly").
void autokol_buyRestorer(int n, item it)
{
	if(n <= 0) return;
	if(npc_price(it) <= 0)
	{
		cli_execute("try; ash buy(" + n + ", to_item(" + it.to_int() + "), " + round(autokol_restorerPrice(it) * 1.2) + ")");
		return;
	}
	string npcs = get_property("autoSatisfyWithNPCs");
	string mall = get_property("autoSatisfyWithMall");
	set_property("autoSatisfyWithNPCs", true);
	set_property("autoSatisfyWithMall", false);
	try
	{
		cli_execute("try; ash retrieve_item(" + (item_amount(it) + n) + ", to_item(" + it.to_int() + "))");
	}
	finally
	{
		set_property("autoSatisfyWithNPCs", npcs);
		set_property("autoSatisfyWithMall", mall);
	}
}

// Meat an MP costs from the cheapest MP item we can buy (each use's MP capped at our maximum). 0 if none.
float autokol_meatPerMpBought()
{
	autokol_loadRestorers();
	float best = 0;
	foreach i, r in autokol_restorers
	{
		if(r.type != "item") continue;
		item it = r.name.to_item();
		float mp = autokol_restorerGives(r, false);
		int price = it == $item[none] ? 0 : autokol_restorerPrice(it);
		if(mp <= 0 || price <= 0) continue;
		if(best <= 0 || price / mp < best) best = price / mp;
	}
	return best;
}

// The cheapest MP item to put back `need` MP, used as often as it takes (each use's MP past what's needed is wasted):
// sets autokol_mpPick and autokol_mpUses, returns its Meat, or -1 when nothing can be bought.
item autokol_mpPick = $item[none];
int autokol_mpUses = 0;
float autokol_mpCost(int need)
{
	autokol_loadRestorers();
	autokol_mpPick = $item[none];
	if(need <= 0) return 0;
	float best = -1;
	foreach i, r in autokol_restorers
	{
		if(r.type != "item") continue;
		item it = r.name.to_item();
		float mp = autokol_restorerGives(r, false);
		int price = it == $item[none] ? 0 : autokol_restorerPrice(it);
		if(mp <= 0 || price <= 0) continue;
		int uses = ceil(need / mp);
		if(best < 0 || uses * price < best)
		{
			best = uses * price;
			autokol_mpPick = it;
			autokol_mpUses = uses;
		}
	}
	return best;
}

// MP up to target the cheapest way (autokol_mpCost): on 2026-12-20 restore_mp bought autogrim magical mystery juice at
// about 2.9 Meat an MP while Cloaca Cola Polar gave it at about 1.7. Falls back to KoLmafia's restore_mp.
void autokol_mpCheapest(int target)
{
	target = min(target, my_maxmp());
	if(my_mp() >= target) return;
	float cost = autokol_mpCost(target - my_mp());
	if(autokol_mpPick != $item[none] && cost <= my_meat())
	{
		item it = autokol_mpPick;
		int short = autokol_mpUses - item_amount(it);
		autokol_buyRestorer(short, it);
		int have = min(autokol_mpUses, item_amount(it));
		if(have > 0) cli_execute("try; use " + have + " " + it);
	}
	if(my_mp() < target) cli_execute("try; ash restore_mp(" + target + ")");
}

// The cheapest way to put back `need` HP: each heal skill we know (its MP at autokol_meatPerMpBought) and each heal item we can
// buy, used as often as it takes. Sets autokol_healPick (a skill or an item, by name), autokol_healIsSkill and
// autokol_healUses; returns its Meat, or -1 when there is no way.
string autokol_healPick = "";
boolean autokol_healIsSkill = false;
int autokol_healUses = 0;
float autokol_healCost(int need)
{
	autokol_loadRestorers();
	autokol_healPick = "";
	if(need <= 0) return 0;
	float mpPrice = autokol_meatPerMpBought();
	float best = -1;
	foreach i, r in autokol_restorers
	{
		float hp = autokol_restorerGives(r, true);
		if(hp <= 0) continue;
		int uses = ceil(need / hp);
		float cost = -1;
		if(r.type == "skill")
		{
			skill sk = r.name.to_skill();
			if(sk == $skill[none] || !have_skill(sk) || mp_cost(sk) <= 0 || mp_cost(sk) > my_maxmp() || mpPrice <= 0) continue;
			if(sk.dailylimit >= 0 && sk.dailylimit - sk.timescast < uses) continue;
			cost = uses * mp_cost(sk) * mpPrice;
		}
		else
		{
			item it = r.name.to_item();
			int price = it == $item[none] ? 0 : autokol_restorerPrice(it);
			if(price <= 0) continue;
			cost = uses * price.to_float();
		}
		if(best < 0 || cost < best)
		{
			best = cost;
			autokol_healPick = r.name;
			autokol_healIsSkill = r.type == "skill";
			autokol_healUses = uses;
		}
	}
	return best;
}

// Heals to full the cheapest way (autokol_healCost). False when it couldn't (no way, short of Meat or MP, a failed use),
// so the caller falls back to KoLmafia's restore_hp.
boolean autokol_healCheapest()
{
	for(int tries = 0; tries < 3 && my_hp() < my_maxhp(); tries++)
	{
		float cost = autokol_healCost(my_maxhp() - my_hp());
		if(autokol_healPick == "" || cost > my_meat()) return false;
		int hpBefore = my_hp();
		if(autokol_healIsSkill)
		{
			skill sk = autokol_healPick.to_skill();
			int mpNeeded = min(my_maxmp(), autokol_healUses * mp_cost(sk));
			if(my_mp() < mpNeeded) autokol_mpCheapest(mpNeeded);
			int casts = min(autokol_healUses, my_mp() / max(1, mp_cost(sk)));
			if(casts <= 0) return false;
			cli_execute("try; cast " + casts + " " + sk);
		}
		else
		{
			item it = autokol_healPick.to_item();
			int short = autokol_healUses - item_amount(it);
			autokol_buyRestorer(short, it);
			int have = min(autokol_healUses, item_amount(it));
			if(have <= 0) return false;
			cli_execute("try; use " + have + " " + it);
		}
		if(my_hp() <= hpBefore) return false;
	}
	return my_hp() >= my_maxhp();
}

// ---------------------------------------------------------------- recovery
// Restores HP to full when it's under hpShare of maximum, and MP to mpTarget (at most maximum) when it's under mpBelow;
// cureBeatenUp removes Beaten Up first. Every restore runs inside "try": a failed one (KoLmafia's "Autorecovery failed",
// e.g. short of MP for Tongue of the Walrus) otherwise leaves an error that makes later calls return false, so on
// 2026-12-16 autogrim stopped at 1007/1007 HP saying it couldn't recover. Each script keeps its own thresholds and its
// own test of whether it may fight (plan step 20: moved as they were).
void autokol_recover(float hpShare, int mpBelow, int mpTarget, boolean cureBeatenUp)
{
	if(cureBeatenUp && have_effect($effect[Beaten Up]) > 0)
	{
		cli_execute("try; uneffect Beaten Up");
	}
	if(my_hp() < my_maxhp() * hpShare && !autokol_healCheapest())		// the cheapest heal in Meat first
	{
		cli_execute("try; ash restore_hp(" + my_maxhp() + ")");
	}
	if(my_mp() < mpBelow)
	{
		autokol_mpCheapest(min(my_maxmp(), mpTarget));
	}
}

// ---------------------------------------------------------------- danger
// Modifier changes the gear value model tries (autokol_gearStatement, autokol_tasks.ash, works out each maximizer weight
// as what a few more points add to a turn's value); empty otherwise, so these read the gear and stats as they are.
float[string] autokol_modDelta;
float autokol_mod(string name)
{
	return numeric_modifier(name) + autokol_modDelta[name];
}

// How much of the wiki's Damage Absorption we count (wiki_cache Damage_Absorption: sqrt(DA x 10) - 10 percent off a hit,
// capped at 90%), as measured from the session logs, not guessed (user, 2026-12-22: "Use the data collected from runs to
// improve the model based on measurements"). fight_check.py sets every hit from a physical, non-boss monster against the
// wiki's formula at the armour and effects on at the time: over 3,991 hits (both accounts, 2026-11-21 to 12-22) the
// absorption seen was 1.03 of the wiki's, 0.97 at 800 DA and over. So the wiki's figure stands. A quarter was tried that
// day on a guess, after grimwiz's pearl-zone hits of 90-155 were set against a model reading of 32-57: but that reading
// was taken in a later outfit (930 DA), not the ones those fights were fought in. KoLmafia's expected_damage takes the
// wiki's share off; autokol_monsterDamage restates it at this factor, and every use of a monster's hit goes through it,
// so a new measurement only changes this number.
float AUTOKOL_DA_EFFECT = 1.0;

float autokol_wikiAbsorb(float da)
{
	return min(0.9, max(0.0, (square_root(max(0.0, da) * 10) - 10) / 100));
}

// the share of a hit our Damage Absorption takes, with autokol_modDelta's change
float autokol_absorbShare()
{
	return AUTOKOL_DA_EFFECT * autokol_wikiAbsorb(autokol_mod("Damage Absorption"));
}

// Underwater, our Moxie counts for less against a monster's hit, by the zone's pressure: measured, not from the wiki,
// which gives pressure no part in damage. On 2026-12-28 autogrim took 19 clean hits (physical attacks, each with the
// Damage Absorption, Damage Reduction, Moxie and ML KoLmafia counted just before, fight_check.py's AUTOKOL_FIGHT
// section) in six zones from The Briny Deeps (pressure 25%) to The Caliginous Abyss (200%). Against the wiki's formula
// they ran from 1.0 times its biggest hit in the Briny Deeps to 1.4-1.8 times from 75% down. Taking 1.2 Moxie off for
// each point of pressure (never under 0) puts the formula within 6% of them (12 of the 19 inside its roll); one factor
// for the whole sea, 1.6 from that morning's first three hits, was 16% out (5 of 19) and worst where Moxie is near the
// monster's attack, since no factor makes Moxie worth less (user, 2026-12-28: "the factor is causing a problem, it was
// temporary to be replaced when more turns were done ... modify the model to include the missing factor"). The same
// hits fit about as well as Moxie lost by a share, or as attack gained; this form is the simplest that also fits the
// 200% zones, where the hits stop growing once Moxie has nothing left to give. The pressure is the zone's own (Better
// Diver did not lower the hits in An Octopus's Garden or Madness Reef). The chance a monster lands is left alone: no
// fight has measured it. fight_check.py prints the fit, so more hits only change this number.
float AUTOKOL_PRESSURE_MOXIE = 1.2;
int[monster] autokol_pressure;	// the pressure of the deepest zone each monster is found in (KoLmafia's zone penalty)
boolean autokol_pressureRead = false;
float autokol_moxieLost(monster m)
{
	if(!autokol_pressureRead)
	{
		autokol_pressureRead = true;
		foreach l in $locations[]
		{
			int p = to_int(0 - numeric_modifier("Loc:" + l, "Item Drop Penalty"));
			if(p <= 0) continue;
			foreach i, mm in get_monsters(l) autokol_pressure[mm] = max(autokol_pressure[mm], p);
		}
	}
	return (autokol_pressure contains m) ? AUTOKOL_PRESSURE_MOXIE * autokol_pressure[m] : 0.0;
}

// the Moxie that counts against m's hit, of mox
float autokol_guardMoxie(monster m, float mox)
{
	return max(0.0, mox - autokol_moxieLost(m));
}

// KoLmafia's expected hit (expected_damage, on the gear on now) with Damage Absorption at AUTOKOL_DA_EFFECT and the
// Moxie pressure takes away (autokol_moxieLost): the formula's attack-over-Moxie part grows by what Moxie no longer covers
float autokol_monsterDamage(monster m)
{
	float e = expected_damage(m);
	if(e <= 0) return e;
	float pre = e / (1 - autokol_wikiAbsorb(numeric_modifier("Damage Absorption")));
	float atk = monster_attack(m);
	float mox = my_buffedstat($stat[Moxie]);
	float more = max(0.0, atk - autokol_guardMoxie(m, mox)) - max(0.0, atk - mox);
	if(more > 0)
	{
		float base = max(0.0, atk - mox) + 0.25 * atk - numeric_modifier("Damage Reduction");
		pre = base > 1 ? pre * (base + more) / base : pre + more;	// by share, so an elemental hit keeps its resistance
	}
	return pre * (1 - autokol_absorbShare());
}

// One line before a fight, for the offline check of the hit model against what the fight then does (fight_check.py): our
// side of the wiki's monster damage formula as KoLmafia counts it now. autoscend prints its own per-turn lines, which is
// why the check of 2026-12-22 (the wiki's absorption seen at 1.03) covered land fights only; autosea printed nothing, so
// the sea was never measured, and on 2026-12-28 all 20 of autogrim's sea hits were over the model's biggest hit (user:
// "i warned earlier that the wiki may have inaccuracies and to test the model against results ... maybe its a swim or
// depth thing").
void autokol_logFightState(string script, location loc)
{
	print("AUTOKOL_FIGHT " + script + " | " + loc + " | DA " + numeric_modifier("Damage Absorption") + " DR " + numeric_modifier("Damage Reduction")
		+ " Mox " + my_buffedstat($stat[Moxie]) + " Mus " + my_buffedstat($stat[Muscle]) + " ML " + numeric_modifier("Monster Level")
		+ " diver " + numeric_modifier("Better Diver") + " maxHP " + my_maxhp() + " HP " + my_hp());
}

// A monster's stats with autokol_modDelta's change in Monster Level: in KoL, ML adds to a monster's attack, defence and
// HP alike, so gear with +ML makes every fight harder (user, 2026-12-21: a red shirt's +20 ML "turns a one hit kill into a
// possible death"; the model read the monsters at the ML already worn, so the shirt's ML looked free).
int autokol_monAttack(monster m) { return monster_attack(m) + round(autokol_modDelta["Monster Level"]); }
int autokol_monDefense(monster m) { return monster_defense(m) + round(autokol_modDelta["Monster Level"]); }
float autokol_monHp(monster m) { return monster_hp(m) + autokol_modDelta["Monster Level"]; }

// Rounds to kill and the rounds a monster gets to hit us: one model for the gear value, the danger check and the
// recovery cost (user, 2026-12-21: "unify the model for rounds to kill"; the danger check's fixed 4 rounds kept autogrim
// out of the Coral Corral though one Saucegeyser kills there). Rounds to kill: HP over our damage a round (30, KoL's
// limit, with none). The monster's hits: its first move when it beats our initiative (jump_chance: 100% is a sure first
// move), then a round for each round we still need after our first. A one-hit kill with a sure first move takes no hit.
float autokol_killRounds(float hp, float dmg)
{
	return dmg <= 0 ? 30.0 : max(1.0, hp / dmg);
}
float autokol_jumpChance(monster m)
{
	return min(1.0, max(0.0, (jump_chance(m) + autokol_modDelta["Initiative"]) / 100.0));
}
// Monsters a zone's rule says to flee from, not fight (user, 2026-12-21: the Coral Corral's wild seahorse "is not to be
// fought, its to be fled from"; at 1,000,005 HP a fight with it runs to round 30 and is lost). Fleeing takes the round:
// it can hit once if it beats our initiative, and the turn brings in nothing.
boolean[monster] autokol_fleeMonsters = $monsters[wild seahorse];
// The wild seahorse is tamed, not fled, only when it's still to tame and we're ready: expert with the lasso (20 practice
// throws), a sea lasso and 3 sea cowbells in hand, as autosea's taming step needs (user, 2026-12-21: "you need items to
// do the hunt... it needs to be fled from if unready"). Taming is autosea's own filter (as_seahorseFilter).
boolean autokol_tamingSeahorse()
{
	return get_property("seahorseName") == "" && get_property("lassoTrainingCount").to_int() >= 20
		&& item_amount($item[sea lasso]) > 0 && item_amount($item[sea cowbell]) >= 3;
}
boolean autokol_flees(monster m)
{
	if(m == $monster[wild seahorse] && autokol_tamingSeahorse()) return false;
	return autokol_fleeMonsters contains m;
}
// The rounds of a taming it can hit us in: only before our first action. Each sea cowbell stuns it and the lasso ends the
// fight (wiki_cache Sea_cowbell; user, 2026-12-30: "i don't think it does damage when a lasso is thrown"; autogrim's
// taming of 2026-12-19 took one opening hit of 122 and nothing after). It was 4, which refused the Corral at 342 HP.
int AUTOKOL_TAME_ROUNDS = 1;

float autokol_hitExposure(monster m, float k)
{
	if(autokol_flees(m)) return 1 - autokol_jumpChance(m);
	return (1 - autokol_jumpChance(m)) + max(0.0, k - 1);
}

int autokol_stat(stat s)
{
	return my_buffedstat(s) + round(autokol_modDelta[s.to_string()]);
}

// KoL's hit roll (wiki_cache Hit_Chance): X = attack - defence, H = X + rand(-R, R) with R = 5 + one for every 20 of
// defence over 200, T = rand(-5, 5); it lands when H >= T. The share of (T, R) pairs where it does.
float autokol_rollHits(int x, int r)
{
	int wins = 0;
	int all = 0;
	for t from -5 to 5
	{
		for u from -r to r
		{
			all += 1;
			if(x + u >= t) wins += 1;
		}
	}
	return wins.to_float() / all;
}

// The chance this monster's attack lands on us: the same roll, its attack against our Moxie (our defence), the spread
// growing with Moxie over 200. Out-Moxied by 10 it lands 1 time in 121.
float autokol_monsterHitChance(monster mob)
{
	int mox = autokol_stat($stat[Moxie]);
	return autokol_rollHits(autokol_monAttack(mob) - mox, 5 + max(0, mox - 200) / 20);
}

// What a monster's attack takes a round on average: KoLmafia's estimate of a hit (expected_damage, with the gear and
// buffs on now) times the chance it lands against our Moxie (user, 2026-12-18: "the model is not taking mox adequately
// into account, any zone where the monsters just miss means that expecting max hits is pessimistic"; that day autogrim
// was refused the Coral Corral on a 297 hit, though it took about 1 hit in 5 rounds across the sea zones).
int autokol_expectedHit(monster mon)
{
	return round(autokol_monsterDamage(mon) * autokol_monsterHitChance(mon));
}

// ---------------------------------------------------------------- kill speed
// How fast we kill, so a fight's length isn't assumed (user, 2026-12-19: "what about spell damage, if we kill faster then
// more zones are safe"; that day autogrim's sea fights averaged 2.7-4.9 rounds against autosea's fixed 4). Spells only
// (KoL wiki, Calculating_Spell_Damage): per part, ceil((1 + Spell Damage Percent) * cap(base + floor(coefficient *
// buffed Mysticality) + Spell Damage + <element> Spell Damage)), then the monster's element (its own does 1, the two it
// is weak to double) and its resistance (the higher of its own and 0.4% a point of ML, capped at 50%). Weapon classes
// have no estimate yet and keep each script's fixed rounds.
record autokol_spell
{
	skill sk;
	float low;		// its base range (KoL wiki, wiki_cache); a reliable kill counts on the low end, an estimate on the middle
	float high;
	float coef;		// times buffed Mysticality, rounded down
	int cap;		// per part, 0 for none
	string parts;	// its elements, one per part ("cold,hot" for Saucestorm's two); "best" picks the better of hot and cold
	int hits;		// times the whole of it lands a cast (Ravioli Shurikens, Shrap: 3)
};

// The one spell table every script uses (user, 2026-12-21: "this should be shared code, for the third attempt unify
// it"): autokol_tasks.ash's fight model and autosea's Colosseum list had their own until then. Ranges from the wiki
// pages in wiki_cache; Salsaball, Spaghetti Spear, Ravioli Shurikens and Candyblast have only the middle the old model
// used, Saucecicle Wave of Sauce's range. Fearful Fettucini shares the Pastalord's row; Shrap is three Saucegeysers of
// physical damage and uses a warbear whosit a cast; Stuffed Mortar Shell lands a round late.
autokol_spell[int] autokol_spells()
{
	autokol_spell[int] list;
	list[count(list)] = new autokol_spell($skill[Saucestorm], 20, 24, 0.2, 50, "cold,hot", 1);
	list[count(list)] = new autokol_spell($skill[Saucegeyser], 60, 70, 0.4, 0, "best", 1);
	list[count(list)] = new autokol_spell($skill[Saucecicle], 45, 50, 0.3, 150, "cold", 1);
	list[count(list)] = new autokol_spell($skill[Wave of Sauce], 45, 50, 0.3, 100, "hot", 1);
	list[count(list)] = new autokol_spell($skill[Stream of Sauce], 9, 11, 0.2, 24, "hot", 1);
	list[count(list)] = new autokol_spell($skill[Salsaball], 2.5, 2.5, 0, 8, "hot", 1);
	list[count(list)] = new autokol_spell($skill[Weapon of the Pastalord], 32, 64, 0.5, 0, "physical", 1);
	list[count(list)] = new autokol_spell($skill[Fearful Fettucini], 32, 64, 0.5, 0, "spooky", 1);
	list[count(list)] = new autokol_spell($skill[Cannelloni Cannon], 16, 32, 0.25, 50, "physical", 1);
	list[count(list)] = new autokol_spell($skill[Stringozzi Serpent], 16, 32, 0.25, 75, "physical", 1);
	list[count(list)] = new autokol_spell($skill[Stuffed Mortar Shell], 32, 64, 0.5, 0, "physical", 1);
	list[count(list)] = new autokol_spell($skill[Candyblast], 12, 12, 0.25, 50, "physical", 1);
	list[count(list)] = new autokol_spell($skill[Spaghetti Spear], 2.5, 2.5, 0, 8, "physical", 1);
	list[count(list)] = new autokol_spell($skill[Ravioli Shurikens], 3, 3, 0, 10, "physical", 3);
	list[count(list)] = new autokol_spell($skill[Shrap], 60, 70, 0.4, 0, "physical", 3);
	return list;
}

// a skill's row of the table; sk is none for a skill that isn't in it
autokol_spell autokol_spellOf(skill sk)
{
	foreach i, sp in autokol_spells()
	{
		if(sp.sk == sk) return sp;
	}
	return new autokol_spell($skill[none], 0, 0, 0, 0, "", 0);
}

// Elements each element does double damage to (KoL wiki, Elements).
boolean autokol_elementBeats(element attack, element target)
{
	switch(attack)
	{
		case $element[hot]: return target == $element[spooky] || target == $element[cold];
		case $element[spooky]: return target == $element[cold] || target == $element[sleaze];
		case $element[cold]: return target == $element[sleaze] || target == $element[stench];
		case $element[sleaze]: return target == $element[stench] || target == $element[hot];
		case $element[stench]: return target == $element[hot] || target == $element[spooky];
	}
	return false;
}

// Physical damage does nothing to it: KoLmafia's resistance, or a ghost (autodread: "ghosts can't be hurt physically";
// every lost Dread fight was a melee macro).
boolean autokol_physicalImmune(monster mon)
{
	return mon.physical_resistance >= 100 || mon.to_string().to_lower_case().contains_text("ghost");
}

// one part of a spell at a base roll, of an element ("physical" for none), against a monster; 0 when it can't hurt it
float autokol_spellPart(autokol_spell sp, float base, string el, monster mon)
{
	float raw = base + floor(sp.coef * autokol_stat($stat[Mysticality])) + autokol_mod("Spell Damage");
	element e = el == "physical" ? $element[none] : el.to_element();
	if(e != $element[none]) raw += autokol_mod(e.to_string() + " Spell Damage");
	if(sp.cap > 0) raw = min(raw, sp.cap.to_float());
	float dmg = ceil(raw * max(0.0, 1 + autokol_mod("Spell Damage Percent") / 100));
	float mlRes = min(50.0, max(0.0, 0.4 * autokol_mod("Monster Level")));
	if(e == $element[none])
	{
		if(autokol_physicalImmune(mon)) return 0;
		return max(1.0, dmg * (1 - max(mlRes, mon.physical_resistance) / 100));
	}
	if(monster_element(mon) == e) return 1;
	if(autokol_elementBeats(e, monster_element(mon))) dmg *= 2;
	return max(1.0, dmg * (1 - max(mlRes, mon.elemental_resistance) / 100));
}

float autokol_spellRoll(autokol_spell sp, float base, monster mon)
{
	float total = 0;
	if(sp.parts == "best")
	{
		total = max(autokol_spellPart(sp, base, "hot", mon), autokol_spellPart(sp, base, "cold", mon));
	}
	else
	{
		foreach i, el in split_string(sp.parts, ",")
		{
			total += autokol_spellPart(sp, base, el, mon);
		}
	}
	return total * max(1, sp.hits);
}

// a cast's damage on the middle roll (an estimate) and on the lowest (a reliable kill)
float autokol_spellDamage(autokol_spell sp, monster mon)
{
	return autokol_spellRoll(sp, (sp.low + sp.high) / 2, mon);
}

float autokol_spellDamageLow(autokol_spell sp, monster mon)
{
	return autokol_spellRoll(sp, sp.low, mon);
}

// a skill's damage a cast on the middle roll, 0 for a skill that isn't in the table
float autokol_skillDamage(skill sk, monster mon)
{
	autokol_spell sp = autokol_spellOf(sk);
	return sp.sk == $skill[none] ? 0 : autokol_spellDamage(sp, mon);
}

// Whether a monster's hits can cost us HP: the fight model's test (autokol_hitsCostNothing's, autokol_tasks.ash).
boolean autokol_canHitUs(monster mon)
{
	return autokol_monsterDamage(mon) > 0 && autokol_monsterHitChance(mon) >= 0.01;
}

// The damage spell to cast at a monster with hpLeft HP (user, 2026-12-21: "if the monster can hit us, do max damage
// capped at a reliable kill. if we cant be hit then be mana efficient"). On autogrim's lost fight that day SimpleSmack
// cast Saucestorm (121 a round) five times at a 700 HP Mer-kin diver while it took 799 HP; the belle before it died to
// one Saucegeyser. hitter: the cheapest spell whose lowest roll kills it this round, else the one that does the most a
// round. Not: the most damage per MP. Among spells we know that can hurt it and that we can cast: on the MP we have in a
// fight, on our max MP when planning. Not Stuffed Mortar Shell (lands a round late) or Shrap (a whosit a cast). sk is
// none when there's no such spell.
// hpLeft at 0 or less with the monster still standing: KoLmafia's HP figure (its starting guess less our damage) has run
// out, so nothing says what kills it, and the cheapest spell is no longer the right one. Then: the most damage for what the
// round costs, its MP and the HP the monster's hits take (user, 2026-12-23: "switching down to the most efficient spell
// rather than the cheapest"). That day a hot bugbear with about 145 HP left past the figure took a 1-damage Salsaball a
// round until round 30, and the fight was lost.
float autokol_roundHpCost(monster mon)
{
	int batch = max(1, my_maxhp() / 2);
	return autokol_expectedHit(mon) * max(0.0, autokol_healCost(batch)) / batch;
}

autokol_spell autokol_pickSpellWith(monster mon, float hpLeft, int mpHave, boolean hitter)
{
	boolean ranOut = hpLeft <= 0;
	float mpPrice = ranOut ? max(1.0, autokol_meatPerMpBought()) : 0.0;
	float hits = ranOut ? autokol_roundHpCost(mon) : 0.0;
	autokol_spell best = autokol_spellOf($skill[none]);
	autokol_spell kill = best;
	float bestScore = 0;
	foreach i, sp in autokol_spells()
	{
		if(!have_skill(sp.sk) || $skills[Stuffed Mortar Shell, Shrap] contains sp.sk) continue;
		int mp = mp_cost(sp.sk);
		if(mpHave < mp) continue;
		float dmg = autokol_spellDamage(sp, mon);
		if(dmg <= 0) continue;
		if(hitter && !ranOut && autokol_spellDamageLow(sp, mon) >= hpLeft && (kill.sk == $skill[none] || mp < mp_cost(kill.sk)))
		{
			kill = sp;
		}
		float score = ranOut ? dmg / (max(1, mp) * mpPrice + hits) : (hitter ? dmg : dmg / max(1, mp));
		if(score > bestScore)
		{
			bestScore = score;
			best = sp;
		}
	}
	return kill.sk != $skill[none] ? kill : best;
}

autokol_spell autokol_pickSpellAs(monster mon, float hpLeft, boolean inFight, boolean hitter)
{
	return autokol_pickSpellWith(mon, hpLeft, inFight ? my_mp() : my_maxmp(), hitter);
}

autokol_spell autokol_pickSpell(monster mon, float hpLeft, boolean inFight)
{
	return autokol_pickSpellAs(mon, hpLeft, inFight, autokol_canHitUs(mon));
}

// the spell that does the most a round to this monster (a fight where every round costs HP)
skill autokol_strongestSpell(monster mon, boolean inFight)
{
	return autokol_pickSpellAs(mon, 999999, inFight, true).sk;
}

// The attack the gear was chosen for (autokol_wearFor, autokol_tasks.ash): "spell", or "weapon" when weapon gear scored
// higher.
string autokol_attackMode = "spell";
// the weapon model's damage a round for a monster, and the fight model's action for a round (autokol_tasks.ash sets them;
// called by name, as this file can't import it)
string autokol_weaponDamageFn = "";
string autokol_fightActionFn = "";

// The one combat filter for fights with no plan of their own, in every script (user, 2026-12-22: "remove the duplicated
// combat script, we strategically want generic shared functions. of the shared script is not optimal then fix it there,
// once"): each round the action the fight model picks (autokol_fightAction, autokol_tasks.ash), spell or weapon, so the
// fight is the one the gear was valued on. Until then weapon gear, or no spell to cast, handed the fight to the account's
// own combat settings: grimwiz's used Lunge Smack at 60-157 a hit in gear valued on Lunging Thrust-Smack, and its fights
// ran 9-20 rounds. Only a script without the fight model loaded still falls back to a spell or those settings.
string autokol_spellFilter(int round, monster enemy, string text)
{
	// the zone's rule (autokol_fleeMonsters); a seahorse being tamed has autosea's own filter, so this one always runs
	if(autokol_flees(enemy) || enemy == $monster[wild seahorse]) return "runaway";
	if(autokol_fightActionFn != "") return call string autokol_fightActionFn(round, enemy);
	autokol_spell sp = autokol_pickSpell(enemy, monster_hp(), true);
	return sp.sk == $skill[none] ? "" : "skill " + sp.sk;
}

// Our damage a round against a monster. Scripts whose fights use autokol_spellFilter set autokol_spellFilterOn, and
// then it's the spell the filter picks (at the monster's full HP); otherwise the most damage per MP among the spells
// we have, as a combat script that weighs cost picks (autogrim's SimpleSmack cast Saucestorm 500 times to Saucegeyser's
// 69). 0 when there's none. autokol_spellMp is that spell's MP.
boolean autokol_spellFilterOn = false;
int autokol_spellMp = 0;
float autokol_damagePerRound(monster mon)
{
	if(autokol_attackMode == "weapon")
	{
		autokol_spellMp = 0;
		// the weapon model (autokol_tasks.ash, which names its function here); none loaded: each script's fixed rounds
		if(autokol_weaponDamageFn == "") return 0;
		return call float autokol_weaponDamageFn(mon);
	}
	autokol_spell sp = autokol_spellFilterOn ? autokol_pickSpell(mon, monster_hp(mon), false)
		: autokol_pickSpellAs(mon, monster_hp(mon), false, false);
	autokol_spellMp = sp.sk == $skill[none] ? 0 : mp_cost(sp.sk);
	return sp.sk == $skill[none] ? 0 : autokol_spellDamage(sp, mon);
}

// The rounds our damage needs to kill a monster that has hpLeft HP, from now, on the MP we have: each round the spell
// autokol_spellFilter would pick (autokol_pickSpellWith), on its lowest roll, its MP coming off; with no spell left to
// cast, the weapon model (autokol_weaponDamageFn); 30 when nothing hurts it. For a safety net that must not run short
// (user, 2026-12-22: autosea's weapon practice "needs to happen with some safety net, waiting until the fight is almost
// lost is too late": a diving belle's damage phase took 6 rounds as MP ran down from Saucegeyser to Salsaball).
int autokol_finishRounds(monster mon, float hpLeft)
{
	int mp = my_mp();
	boolean hitter = autokol_canHitUs(mon);
	int r = 0;
	while(hpLeft > 0 && r < 30)
	{
		autokol_spell sp = autokol_pickSpellWith(mon, hpLeft, mp, hitter);
		float dmg = sp.sk == $skill[none] ? 0 : autokol_spellDamageLow(sp, mon);
		if(dmg <= 0)
		{
			float w = autokol_weaponDamageFn == "" ? 0 : call float autokol_weaponDamageFn(mon);
			if(w <= 0) return 30;
			return min(30, r + ceil(hpLeft / w));
		}
		mp -= mp_cost(sp.sk);
		hpLeft -= dmg;
		r += 1;
	}
	return r;
}

// The rounds a monster gets to hit us (autokol_hitExposure on our damage a round now), never more than cap (the script's
// fixed rounds, so this can only lower the risk counted); cap when there's no damage estimate. Stuns aren't counted
// (user, 2026-12-18).
float autokol_monsterRounds(monster mon, int cap)
{
	if(autokol_flees(mon)) return autokol_hitExposure(mon, 1);
	if(mon == $monster[wild seahorse]) return autokol_hitExposure(mon, AUTOKOL_TAME_ROUNDS);	// tamed (autokol_tamingSeahorse)
	float dmg = autokol_damagePerRound(mon);
	if(dmg <= 0) return cap;
	return min(cap.to_float(), autokol_hitExposure(mon, autokol_killRounds(monster_hp(mon), dmg)));
}

// Fights the plan accepts losing, left out of a zone's decisions: the danger check (autokol_tooDangerous), the potions
// dialled for the zone (autokol_zoneMonsters) and the gear chosen for it (autokol_gearMonsters). The school of many and
// Peanut in the Caliginous Abyss (user, 2026-12-28: "it takes a decision to say ok, let's die a few times to avoid days
// of progression"; "exclude the school of many from the zone decision"; of Peanut, "if we can just take the death then
// exclude him too"). Mom's progress comes from any fight won there: on 2026-12-17 autogrim reached her on 10 wins (eyes
// in the darkness, slithering things, one Peanut) while losing all 4 schools and 3 Peanuts. The danger check had held it
// out until 1,032 max HP, and it lost every school anyway: 20,000 HP is over 30 rounds of spells. A monster named as the
// one coming next is still judged.
boolean[monster] autokol_acceptedLosses = $monsters[school of many, Peanut];
boolean autokol_lossAccepted(monster m)
{
	return autokol_acceptedLosses contains m;
}

// What a turn in a zone costs in recovery, calculated from the fight model every time it's asked, never recorded (user,
// 2026-12-20: "calculate the cost of adventuring in a zone in recovery... that should be a factor of adventuring there";
// "dont remember zone cost, that is a trap locking zones early and never unlocking them"). For each monster that can
// appear, by its rate: the HP its hits take over the rounds it gets (autokol_expectedHit x autokol_monsterRounds) at the
// cheapest heal (autokol_healCost, per HP of a half-HP refill), and our kill spell's MP for the rounds we cast it at the
// cheapest MP (autokol_meatPerMpBought). On our stats, gear and buffs now, so it falls as we get stronger. A fight we
// can't time (no damage spell) gets `rounds`; one we can is capped at 30.
float autokol_zoneRecoveryCost(location loc, int rounds)
{
	float hp = 0;
	float mp = 0;
	float all = 0;
	foreach mon, rate in appearance_rates(loc)
	{
		if(rate <= 0) continue;
		all += rate;
		if(mon == $monster[none]) continue;		// a non-combat
		float r = autokol_monsterRounds(mon, autokol_damagePerRound(mon) > 0 ? 30 : rounds);
		hp += rate * autokol_expectedHit(mon) * r;
		if(autokol_flees(mon)) continue;	// fled: no spell cast
		mp += rate * autokol_spellMp * max(0, r - 1);
	}
	if(all <= 0) return 0;
	int batch = max(1, my_maxhp() / 2);
	float perHp = max(0.0, autokol_healCost(batch)) / batch;
	return (hp * perHp + mp * autokol_meatPerMpBought()) / all;
}

// The most damage a round among a zone's monsters (autokol_expectedHit); autokol_worstMonster is the one that does it.
// appearingOnly counts only monsters with a chance to appear now (appearance_rates), otherwise every monster KoLmafia
// lists for the zone (get_monsters); skipBosses leaves bosses out. Each script keeps its own rounds and HP share.
monster autokol_worstMonster;

// skipBosses only applies where the zone has other monsters: a boss alone in its zone (the Knob Goblin King in the Throne
// Room) is the zone, and skipping it left nothing to check (user, 2026-12-22: "skipping bosses was a useless complexity
// if the boss is alone in the zone"; autogrim died to the King in one hit on 2026-12-22).
boolean autokol_skipsBosses(monster[int] mons, boolean skipBosses)
{
	if(!skipBosses) return false;
	foreach i, m in mons
	{
		if(!m.boss) return true;
	}
	return false;
}

int autokol_worstHit(location loc, boolean appearingOnly, boolean skipBosses)
{
	int worst = 0;
	autokol_worstMonster = $monster[none];
	monster[int] mons;
	if(appearingOnly)
	{
		foreach mon, rate in appearance_rates(loc)
		{
			if(rate > 0 && mon != $monster[none]) mons[count(mons)] = mon;
		}
	}
	else
	{
		mons = get_monsters(loc);
	}
	skipBosses = autokol_skipsBosses(mons, skipBosses);
	foreach i, mon in mons
	{
		if(skipBosses && mon.boss) continue;
		int dmg = autokol_expectedHit(mon);
		if(dmg > worst)
		{
			worst = dmg;
			autokol_worstMonster = mon;
		}
	}
	return worst;
}

// The chance a monster kills us with its first move (user, 2026-12-21: "count a first round insta-kill chance", too
// tough over 10%): it moves first (1 - autokol_jumpChance), lands (autokol_monsterHitChance), and its hit reaches our
// max HP. The hit is the wiki's formula (wiki_cache Weapon_Damage.md): (its attack over our Moxie, at least 0, + 20 to 25%
// of its attack - Damage Reduction) x (1 - the Damage Absorption share: the wiki's, as measured, autokol_absorbShare),
// the roll triangular (the sum of two). Its middle is autokol_monsterDamage (KoLmafia's expected_damage read 12 for a creepy clown and 9
// for a lemon-in-the-box on autogrim's gear); elemental resistance isn't taken off. Averages can't see this cliff: on
// 2026-12-21 a creepy clown's 12 x 0.85 moves read as safe against autogrim's 11-13 max HP, and it died in 1 round, 5
// times in 20 turns.
float AUTOKOL_INSTAKILL_LIMIT = 0.10;

// P(U >= x) for U triangular on [a, b] with its mode in the middle
float autokol_triAbove(float x, float a, float b)
{
	if(x <= a) return 1.0;
	if(x >= b) return 0.0;
	float c = (a + b) / 2;
	if(x <= c) return 1.0 - (x - a) * (x - a) / ((b - a) * (c - a));
	return (b - x) * (b - x) / ((b - a) * (b - c));
}

float autokol_instaKillChance(monster m)
{
	float first = 1.0 - autokol_jumpChance(m);
	float lands = autokol_monsterHitChance(m);
	float atk = autokol_monAttack(m);
	if(first <= 0 || lands <= 0 || atk <= 0) return 0.0;
	float diff = max(0.0, atk - autokol_guardMoxie(m, autokol_stat($stat[Moxie])));
	float dr = numeric_modifier("Damage Reduction") + autokol_modDelta["Damage Reduction"];
	float absorb = autokol_absorbShare();		// Damage Absorption as measured (AUTOKOL_DA_EFFECT)
	float hp = my_maxhp() + autokol_modDelta["Maximum HP"];
	float u = (hp / (1 - absorb) - diff + dr) / atk;		// the share of its attack the roll needs to kill
	return first * lands * autokol_triAbove(u, 0.20, 0.25);
}

// The safety gates (user, 2026-12-22: "set either hp high enough to guarantee survival when hit or mox high enough to
// guarantee not being hit", "these are 'or' gates, and there is a third, sufficient initiative to guarantee to hit
// first"; they replace the off-stat gates, which a weapon's main stat slipped past). A monster is safe when any one holds:
// our Moxie means it never lands (autokol_monsterHitChance 0), our max HP is over its biggest hit (autokol_maxHitOn), or our
// initiative means we always act first (autokol_jumpChance 1) and that first round is sure to kill it (autokol_killsFirst).
// Its biggest hit on us, with the gear and buffs on now: the wiki's formula at the top of its roll (25% of its attack).
int autokol_maxHitOn(monster m)
{
	float atk = autokol_monAttack(m);
	if(atk <= 0) return 0;
	float diff = max(0.0, atk - autokol_guardMoxie(m, autokol_stat($stat[Moxie])));
	float dr = numeric_modifier("Damage Reduction") + autokol_modDelta["Damage Reduction"];
	float absorb = autokol_absorbShare();		// Damage Absorption as measured (AUTOKOL_DA_EFFECT)
	return max(0, ceil((diff + 0.25 * atk - dr) * (1 - absorb)));
}

// The Moxie at which it never lands: the hit roll (autokol_rollHits) with no winning pair.
int autokol_noHitMoxie(monster m)
{
	int atk = autokol_monAttack(m);
	int mox = max(0, atk + 11);
	while(autokol_rollHits(atk - mox, 5 + max(0, mox - 200) / 20) > 0) mox += 1;
	return mox;
}

// The initiative at which we always act first: KoLmafia's jump chance moves a point for each point of initiative.
int autokol_sureJumpInit(monster m)
{
	return ceil(numeric_modifier("Initiative") + 100 - jump_chance(m));		// autokol_modDelta's share cancels out
}

// Whether every monster that can appear in loc now passes one of the gates (bosses as autokol_skipsBosses: a lone boss
// counts). When one doesn't, autokol_unsafeMonster names the one wanting the most max HP, and the autokol_need* figures
// are the most of each gate across the monsters that failed: any one of them reached opens the zone. named is the monster
// known to come next ($monster[none] when it isn't): a boss named counts though the zone has others (approved 2026-12-23:
// Groar shares his peak with yetis, so he was skipped, and hit autogrim for 60 against 41 max HP).
monster autokol_unsafeMonster;
int autokol_needHp;
int autokol_needMox;
int autokol_needInit;

monster[int] autokol_zoneMonsters(location loc, monster named)
{
	monster[int] all;
	foreach m, rate in appearance_rates(loc)
	{
		if(rate > 0 && m != $monster[none] && m != named && !autokol_lossAccepted(m)) all[count(all)] = m;
	}
	boolean skip = autokol_skipsBosses(all, true);
	monster[int] mons;
	foreach i, m in all
	{
		if(!skip || !m.boss) mons[count(mons)] = m;
	}
	if(named != $monster[none]) mons[count(mons)] = named;
	return mons;
}

// the share of our skills a monster blocks, from KoLmafia's monster data ("Skill: 50" for the Bonerdagon); 0 for most
float autokol_blockChance(monster m)
{
	matcher b = create_matcher("Skill: (\\d+)", m.attributes);
	return b.find() ? min(0.95, b.group(1).to_int() / 100.0) : 0.0;
}

// Whether our first round is sure to kill it: a spell whose lowest roll does its HP, against a monster that can't block
// skills ("Skill: N" in KoLmafia's monster data). A weapon can miss or roll low, so it's never sure. Acting first only
// saves us when it does (approved 2026-12-23: autogrim beat the Bonerdagon to the first move that day, its Entangling
// Noodles didn't hold it, and it hit for 46 against 44 max HP).
boolean autokol_killsFirst(monster m)
{
	if(autokol_attackMode == "weapon" || autokol_blockChance(m) > 0) return false;
	float hp = autokol_monHp(m);
	autokol_spell sp = autokol_pickSpellWith(m, hp, my_maxmp(), true);
	return sp.sk != $skill[none] && autokol_spellDamageLow(sp, m) >= hp;
}

// autokol_needInit is 0 when no initiative would do: a monster that failed the gates isn't sure to die in our first round.
boolean autokol_zoneSurvivable(location loc, monster named)
{
	autokol_unsafeMonster = $monster[none];
	autokol_needHp = 0;
	autokol_needMox = 0;
	autokol_needInit = 0;
	int hp = my_maxhp() + round(autokol_modDelta["Maximum HP"]);
	int hpWorst = 0;
	boolean initHelps = true;
	foreach i, m in autokol_zoneMonsters(loc, named)
	{
		int hit = autokol_maxHitOn(m);
		if(autokol_monsterHitChance(m) <= 0 || hit < hp) continue;
		boolean kills = autokol_killsFirst(m);
		if(kills && autokol_jumpChance(m) >= 1.0) continue;
		initHelps = initHelps && kills;
		autokol_needHp = max(autokol_needHp, hit + 1);
		autokol_needMox = max(autokol_needMox, autokol_noHitMoxie(m));
		autokol_needInit = max(autokol_needInit, autokol_sureJumpInit(m));
		if(hit >= hpWorst)
		{
			hpWorst = hit;
			autokol_unsafeMonster = m;
		}
	}
	if(!initHelps) autokol_needInit = 0;
	return autokol_unsafeMonster == $monster[none];
}

// How dangerous a fight is, as a share of max HP: what the monster's hits take before we kill it (an average hit, by the
// chance it lands, for the rounds it gets), and never under its biggest hit's share when that hit could kill us (the
// safety gates). The dial for buffing (autokol_dangerDial, autokol_upgrade.ash). Every part reads autokol_modDelta, so a
// potion can be tried before it's used; the hit is the wiki's formula, as KoLmafia's own reads only what's on now.
float autokol_dangerOf(monster m)
{
	float hp = max(1.0, my_maxhp() + autokol_modDelta["Maximum HP"]);
	float atk = autokol_monAttack(m);
	float dr = numeric_modifier("Damage Reduction") + autokol_modDelta["Damage Reduction"];
	float hit = max(0.0, (max(0.0, atk - autokol_guardMoxie(m, autokol_stat($stat[Moxie]))) + 0.225 * atk - dr) * (1 - autokol_absorbShare()));
	float lands = autokol_monsterHitChance(m);
	float dmg = autokol_damagePerRound(m);
	if(dmg <= 0 && autokol_weaponDamageFn != "") dmg = call float autokol_weaponDamageFn(m);
	// a blocked skill wastes its round
	float rounds = dmg <= 0 ? 4.0 : autokol_hitExposure(m, min(30.0, autokol_killRounds(autokol_monHp(m), dmg) / (1 - autokol_blockChance(m))));
	float share = hit * lands * rounds / hp;
	int biggest = autokol_maxHitOn(m);
	if(lands > 0 && biggest >= hp && (autokol_jumpChance(m) < 1.0 || !autokol_killsFirst(m))) share = max(share, biggest / hp);
	return share;
}

// the most dangerous monster of the zone's (autokol_zoneMonsters), in autokol_riskMonster
monster autokol_riskMonster;
float autokol_dangerShare(location loc, monster named)
{
	float worst = 0;
	autokol_riskMonster = $monster[none];
	foreach i, m in autokol_zoneMonsters(loc, named)
	{
		if(autokol_flees(m) || m == $monster[wild seahorse]) continue;		// not fought
		float d = autokol_dangerOf(m);
		if(d > worst)
		{
			worst = d;
			autokol_riskMonster = m;
		}
	}
	return worst;
}

// whether this much a round, for this many rounds, takes share of maximum HP or more
boolean autokol_hitsTooHard(int hit, float rounds, float share)
{
	return hit * rounds >= my_maxhp() * share;
}

// The danger check every script shares: too dangerous when the zone's worst monster (or mon, if given) does share of
// maximum HP or more in rounds rounds (autokol_worstHit, autokol_expectedHit). autokol_dangerMonster and autokol_dangerHit
// say which monster and how much a round, for the caller's own message.
monster autokol_dangerMonster;
int autokol_dangerHit;

float autokol_dangerRounds;	// the rounds the danger monster gets to hit us (autokol_monsterRounds)
float autokol_dangerInsta;	// the zone's chance (by how often each monster appears) of a first-move kill

// Each monster's hit counts for the rounds it gets before we kill it (autokol_monsterRounds), at most rounds.
boolean autokol_tooDangerous(location loc, monster mon, int rounds, float share, boolean appearingOnly, boolean skipBosses)
{
	monster[int] mons;
	if(mon != $monster[none])
	{
		mons[0] = mon;
	}
	else if(appearingOnly)
	{
		foreach m, rate in appearance_rates(loc)
		{
			if(rate > 0 && m != $monster[none] && !autokol_lossAccepted(m)) mons[count(mons)] = m;
		}
	}
	else
	{
		foreach i, m in get_monsters(loc) if(!autokol_lossAccepted(m)) mons[count(mons)] = m;
	}
	skipBosses = autokol_skipsBosses(mons, skipBosses);
	float worst = -1;
	autokol_dangerMonster = $monster[none];
	autokol_dangerHit = 0;
	autokol_dangerRounds = rounds;
	// a first-move kill over AUTOKOL_INSTAKILL_LIMIT: for one monster its own chance, for a zone weighted by how often each
	// appears (non-combats count as safe turns)
	autokol_dangerInsta = 0;
	monster killer = $monster[none];
	float killerChance = 0;
	if(mon != $monster[none])
	{
		autokol_dangerInsta = autokol_instaKillChance(mon);
		killer = mon;
	}
	else
	{
		float all = 0;
		foreach m, rate in appearance_rates(loc)
		{
			if(rate <= 0 || (skipBosses && m.boss) || autokol_lossAccepted(m)) continue;
			all += rate;
			if(m == $monster[none]) continue;
			float k = autokol_instaKillChance(m);
			autokol_dangerInsta += rate * k;
			if(k > killerChance) { killer = m; killerChance = k; }
		}
		autokol_dangerInsta = all > 0 ? autokol_dangerInsta / all : 0.0;
	}
	if(autokol_dangerInsta > AUTOKOL_INSTAKILL_LIMIT)
	{
		autokol_dangerMonster = killer;
		autokol_dangerHit = round(autokol_monsterDamage(killer));
		autokol_dangerRounds = 1 - autokol_jumpChance(killer);
		return true;
	}
	foreach i, m in mons
	{
		if(mon == $monster[none] && skipBosses && m.boss) continue;
		int hit = autokol_expectedHit(m);
		float r = autokol_monsterRounds(m, rounds);
		if(hit * r > worst)
		{
			worst = hit * r;
			autokol_dangerMonster = m;
			autokol_dangerHit = hit;
			autokol_dangerRounds = r;
		}
	}
	return autokol_hitsTooHard(autokol_dangerHit, autokol_dangerRounds, share);
}

// The same, saying why once per zone and script until autokol_dangerSaid is cleared (after getting stronger); advice
// says what opens it up.
boolean[string] autokol_dangerSaid;

boolean autokol_zoneSafe(string script, location loc, monster mon, int rounds, float share, boolean appearingOnly, boolean skipBosses, string advice)
{
	if(!autokol_tooDangerous(loc, mon, rounds, share, appearingOnly, skipBosses))
	{
		return true;
	}
	if(!(autokol_dangerSaid contains (script + "|" + loc)))
	{
		autokol_dangerSaid[script + "|" + loc] = true;
		monster m = autokol_dangerMonster;
		if(autokol_dangerInsta > AUTOKOL_INSTAKILL_LIMIT)
		{
			autokol_warn(script, "Skipping " + loc + ": a turn there kills us before we act " + round(100 * autokol_dangerInsta)
				+ "% of the time (over " + round(100 * AUTOKOL_INSTAKILL_LIMIT) + "%), mostly the " + m + " (hits of about "
				+ autokol_dangerHit + ", landing " + round(100 * autokol_monsterHitChance(m)) + "% against your Moxie, moving first "
				+ round(100 * autokol_dangerRounds) + "% of the time) against your " + my_maxhp() + " HP." + (advice == "" ? "" : " " + advice));
			return false;
		}
		autokol_warn(script, "Skipping " + loc + ": " + m + " does about " + autokol_dangerHit + " a round on average (hits of about "
			+ autokol_monsterDamage(m) + ", landing " + round(100 * autokol_monsterHitChance(m)) + "% of the time against your Moxie) for "
			+ to_string(autokol_dangerRounds, "%.1f") + " rounds, and you have " + my_maxhp() + " HP." + (advice == "" ? "" : " " + advice));
	}
	return false;
}

// ---------------------------------------------------------------- too drunk to adventure
// Past the drunk limit every adventure is "Gutterbound" and the turn is lost (autosea 378ae53: autogrim at 22/19 lost
// turn 2593 that way). Each script's turn loop stops on this (user, 2026-12-17: "add the drink limit fix").
boolean autokol_overdrunk(string script)
{
	if(my_inebriety() <= inebriety_limit())
	{
		return false;
	}
	autokol_warn(script, "Too drunk to adventure (drunkenness " + my_inebriety() + "/" + inebriety_limit()
		+ "): every turn would be lost. Stopping until rollover.");
	return true;
}

// ---------------------------------------------------------------- adventures left, the turn loop
// Enough left for another adventure: never overdrunk, and underwater without Fishy (fishyCost) an adventure costs 2.
boolean autokol_haveAdventures(int reserve, boolean fishyCost)
{
	if(my_inebriety() > inebriety_limit())
	{
		return false;
	}
	int cost = fishyCost && have_effect($effect[Fishy]) == 0 ? 2 : 1;
	return my_adventures() >= reserve + cost;
}

// The turn loop of the scripts that play a step at a time (autohobo, autodread, autoslime): stop past the drunk limit
// (every turn would be lost); out of adventures, eat and drink (dietFn) rather than stop, and if that gives none, say so
// and run outFn (bedtime, or more detail); otherwise the step (stepFn, false to stop) until maxTurns are spent (-1: no
// limit), or three steps in a row spend no turn. Function names are called by name (call).
void autokol_turnLoop(string script, int maxTurns, int reserve, string stepFn, string dietFn, string outFn)
{
	int start = my_turncount();
	int stuck = 0;
	while(maxTurns < 0 || my_turncount() - start < maxTurns)
	{
		if(autokol_overdrunk(script))
		{
			break;
		}
		if(my_adventures() <= reserve && dietFn != "")
		{
			call void dietFn();
		}
		if(my_adventures() <= reserve)
		{
			autokol_info(script, "Out of adventures (reserve " + reserve + "), and nothing more worth eating or drinking.");
			if(outFn != "")
			{
				call void outFn();
			}
			break;
		}
		int before = my_turncount();
		if(!(call boolean stepFn()))
		{
			break;
		}
		stuck = my_turncount() == before ? stuck + 1 : 0;
		if(stuck >= 3)
		{
			autokol_warn(script, "Three steps in a row spent no turn. Stopping so it doesn't spin.");
			break;
		}
	}
	autokol_info(script, "Spent " + (my_turncount() - start) + " turns.");
}

// ---------------------------------------------------------------- Hagnk's out of Ronin
// Out of Ronin everything in Hagnk's is free to use: empty the items once per ascension (KoLmafia records it in
// lastEmptiedStorage) and take the Meat. No turn. autokol does it as Ronin ends; autosea on startup (2026-12-06: grimwiz
// freed the King with Hagnk's full and autosea stopped for want of a 2,100 Meat cheatsheet with 1,989 on hand).
void autokol_emptyStorage(string script)
{
	if(!can_interact())
	{
		return;		//Ronin or Hardcore: each pull counts
	}
	if(get_property("lastEmptiedStorage").to_int() != my_ascensions())
	{
		autokol_info(script, "Out of Ronin, so emptying Hagnk's.");
		cli_execute("pull all");
	}
	if(my_storage_meat() > 0)
	{
		autokol_info(script, "Out of Ronin, so taking " + my_storage_meat() + " Meat out of Hagnk's.");
		cli_execute("pull " + my_storage_meat() + " meat");
	}
}

// ---------------------------------------------------------------- what we hold, songs
// How many of an item the account holds outside the display case: inventory, worn, closet and Hagnk's. withDisplay
// counts the display case too, for "do we own one" (books, set pieces) rather than "can we use one".
int autokol_heldAnywhere(item it, boolean withDisplay)
{
	return item_amount(it) + equipped_amount(it) + closet_amount(it) + storage_amount(it) + (withDisplay ? display_amount(it) : 0);
}

int autokol_heldAnywhere(item it)
{
	return autokol_heldAnywhere(it, false);
}

// a food's, drink's or spleen item's average adventures ("3-5" is 4)
float autokol_avgAdventures(item it)
{
	matcher m = create_matcher("(\\d+)(?:-(\\d+))?", it.adventures);
	if(!m.find()) return 0;
	float low = m.group(1).to_float();
	float high = m.group(2) == "" ? low : m.group(2).to_float();
	return (low + high) / 2;
}

// Accordion Thief songs running, and how many can run at once (3, 4 with Four Songs, plus Additional Song)
int autokol_songs()
{
	int n = 0;
	foreach eff in my_effects()
	{
		if(eff.song) n += 1;
	}
	return n;
}

int autokol_songLimit()
{
	return (boolean_modifier("Four Songs") ? 4 : 3) + numeric_modifier("Additional Song").to_int();
}

// ---------------------------------------------------------------- The Ode to Booze from a buffbot
// Without the skill, ask a buffbot, as VeracityMeatFarm does: Buffy (free), then Testudinata (1 Meat), then Noblesse
// Oblige (15 Meat), up to 2 minutes each. Only out of Ronin and Hardcore (can_interact): until then KoL refuses buffs
// from other players. If none answers, no more asking today (_autokol_buffbotOdeFailed, shared by every script).
// Moved from autosea and autoslime, which had the same three bots (plan step 22).
record autokol_buffbot
{
	string name;
	string command;
};

autokol_buffbot[int] AUTOKOL_ODE_BOTS = {
	1 : new autokol_buffbot("Buffy", "send to buffy || The Ode to Booze"),
	2 : new autokol_buffbot("Testudinata", "csend 1 meat to Testudinata"),
	3 : new autokol_buffbot("Noblesse Oblige", "csend 15 meat to Noblesse Oblige")
};

boolean autokol_buffbotOdePossible()
{
	return !have_skill($skill[The Ode to Booze]) && can_interact() && !get_property("_autokol_buffbotOdeFailed").to_boolean();
}

// song slots full: shrug the song (other than Ode) with the fewest turns left, so Ode can land
void autokol_songRoomForOde(string script)
{
	if(have_effect($effect[Ode to Booze]) > 0 || autokol_songs() < autokol_songLimit())
	{
		return;
	}
	effect shortest = $effect[none];
	foreach eff in my_effects()
	{
		if(eff.song && eff != $effect[Ode to Booze] && (shortest == $effect[none] || have_effect(eff) < have_effect(shortest)))
		{
			shortest = eff;
		}
	}
	if(shortest != $effect[none])
	{
		autokol_info(script, "Shrugging " + shortest + " to make room for The Ode to Booze.");
		cli_execute("shrug " + shortest);
	}
}

// Asks the buffbots in turn until Ode covers turns; makeRoom shrugs a song first if the slots are full. True if Ode is
// running afterwards.
boolean autokol_buffbotOde(string script, int turns, boolean makeRoom)
{
	if(!autokol_buffbotOdePossible() || have_effect($effect[Ode to Booze]) >= turns)
	{
		return have_effect($effect[Ode to Booze]) > 0;
	}
	if(makeRoom)
	{
		autokol_songRoomForOde(script);
	}
	foreach i, bot in AUTOKOL_ODE_BOTS
	{
		if(have_effect($effect[Ode to Booze]) >= turns)
		{
			break;
		}
		if(!is_online(bot.name))
		{
			autokol_info(script, bot.name + " is not online.");
			continue;
		}
		int before = have_effect($effect[Ode to Booze]);
		autokol_info(script, "Asking " + bot.name + " for The Ode to Booze.");
		cli_execute(bot.command);
		for w from 1 to 12
		{
			waitq(10);
			refresh_status();
			if(have_effect($effect[Ode to Booze]) > before)
			{
				break;
			}
		}
		if(have_effect($effect[Ode to Booze]) <= before)
		{
			autokol_info(script, "No answer from " + bot.name + " in 2 minutes.");
		}
	}
	if(have_effect($effect[Ode to Booze]) == 0)
	{
		autokol_warn(script, "No buffbot gave The Ode to Booze; drinking without it for the rest of today.");
		set_property("_autokol_buffbotOdeFailed", "true");
	}
	return have_effect($effect[Ode to Booze]) > 0;
}

// The Ode to Booze for turns: your own skill (MP restored for it), else a buffbot when botOk. makeRoom shrugs the
// song with the fewest turns left when every slot is full; without it nothing is done then. Moved from autosea's diet
// (makeRoom) and autoslime's bile bladder (no makeRoom), plan step 22.
void autokol_ode(string script, int turns, boolean makeRoom, boolean botOk)
{
	if(!makeRoom && have_effect($effect[Ode to Booze]) == 0 && autokol_songs() >= autokol_songLimit())
	{
		return;
	}
	if(have_skill($skill[The Ode to Booze]))
	{
		if(makeRoom)
		{
			autokol_songRoomForOde(script);
		}
		//MP is often low straight after a fight; restoring it costs far less than the adventures Ode adds
		if(have_effect($effect[Ode to Booze]) < turns && my_mp() < mp_cost($skill[The Ode to Booze]))
		{
			autokol_mpCheapest(mp_cost($skill[The Ode to Booze]));
		}
		while(have_effect($effect[Ode to Booze]) < turns && my_mp() >= mp_cost($skill[The Ode to Booze]))
		{
			int odeBefore = have_effect($effect[Ode to Booze]);
			use_skill(1, $skill[The Ode to Booze]);
			if(have_effect($effect[Ode to Booze]) == odeBefore)
			{
				break;
			}
		}
	}
	else if(botOk)
	{
		autokol_buffbotOde(script, turns, makeRoom);
	}
}

// ---------------------------------------------------------------- after an adventure
// The checks autohobo, autodread and autoslime made after each adv1 (plan step 27): beaten up stops the run, and an
// adventure that spent no turn and that adv1 reported failed is a stop with KoLmafia's reason above it. detail is
// added to that message. autosea keeps its own: it counts quest progress as success and records Meat per turn.
boolean autokol_advAfter(string script, location loc, boolean ok, int turnsBefore, string detail)
{
	if(have_effect($effect[Beaten Up]) > 0)
	{
		autokol_warn(script, "Beaten up in " + loc + ". Stopping.");
		return false;
	}
	if(!ok && my_turncount() == turnsBefore)
	{
		autokol_warn(script, "The adventure at " + loc + " didn't happen" + detail + ". KoLmafia's reason is in the CLI just above.");
		return false;
	}
	return true;
}

// ---------------------------------------------------------------- getting items
// qty of it into inventory without buying: from the closet, then from Hagnk's and (useShop) your own mall store. Stock
// in your store is already yours: taking it back beats buying someone else's (a sea lasso is about 3,900 in the mall,
// and autosea's store held 67).
boolean autokol_fetch(string script, int qty, item it, boolean useShop)
{
	if(item_amount(it) < qty && closet_amount(it) > 0)
	{
		take_closet(min(qty - item_amount(it), closet_amount(it)), it);
	}
	if(item_amount(it) < qty && storage_amount(it) > 0 && can_interact())
	{
		take_storage(min(qty - item_amount(it), storage_amount(it)), it);
	}
	if(item_amount(it) < qty && can_interact() && useShop && shop_amount(it) > 0)
	{
		autokol_info(script, "Taking " + min(qty - item_amount(it), shop_amount(it)) + " " + it + " back from your store.");
		take_shop(min(qty - item_amount(it), shop_amount(it)), it);
	}
	return item_amount(it) >= qty;
}

// Fetch (autokol_fetch), then buy the rest from the mall or an NPC store (KoLmafia buys from the NPC first when it's
// cheaper) at no more than maxPrice each; capName names the setting in the warning. Moved from the diet's default
// getter; autohobo's sewer items and autodread's carriage drinks buy through it too (plan step 26).
// A purchase that failed (no listing at the price KoLmafia knew: autogrim tried an Unconscious Collective Dream Jar
// about 20 times on 2026-12-18, a mall search each turn) isn't tried again this session.
boolean[item] autokol_buyFailed;

boolean autokol_getUnder(string script, int qty, item it, int maxPrice, boolean useShop, string capName)
{
	if(autokol_fetch(script, qty, it, useShop))
	{
		return true;
	}
	if(!can_interact())
	{
		return false;
	}
	int missing = qty - item_amount(it);
	int price = mall_price(it);
	if(npc_price(it) > 0 && (price <= 0 || npc_price(it) < price))
	{
		price = npc_price(it);	//an NPC store is cheaper, and KoLmafia buys from it first
	}
	if(price <= 0 || price > maxPrice)
	{
		autokol_warn(script, "Need " + it + " but " + (price <= 0 ? "KoLmafia found no price for it." : "it costs about " + price
			+ ", over " + capName + " (" + maxPrice + ")."));
		return false;
	}
	if(autokol_buyFailed contains it)
	{
		return false;	//failed earlier this session: said then
	}
	autokol_info(script, "Buying " + missing + " " + it + " (about " + price + " each).");
	buy(missing, it, maxPrice);
	if(item_amount(it) < qty)
	{
		autokol_buyFailed[it] = true;
		autokol_warn(script, "Couldn't buy " + it + "; not trying again this session. KoLmafia's reason is in the CLI just above.");
	}
	return item_amount(it) >= qty;
}

// ---------------------------------------------------------------- stalling a fight
// A combat-reusable item that does about 1 damage, used each round to keep a monster alive: autokol's HP farm stalls for
// its pet's heal (autokol_stallCombat), autoslime for the slime's loogie to take a rusty item (sl_convertFilter). Each
// keeps its own stop rules. Moved from autokol_tasks.ash, plan step 24.
item autokol_stallItem()
{
	foreach it in $items[seal tooth, spices]
	{
		if(item_amount(it) > 0) return it;
	}
	return $item[none];
}

// A seal tooth from the Hermit, once a day if none is held: KoLmafia trades a worthless item for it, and buys the
// Hermit permit and the worthless item if it has to (a few hundred Meat at most).
item autokol_getStallItem()
{
	item it = autokol_stallItem();
	if(it != $item[none] || get_property("_autokol_stallItemTried").to_boolean() || my_meat() < 1000) return it;
	set_property("_autokol_stallItemTried", true);
	retrieve_item(1, $item[seal tooth]);
	return autokol_stallItem();
}

// ---------------------------------------------------------------- casting buff skills
// Moved from autosea (as_farmBuffs and its limits) and autoslime (sl_mlBuffs), plan step 22.

// a maximizer boost that's safe to run unattended: skills granted by an item make the maximizer equip that item first,
// and that gear swap would be undone at once
boolean autokol_boostCommandOk(string command)
{
	return command.index_of("equip") < 0 && command.index_of("unequip") < 0;
}

// skills that failed this run (e.g. item-granted ones already used today): don't keep retrying them
boolean[skill] autokol_failedSkills;

// run a boost command; remember the skill if it fails
void autokol_runBoost(string command, skill sk)
{
	if(!cli_execute(command) && sk != $skill[none])
	{
		autokol_failedSkills[sk] = true;
	}
}

boolean autokol_expressionActive()
{
	foreach eff in my_effects()
	{
		if(eff.to_skill().expression)
		{
			return true;
		}
	}
	return false;
}

// The limits the maximizer ignores: Accordion Thief songs (keepOdeSlot leaves one free for The Ode to Booze while it
// isn't running and you know it), one expression at a time, never rebind a pasta thrall, never a skill costing
// adventures, nor one used up today.
boolean autokol_skillFitsLimits(skill sk, boolean keepOdeSlot)
{
	if(autokol_failedSkills contains sk)
	{
		return false;
	}
	if(!sk.buff || adv_cost(sk) > 0)
	{
		return false;	//only real buffs, and never one that costs adventures (e.g. Hibernate)
	}
	if(sk.dailylimit > 0 && sk.timescast >= sk.dailylimit)
	{
		return false;	//already used up today
	}
	int keep = keepOdeSlot && have_skill($skill[The Ode to Booze]) && have_effect($effect[Ode to Booze]) == 0 ? 1 : 0;
	if(sk.song && autokol_songs() + keep >= autokol_songLimit())
	{
		return false;
	}
	if(sk.expression && autokol_expressionActive())
	{
		return false;
	}
	return sk.to_string().index_of("Bind ") != 0;
}

boolean autokol_skillFitsLimits(skill sk)
{
	return autokol_skillFitsLimits(sk, false);
}

// Cast your own buff skills (never consumables) that the maximizer suggests for expr, within the limits above. A cast
// needs MP for it plus mpSpare; restoreMp restores that much first, otherwise the skill is skipped. stopModifier, when
// given, stops casting once that modifier reaches stopAt (autoslime's ML cap).
void autokol_castBuffs(string script, string expr, int mpSpare, boolean restoreMp, boolean keepOdeSlot, string stopModifier,
	float stopAt)
{
	foreach i, entry in maximize(expr, 0, 0, true, false)
	{
		if(stopModifier != "" && numeric_modifier(stopModifier) >= stopAt)
		{
			return;
		}
		skill sk = entry.skill;
		if(entry.score <= 0 || sk == $skill[none] || !have_skill(sk) || entry.command == "")
		{
			continue;
		}
		if(entry.display.index_of("<font color=gray>") != -1)
		{
			continue;
		}
		if(entry.effect != $effect[none] && have_effect(entry.effect) > 0)
		{
			continue;
		}
		if(!autokol_skillFitsLimits(sk, keepOdeSlot) || !autokol_boostCommandOk(entry.command))
		{
			continue;
		}
		if(restoreMp && my_mp() < mp_cost(sk) + mpSpare)
		{
			autokol_mpCheapest(mp_cost(sk) + mpSpare);
		}
		if(my_mp() < mp_cost(sk) + mpSpare)
		{
			continue;
		}
		autokol_debug(script, "buff: " + entry.command);
		autokol_runBoost(entry.command, sk);
	}
}

// ---------------------------------------------------------------- clan areas, Coated in Slime
// The clan's dungeons and basement need a clan (moved from autokol_tasks.ash, plan step 23)
boolean autokol_clanAreaClosed(location loc)
{
	return ($strings[Clan Basement, Hobopolis, Dreadsylvania] contains loc.zone) && get_clan_id() <= 0;
}

// The Slime Tube's debuff hits at the start of every fight, anywhere, harder as it runs down. KoLmafia can't shrug it;
// a chamois from The Bucket by the tube wipes it off, free. The bucket is the clan's, so the last
// autoslime_bucketReserve (default 200) are left for others. The count the page shows is kept for the day in
// _autoslime_bucketLeft, and in autokol_bucketLeft after a wipe (-1 if the page didn't say). Moved from autoslime;
// autosea had its own wipe without the reserve (plan step 23, the clan's bucket rule).
int autokol_bucketLeft = -1;

boolean autokol_wipeSlime(string script)
{
	autokol_bucketLeft = -1;
	if(have_effect($effect[Coated in Slime]) == 0)
	{
		return true;
	}
	string known = get_property("_autoslime_bucketLeft");
	int reserve = autokol_setting("autoslime", "bucketReserve", "200").to_int();
	if(known != "" && known.to_int() <= reserve)
	{
		autokol_warn(script, "The bucket had only " + known + " chamois last time; leaving them for the clan (autoslime_bucketReserve = " + reserve + ").");
		return false;
	}
	int turnsBefore = my_turncount();
	string page = visit_url("clan_slimetube.php?action=chamois");
	matcher left = create_matcher("There (?:are|is) ([\\d,]+) chamoi", page);
	boolean counted = left.find();
	if(counted)
	{
		autokol_bucketLeft = left.group(1).to_int();
		set_property("_autoslime_bucketLeft", autokol_bucketLeft.to_string());
	}
	if(have_effect($effect[Coated in Slime]) > 0)
	{
		autokol_warn(script, "The chamois didn't wipe off the slime.");
		return false;
	}
	autokol_info(script, "Wiped off the slime with a chamois" + (counted ? " (" + left.group(1) + " left in the bucket)" : "")
		+ (my_turncount() > turnsBefore ? "; it took a turn." : "."));
	return true;
}

// ---------------------------------------------------------------- maximizing
// KoLmafia's maximizer leaves a worn piece on when its statement says "-equip" it: the term only stops it being chosen.
// It kept biting (user, 2026-12-21: "its a bug that keeps biting so should be a central fix"): VMF's outfit kept the
// hoverboard (2026-12-15), the sea salt scrubs stayed on through Yog-Urt (2026-12-21), and a spent hoverboard stayed on
// through autoscend's gear pick, came off after it, and autogrim fought turn 97 one accessory short and died
// (2026-12-21). So every maximize that dresses us goes through autokol_maximize, which first takes off what the
// statement's -equip terms name, and the maximizer fills those slots; autokol_pre_adv.ash does the same with
// autoscend's statement (auto_maximize_current) before autoscend's pre-adventure script dresses us.
void autokol_stripExcluded(string stmt)
{
	matcher m = create_matcher("(?i)(?:^|,)\\s*-equip\\s+([^,]*[^,\\s])", stmt);
	while(m.find())
	{
		item it = m.group(1).to_item();
		if(it == $item[none]) continue;
		foreach sl in $slots[hat, back, shirt, weapon, off-hand, pants, acc1, acc2, acc3, familiar]
		{
			if(equipped_item(sl) == it) equip(sl, $item[none]);
		}
	}
}

boolean autokol_maximize(string stmt, boolean sim)
{
	if(!sim) autokol_stripExcluded(stmt);
	return maximize(stmt, sim);
}

// ---------------------------------------------------------------- hoverboard

// The hoverboard explodes when worn for more than 50 adventures in a day (wiki: Hoverboard), leaving Blown-Up Feet for
// 100 adventures (Moxie -50, maximum HP -50, Initiative -100). Its warning (choice 1597) has only "Noted", which is never
// answered (user, 2026-12-16: "never answer noted, that led to a debuff before"). On 2026-12-12 grimwiz wore it from its
// run's first turn, got the warning at turn 62 and lost it at 64; on 2026-12-16 autosea wore it uncounted into the
// warning. So every script counts the adventures it's worn for in one property (_autokol_hoverboardTurns, "<last turn
// counted>:<count>", reset at rollover), and from the 40th it stays off for the day (user, 2026-12-12: "remove the
// handler, keep track of turns instead", "limit to 40 turns in case of miscount").
int AUTOKOL_HOVERBOARD_TURNS = 40;

int autokol_hoverboardWorn()
{
	string[int] f = split_string(get_property("_autokol_hoverboardTurns"), ":");
	return count(f) == 2 ? f[1].to_int() : 0;
}

boolean autokol_hoverboardSpent()
{
	return autokol_hoverboardWorn() >= AUTOKOL_HOVERBOARD_TURNS;
}

// the maximizer term that keeps it off once spent, "" before then
string autokol_hoverboardTerm()
{
	return autokol_hoverboardSpent() ? "-equip hoverboard" : "";
}

// Once spent: off, and into the closet until rollover (user, 2026-12-27: "fix the code so that it cannot blow up or be
// worn again today", "put it in the wardrobe"). The count and the "-equip" term only bind a script that dresses through
// these functions: on 2026-12-27 autoscend put the spent board back on for four fights in the Sorceress's tower (it
// dresses for those itself, autokol's pre-adventure script doesn't run) and nemesis.ash for seven more, and autogrim
// got the warning. No maximizer finds gear in the closet while autoSatisfyWithCloset is off (KoLmafia's
// InventoryManager.canUseCloset; autokol sets it off). What we closeted comes back out the next day
// (autokol_hoverboardCloseted). True if it was taken off, so the caller can fill the empty accessory slot.
boolean autokol_hoverboardOff()
{
	item board = $item[hoverboard];
	if(!autokol_hoverboardSpent())
	{
		if(get_property("autokol_hoverboardCloseted").to_boolean())
		{
			if(closet_amount(board) > 0) take_closet(closet_amount(board), board);
			if(closet_amount(board) == 0) set_property("autokol_hoverboardCloseted", false);
		}
		return false;
	}
	boolean off = false;
	foreach sl in $slots[acc1, acc2, acc3]
	{
		if(equipped_item(sl) == board)
		{
			equip(sl, $item[none]);
			off = true;
		}
	}
	if(item_amount(board) > 0)
	{
		put_closet(item_amount(board), board);
		if(item_amount(board) == 0)
		{
			set_property("autokol_hoverboardCloseted", true);
			print("The hoverboard has done its day (" + autokol_hoverboardWorn() + " adventures counted): it is in the closet until rollover.", "blue");
		}
		else print("The hoverboard has done its day but would not go into the closet: it is still in inventory.", "red");
	}
	if(get_property("autoSatisfyWithCloset").to_boolean())
	{
		print("autoSatisfyWithCloset is on: the closet does not keep the spent hoverboard from being worn.", "red");
	}
	return off;
}

// Before each turn of a script's loop (autokol_betweenTurns), for the adventures no pre-adventure count saw. Turns that
// went by since the last look here, less those counted in between, were worn uncounted if the board is on now: all of
// them are counted. The warning itself (KoL's own count) spends the day whatever ours says. Then the lock.
int autokol_hoverboardSeenTurn = -1;	// this session's last look: the turn, and the count then
int autokol_hoverboardSeenCount;

void autokol_hoverboardCheck()
{
	item board = $item[hoverboard];
	if(item_amount(board) + equipped_amount(board) + closet_amount(board) == 0) return;
	int counted = autokol_hoverboardWorn();
	int was = counted;
	int now = my_turncount();
	if(get_property("lastEncounter") == "Hoverboard Warning") counted = max(counted, AUTOKOL_HOVERBOARD_TURNS);
	if(equipped_amount(board) > 0 && autokol_hoverboardSeenTurn >= 0)
	{
		int missed = (now - autokol_hoverboardSeenTurn) - (was - autokol_hoverboardSeenCount);
		if(missed > 0)
		{
			counted += missed;
			print("The hoverboard was worn for " + missed + " adventure(s) nothing counted: " + counted + " today.", "blue");
		}
	}
	if(counted != was) set_property("_autokol_hoverboardTurns", (now - 1) + ":" + counted);
	autokol_hoverboardSeenTurn = now;
	autokol_hoverboardSeenCount = counted;
	autokol_hoverboardOff();
}

// For a script that dresses with autokol_maximize (autokol_wearFor does): adds the term that keeps the board off once
// spent; autokol_maximize takes it off, so the maximizer fills the slot.
string autokol_hoverboardGear(string spec)
{
	string t = autokol_hoverboardTerm();
	return t == "" ? spec : (spec == "" ? t : spec + ", " + t);
}

// Call with the gear on, just before the adventure: counts it if the hoverboard is worn (once per turn number).
void autokol_hoverboardCount()
{
	if(equipped_amount($item[hoverboard]) == 0) return;
	string[int] f = split_string(get_property("_autokol_hoverboardTurns"), ":");
	int last = count(f) == 2 ? f[0].to_int() : -1;
	if(my_turncount() == last) return;
	int worn = autokol_hoverboardWorn() + 1;
	set_property("_autokol_hoverboardTurns", my_turncount() + ":" + worn);
	if(worn == AUTOKOL_HOVERBOARD_TURNS) print("The hoverboard's " + AUTOKOL_HOVERBOARD_TURNS + "th adventure today; it stays off after this one.", "blue");
}

// ---------------------------------------------------------------- the last server responses, for a diagnosis
// TEMPORARY (user, 2026-12-23: "add a temporary debug, rolling window of 5 responses, when our fallback fires save the
// debug for later analysis and possible pr"): on 2026-12-17 (autogrim) and 2026-12-23 (grimwiz) KoLmafia missed Grandma's
// rescue and nothing had kept the page. ASH can't read what adv1 received, so KoLmafia's own debug log runs for the
// adventure only, and its adventure, fight and choice pages, with KoLmafia's processing after each, go in the window.
//   autokol_captureStart(); try { ok = adv1(...); } finally { autokol_captureEnd(); }
//   autokol_saveResponses("tag", "why")	where a fallback fires: data/autokol_responses_<tag>_<day>_<turn>.txt
int AUTOKOL_RESPONSES_KEPT = 5;
string[int] autokol_responses;	//by number, oldest first
int autokol_responseCount;
string autokol_debugFile;	//"" while no capture is running
string autokol_debugBefore;	//what today's debug log held before the capture; put back after it
boolean[string] autokol_responsesSaved;

void autokol_captureStart()
{
	autokol_debugFile = "";
	if(cli_execute_output("debug ?").contains_text("Debugging is on")) return;	//the player's own debug log: leave it alone
	string file = "DEBUG_" + today_to_string() + ".txt";
	autokol_debugBefore = file_to_buffer(file);
	autokol_debugFile = file;
	cli_execute("debug on");
}

void autokol_captureEnd()
{
	if(autokol_debugFile == "") return;
	string file = autokol_debugFile;
	autokol_debugFile = "";
	cli_execute("debug off");
	string text = file_to_buffer(file);
	if(length(text) <= length(autokol_debugBefore)) return;
	string got = substring(text, length(autokol_debugBefore));
	if(my_hash() != "") got = replace_string(got, my_hash(), "OMITTED").to_string();
	//KoLmafia writes its error traces to the same file: those stay in it
	buffer_to_file((autokol_debugBefore + (got.contains_text("\tat net.sourceforge") ? got : "")).to_buffer(), file);
	foreach i, part in split_string(got, "\nConnecting to ")
	{
		if(i == 0 || !create_matcher("^(adventure|fight|choice)\\.php", part).find()) continue;
		autokol_responses[autokol_responseCount] = "Connecting to " + part;
		autokol_responseCount += 1;
		remove autokol_responses[autokol_responseCount - AUTOKOL_RESPONSES_KEPT - 1];
	}
}

// Once per tag a run: a fallback that fires every turn doesn't fill the folder.
void autokol_saveResponses(string tag, string why)
{
	if(autokol_responsesSaved contains tag) return;
	if(count(autokol_responses) == 0)
	{
		print("No server responses captured yet for " + tag + ".", "gray");
		return;
	}
	autokol_responsesSaved[tag] = true;
	buffer out;
	out.append(why + "\n" + get_version() + " | " + my_class() + " | turn " + my_turncount() + " | " + my_location()
		+ " | last encounter: " + get_property("lastEncounter") + "\nWorn:");
	foreach sl in $slots[]
	{
		if(equipped_item(sl) != $item[none]) out.append(" " + sl + "=" + equipped_item(sl) + ";");
	}
	out.append("\nEffects:");
	foreach ef, n in my_effects()
	{
		out.append(" " + ef + " (" + n + ");");
	}
	foreach i, page in autokol_responses
	{
		out.append("\n\n======== response " + (i + 1) + " of " + autokol_responseCount + " this run ========\n" + page);
	}
	string file = "autokol_responses_" + tag + "_" + today_to_string() + "_" + my_turncount() + ".txt";
	if(buffer_to_file(out, file)) print("Saved the last " + count(autokol_responses) + " server responses to data/" + file + ".", "blue");
}
