script "autokol.ash";
since r29000;
import <autoscend.ash>
import <autokol/autokol_tasks.ash>
import <autokol/autokol_upgrade.ash>
import <autokol/autokol_diet.ash>
import <autokol/autokol_nemesis.ash>

// autostart: plays the lives autoscend won't start on its own (design: KOL Helper designs/autokol.md).
//
// autoscend aborts unless the character knows both Saucestorm (Sauceror) and Cannelloni Cocoon (Pastamancer), see
// auto_meetsMinimumRequirements() in auto_util.ash. A new account is a Seal Clubber with neither, so the first lives
// need this:
//   life 1  Seal Clubber (the only class at creation)  ->  free the King
//   life 2  Sauceror                                    ->  learn Saucestorm to perm it
//   life 3  Pastamancer                                 ->  learn Cannelloni Cocoon to perm it
// From then on autoscend runs by itself.
//
// autoscend already does the start-of-account jobs (the guild test, the council quests), so autostart only fills the
// gaps:
//   - the missing-skills check: autoscend's own override, the day-only _auto_im_cool_with_dying_a_lot = -1
//   - the Toot Oriole: on a new account it is a tutorial, which autoscend doesn't know. Skipping it finishes the quest
//     and hands over everything the lessons would have (gear, a tent, an oven, a cocktail shaker, fruit and booze).
//   - the starting items: the tent is the dwelling, the oven and shaker go in the campground, the nest egg and the
//     certificate are usable
//   - the first familiar: buy a terrarium and hatch the mosquito larva the level 2 quest leaves you
// Once the King is freed it stops and says so: Valhalla isn't automated yet.
//
// autostart runs autoscend's day itself (autokol_play, below): autoscend's own setup, then its task loop one turn at a
// time with autokol's work between turns, then its bedtime. autoscend is imported, not changed: where autokol needs a
// different decision it supplies its own script for that hook, such as autokol_choice.ash for choice adventures.

boolean essentialsKnown()
{
	return have_skill($skill[Saucestorm]) && have_skill($skill[Cannelloni Cocoon]);
}

// A new account's Toot Oriole is a tutorial with six lessons and a skip button ("Forget this Toot Oriole nonsense"),
// then a confirmation. Skipping finishes questM05Toot. An ascended character gets the letter instead, which autoscend's
// tootOriole() handles, so leave that to it.
void skipTutorial()
{
	// Only a new account has the tutorial. On 2026-11-26 (ascension 110) this visit gave grimwiz the letter, KoLmafia
	// marked questM05Toot finished on getting it, and tootOriole() then returned without reading it: the council gave no
	// quests all day ("Some mail to read, perhaps?") and level 8 came with every level quest unstarted.
	if(my_ascensions() > 0 || get_property("questM05Toot") == "finished")
	{
		return;
	}
	string page = visit_url("tutorial.php?action=toot");
	if(!page.contains_text("skiptutorial"))
	{
		return;
	}
	print("autostart: skipping the Toot Oriole's tutorial.", "blue");
	visit_url("tutorial.php?action=skiptutorial");
	visit_url("tutorial.php?action=confirmskip");
	cli_execute("refresh quests");		// mafia doesn't notice the quest finishing on its own
	if(get_property("questM05Toot") != "finished")
	{
		abort("autostart: skipped the Toot Oriole's tutorial, but the quest isn't finished. The council quests need it.");
	}
	visit_url("council.php");
}

// The tutorial's items: the tent becomes the dwelling, the oven and shaker are campground items for cooking and
// cocktails, and the nest egg and certificate are usable.
void useStarterItems()
{
	foreach it in $items[Newbiesport&trade; tent, E-Z Cook&trade; oven, My First Shaker&trade;, nest egg, Certificate of Participation]
	{
		if(item_amount(it) > 0)
		{
			print("autostart: using " + it + ".", "blue");
			use(item_amount(it), it);
		}
	}
}

// A run that aborted mid-fight leaves the fight open, and then every page autoscend loads at the start redirects to it
// ("charsheet.php: redirected to a fight page"), so it stops before doing anything. Finish the fight first. Losing it
// only means Beaten Up, which autoscend rests off.
boolean fightOpen()
{
	string page = visit_url("main.php");
	return current_round() > 0 || page.contains_text("fight.php") || page.contains_text("Combat!");
}

void finishLeftoverFight()
{
	// a choice left open by the last run (it stopped inside one): KoLmafia's login then loads the character only in
	// part (2026-12-21: turn 0 and no skills after an abort in the Hidden Temple's Fitting In, and autoscend refused to
	// start on its minimum skill check). Finish it with our choice script, then load the character again.
	string main = visit_url("main.php");
	if(handling_choice() || main.contains_text("choice.php"))
	{
		print("autostart: a choice was left open by the last run, finishing it.", "blue");
		string script = get_property("choiceAdventureScript");
		set_property("choiceAdventureScript", "scripts/autokol/autokol_choice.ash");
		string page = visit_url("choice.php");
		try { run_choice(-1); }
		finally { set_property("choiceAdventureScript", script); }
		if(handling_choice())
		{
			foreach opt in available_choice_options()
			{
				print("autostart: the choice script left choice " + last_choice() + " open; taking option " + opt + ".", "blue");
				run_choice(opt);
				break;
			}
		}
		cli_execute("refresh all");
	}
	else if(my_turncount() == 0 && !fightOpen())	// a refresh inside a fight stops the script; it is done after the fight
	{
		cli_execute("refresh all");
	}
	if(!fightOpen())
	{
		return;
	}
	print("autostart: a fight was left open by the last run, finishing it.", "blue");
	run_combat();
	// the character's own combat setting can do nothing (grimwiz's SimpleSmack against a vendor slime, 2026-12-30)
	if(fightOpen())
	{
		print("autostart: the fight is still open (round " + current_round() + "), so attacking until it ends.", "blue");
		autokol_nemesisFightOn("", "attack; repeat");	// tries again through fight.php if KoLmafia didn't take the fight up
		print("autostart: round " + current_round() + " after attacking.", "blue");
	}
	// a login inside a fight never sees the character sheet, so no skills: autoscend refused to start on them
	cli_execute("refresh all");
}


// What happened in one turn of autoscend's loop, read from the session log (user, 2026-11-19): what dropped, and what
// else helps to debug a turn or decide on the next one.
record autokol_turn
{
	boolean found;		// a new turn to report on
	int turn;			// the adventure's turn number, 0 for a turn without one
	string loc;
	string encounter;
	string choice;		// "choice/option: text" for a non-combat
	string result;		// won, lost, ran away or ""
	int rounds;
	int dealt;			// damage done to the monster
	int taken;			// hit points lost
	int hitRounds;		// rounds in which we damaged the monster: 1 is a single-hit kill
	string monster;		// the monster's name, from autoscend's "auto_combat initialized" line ("Encounter:" can add "the")
	int healed;			// hit points gained during the adventure (a familiar's heal, in a fight)
	int mainstat;		// our buffed main stat before the turn, from autoscend's status line ("mus: 42+17."), 0 if none
	int meat;
	int levels;
	int rests;			// turns spent resting in the dwelling before the adventure (a free rest repeats the turn number)
	int[item] drops;	// what the fight dropped or the non-combat gave
	string effects;
	string notes;		// autoscend's decisions for the turn: its [INFO] and [WARNING] lines before the adventure
};

int numberIn(string s)
{
	return create_matcher("[^0-9]", s).replace_all("").to_int();
}

