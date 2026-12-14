script "autokol_vmf.ash";
import <VeracityMeatFarm.ash>

// N turns of VeracityMeatFarm's farming, for autokol (user, 2026-12-04: "autokol calls autoscend. calling vmf can be
// considered similarly, this may beat the homegrown meat farming when the mall is open"). VMF itself has no turn limit
// (it farms until adventures run out) and treats every counter as handled, so this runs VMF's own farming steps, its
// settings check, getting ready, its outfit, and its one-turn adventure, N times. VMF's daily phase (buffs, free fights,
// its diet) is `VeracityMeatFarm nofarm`, which autokol runs once a day before the first call; its post-farming phase
// (selling loot, the nightcap) is left to VMF's own full run. VMF isn't changed: this depends on its function names.
// Called by autokol_vmfFarm (autokol_tasks.ash) with `call autokol/autokol_vmf.ash N`.
void main(int turns)
{
	validate_configuration();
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
