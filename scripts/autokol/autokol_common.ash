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
	if(my_hp() < my_maxhp() * hpShare)
	{
		cli_execute("try; ash restore_hp(" + my_maxhp() + ")");
	}
	if(my_mp() < mpBelow)
	{
		cli_execute("try; ash restore_mp(" + min(my_maxmp(), mpTarget) + ")");
	}
}

// ---------------------------------------------------------------- danger
// The hardest hit a round among a zone's monsters, KoLmafia's estimate (expected_damage) with the gear and buffs on now;
// autokol_worstMonster is the one that hits it. appearingOnly counts only monsters with a chance to appear now
// (appearance_rates), otherwise every monster KoLmafia lists for the zone (get_monsters); skipBosses leaves bosses out.
// Each script keeps its own rounds and HP share (plan step 21: moved as they were; the user's death-gate rule favours the fight model
// later).
monster autokol_worstMonster;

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
	foreach i, mon in mons
	{
		if(skipBosses && mon.boss) continue;
		int dmg = expected_damage(mon);
		if(dmg > worst)
		{
			worst = dmg;
			autokol_worstMonster = mon;
		}
	}
	return worst;
}

// whether a hit this hard, for this many rounds, takes share of maximum HP or more
boolean autokol_hitsTooHard(int hit, int rounds, float share)
{
	return hit * rounds >= my_maxhp() * share;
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

// Once spent, takes it off (a maximizer "-equip" doesn't remove gear already worn). True if it was taken off, so the
// caller can fill the empty accessory slot.
boolean autokol_hoverboardOff()
{
	if(!autokol_hoverboardSpent()) return false;
	boolean off = false;
	foreach sl in $slots[acc1, acc2, acc3]
	{
		if(equipped_item(sl) == $item[hoverboard])
		{
			equip(sl, $item[none]);
			off = true;
		}
	}
	return off;
}

// For a script that dresses with maximize(): call with its statement just before. Takes the board off once spent and
// adds the term that keeps it off, so the maximizer fills the slot.
string autokol_hoverboardGear(string spec)
{
	autokol_hoverboardOff();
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