// One turn's part of the session log.
autokol_turn parseTurn(string section)
{
	autokol_turn t;
	t.found = true;
	boolean deciding = false;	// between the turn's status block and the pre-adventure script
	boolean adventure = false;	// from "[N] location" to the post-adventure script
	boolean crafting = false;	// the next item acquired was made, not dropped
	boolean escaped = false;	// the fight's last round line so far is our runaway ("casts RETURN!")
	boolean beatenUp = false;	// autoscend said we were beaten up, after the turn's adventure began
	int lastHitRound = -1;		// the last round we damaged the monster in
	boolean[int] restTurns;		// the rests' turn numbers: a free rest shares the next turn's
	foreach i, raw in split_string(section, "\n")
	{
		string line = create_matcher("\r$", raw).replace_all("");
		// autoscend starting again after an abort: its greeting and setup aren't decisions for a turn
		if(line.contains_text("time to explode!")) { deciding = false; t.notes = ""; continue; }
		if(line.contains_text("Delay between adventures")) { deciding = true; continue; }
		if(line.contains_text("Starting preadventure script")) { deciding = false; continue; }
		// base and buff, which can be a loss ("mys: 129-5"): until 2026-12-10 only "+" was read, so a debuffed turn left
		// the main stat at 0 for the lost-fight gate bump
		matcher stats = create_matcher("mus: (\\d+)([+-]\\d+)\\. mys: (\\d+)([+-]\\d+)\\. mox: (\\d+)([+-]\\d+)", line);
		if(stats.find())
		{
			int g = my_primestat() == $stat[Muscle] ? 1 : (my_primestat() == $stat[Mysticality] ? 3 : 5);
			t.mainstat = stats.group(g).to_int() + stats.group(g + 1).to_int();
		}
		if(deciding && (line.starts_with("> [INFO] ") || line.starts_with("> [WARNING] ")))
		{
			t.notes += (t.notes == "" ? "" : " | ") + line.substring(line.index_of("] ") + 2);
			continue;
		}
		matcher adv = create_matcher("^\\[(\\d+)\\] (.*)$", line);
		if(adv.find())
		{
			if(adv.group(2) == "Rest in your dwelling")
			{
				restTurns[adv.group(1).to_int()] = true;		// a rest: not the turn's adventure
				continue;
			}
			// crafting that takes a turn is logged with the turn's number too ("[694] Cook 1 wad of dough + 1 soda water";
			// in autogrim's and grimwiz's logs only Cook, Mix and Smith): not an adventure
			if(create_matcher("^[A-Z][A-Za-z-]+ \\d+ ", adv.group(2)).find())
			{
				continue;
			}
			t.turn = adv.group(1).to_int();
			t.loc = adv.group(2);
			adventure = true;
			continue;
		}
		// KoLmafia logs no "You acquire an effect: Beaten Up" for a lost fight; autoscend's post-adventure script and
		// restore say it, after the fight's lines ("Ouch, you got beaten up." from its restore, "I got beaten up" from
		// its post-adventure check). Only once the turn's adventure has begun: a Beaten Up carried in from an earlier
		// turn is dealt with before it.
		if(t.turn > 0 && (line.contains_text("Ouch, you got beaten up") || line.contains_text("I got beaten up")))
		{
			beatenUp = true;
		}
		if(!adventure) continue;
		if(line.contains_text("Running auto_post_adv")) { adventure = false; continue; }
		matcher began = create_matcher("auto_combat initialized fighting \\[(.*)\\]: atk = -?\\d+\\. def = (-?\\d+)", line);
		if(began.find()) t.monster = began.group(1);
		if(line.starts_with("Encounter: ")) t.encounter = line.substring(11);
		else if(line.starts_with("Took choice ")) t.choice = line.substring(12);
		else if(line.contains_text("wins the fight")) t.result = "won";
		else if(line.contains_text("You lose the fight") || line.contains_text("slink away")) t.result = "lost";
		matcher round = create_matcher("^Round (\\d+): ", line);
		if(round.find())
		{
			t.rounds = max(t.rounds, round.group(1).to_int());
			escaped = line.contains_text("casts RETURN!");
		}
		matcher hit = create_matcher("^Round (\\d+): .* takes (\\d+) damage", line);
		if(hit.find())
		{
			t.dealt += hit.group(2).to_int();
			// a delayed hit (a mortar shell) lands in the same round as the next one: still one hit's worth
			if(hit.group(1).to_int() != lastHitRound) t.hitRounds += 1;
			lastHitRound = hit.group(1).to_int();
		}
		matcher hurt = create_matcher("You lose (\\d+) hit points?", line);
		if(hurt.find())
		{
			t.taken += hurt.group(1).to_int();
		}
		matcher healed = create_matcher("You gain (\\d+) hit points?", line);
		if(healed.find()) t.healed += healed.group(1).to_int();
		matcher meat = create_matcher("You gain ([0-9,]+) Meat", line);
		if(meat.find()) t.meat += numberIn(meat.group(1));
		if(line.contains_text("You gain a Level") || line.contains_text("You gain some Levels")) t.levels += 1;
		// KoLmafia's crafting is logged as a recipe ("Combine 1 batskin belt + 1 skull of the Bonerdagon"), then what it
		// made: that's not a drop
		if(create_matcher("^[A-Z][A-Za-z-]+ \\d+ .+ \\+ \\d+ ", line).find()) { crafting = true; continue; }
		matcher gotEffect = create_matcher("You acquire an effect: (.*?)( \\(\\d+\\))?$", line);
		if(gotEffect.find()) { t.effects += (t.effects == "" ? "" : ", ") + gotEffect.group(1); continue; }
		item got = $item[none];
		int n = 0;
		matcher one = create_matcher("You acquire an item: (.*)$", line);
		matcher many = create_matcher("You acquire (.*) \\((\\d+)\\)$", line);
		if(one.find()) { got = one.group(1).to_item(); n = 1; }
		else if(many.find()) { got = many.group(1).to_item(); n = many.group(2).to_int(); }
		if(n == 0) continue;
		if(crafting) crafting = false;
		else t.drops[got] += n;
	}
	// a lost fight leaves no line of its own: the rounds just stop, with our HP at 0, and Beaten Up. A runaway that
	// worked also just stops, straight after it; one that failed is followed by the monster's next hit. A fight an item
	// ends also just stops, so only Beaten Up makes it a loss (user, 2026-11-27, after grimwiz's short writ of habeas
	// corpus ended a pygmy witch lawyer fight in round 1 on turn 483, which read as a loss and raised the Hidden Office
	// Building's floor to 206): anything else with no win is "ended". KoLmafia never logs Beaten Up being gained, so
	// from 2026-11-27 no loss was seen until autoscend's own beaten-up lines were read as well (user, 2026-12-02, after
	// autogrim lost to the Big Wisniewski twice, both read as "ended", and the gate never rose: "add that route to
	// raising the gate").
	if(t.rounds > 0 && t.result == "")
	{
		if(beatenUp || contains_text(", " + t.effects + ",", ", Beaten Up,")) t.result = "lost";
		else t.result = escaped ? "ran away" : "ended";
	}
	foreach n in restTurns
	{
		if(n != t.turn) t.rests += 1;		// a paid rest took a turn of its own
	}
	remove t.drops[$item[none]];
	return t;
}

// autostart prints this before each turn of autoscend's loop, so a turn is everything from the last one to the end of
// today's log.
string TURN_MARK = "autostart: next turn, from turn ";

// The turn since the last mark, once: _autokol_logPos holds where that mark was.
autokol_turn lastTurn()
{
	autokol_turn t;
	string[int] logs = session_logs(1);
	if(count(logs) == 0) return t;
	string log = logs[0];
	int start = log.last_index_of(TURN_MARK);
	if(start < 0 || start.to_string() == get_property("_autokol_logPos")) return t;
	set_property("_autokol_logPos", start);
	return parseTurn(log.substring(start));
}

// This turn's log: today's session log from the last TURN_MARK, or "" before the first.
string autokol_thisTurnLog()
{
	string[int] logs = session_logs(1);
	if(count(logs) == 0) return "";
	int start = logs[0].last_index_of(TURN_MARK);
	return start < 0 ? "" : logs[0].substring(start);
}

// autoscend giving up a fight counts as losing it (user, 2026-11-26: "count it as a lost fight and bump the gate").
// Its last-resort combat stage logs "Uh oh, I'm having trouble in combat." and, a round later if that didn't work,
// aborts with "Could not handle monster, sorry", leaving the fight open. That stopped autogrim's day twice on
// 2026-11-26 against a fleaman in Vanya's Castle (hit stat 107 against defence 56-67), and as it wasn't a loss the
// zone's floor never rose. Here: the turn stopped with a fight open and that warning in this turn's log, so the zone's
// floor goes up as for a loss, the zone goes on the task's record so the gate holds the task, and the driver runs
// again (finishLeftoverFight ends the open fight). The same abort at the same turn again isn't worked around.
boolean autokol_noteGaveUpFight()
{
	location loc = my_location();
	string task = get_property("_autokol_currentTask");
	if(loc == $location[none] || !fightOpen()) return false;
	if(!autokol_thisTurnLog().contains_text("Uh oh, I'm having trouble in combat.")) return false;
	if(!autokol_firstAbort(my_turncount() + "@" + loc + "@gaveup")) return false;
	remove_property("_autokol_currentTask");
	if(task != "") autokol_noteTaskZone(task, loc);
	autokol_bumpGate(loc, "autoscend gave up a fight there (\"Could not handle monster\"), which counts as a loss", 0, true, false);
	return true;
}

// A fight with no zone that autoscend gave up, such as bedtime's free fights: try it, pass or fail, and move on (user,
// 2026-11-26: "there is no downside to trying a free fight, just do it, pass or fail, and move on"). On 2026-11-26
// autogrim's bedtime fought the Science Tent's Eldritch Tentacle (fightScienceTentacle), did 4-6 a hit, and autoscend
// gave up, which stopped the day with 2 adventures and bedtime's nightcap left. No zone means no floor to raise;
// finishLeftoverFight ends the fight on the run again, and the fight's day flag (_eldritchTentacleFought here) keeps
// autoscend from trying it again. The same give-up at the same turn again isn't worked around.
boolean autokol_noteGaveUpFreeFight()
{
	if(!fightOpen()) return false;
	if(!autokol_thisTurnLog().contains_text("Uh oh, I'm having trouble in combat.")) return false;
	if(!autokol_firstAbort(my_turncount() + "@" + get_property("lastEncounter") + "@freefight")) return false;
	print("autokol: autoscend gave up a fight with no zone (" + get_property("lastEncounter") + "), so autokol finishes it, pass or fail, and plays on.", "blue");
	return true;
}

// autoscend stops when it finds no restore it would use ("couldnt determine an effective restoration mechanism", then
// "Aborting due to restore failure"). autokol farms the HP instead and plays on (user, 2026-11-26: "autokol can always
// hp farm, there is never a good reason to stop"): on 2026-11-26 autogrim stopped there at 268/295 HP with 911 Meat and
// 27 adventures left, after the war outfit's mall pieces. _autokol_hpFarmToFull has autokol_lowHpDecide farm the best
// farm location, with regen gear and the regen pet, until we're full. A second such stop with no turn between ends the
// day, as for the other aborts.
// When what it couldn't restore was MP, the last "Target mp => N - couldnt determine" before it says so, and
// autokol_lowMpTask gets the N (2026-12-31: autogrim1 at 23/23 HP and 4/45 MP was sent to farm HP, had none to farm, and
// stopped again at once).
boolean autokol_noteRestoreFailure()
{
	string log = autokol_thisTurnLog();
	if(!log.contains_text("Aborting due to restore failure")) return false;
	matcher m = create_matcher("Target (hp|mp) => (\\d+) - couldnt determine", log);
	string short = "";
	int wanted = 0;
	while(m.find())
	{
		short = m.group(1);
		wanted = m.group(2).to_int();
	}
	// HP and MP stops are noted apart, so one at the same turn as the other isn't taken for a repeat of it
	if(!autokol_firstAbort(my_turncount() + (short == "mp" ? "@restoremp" : "@restore"))) return false;
	remove_property("_autokol_currentTask");
	if(short == "mp")
	{
		set_property("_autokol_mpShort", wanted);
		print("autokol: autoscend found no restore it would use at " + my_mp() + "/" + my_maxmp() + " MP and wants " + wanted
			+ ", so autokol gets the MP by farming Meat or resting.", "blue");
		return true;
	}
	set_property("_autokol_hpFarmToFull", true);
	print("autokol: autoscend found no restore it would use at " + my_hp() + "/" + my_maxhp() + " HP, so autokol farms HP until we're full.", "blue");
	return true;
}

