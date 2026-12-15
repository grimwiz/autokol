script "autokol_vmf.ash";
import <VeracityMeatFarm.ash>

// N turns of VeracityMeatFarm's farming, for autokol (user, 2026-12-04: "autokol calls autoscend. calling vmf can be
// considered similarly, this may beat the homegrown meat farming when the mall is open"). VMF itself has no turn limit
// (it farms until adventures run out) and treats every counter as handled, so this runs VMF's own farming steps, its
// settings check, getting ready, its outfit, and its one-turn adventure, N times. VMF's daily phase (buffs, free fights,
// its diet) is `VeracityMeatFarm nofarm`, which this runs once a day before the first farm turn (autokol_vmfSetup); its
// post-farming phase (selling loot, the nightcap) is left to VMF's own full run. VMF isn't changed: this depends on its
// function names. Called by autokol_vmfFarm (autokol_tasks.ash) with `call autokol/autokol_vmf.ash N`, or by hand.

// VMF's daily setup, once a day, here rather than in each caller (user, 2026-12-15: "why not put that function in at the
// start of the farm, to set it up. vmf doesnt usually have to be invoked multiple ways"). Run by hand, the wrapper skipped
// it on 2026-12-15 and farmed 66 turns without the tea party (user: "you are not to run vmf without essential
// prerequisites, it wastes turns"). The day counts as set up only when nofarm finished without an error. A failure, here or
// in the checks below, stops the run (user, 2026-12-15: "if it fails, stop, its broken logic that needs fixing"): on
// 2026-12-15 nofarm stopped on a familiar that couldn't wear VMF.FamiliarEquipment, before the tea party.
void autokol_vmfSetup()
{
	if(get_property("_autokol_vmfPrep").to_boolean()) return;
	print("autokol: VeracityMeatFarm's daily setup (nofarm): its buffs, free fights and diet.", "blue");
	if(!cli_execute("VeracityMeatFarm nofarm")) abort("autokol: VeracityMeatFarm's daily setup stopped with an error (above); fix it before farming.");
	set_property("_autokol_vmfPrep", true);
}

// The prerequisites a farm turn needs (vmf-prerequisites rule, 2026-12-15), or "" when all are met. Before the outfit:
string autokol_vmfNotReady()
{
	string hatter = get_property("VMF.HatterBuff");
	if((hatter == "" || hatter.to_effect() != $effect[none]) && !get_property("_madTeaParty").to_boolean())
	{
		return "the tea party (VMF.HatterBuff " + (hatter == "" ? "Dances with Tweedles" : hatter) + ") hasn't been visited today";
	}
	return "";
}

// ...and once VMF has put on its familiar and outfit.
string autokol_vmfNotSuited()
{
	if(my_familiar() != default_familiar) return "the familiar is " + my_familiar() + ", not VMF's " + default_familiar;
	if(equipped_item($slot[familiar]) == $item[none]) return "the " + my_familiar() + " wears no familiar equipment";
	foreach sl in $slots[hat, weapon, off-hand, back, shirt, pants, acc1, acc2, acc3]
	{
		if(equipped_item(sl) == $item[hoverboard]) return "the hoverboard is worn (it explodes after 50 adventures a day)";
	}
	int need = 0;	// no hits: Moxie at least the hardest attack in the zone (monster_attack counts ML) + 10
	foreach m in get_location_monsters(farm_location) need = max(need, monster_attack(m) + 10);
	if(my_buffedstat($stat[Moxie]) < need) return "Moxie is " + my_buffedstat($stat[Moxie]) + ", short of the " + need + " that " + farm_location + " needs for no hits";
	return "";
}

void main(int turns)
{
	validate_configuration();
	autokol_vmfSetup();
	string why = autokol_vmfNotReady();
	if(why != "") abort("autokol: no VeracityMeatFarm turns: " + why + ".");
	cli_execute("conditions clear");
	string oldAction = get_property("battleAction");
	string oldCounter = get_property(COUNTER_SCRIPT);
	// Working Holiday (Hidden Office Building) has no answer outside autoscend, so VMF stopped on it (2026-12-14). Fight
	// the cubicle drone (user: "tell vmf to pick option 3"), only while farming (user: "this choice must obviously only be
	// set whilst farming, otherwise it would break quests").
	string oldHoliday = get_property("choiceAdventure786");
	// HP recovery on while farming (user, 2026-12-14: "turn on healing"): with hpAutoRecovery off autogrim started VMF at
	// 63/179 HP, took 6-15 a hit and was beaten up on the 6th fight. KoLmafia heals with hpAutoRecoveryItems (Cannelloni
	// Cocoon first). MP recovery stays as it is: its list buys soda water (cap-automated-spending).
	string oldHpAt = get_property("hpAutoRecovery");
	string oldHpTo = get_property("hpAutoRecoveryTarget");
	set_property("battleAction", "custom combat script");	// as VMF's main
	try
	{
		set_property("choiceAdventure786", "3");
		set_property("hpAutoRecovery", "0.5");
		set_property("hpAutoRecoveryTarget", "0.8");	// user: "start at 50% and go up to 80%. 100 causes overheals"
		if(have_effect($effect[Beaten Up]) > 0) cli_execute("uneffect Beaten Up");	// halves Moxie: the outfit's no-hit margin
		restore_hp(0);
		set_property(COUNTER_SCRIPT, new_counter_script);
		enable_adventure_locations();
		prepare_to_adventure();
		suit_up(farm_location);
		why = autokol_vmfNotSuited();
		if(why != "") abort("autokol: no VeracityMeatFarm turns: " + why + ".");
		int stop = total_turns_played() + turns;
		while(total_turns_played() < stop && my_adventures() > 0 && my_inebriety() <= inebriety_limit())
		{
			int before = total_turns_played();
			do_adventure(farm_location, true, 0);
			if(total_turns_played() == before) break;	// no turn played: VMF stopped (an error or an autostop)
		}
	}
	finally
	{
		set_property(COUNTER_SCRIPT, oldCounter);
		set_property("battleAction", oldAction);
		set_property("choiceAdventure786", oldHoliday);
		set_property("hpAutoRecovery", oldHpAt);
		set_property("hpAutoRecoveryTarget", oldHpTo);
	}
}
