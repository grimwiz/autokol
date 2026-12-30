script "autokol_choice.ash";
since r29000;
import <autoscend/auto_choice_adv.ash>
import <autokol/autokol_common.ash>

// autokol's choice-adventure script: autostart points choiceAdventureScript here once autoscend's setup has run. It takes
// autokol's non-combat pick when one applies and hands every other choice to autoscend's own auto_run_choice, so
// autoscend itself stays unchanged.

// A non-combat pick (auto_ncPick: "choice:option" steps separated by commas, the last "choice:option:item id"), set by
// autokol's check when the part it farms for comes from a non-combat in auto_farmZone. It's taken only while the farm
// fallback adventures there (_auto_fallbackZone, this turn or the last), so every other visit, and every quest's choice,
// stays autoscend's own (user, 2026-11-19). An option that gave nothing this time, such as a reward already taken today,
// goes in the day's _auto_ncPickSpent, which autokol's next check plans without.
boolean autokol_ncPickChoice(int choice, string[int] options)
{
	string pick = get_property("auto_ncPick");
	if(pick == "" || my_location() != get_property("auto_farmZone").to_location()
		|| available_amount(get_property("auto_farmItem").to_item()) > 0)
	{
		return false;
	}
	string[int] marker = split_string(get_property("_auto_fallbackZone"), "@");
	if(count(marker) < 2 || marker[0].to_location() != my_location() || my_turncount() - marker[1].to_int() > 1)
	{
		return false;
	}
	foreach i, step in split_string(pick, ",")
	{
		string[int] f = split_string(step, ":");
		if(count(f) < 2 || f[0].to_int() != choice)
		{
			continue;
		}
		int option = f[1].to_int();
		if(!(options contains option))
		{
			return false;		// not offered this time: autoscend chooses
		}
		item want = count(f) > 2 ? f[2].to_int().to_item() : $item[none];
		int before = item_amount(want);
		auto_log_info("Choice " + choice + ": taking option " + option + (want == $item[none] ? " towards autokol's non-combat pick." : " for " + want + " (autokol's non-combat pick)."), "blue");
		run_choice(option);
		if(want != $item[none] && item_amount(want) <= before)
		{
			string spent = get_property("_auto_ncPickSpent");
			set_property("_auto_ncPickSpent", spent + (spent == "" ? "" : ",") + choice + ":" + option);
			auto_log_info("Choice " + choice + " option " + option + " gave no " + want + " this time, so autokol plans without it today.", "blue");
		}
		return true;
	}
	return false;
}

// Tree's Last Stand (504): autoscend's handler sells every bar skin, but we never sell all of something (user,
// 2026-11-21), and a bar skin is half a Barskin Tent. So sell them one at a time (option 1) down to one, then do the
// rest of autoscend's handler: the spooky sapling while the temple needs it, then leave.
boolean autokol_treesLastStand(int choice)
{
	if(choice != 504 || item_amount($item[bar skin]) == 0)
	{
		return false;
	}
	while(item_amount($item[bar skin]) > 1)
	{
		int before = item_amount($item[bar skin]);
		run_choice(1);		// sell one bar skin (doesn't leave the choice)
		if(item_amount($item[bar skin]) >= before) break;
	}
	if(!hidden_temple_unlocked() && item_amount($item[Spooky Sapling]) == 0 && my_meat() > 100)
	{
		run_choice(3);		// the spooky sapling (doesn't leave the choice)
	}
	run_choice(4);			// leave
	return true;
}

// Add an E-Mail Address (632): shown instead of the mall and other multiplayer features to an account without one. Its
// only option is the e-mail form, so walk away; the mall search then finds nothing (from the fork, user 2026-11-22).
boolean autokol_noEmailChoice(int choice)
{
	if(choice != 632) return false;
	visit_url("main.php");
	return true;
}

// The Last Stand (173 as a hippy, 174 as a frat boy), with 999 dead on both sides: attack The Man (either boss does) and
// use the flaregun as the first action, which wins the fight for the Order of the Silver Wossname. Beating the boss
// without it loses the medal, so it's used here, not left to the combat script. autogrim's day stopped at this choice on
// 2026-12-27: nothing answered it.
boolean autokol_lastStandChoice(int choice)
{
	if(!($ints[173, 174] contains choice) || item_amount($item[flaregun]) == 0) return false;
	run_choice(2, false);
	throw_item($item[flaregun]);
	if(current_round() > 0) run_combat();
	return true;
}

// Allow 6-8 Weeks For Delivery (439), the snail in the Turtle Tamer's Outer Compound on the Nemesis' island: one option,
// and every page there shows it until it's taken (nemesis fork b2d802c, 2026-11-29). autoscend doesn't know it.
boolean autokol_snailChoice(int choice)
{
	if(choice != 439) return false;
	run_choice(1);
	return true;
}