// Autoscend stopped at a quest's item that costs more than our Meat: the quest is held until we have it
// (autokol_meatHeld). The abort's own text isn't in the session log, but its stack trace is, and that abort is the only
// one in pullXWhenHaveYCasual. The item is the last one the quest searched the mall for; KoLmafia doesn't search again for
// a price it has, so with none found the quest waits for tomorrow. Not in the tower, where autokol holds nothing.
boolean autokol_noteDearItem()
{
	string log = autokol_thisTurnLog();
	matcher trace = create_matcher("Stack trace:[^a-zA-Z]*at pullXWhenHaveYCasual ", log);
	if(!trace.find() || autokol_inTower()) return false;
	string[int] aborted = split_string(get_property("_autokol_abortedTask"), "\\|");
	string task = count(aborted) == 2 && aborted[0].to_int() == my_turncount() ? aborted[1] : "";
	if(task == "") return false;
	string before = log.substring(0, trace.start());
	matcher search = create_matcher("mallsearch \"([^\"]+)\"", before.substring(max(0, before.last_index_of("Attempting to execute task"))));
	item it = $item[none];
	while(search.find()) it = search.group(1).to_item();
	int price = it == $item[none] ? 0 : historical_price(it);
	if(price <= my_meat()) price = 0;
	if(!autokol_firstAbort(my_turncount() + "@dear@" + task + "@" + (price > 0 ? it.to_int() : 0))) return false;
	remove_property("_autokol_currentTask");
	autokol_setRec("autokol_meatHolds", task, price + ";" + it.to_int() + ";" + today_to_string());
	print("autokol: autoscend stopped as " + task + " needs " + (price > 0 ? it + " at " + price + " Meat" : "an item we can't afford") + " and we have "
		+ my_meat() + ", so it waits " + (price > 0 ? "until we have that" : "until tomorrow")
		+ ": the other quests first, then farming Meat.", "blue");
	return true;
}

// autoscend's post-adventure script aborts when it can't remove Temporary Amnesia ("Could not remove temporary amnesia
// and now I suckzor"), which the airship's Protagonist casts. uneffect uses a soft green echo eyedrop antidote held, and
// doesn't pull one in Ronin: on 2026-11-30 grimwiz met the Protagonist before any Quiet Healer dropped one and the day
// stopped at turn 289 with 2 pulls left and 569 in Hagnk's. So pull one (or buy one out of Ronin), use it, and play on
// (user: "when it sees this abort, restart and pull the sgeea, use it and continue... if it wont pull ... work off the
// turns"). Without one, play on anyway: each turn autoscend plays wears a turn of it off (5 at most), and each of those
// aborts comes back here a turn later. The same turn twice ends the day, as for the other aborts.
// autoscend aborting inside a task straight after a fight we lost, such as L7_crypt's "Failed to kill bonerdagon"
// (level_07.ash). A task's zone is recorded only when it returns from a turn (autokol_processTasks), so an abort left
// it at the zone of its last finished turn: on 2026-12-08 autogrim lost to the Bonerdagon at turn 504, L7_crypt's record
// still said The Defiled Cranny, the gate checked the Cranny and passed, and the next session lost there again at 505.
// Here the zone the fight was lost in goes on the task's record and the driver runs again (user, 2026-12-08: "gate the
// right zone", "handle the abort"); the loss raises that zone's floor when the turn is reported (autokol_noteLostFight),
// so the gate then holds the task until we've grown. The same abort at the same turn again isn't worked around.
location autokol_deathZone(string place, int turn);
boolean autokol_noteLostFightAbort()
{
	string task = get_property("_autokol_currentTask");
	if(task == "") return false;
	autokol_turn t = parseTurn(autokol_thisTurnLog());
	if(t.result != "lost") return false;
	location loc = autokol_deathZone(t.loc, t.turn);
	if(loc == $location[none]) return false;
	if(!autokol_firstAbort(t.turn + "@" + loc + "@lost")) return false;
	remove_property("_autokol_currentTask");
	autokol_noteTaskZone(task, loc);
	print("autokol: autoscend stopped in " + task + " after we lost a fight in " + loc + ", so " + task
		+ " is held by " + loc + "'s gate from now on, and autokol plays on.", "blue");
	return true;
}

boolean autokol_noteAmnesia()
{
	if(have_effect($effect[Temporary Amnesia]) == 0) return false;
	if(!autokol_firstAbort(my_turncount() + "@amnesia")) return false;
	remove_property("_autokol_currentTask");
	item sgeea = $item[soft green echo eyedrop antidote];
	if(item_amount(sgeea) == 0 && storage_amount(sgeea) > 0 && (can_interact() || pulls_remaining() > 0)) take_storage(1, sgeea);
	if(item_amount(sgeea) == 0 && can_interact()) buy(1, sgeea);
	if(item_amount(sgeea) > 0) uneffect($effect[Temporary Amnesia]);
	int left = have_effect($effect[Temporary Amnesia]);
	print("autokol: autoscend stopped on Temporary Amnesia; " + (left == 0 ? "a " + sgeea + " removed it" : "no " + sgeea
		+ " to be had, so playing on to wear off its " + left + " turns") + ".", "blue");
	return true;
}

string dropsText(int[item] drops)
{
	string s = "";
	foreach it, n in drops s += (s == "" ? "" : ", ") + (n > 1 ? n + " " : "") + it;
	return s;
}

// One line in the session log and one row in data/autokol_turns_<name>_<ascension>_<day>.txt for each turn.
void reportTurn(autokol_turn t)
{
	string what = (t.rests > 0 ? "rested " + t.rests + " turn(s), then " : "")
		+ (t.turn == 0 ? "no adventure" : "turn " + t.turn + " at " + t.loc + ": " + t.encounter
		+ (t.choice != "" ? " (choice " + t.choice + ")" : "")
		+ (t.result != "" ? ", " + t.result + " in " + t.rounds + " rounds (dealt " + t.dealt + ", took " + t.taken + ")" : "")
		+ (t.meat > 0 ? ", +" + t.meat + " Meat" : "")
		+ (t.levels > 0 ? ", gained a level" : "")
		+ (count(t.drops) > 0 ? "; drops: " + dropsText(t.drops) : "")
		+ (t.effects != "" ? "; effects: " + t.effects : ""));
	// the turn's time, from the last turn mark (user, 2026-12-10: "add the timing"): autokol's pre-adventure part and
	// autoscend's pre-adventure script (_autokol_preAdvMs), and within it the maximizer's runs (the fork's
	// equipMaximizedGear adds them up in _auto_maximizeMs and _auto_maximizeRuns)
	string timing = "";
	if(get_property("_autokol_turnStartMs") != "")
	{
		string[int] pre = split_string(get_property("_autokol_preAdvMs"), "\\|");
		timing = " [" + (now_to_int() - get_property("_autokol_turnStartMs").to_int()) + " ms"
			+ (count(pre) == 2 ? "; pre-adventure: autokol " + pre[0] + ", autoscend " + pre[1] : "")
			+ (get_property("_auto_maximizeRuns") != "" ? ", maximizer " + get_property("_auto_maximizeMs") + " ms in "
			+ get_property("_auto_maximizeRuns") + " runs" : "") + "]";
	}
	print("autostart: " + what + timing + (t.notes != "" ? ". autoscend: " + t.notes : ""), "blue");
	string file = "autokol_turns_" + my_name() + "_" + my_ascensions() + "_" + my_daycount() + ".txt";
	string[int] rows;
	file_to_map(file, rows);
	rows[count(rows)] = t.turn + "\t" + t.loc + "\t" + t.encounter + "\t" + t.choice + "\t" + t.result + "\t" + t.rounds
		+ "\t" + t.dealt + "\t" + t.taken + "\t" + t.meat + "\t" + t.levels + "\t" + dropsText(t.drops) + "\t" + t.effects
		+ "\t" + create_matcher("\t", t.notes).replace_all(" ") + "\t" + t.rests;
	map_to_file(rows, file);
}

// Why the upgrade check is due, or "" when it isn't: the day's first turn, 10 turns since the last one, a new need in the
// maximizer statement, or a part it was waiting for (autokol_watchItems) has just dropped (user, 2026-11-19). Not a new
// level any more (user, 2026-11-23: "we need to move away from one per level to one every 10 turns").
string checkDue(int[item] drops)
{
	if(get_property("_autokol_checkDue").to_boolean()) return "the day's first turn";
	string need = get_property("_autokol_needAdded");
	if(need != "")
	{
		remove_property("_autokol_needAdded");
		return need;		// the maximizer statement has a new need, which the upgrade check scores gear for
	}
	if(my_turncount() >= get_property("_autokol_lastCheckTurn").to_int() + 10) return "10 turns since the last check";
	foreach i, id in split_string(get_property("autokol_watchItems"), ",")
	{
		item it = id.to_int().to_item();
		if(it != $item[none] && (drops contains it)) return it + " dropped";
	}
	return "";
}

// Stops the day here (the turn limit, or autoscend making no progress). Day-only, and the driver clears it when the
// next session starts.
void halt(string why)
{
	set_property("_autokol_halt", true);
	print("autostart: stopping: " + why + ".", "blue");
}

// Bedtime has run: its nightcap takes drunkenness over the liver's limit (user, 2026-11-19).
boolean bedtimeDone()
{
	return my_inebriety() > inebriety_limit();
}

// The day is over: bedtime has run, or no adventures are left and the stomach and liver are full. Read from the
// character each time, not kept as a mark (user, 2026-12-05: "remove that daydone flag, it can be inferred by turns and
// stomach and liver - its faulty duplicating something", after a mark set on a misread liver blocked autogrim's day).
boolean autokol_dayOver()
{
	return bedtimeDone() || (my_adventures() == 0 && my_fullness() >= fullness_limit() && my_inebriety() >= inebriety_limit());
}

// The jobs autoscend doesn't do, once a day.
void startDay()
{
	if(essentialsKnown())
	{
		print("autostart: Saucestorm and Cannelloni Cocoon are known, so autoscend runs as usual.", "blue");
	}
	else
	{
		// autoscend's own override for its missing-skills check. It's a day-only property, so set it every day.
		print("autostart: " + my_class() + " without Saucestorm and Cannelloni Cocoon, so autoscend is told to run anyway.", "blue");
		set_property("_auto_im_cool_with_dying_a_lot", "-1");
	}
	skipTutorial();
	useStarterItems();
	autokol_hatchFirstFamiliar();
	// The steel organ is on by default (user, 2026-11-28: "enable auto_getSteelOrgan by default in autokol"): autoscend's
	// LX_steelOrgan runs only with auto_getSteelOrgan set, and an account autokol starts never has it (autogrim's Azazel
	// quest sat started with the setting unset). autoscend sets auto_getSteelOrgan from the player's preference,
	// auto_getSteelOrgan_initialize, at the start of each ascension, so both are set when unset: the preference for the
	// lives to come, and this life's setting. A value the player set, true or false, is left as it is; autoscend turns
	// this life's off itself once the organ is had, or for a class that can't use one.
	if(get_property("auto_getSteelOrgan_initialize") == "") set_property("auto_getSteelOrgan_initialize", true);
	if(get_property("auto_getSteelOrgan") == "")
	{
		print("autostart: auto_getSteelOrgan isn't set, so it's turned on: autoscend gets the steel organ.", "blue");
		set_property("auto_getSteelOrgan", true);
	}
	set_property("_autokol_checkDue", true);
	set_property("_autokol_dayStarted", true);
}

// The zone a lost fight is charged to (user, 2026-12-02: "be sure you know which zone led to the death as it may not be
// obvious"). The session log names the place, and KoLmafia's to_location matches loosely: autogrim's war boss is logged
// at "Frat House", which it reads as The Orcish Frat House, a zone the war never goes to. So only exact names count:
// - a zone's own name;
// - a zone's name with a part in brackets ("The Daily Dungeon (Room 5)", "The Typical Tavern Cellar (row 1, col 2)");
// - an item's name (a lynyrd snare, a dolphin whistle) is a fight the item started, not a zone's: none;
// - any other place ("Frat House", "Infernal Seal Ritual") isn't a zone, so the death goes to the zone the task that
//   played the turn is recorded at, the one the gate holds it by (autokol_taskAllowed): for the war boss, L12_islandWar's
//   Battlefield. The task is the one autoscend stopped in on that turn (_autokol_abortedTask, "<turn>|<task>"), else
//   _autokol_lastTask, set when a task that played a turn returns.
location autokol_deathZone(string place, int turn)
{
	location loc = place.to_location();
	if(loc != $location[none] && loc.to_string() == place) return loc;
	matcher room = create_matcher("^(.+) \\([^()]*\\)$", place);
	if(room.find())
	{
		loc = room.group(1).to_location();
		if(loc != $location[none] && loc.to_string() == room.group(1)) return loc;
	}
	if(place.to_item() != $item[none] && place.to_item().to_string() == place) return $location[none];
	string[int] aborted = split_string(get_property("_autokol_abortedTask"), "\\|");
	string task = (count(aborted) == 2 && aborted[0].to_int() == turn) ? aborted[1] : get_property("_autokol_lastTask");
	loc = autokol_taskZone(task);
	print("autokol: \"" + place + "\" isn't a zone, so the lost fight there goes to "
		+ (loc == $location[none] ? "no zone: " + (task == "" ? "no task played the turn" : task + " has no zone on record")
		: loc + ", where " + task + " is recorded") + ".", "blue");
	return loc;
}

// The Meat this ascension's turns have earned, as a running total (autokol_ascensionMeat, "<ascension>:<total>"): each
// reported turn's "You gain N Meat". What autokol prevalhalla spends half of (user, 2026-12-15: "mall sales are not
// ascention meat", "keeping a running total is the obvious solution"): the total Meat held also moves with store sales,
// buying and pulls.
void autokol_addAscensionMeat(int meat)
{
	if(meat <= 0) return;
	string[int] s = split_string(get_property("autokol_ascensionMeat"), ":");
	int total = count(s) == 2 && s[0].to_int() == my_ascensions() ? s[1].to_int() : 0;
	set_property("autokol_ascensionMeat", my_ascensions() + ":" + (total + meat));
}

// autokol's work before each turn of autoscend's loop: report the last turn and sell what it dropped, run the upgrade
// check when it's due, and stop at the turn limit or when autoscend keeps making no adventure. False stops the day.
boolean autokol_betweenTurns()
{
	autokol_turn last = lastTurn();
	autokol_hoverboardCheck();	// counts what no pre-adventure script saw; spent, it goes in the closet
	autokol_turnsSinceQuestMoved();	// when a quest last moved, for autoscend's turn caps (autokol_noteQuestTurnCap)
	if(last.found) autokol_noteStuck(autokol_thisTurnLog());	// a quest check that refused us for want of gear
	autokol_applyNeeds();	// before the upgrade check, which scores gear with the statement
	autokol_safeFarmZones();	// rechecked every 10 turns and after a level, so the list follows our stats and gear
	if(last.found)
	{
		reportTurn(last);
		autokol_addAscensionMeat(last.meat);
		sellDrops(last.drops);
		// after an HP-farming turn (_autokol_hpFarmBase names its turn), where the stall's seal tooth is held
		string[int] hpBase = split_string(get_property("_autokol_hpFarmBase"), ":");
		if(count(hpBase) == 2 && hpBase[0].to_int() == my_turncount()) autokol_makeVolleyball();
		boolean tower = autokol_inTower();	// no zone records in the tower, which is autoscend's (autokol_inTower)
		// a fight autokol stalled for the pet (autokol_stallCombat): its rounds say nothing about how fast we kill, so
		// only the pet's heal is recorded
		boolean stalled = get_property("_autokol_stalledFight").to_boolean();
		remove_property("_autokol_stalledFight");
		if(stalled && last.result != "")
		{
			autokol_notePetHeal(my_familiar(), last.result, last.healed, last.hitRounds);
		}
		else if(last.result != "")
		{
			// the monster as autoscend's combat line names it: "Encounter: The Bonerdagon" reads as the T-Rex who ate it
			if(!tower) autokol_noteNoDamage(last.loc.to_location(), (last.monster != "" ? last.monster : last.encounter).to_monster(), last.dealt, last.result);
			if(!tower && last.result == "lost") autokol_noteLostFight(autokol_deathZone(last.loc, last.turn), last.result, last.mainstat);
			autokol_notePetHeal(my_familiar(), last.result, last.healed, last.hitRounds);	// the familiar it was fought with, until the next pre-adventure
		}
		if(last.turn > 0 && !tower)
		{
			autokol_noteRests(last.loc.to_location(), last.rests, last.mainstat);
		}
		// a free action is fine now and then, and autoscend releases its softblocks one loop at a time without a turn
		// (four, then the power-level one, on 2026-11-22); thirty loops in a row without an adventure means something's wrong
		int idle = last.turn == 0 ? get_property("_autokol_idleTurns").to_int() + 1 : 0;
		set_property("_autokol_idleTurns", idle);
		if(idle >= 30)
		{
			halt("autoscend made no adventure in " + idle + " turns in a row (see the log above for why)");
			return false;
		}
	}
	int stopAt = get_property("_autokol_stopAtTurn").to_int();
	if(stopAt > 0 && my_turncount() >= stopAt)
	{
		remove_property("_autokol_stopAtTurn");
		halt("reached turn " + stopAt);
		return false;
	}
	string why = checkDue(last.drops);
	if(why != "")
	{
		print("autostart: running the upgrade check (" + why + ").", "blue");
		if(autokol_settingUp() && !autokol_nemesisWanted()) autokol_setupCheck();	// a new account saving up after its King
		else
		{
			autokol_noteKit();		// the quest test ahead our gear and buffs can't pass yet, for the check to go for
			autokol_upgrade();
		}
		set_property("_autokol_checkDue", false);
		set_property("_autokol_lastCheckTurn", my_turncount());
	}
	// Deaths are part of how autokol works: it pushes on, fails, falls back to get what it lacked and tries again, with
	// autoscend tuned for other uses (user, 2026-11-20). autoscend counts every beaten-up this life and aborts past 10, so
	// a death in autokol's loop is taken back off the count: _autokol_beatenUpCount is the count when autoscend was
	// handed the last turn. Checked here rather than straight after the turn, so a turn that aborted is covered too.
	string handedOver = get_property("_autokol_beatenUpCount");
	int counted = get_property("auto_beatenUpCount").to_int();
	if(handedOver != "" && counted > handedOver.to_int())
	{
		print("autostart: beaten up " + (counted - handedOver.to_int()) + " time(s) last turn; taking it off autoscend's count ("
			+ counted + " back to " + handedOver + ").", "blue");
		set_property("auto_beatenUpCount", handedOver);
	}
	set_property("_autokol_beatenUpCount", get_property("auto_beatenUpCount").to_int());
	print(TURN_MARK + my_turncount() + ".", "blue");
	set_property("_autokol_turnStartMs", now_to_int());
	remove_property("_autokol_preAdvMs");
	remove_property("_auto_maximizeMs");
	remove_property("_auto_maximizeRuns");
	return true;
}