// Marty's Quest (autokol_martyTurn): the swamp's three forks take the way not opened yet, and the maze in Swamp Beaver
// Territory (702) goes where the shrunken navigator head faces, then "And then..." to the fight. The head turns afresh at
// each page (wiki_cache No_Corn,_Only_Thorns.md); without it the maze can't be passed, so any way out will do.
boolean autokol_martyChoice(int choice, string[int] options, string page)
{
	string[int] ways = {696: "Dark,Wildlife", 697: "Corpse,Wizard", 698: "Beaver,Village"};
	if(ways contains choice)
	{
		string first = ways[choice].split_string(",")[0];
		run_choice(get_property("marais" + first + "Unlock").to_boolean() ? 2 : 1);
		return true;
	}
	if(choice != 702) return false;
	int pick = 1;
	matcher faces = create_matcher("(?i)(?:facing|to face|to indicate)(?:\\s|<[^>]*>)+(north|east|south|west)", page);
	string way = faces.find() ? faces.group(1).to_lower_case() : "";
	foreach opt, text in options
	{
		string t = text.to_lower_case();
		if(t.contains_text("and then") || (way != "" && t.contains_text(way))) pick = opt;
	}
	run_choice(pick);
	return true;
}

// The "Fun" House's Clownlord door, for the in-run Nemesis (autokol_nemesisTask; from the fork's auto_choice_adv):
// fight the Clownlord Beelzebozo when clownish enough at that step of the quest, otherwise walk away.
boolean autokol_funHouseChoice(int choice)
{
	if(choice == 151)	// Adventurer, $1.99
	{
		run_choice(numeric_modifier("Clowniness") >= 100 && internalQuestStatus("questG04Nemesis") == 5 ? 1 : 2);
		return true;
	}
	if(choice == 152)	// Lurking at the Threshold
	{
		run_choice(internalQuestStatus("questG04Nemesis") == 5 ? 1 : 2);
		return true;
	}
	return false;
}

// Lost in the Great Overlook Lodge (606), Twin Peak: autoscend's handler takes the pantry (option 2, the test for +50%
// item drop not from the familiar) whenever it's listed, ahead of the stench test (option 1, 4 stench resistance), and
// without checking the item drop. On 2026-11-28 autogrim, at 0% item drop and dressed for stench by autoscend's own
// prepareForTwinPeak, searched the shelves 8 times and Twin Peak stayed at 4 (user, 2026-11-28: "apply fix"). So the
// pantry is taken only with the item drop for it (worked out as prepareForTwinPeak does), else the stench test with 4
// stench resistance, else leave (6). The init test (4) and the jar of oil (3, held) stay autoscend's, as does any visit
// where the pantry isn't offered.
boolean autokol_lodgeChoice(int choice, string[int] options)
{
	if(choice != 606 || !(options contains 2) || (options contains 4)
		|| ((options contains 3) && item_amount($item[jar of oil]) > 0))
	{
		return false;
	}
	float food = item_drop_modifier() + numeric_modifier("Food Drop") - auto_famModifiers("Item Drop");
	if(my_servant() == $servant[Cat])
	{
		food -= numeric_modifier($familiar[Baby Gravy Fairy], "Item Drop", $servant[Cat].level, $item[none]);
	}
	if(food >= 50) return false;		// autoscend's pick, the pantry, will pass
	float stench = numeric_modifier("Stench Resistance");
	int pick = (options contains 1) && stench >= 4 ? 1 : 6;
	auto_log_info("Choice 606: " + food + "% item drop is short of the pantry's 50, so " + (pick == 1
		? "the stench test (" + stench + " stench resistance)." : "leaving (" + stench + " stench resistance, 4 needed)."), "blue");
	run_choice(pick);
	return true;
}

// The Tomb of the Unknown Your Class Here (1049) after a lost fight for the Epic Weapon: "Are you ready for another
// try?", 1 "Nope." or 2 "Okay.". autoscend has no answer for it, so on 2026-12-05 autogrim's run aborted there and the
// open choice stopped every later session before its first turn (user: "its a deadly bug at present"). Try again
// unless we're a caster with no attack spell to fight with (autokol_buyAttackSpell's spells), else walk away.
boolean autokol_tombRetryChoice(int choice, string page)
{
	if(choice != 1049 || !page.contains_text("another try")) return false;
	boolean caster = $classes[Sauceror, Pastamancer] contains my_class();
	boolean spell = autokol_strongestSpell($monster[none], false) != $skill[none];
	int pick = !caster || spell ? 2 : 1;
	auto_log_info("Choice 1049: another try for the Epic Weapon? " + (pick == 2 ? "Okay." : "Nope: no attack spell to fight with yet."), "blue");
	run_choice(pick);
	return true;
}

// What autoscend's choice script does in its main, with autokol's pick first.
void main(int choice, string page)
{
	boolean ret = false;
	try
	{
		ret = autokol_ncPickChoice(choice, available_choice_options()) || autokol_treesLastStand(choice) || autokol_noEmailChoice(choice) || autokol_martyChoice(choice, available_choice_options(), page) || autokol_funHouseChoice(choice)
			|| autokol_lastStandChoice(choice) || autokol_snailChoice(choice)
			|| autokol_lodgeChoice(choice, available_choice_options()) || autokol_tombRetryChoice(choice, page)
			|| auto_run_choice(choice, page);
	}
	finally
	{
		if(!ret)
		{
			auto_log_error("Error running autokol_choice.ash, setting auto_interrupt=true");
			set_property("auto_interrupt", true);
		}
	}
}