// autoscend's auto_begin up to its task loop, copied from autoscend.ash (grimwiz/autoscend tim, e5a83ffa). The one change
// is the choice script. Keep it in step with autoscend's.
void autokol_begin()
{
	// The tower's mirror can't be broken on a first ascension (wiki, The Mirror in the Tower has the View that is True),
	// and autoscend breaks it unless auto_confidence is set, so autogrim stood at it with the choice unanswered on
	// 2026-12-04. While an account has never ascended, gaze (user, 2026-12-04: "set auto confidence in autokol"); after,
	// the setting goes back, since breaking is free then. It comes first: a mirror choice left open is answered from
	// choiceAdventure1015 by the first page this function loads (on 2026-12-04 the stored 2 aborted the day there, "Choice
	// option 1015/2 is not available"), so that is set to gaze too.
	if(my_ascensions() == 0)
	{
		if(!get_property("auto_confidence").to_boolean())
		{
			set_property("auto_confidence", true);
			set_property("autokol_confidenceSet", true);
		}
		set_property("choiceAdventure1015", 1);
	}
	else if(get_property("autokol_confidenceSet").to_boolean())
	{
		set_property("auto_confidence", false);
		remove_property("autokol_confidenceSet");
	}

	auto_settings();

	if(get_auto_attack() != 0)
	{
		boolean shouldUnset = user_confirm("You have an auto attack enabled. This can cause issues. Would you like us to disable it? Will default to 'No' in 30 seconds.", 30000, false);
		if(shouldUnset)
		{
			set_auto_attack(0);
		}
		else
		{
			auto_log_warning("Okay, but the warranty is off.", "red");
		}
	}

	if(in_community() || in_gyou())
	{
		abort(`{my_path().to_string()} is no longer supported.`);
	}

	if (in_bad_moon())
	{
		boolean nope = user_confirm("Bad moon is not a thing we will ever support even if you can somehow meet the scripts minimum requirements. Do you understand?");
		string failure = (nope ? "Just no." : "Even if you don't understand, it's still no.");
		abort(failure);
	}

	if (!auto_meetsMinimumRequirements())
	{
		auto_log_warning("Minimum skill requirements to run autoscend are not met.", "red");
		if(get_property("_auto_im_cool_with_dying_a_lot").to_int() == -1)
		{
			auto_log_warning("Don't come crying to us when you get beat up.", "red");
		}
		else
		{
			auto_log_warning("Aborting to avoid dying a lot and making very little progress. To override:", "red");
			auto_log_warning("set _auto_im_cool_with_dying_a_lot = -1", "red");
			abort();
		}
	}

	LX_handleIntroAdventures(); // handle early non-combats in challenge paths.
	cli_execute("refresh all");

	if(to_string(my_class()) == "Astral Spirit")
	{
		# my_class() can report Astral Spirit even though it is not a valid class....
		//workaround for this bug specifically https://kolmafia.us/showthread.php?25579
		abort("Mafia thinks you are an astral spirit. Type \"logout\" in gCLI and then log back in afterwards. as this is needed to fix this and identify what your class actually is");
	}

	auto_log_info("Hello " + my_name() + ", time to explode!");
	auto_log_info("This is version: " + git_info("autoscend").commit + " Mafia: " + get_revision());
	auto_log_info("This is day " + my_daycount() + ".");
	auto_log_info("Turns played: " + my_turncount() + " current adventures: " + my_adventures());
	auto_log_info("Current Ascension: " + my_path().name);
	auto_log_info("You have: " + banishSources() + " banish sources, " + freeRunSources() + " free-run sources, " +
	freeKillSources() + " free kill sources, " + instaKillSources() + " insta-kill sources, " + yellowRaySources() +
	" yellow ray sources, " + copySources() + " copy sources, and " + sniffSources() + " sniff sources.");

	backupSetting("promptAboutCrafting", 0);
	backupSetting("requireBoxServants", false);
	backupSetting("breakableHandling", 4);
	backupSetting("trackLightsOut", false);
	backupSetting("autoSatisfyWithCloset", false);
	backupSetting("autoSatisfyWithCoinmasters", true);
	backupSetting("autoSatisfyWithNPCs", true);
	backupSetting("removeMalignantEffects", false);
	backupSetting("autoAntidote", 0);
	backupSetting("dontStopForCounters", true);
	backupSetting("maximizerCombinationLimit", "100000");
	backupSetting("afterAdventureScript", "scripts/autoscend/auto_post_adv.ash");
	backupSetting("choiceAdventureScript", "scripts/autokol/autokol_choice.ash");	// autokol: its choice script, which hands on to autoscend's
	backupSetting("betweenBattleScript", "scripts/autokol/autokol_pre_adv.ash");	// autokol: its pre-adventure script, which hands on to autoscend's
	backupSetting("recoveryScript", "");
	backupSetting("counterScript", "");
	if (!get_property("auto_disableExcavator").to_boolean())
	{
		backupSetting("spadingScript", "excavator.js");
	}
	backupSetting("hpAutoRecovery", -0.05);
	backupSetting("hpAutoRecoveryTarget", -0.05);
	backupSetting("mpAutoRecovery", -0.05);
	backupSetting("mpAutoRecoveryTarget", -0.05);
	// KoLmafia restores MP before any skill cast that lacks it, whatever the targets above, using these lists. Sleeping
	// on the clan sofa or resting at the campground (once free rests are gone) costs adventures: run 99 spent 4 turns
	// on the sofa to cast Cannelloni Cocoon. autoscend uses free rests itself.
	foreach prop in $strings[hpAutoRecoveryItems, mpAutoRecoveryItems]
	{
		string kept = "";
		foreach i, option in split_string(get_property(prop), ";")
		{
			if(option != "sleep on your clan sofa" && option != "rest at your campground" && option != "")
			{
				kept += (kept == "" ? "" : ";") + option;
			}
		}
		if(kept != get_property(prop))
		{
			backupSetting(prop, kept);
		}
	}
	backupSetting("manaBurningTrigger", -0.05);
	backupSetting("manaBurningThreshold", -0.05);
	backupSetting("autoAbortThreshold", -0.05);
	backupSetting("currentMood", "apathetic");
	backupSetting("logPreferenceChange", "true");
	backupSetting("logPreferenceChangeFilter", "maximizerMRUList,testudinalTeachings,auto_maximize_current");
	backupSetting("maximizerMRUSize", 0); // shuts the maximizer spam up!
	backupSetting("allowNonMoodBurning", true); // required to be true for burn cli cmd to work properly
	backupSetting("lastChanceThreshold", 1); // burn command will always use last chance skill, if we have no active buffs
	backupSetting("lastChanceBurn",""); // clear default mana burn skill so mafia doesn't attempt to cast a skill we don't currently have

	string charpane = visit_url("charpane.php");
	if(contains_text(charpane, "<hr width=50%><table"))
	{
		auto_log_info("Switching off Compact Character Mode, will resume during bedtime");
		set_property("auto_priorCharpaneMode", 1);
		visit_url("account.php?am=1&pwd=&action=flag_compactchar&value=0&ajax=0", true);
	}

	// An account's first ascension (user, 2026-12-04: "Both"): initializeSettings skips when auto_doneInitialize equals
	// my_ascensions(), and unset it reads as 0, which is also an unascended account's count. So autogrim's first run never
	// got autoscend's run defaults (55 of 92 unset, auto_hedge among them) and stopped at the Hedge Maze on 2026-12-03.
	// Marked -1, the first launch initializes as on any later ascension.
	if(my_ascensions() == 0 && get_property("auto_doneInitialize") == "") set_property("auto_doneInitialize", -1);
	initializeSettings(); // sets properties (once) for the entire run (all paths).
	pathDroppedCheck();		//detects path changing. such as due to being dropped. and reinitialize appropriate settings

	initializeSession(); // sets properties for the current session (should all be reset when we're done)

	if(my_familiar() == $familiar[Stooper] && pathAllowsChangingFamiliar())
	{
		auto_log_info("Avoiding stooper stupor...", "blue");
		familiar fam = (is100FamRun() ? get_property("auto_100familiar").to_familiar() : findNonRockFamiliarInTerrarium());
		use_familiar(fam);
	}

	// =================================================
	// Actually doing stuff should start from here down.
	// =================================================

	// autokol's baseline (its regen caps) rebuilt before the day's first maximize: a stale one from a run that stopped is
	// otherwise worn first (on 2026-12-20 a cap format the maximizer refuses stopped grimwiz's restart here)
	autokol_applyNeeds();
	resetMaximize(); // initializeDay calls equipBaseline for some reason so this is needed until it is refactored.
	// a telegram in hand is read by initializeDay itself, so that isn't a guess
	string necklace = item_amount($item[telegram from Lady Spookyraven]) > 0 ? "telegram" : get_property("questM20Necklace");
	initializeDay(my_daycount());
	autokol_undoTelegramGuess(necklace);
	handlePulls(my_daycount());

	dailyEvents(); // All once-per-day stuff (which doesn't spend adventures) should go in here
}

// Seals at bedtime (user, 2026-11-22: "meat spent on seals should be equivalent or better than spending on better food
// and having stats by fighting"). Vanilla bedtime summons up to 5 seals a day for their stats while it has 4,500 Meat
// (auto_bedtime.ash), buying each one's figurine and candles. The same Meat spent on better food buys turns at a turn's
// value (autokol_turnValue), and each turn is a fight's stats, so a seal is worth it when its stats, in fights, times a
// turn's value is at least what it costs. Only stats are counted for the turns: they also bring Meat and quest progress.
// On 2026-11-22 an armored seal (1,425 Meat) gave grimwiz 35 Muscle substats against 29 from an ordinary fight.
float autokol_sealFights = 35.0 / 29.0;	// a seal's stats, in ordinary fights

// What the seal vanilla bedtime would summon next costs, at the guild store's price: the figurine and the candles it buys.
// The ancient seal (day 1) has its figurine made from a hermit trade, so only its candles are counted.
int autokol_sealCost()
{
	int candle = npc_price($item[seal-blubber candle]);
	if(my_daycount() == 1 && my_level() >= 6 && isHermitAvailable()) return 3 * candle;
	if(my_level() >= 9) return npc_price($item[figurine of an armored seal]) + 10 * candle;
	if(my_level() >= 5) return npc_price($item[figurine of a Cute Baby Seal]) + 5 * candle;
	return npc_price($item[figurine of a Wretched-Looking Seal]) + candle;
}

// How many of today's seals are worth their Meat, each one judged with the Meat left after buying the ones before it.
int autokol_sealsWorthSummoning()
{
	if(my_class() != $class[Seal Clubber] || inAftercore()) return 5;	// vanilla's own rules apply
	int cost = autokol_sealCost();
	if(cost <= 0) return 5;		// no guild store price: leave it to vanilla, which can't buy them either
	int left = 5 - get_property("_sealsSummoned").to_int();
	int meat = my_meat();
	int worth = 0;
	string why = "";
	while(worth < left)
	{
		float value = autokol_sealFights * autokol_turnValue(meat);
		if(value < cost)
		{
			why = "a seal costs " + cost + " Meat and its stats are worth " + value.to_int() + " in turns of better food";
			break;
		}
		worth += 1;
		meat -= cost;
	}
	if(worth < left)
	{
		print("autokol: summoning " + worth + " of the " + left + " seals left today: " + why + ".", "blue");
	}
	return worth;
}

// Milk of magnesium we can't afford (user, 2026-12-31: "skip the milk"). Out of Ronin vanilla autoscend buys one before a
// meal and at bedtime, and aborts when it costs more than the Meat on hand ("Don't have enough meat to restock, big sad"):
// that stopped autogrim1 at turn 179 with 563 Meat, 9 adventures and nothing eaten. The fork goes without it.
boolean autokol_milkTooDear()
{
	item milk = $item[milk of magnesium];
	return can_interact() && item_amount(milk) == 0 && !get_property("_milkOfMagnesiumUsed").to_boolean()
		&& !get_property("milkOfMagnesiumActive").to_boolean() && auto_mall_price(milk) > my_meat()
		&& !(item_amount($item[glass of goat's milk]) > 0 && have_skill($skill[Advanced Saucecrafting]));	// autoscend makes it
}

// Out of Ronin autoscend buys a meal or drink a shop sells through a mall search (auto_buyUpTo's price limit), which on
// autogrim1 finds nothing: the Typical Tavern's beer failed all 15 times over two days and stopped it at turn 228 with 8
// liver free. So when that's the next thing autoscend would have, it's bought straight from its shop first, as restores
// are (autokol_buyRestorer), and autoscend finds it held (user, 2026-12-31, yes to "buys it straight from that shop
// first"). Only when consumeStuff() is about to consume: its own test of the adventures left.
void autokol_buyShopMeal()
{
	if(!can_interact() || my_adventures() >= max(10, 1 + auto_advToReserve())) return;
	ConsumeAction next = auto_findBestConsumeAction();
	if(next.it == $item[none] || next.howToGet != AUTO_OBTAIN_BUY) return;
	int price = npc_price(next.it);
	if(price <= 0 || price > my_meat()) return;
	int had = item_amount(next.it);
	autokol_buyRestorer(1, next.it);
	print("autokol: " + (item_amount(next.it) > had ? "bought" : "couldn't buy") + " autoscend's next meal or drink, " + next.it + ", from its shop for "
		+ price + " Meat.", "blue");
}

// Autoscend's consumeStuff(), or its doBedtime() (whose answer this returns), with the milk marked as used for the call
// when it's too dear. _autokol_milkCall stays true if a call that could still buy it aborts (autokol_noteMilkAbort).
boolean autokol_withoutDearMilk(boolean bedtime)
{
	boolean skip = autokol_milkTooDear();
	boolean done = false;
	set_property("_autokol_milkCall", !skip);
	if(skip) set_property("_milkOfMagnesiumUsed", true);
	try
	{
		if(bedtime) done = doBedtime();
		else
		{
			autokol_buyShopMeal();
			consumeStuff();
		}
		remove_property("_autokol_milkCall");
	}
	finally
	{
		if(skip) set_property("_milkOfMagnesiumUsed", false);
	}
	return done;
}

// The food bought first can leave too little for milk we could afford before it, and autoscend then aborts after all.
// The milk is too dear now, so running again goes without it.
boolean autokol_noteMilkAbort()
{
	if(!get_property("_autokol_milkCall").to_boolean()) return false;
	remove_property("_autokol_milkCall");
	if(!autokol_milkTooDear() || !autokol_firstAbort(my_turncount() + "@milk")) return false;
	print("autokol: autoscend stopped as it can't afford milk of magnesium with " + my_meat() + " Meat, so autokol goes without it.", "blue");
	return true;
}

// autoscend's day as its auto_begin plays it, with autokol_betweenTurns before each turn of the task loop.
void autokol_play()
{
	autokol_begin();
	// autoscend aborts when a zone has had over 50 turns (adventureFailureHandler), except its power-levelling zones;
	// autokol's farming zones are treated the same, by autoscend's own override, for the session (user, 2026-11-22)
	set_property("_auto_override_tooManyAdv", 2000000000);

	// Try to consume something if not enough adventures to get going
	if(!auto_unreservedAdvRemaining())
	{
		autokol_withoutDearMilk(false);
	}

	while(autokol_betweenTurns())
	{
		set_property("_autokol_inTurn", true);
		boolean more = autokol_doTasks();	// autoscend's doTasks() with autokol's task list (autokol_tasks.ash)
		set_property("_autokol_inTurn", false);
		if(!more)
		{
			break;
		}
		autokol_withoutDearMilk(false);
	}
	// After the King the day's turns are still played (user, 2026-12-28: "you'd never ascend without using your days
	// turns otherwise you'd waste them. autokol should continue with nemesis if the king has been freed, and with the sea
	// if the nemesis quest is completed, and if gear is missing then all the way to collect the missing gear otherwise
	// just farm the sea"), with a turn limit or without: the rest of the Nemesis first, a step a turn
	// (autokol_nemesisStep), then the sea ("autosea farm": its quest goes past the boot only for an item we don't own,
	// then it farms). Under AUTOKOL_SEA_MEAT, or while the Nemesis waits for its assassins, the turns farm Meat in
	// autokol's own Meat zone. An account's first King comes with more to save for (autokol_seaMeat, "Setting up a new
	// account" in autokol_upgrade.ash). The Nemesis comes first whenever the King falls, in the middle of a run too: on 2026-12-27 autogrim
	// freed the King partway through 50 turns and spent the rest in The Oasis, with the Nemesis waiting for the next
	// start (user: "it should have either stopped or started on nemesis").
	if(inAftercore())
	{
		boolean limited = get_property("_autokol_stopAtTurn").to_int() > my_turncount();
		// zones that played no turn with adventures in hand: McMillicancuddy's Farm says "Nothing more to do here today"
		// once its ducks are used up (2026-12-04), and opens again tomorrow
		boolean[location] closed;
		boolean nemesis = autokol_nemesisWanted();
		item marty = autokol_martyWant();		// a weapon to earn from Marty, once the Nemesis is done or waiting (user, 2026-12-30)
		boolean dungeon = autokol_dailyDungeonWanted();		// the day's dungeon first, once (autokol_dailyDungeon)
		string waiting = "";		// what the Nemesis was waiting on when a step could do nothing (autokol_nemesisWaitingOn)
		while(autokol_betweenTurns())
		{
			if(dungeon && my_adventures() > 0)
			{
				dungeon = false;
				resetState();		// as autokol_nemesisStep: autoscend's loop no longer does it after the King
				set_property("_autokol_inTurn", true);
				int spent = autokol_dailyDungeon("autokol", limited ? get_property("_autokol_stopAtTurn").to_int() - my_turncount() : -1);
				set_property("_autokol_inTurn", false);
				if(spent > 0) continue;
			}
			// With the Nemesis done the turns go to the sea, unless Meat is short: then they farm Meat first (user,
			// 2026-12-27: "After nemesis it's generally time to go to the sea not meatfarm", "we don't want to go to the
			// sea with less than" 20,000 Meat). A Nemesis still waiting for its assassins farms Meat: they don't come
			// underwater. autosea is run by main, once autokol's settings are put back; the diet and bedtime are its own.
			autokol_setupStore();
			if(!autokol_nemesisWanted() && marty == $item[none] && my_meat() >= autokol_seaMeat() && autokol_seaReady())
			{
				if(autokol_settingUp()) set_property("autokol_setupSea", my_ascensions());
				string sea = "autosea farm" + (limited ? " " + (get_property("_autokol_stopAtTurn").to_int() - my_turncount()) : "");
				set_property("_autokol_seaCommand", sea);
				print("autokol: after the King and the Nemesis, with " + my_meat() + " Meat: on to the sea (" + sea + ").", "blue");
				break;
			}
			// out of adventures with stomach or liver left: autoscend's consumeStuff does nothing after the King, so the
			// shared aftercore diet, autokol_diet.ash with Fishy off (was `autosea diet`) (user, 2026-12-04: "autogrim should not stop as out of turns or zones as
			// it has liver"; on 2026-12-04 it stopped at 0 adventures with 14 liver left, after closing 30 zones that had played no turn only for want of adventures)
			if(my_adventures() == 0)
			{
				autokol_dietScript = "autokol";
				autokol_diet();
				if(my_adventures() == 0) break;	// nothing left worth eating or drinking: bedtime
			}
			// an assassin beaten while farming Meat brings the island's map: the Nemesis is asked again when that changes
			if(!nemesis && waiting != "" && waiting != autokol_nemesisWaitingOn()) nemesis = autokol_nemesisWanted();
			if(nemesis)
			{
				set_property("_autokol_inTurn", true);
				nemesis = autokol_nemesisStep() && autokol_nemesisWanted();
				set_property("_autokol_inTurn", false);
				if(!nemesis) waiting = autokol_nemesisWaitingOn();
				continue;		// a step it couldn't take played no turn: on to the Meat farm, or out
			}
			// Marty's Quest before the sea, with the Meat the sea would want (user, 2026-12-28: "if gear is missing then all the
			// way to collect the missing gear"). A step it can't take leaves it for this start.
			if(marty != $item[none] && my_meat() >= autokol_seaMeat())
			{
				resetState();		// as autokol_nemesisStep: autoscend's loop no longer does it after the King
				set_property("_autokol_inTurn", true);
				boolean played = autokol_martyTurn(marty);
				set_property("_autokol_inTurn", false);
				if(!played || autokol_martyDone()) marty = $item[none];
				continue;
			}
			location zone = autokol_bestZone("meat", closed);
			if(zone == $location[none]) break;
			if(get_property("_autokol_meatFarmZone") != zone.to_string())
			{
				print("autokol: after the King, farming Meat in " + zone + " (about " + round(autokol_zoneMeatPerTurn(zone)) + " a turn).", "blue");
				set_property("_autokol_meatFarmZone", zone.to_string());
			}
			set_property("_autokol_inTurn", true);
			// whether an adventure happened, by autoscend's autoAdv (adv1, or a new encounter or turn),
			// not my_turncount() before and after: a choice skipped on the Airship ("Hammering the Armory", turn 2319 on
			// 2026-12-04) used a turn the count hadn't caught up with yet, and the zone was closed for the run
			boolean played = autokol_settingUp() ? autokol_setupFarmTurn(zone) : autokol_fallbackAdventure(zone);
			set_property("_autokol_inTurn", false);
			if(!played)
			{
				print("autokol: " + zone + " played no turn, so the next Meat zone.", "blue");
				closed[zone] = true;
			}
		}
		// on to the sea: the rest of the day, its diet and its bedtime are autosea's
		if(get_property("_autokol_seaCommand") != "")
		{
			return;
		}
	}
	if(get_property("_autokol_halt").to_boolean())
	{
		return;
	}

	if(inAftercore())
	{
		autokol_outOfRoninTasks();	// empties Hagnk's first (autokol_emptyStorageWhenFree); doTasks stops before it when overdrunk
	}
	int sealsAllowed = autokol_sealsWorthSummoning();
	int sealsBefore = get_property("_sealsSummoned").to_int();
	int sealsSet = max(sealsBefore, 5 - sealsAllowed);	// vanilla bedtime summons while _sealsSummoned < 5
	set_property("_sealsSummoned", sealsSet);
	boolean bedtime = false;
	try
	{
		bedtime = autokol_withoutDearMilk(true);
		if(bedtime)
		{
			while(autokol_gearPull(true)) {}	// spare pulls: the best gear worth a pull first, then Meat
			autokol_sparePullsForMeat();	// after bedtime's own pulls (the grimwiz fork did this in its bedtime)
			auto_log_info("Done for today (" + my_daycount() + "), beep boop");
		}
	}
	finally
	{
		// put the real count back: the seals bedtime did summon, on top of the day's own
		set_property("_sealsSummoned", sealsBefore + max(0, get_property("_sealsSummoned").to_int() - sealsSet));
	}
	// Only a bedtime that ran ends the day (user, 2026-11-25): on turn 936 grimwiz's ran out of tasks with 51 adventures
	// left, bedtime stopped itself ("Still adventurous!"), and the day-done mark kept every later autostart from playing.
	if(!bedtime)
	{
		print("autostart: autoscend stopped at turn " + my_turncount() + " with " + my_adventures()
			+ " adventures left and bedtime didn't run, so the day isn't over.", "blue");
		return;
	}
	print("autostart: autoscend finished its day at turn " + my_turncount() + ".", "blue");
}

// autoscend's safe_preference_reset_wrapper: its settings are put back however the day ends, an abort included.
void autokol_playWrapped(int level)
{
	if(level <= 0)
	{
		set_property("_autokol_playing", true);		// cleared only by a normal finish (see main)
		autokol_play();
		remove_property("_autokol_playing");
		return;
	}
	try
	{
		autokol_playWrapped(level - 1);
	}
	finally
	{
		restoreAllSettings();
		if(level == 1 && get_property("_autokol_inTurn").to_boolean())
		{
			set_property("_autokol_inTurn", false);
			print("autostart: autoscend stopped during a turn; its reason is in the CLI output just above.", "blue");
			// the task autoscend stopped in, for the turn's report (autokol_deathZone): the handlers below clear
			// _autokol_currentTask, and _autokol_lastTask is set only when a task returns
			set_property("_autokol_abortedTask", my_turncount() + "|" + get_property("_autokol_currentTask"));
			// the lost fight before the ghost check: autokol_noteAbortedTurn clears the task even when the abort isn't its own,
			// and the lost fight then had no task (2026-12-23: autogrim's day stopped at the Bonerdagon with 17 turns left)
			if(autokol_noteHeldAbort() || autokol_noteGaveUpFight() || autokol_noteLostFightAbort() || autokol_noteAbortedTurn() || autokol_noteRestoreFailure() || autokol_noteDearItem() || autokol_noteAmnesia()
				|| autokol_noteGaveUpFreeFight() || autokol_noteQuestTurnCap() || autokol_noteRefusedAbort())
			{
				set_property("_autokol_restart", true);		// an abort autokol works around: run again
			}
		}
		// outside a turn: milk we can't afford, and a given-up fight (bedtime's free fights), are worked around
		else if(level == 1 && get_property("_autokol_playing").to_boolean() && (autokol_noteMilkAbort() || autokol_noteGaveUpFreeFight()))
		{
			set_property("_autokol_restart", true);
		}
		// autoscend's pre- and post-adventure wrappers set auto_interrupt when their script fails, as a restore failure
		// there does, and its next loop then aborts on the flag alone. Worked around, that failure is handled, so the
		// flag goes (user, 2026-11-27: "clear auto interrupt when that failure is handled"). On 2026-11-27 autogrim's
		// post-adventure restore failure at turn 1143 was worked around, and the flag then stopped the day on the run again.
		if(level == 1 && get_property("_autokol_restart").to_boolean())
		{
			set_property("auto_interrupt", false);
		}
	}
}

// Plays the day in one call. The driver (run_autokol_daily) calls it again only when it stopped on an abort autokol
// works around (_autokol_restart, set by autokol_noteAbortedTurn); any other stop ends the day there, with the error
// above it in the log (user, 2026-11-23: "there should not be a numbered set of restarts, just run it once and restart
// if the exits are understood to be where we have to work around autoscend aborting"). A crash that repeated before
// any turn restarted about 140 times on grimwiz that day under the old fixed count.
// `autokol N` plays N adventures (user, 2026-11-26: "you should be able to log in and use 'autokol 10'"). Asking for
// turns clears a stop from an earlier run today (the turn limit or no progress), as the driver does before its call.
// Arguments as autoscend's main takes them, so a bare `autokol` asks for nothing.
// `autokol ascend` (user, 2026-11-29: "use a command line argument to trigger it because we havent worked out when its
// good to do automatically"): skills to perm in hand, Instant Karma discarded, then Valhalla: perms, the astral shirt,
// the deli's food/drink/spleen pick, then the new class and moon. The picks come from properties until the design
// (designs/autokol.md, Priorities) chooses them: autokol_ascendPerms (names, "|" between), autokol_ascendDeli,
// autokol_ascendClass, autokol_ascendSign. Run again from Valhalla, it carries on there. Hardcore (user, 2026-12-02: "I
// think I'll try my first hardcore, I'll perm saucestorm and coccoon"): autokol_ascendPermType=hardcore perms them
// hardcore (afterlife.php action=hcperm; a skill already softcore-permed costs the 100 Karma difference), and
// autokol_ascendType=hardcore reincarnates into a hardcore run (its asctype read from the reincarnation form). Both
// default to softcore.
// (not a visit to afterlife.php: outside Valhalla KoLmafia reports that as an error). Logged in again in Valhalla,
// KoLmafia still reports the old class, so the jump is recorded (autokol_valhallaAt, the ascension number).
boolean autokol_inValhalla()
{
	return to_string(my_class()) == "Astral Spirit" || get_property("autokol_valhallaAt") == get_property("knownAscensions");
}

// A perm pick: "Skill" takes autokol_ascendPermType; "Skill:hc" or "Skill:sc" sets its own (user, 2026-12-09: a hardcore
// pick and softcore perms in one Valhalla).
skill autokol_permSkill(string name)
{
	return (name.ends_with(":hc") || name.ends_with(":sc") ? name.substring(0, length(name) - 3) : name).to_skill();
}

boolean autokol_permHardcore(string name)
{
	if(name.ends_with(":hc")) return true;
	if(name.ends_with(":sc")) return false;
	return get_property("autokol_ascendPermType").to_lower_case() == "hardcore";
}

void autokol_ascend()
{
	string[int] perms = split_string(get_property("autokol_ascendPerms"), "\\|");
	item deli = get_property("autokol_ascendDeli").to_item();
	class next = get_property("autokol_ascendClass").to_class();
	string sign = get_property("autokol_ascendSign");
	string[int] signs = {"", "Mongoose", "Wallaby", "Vole", "Platypus", "Opossum", "Marmot", "Wombat", "Blender", "Packrat"};
	int signId = 0;
	foreach i, s in signs if(s != "" && s.to_lower_case() == sign.to_lower_case()) signId = i;
	if(get_property("autokol_ascendPerms") == "" || deli == $item[none] || next == $class[none] || signId == 0)
	{
		abort("autokol ascend: set autokol_ascendPerms, autokol_ascendDeli, autokol_ascendClass and autokol_ascendSign first.");
	}

	if(!autokol_inValhalla())
	{
		if(!get_property("kingLiberated").to_boolean()) abort("autokol ascend: the King isn't free yet.");
		// things to perm: a perm pick of this class that isn't known yet is bought from the guild
		foreach i, name in perms
		{
			skill sk = autokol_permSkill(name);
			if(sk == $skill[none]) abort("autokol ascend: no skill called " + name + ".");
			if(!have_skill(sk) && sk.class == my_class() && sk.level <= my_level() && sk.traincost > 0)
			{
				print("autokol ascend: buying " + sk + " from the guild for " + sk.traincost + " Meat, to perm it.", "blue");
				visit_url("guild.php?action=buyskill&skillid=" + (sk.to_int() % 1000), true);
			}
			if(!have_skill(sk)) abort("autokol ascend: " + sk + " isn't known, so it can't be permed.");
		}
		autokol_getCubeling();	// the last chance to have it for the next run
		// the next run's food and drink, made before the jump (user, 2026-12-20: "doing it by hand is apparently
		// unreliable": life 118 started without it). Once an ascension, so a rerun after an abort doesn't buy it twice.
		if(get_property("autokol_prevalhallaDone") != get_property("knownAscensions"))
		{
			set_property("autokol_prevalhallaDone", get_property("knownAscensions"));
			autokol_prevalhalla(true, 0);
		}
		// Instant Karma is worth 11 Karma discarded (never eaten: memory karma-priority)
		int karma = item_amount($item[Instant Karma]);
		for n from 1 to karma
		{
			visit_url("inventory.php?which=1&action=discard&pwd=" + my_hash() + "&whichitem=" + $item[Instant Karma].to_int() + "&ajax=1");
		}
		if(item_amount($item[Instant Karma]) > 0) abort("autokol ascend: the Instant Karma wasn't discarded.");
		print("autokol ascend: discarded " + karma + " Instant Karma; banked Karma " + get_property("bankedKarma") + ". Jumping.", "blue");
		string jump = visit_url("ascend.php?action=ascend&confirm=on&confirm2=on", true);
		if(!autokol_inValhalla() && !jump.contains_text("afterlife.php")) abort("autokol ascend: the jump didn't reach Valhalla.");
		set_property("autokol_valhallaAt", get_property("knownAscensions"));
	}

	visit_url("afterlife.php?action=pearlygates");
	// perms and shopping once a Valhalla, so a rerun from Valhalla doesn't buy a second shirt or deli item
	if(get_property("autokol_valhallaShopped") != get_property("knownAscensions"))
	{
		set_property("autokol_valhallaShopped", get_property("knownAscensions"));
		foreach i, name in perms
		{
			skill sk = autokol_permSkill(name);
			boolean hc = autokol_permHardcore(name);
			string page = visit_url("afterlife.php?action=" + (hc ? "hcperm" : "scperm") + "&whichskill=" + sk.to_int(), true);
			print("autokol ascend: " + (hc ? "hardcore" : "softcore") + " perm " + sk + ": " + (page.contains_text("enough Karma") ? "not enough Karma" : "done")
				+ " (banked Karma " + get_property("bankedKarma") + ")", "blue");
		}
		visit_url("afterlife.php?action=buyarmory&whichitem=" + $item[astral shirt].to_int(), true);
		visit_url("afterlife.php?action=buydeli&whichitem=" + deli.to_int(), true);
		print("autokol ascend: astral shirt and " + deli + " taken (banked Karma " + get_property("bankedKarma") + ").", "blue");
	}

	// keep the gender the reincarnation form already has selected (<select name=gender><option selected value=1>)
	string form = visit_url("afterlife.php?place=reincarnate");
	int at = form.index_of("name=gender");
	matcher g = create_matcher("<option selected value=\"?(\\d)", at < 0 ? "" : form.substring(at, form.index_of("</select>", at)));
	if(!g.find()) abort("autokol ascend: couldn't read the gender from the reincarnation form; stopping in Valhalla.");
	// the ascension type: Normal (softcore) is asctype 2; hardcore's value is read from the form's own asctype dropdown
	boolean hardcore = get_property("autokol_ascendType").to_lower_case() == "hardcore";
	string asctype = "2";
	if(hardcore)
	{
		asctype = "";
		// <select id='hc' name=asctype ...><option value=3 >Hardcore</option></select>
		matcher pick = create_matcher("(?is)<select[^>]*name=[\"']?asctype.*?</select>", form);
		if(pick.find())
		{
			matcher v = create_matcher("(?i)<option[^>]*value=[\"']?(\\d+)[^>]*>\\s*Hardcore", pick.group(0));
			if(v.find()) asctype = v.group(1);
		}
		if(asctype == "") abort("autokol ascend: couldn't find Hardcore on the reincarnation form; stopping in Valhalla.");
	}
	print("autokol ascend: reincarnating as a " + next + " under the " + signs[signId] + " sign, Standard, "
		+ (hardcore ? "hardcore" : "softcore") + ".", "blue");
	visit_url("afterlife.php?action=ascend&confirmascend=1&whichsign=" + signId + "&gender=" + g.group(1) + "&whichclass="
		+ next.to_int() + "&whichpath=" + $path[Standard].id + "&asctype=" + asctype + "&nopetok=1&noskillsok=1&lamepathok=1&lamesignok=1&pwd", true);
	if(my_class() != next) abort("autokol ascend: still in Valhalla after reincarnating (class " + my_class() + "); check the form by hand.");
	remove_property("autokol_valhallaAt");
	print("autokol ascend: reincarnated: " + my_class() + ", " + my_sign() + ", " + my_path() + ".", "blue");
}

void main(string... args)
{
	// KoLmafia may pass "prevalhalla make 100000" as one argument or several: split it here (as autosea does)
	string[int] input;
	foreach i, a in args
	{
		matcher m = create_matcher("\\S+", a);
		while(m.find()) input[count(input)] = m.group(0);
	}
	if(count(input) > 0 && input[0] == "ascend")
	{
		autokol_ascend();
		return;
	}
	if(count(input) > 0 && input[0] == "speedprep")
	{
		autokol_speedprep();
		return;
	}
	if(count(input) > 0 && input[0] == "prevalhalla")
	{
		boolean make = count(input) > 1 && input[1] == "make";
		int budget = count(input) > (make ? 2 : 1) ? input[make ? 2 : 1].to_int() : 0;
		autokol_prevalhalla(make, budget);
		return;
	}
	int turns = count(input) > 0 ? input[0].to_int() : 0;
	if(turns > 0)
	{
		remove_property("_autokol_halt");
		remove_property("_autokol_idleTurns");
		set_property("autostart_stopAfterTurns", turns);
	}
	remove_property("_autokol_restart");
	if(autokol_dayOver())
	{
		print("autostart: the day is over (" + my_adventures() + " adventures, fullness " + my_fullness() + "/" + fullness_limit()
			+ ", drunkenness " + my_inebriety() + "/" + inebriety_limit() + ").", "blue");
		return;
	}
	if(get_property("_autokol_halt").to_boolean())
	{
		return;
	}
	finishLeftoverFight();

	if(get_property("kingLiberated").to_boolean())
	{
		// The Nemesis is the aftercore step before Valhalla, for its Instant Karma (user, 2026-11-25: "after killing the
		// king and emptying hagnk it should continue to get the 11 karma from the nemesis boss"). The run gets as far as
		// the cave (autokol_nemesisTask); the island, the lava maze and the boss are autokol_nemesis.ash, played a step
		// at a time from autokol_play's turn loop (user, 2026-12-27: "migrate the nemesis.ash functionality to autokol
		// so that the separate nemesis.ash script can be dropped"), so a turn limit holds for them too.
		// what autokol does once Ronin ends (the shopping list and stock for the next run) runs in its turn loop, which
		// this branch never reached before: on 2026-12-02 grimwiz freed the King, ran the Nemesis and autosea and ascended
		// without it (auto_shoppingListBought still at 110 in run 111)
		autokol_outOfRoninTasks();	// empties Hagnk's first
		// A turn limit counts from here (user, 2026-12-05: "there should be a turn limit, in case it runs away").
		int limit = get_property("autostart_stopAfterTurns").to_int();
		if(limit > 0)
		{
			remove_property("autostart_stopAfterTurns");
			set_property("_autokol_stopAtTurn", my_turncount() + limit);
			print("autostart: stopping after " + limit + " adventures, at turn " + (my_turncount() + limit) + ".", "blue");
		}
		// one setting for the whole Nemesis, in the run and after the King (user, 2026-12-02: "remove the tatoo check, just
		// have it gated by variable", "one variable only"): auto_nemesisInRun (autokol_nemesisInRun), an unstarted quest too
		// (user, 2026-12-04). With it the Nemesis comes first; then the sea, or Meat farming while Meat is short. All of
		// it is in autokol_play, after autoscend's own tasks run out, with a turn limit or without.
		print("autostart: the King is free, so on to " + (autokol_nemesisWanted() ? "the Nemesis." : "the sea."), "blue");
	}
	if(!get_property("_autokol_dayStarted").to_boolean())
	{
		startDay();
	}

	// For trying things by hand: `set autostart_stopAfterTurns = N` (on its own line) before a run stops after N
	// adventures, leaving the rest of the day's. It's used up when read, so the scheduled run plays in full.
	int stopAfter = get_property("autostart_stopAfterTurns").to_int();
	if(stopAfter > 0)
	{
		remove_property("autostart_stopAfterTurns");
		set_property("_autokol_stopAtTurn", my_turncount() + stopAfter);
		print("autostart: stopping after " + stopAfter + " adventures, at turn " + (my_turncount() + stopAfter) + ".", "blue");
	}

	// what autoscend's main does before its wrapper
	backupSetting("printStackOnAbort", true);
	if(!autoscend_migrate() && !user_confirm("autoscend might not have upgraded from a previous version correctly, do you want to continue? Will default to true in 10 seconds.", 10000, true))
	{
		abort("User aborted script after failed migration.");
	}
	autokol_logStats("autokol", "start");
	try
	{
		autokol_playWrapped(3);
	}
	finally
	{
		autokol_logStats("autokol", "stop");
		autokol_restoreMlLimit();	// a zone's ML cap is for its own turns (autokol_applyZoneMlCap), not overnight
		// still set: autokol_play didn't finish, so an abort or a script error ended it
		if(get_property("_autokol_playing").to_boolean())
		{
			remove_property("_autokol_playing");
			if(get_property("_autokol_restart").to_boolean())
			{
				print("autostart: that stop is one autokol works around, so autostart runs again.", "blue");
			}
			else
			{
				set_property("_autokol_halt", true);
				print("autostart: stopped by something autokol doesn't work around (the error is above), so the day stops here.", "red");
			}
		}
	}
	// the sea after the Nemesis (autokol_play), now autokol's settings are put back
	string sea = get_property("_autokol_seaCommand");
	remove_property("_autokol_seaCommand");
	if(sea != "")
	{
		cli_execute(sea);
	}
}
