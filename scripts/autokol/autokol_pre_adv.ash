script "autokol_pre_adv.ash";
since r29000;
import <autokol/autokol_tasks.ash>
import <autokol/autokol_upgrade.ash>

// autokol's pre-adventure script: autostart points betweenBattleScript here once autoscend's setup has run. KoLmafia runs
// it just before each adventure, when my_location() is the zone being entered, so autokol adds that zone's own terms to
// this turn's statement (regen in a single-hit kill zone, autokol_addZoneRegen) and then calls autoscend's own
// pre-adventure script as it stands (vanilla's and the fork's mains differ), which picks the gear with that statement.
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

void main()
{
	int started = now_to_int();		// timed (user, 2026-12-10: "add the timing"): autokol's part, then autoscend's
	// an adventure was tried this turn, here (autokol_refusedHere tells a refused one from a no-turn task)
	set_property("_autokol_preAdv", my_turncount() + "@" + my_location());
	// With no familiar at all, autoscend's pre-adventure script aborts before the fight: preAdvUpdateFamiliar finds
	// auto_familiarChoice empty, and main() stops for "Trying to adventure with no familiar." Both skip when
	// auto_disableFamiliarChanging is set. autoscend clears it at the start of each loop (resetState), but this runs
	// after that, just before the adventure, so it holds for this one; the next loop clears it again, and once a
	// familiar is owned it's left alone (user, 2026-11-22: a workaround here instead of the fork's 26157d80/6a9cd1ee).
	if(!autokol_ownsAnyFamiliar())
	{
		set_property("auto_disableFamiliarChanging", true);
	}
	// a zone's ML cap (autokol_cutZoneMl), before autoscend's pre-adventure script sets ML; none in the tower
	autokol_applyZoneMlCap(autokol_inTower() ? $location[none] : my_location());
	if(!autokol_inTower())	// the tower is autoscend's: its gear, familiar and healing (autokol_inTower)
	{
		autokol_addZoneRegen(my_location());
		autokol_lowHpFamiliar();
		autokol_healToThreshold();
		autokol_oilPeakPants(my_location());
	}
	autokol_hoverboardTurns(true);		// kept off once it has done its day's adventures
	autokol_stripExcluded(get_property("auto_maximize_current"));	// -equip pieces off, so autoscend fills their slots
	int ours = now_to_int() - started;
	int before = now_to_int();
	cli_execute("call scripts/autoscend/auto_pre_adv.ash");
	// The safety gates, for every zone, first visits too (user, 2026-12-22: "add the calculation for all zones", done
	// once, "no gap to fall into"): the task gate only knows a task's zone after its first turn there, and on 2026-12-22
	// autogrim died on two first visits (a Hellion in the Dark Neck, the Knob Goblin King). Here the zone is known and
	// autoscend has dressed for it, so the gates see the gear that will be worn (autokol_zoneSurvivable: each monster
	// can't land, or can't kill in one hit, or we always act first and kill it then). Unsafe: the task's hold is recorded
	// (autokol_holdForDanger, read by the task gate) and this adventure is cancelled (below). Only inside a task: autokol's
	// own farms pick their zones themselves.
	// A failure in autoscend's gear is grey (user, 2026-12-22: "it may be met by changing gear or it may be that the zone
	// is too hard and we must wait ... three tests with mus/mox/init weighing before failing"): before stopping, dress
	// again up to three times, autoscend's statement plus one heavy term capped at what the zone wants, max HP (Muscle's
	// share of it included, and HP gear), then Moxie, then initiative; the first that passes is worn into the fight,
	// healed to the HP it needs. None passing puts autoscend's gear back on and stops.
	string task = get_property("_autokol_currentTask");
	location loc = my_location();
	// The stat gate (autokol_holdForStat), in the gear just put on: before the safety gates, whose dressings and potions
	// would be spent on a zone we don't go into. Cancelled the same way (below).
	if(task != "" && !autokol_inTower())
	{
		int worn = autokol_gateStatNow();
		int wants = autokol_statNeededFor(loc);
		set_property("_autokol_gateStat", worn);		// what the gate saw (autokol_raiseStatFloor)
		if(worn < wants)
		{
			autokol_holdForStat(task, loc);
			set_property("_autokol_dangerStop", my_turncount() + "@" + loc);
			print("autokol: not going into " + loc + " for " + task + ": it wants " + wants + " " + my_primestat()
				+ " and the gear we have on for it gives " + worn + " without buffs. The task waits behind the gate.", "red");
			cli_execute("autokol_stat_gate_cancels_this_adventure");
			return;
		}
	}
	monster named = get_property("auto_nextEncounter").to_monster();		// what autoscend says comes next, "" for unknown
	if(!autokol_inTower()) autokol_sweepHolds();		// old holds this measure supersedes, before this zone's own
	boolean safe = task == "" || autokol_inTower() || autokol_zoneSurvivable(loc, named);
	int hpBest = 0;		// the best each gate's figure reached in the dressings below, for the hold
	int moxBest = 0;
	int initBest = 0;
	if(!safe)
	{
		string stmt = get_property("auto_maximize_current");
		int[string] need;
		need["hp"] = autokol_needHp;
		need["Moxie"] = autokol_needMox;
		need["initiative"] = autokol_needInit;
		hpBest = my_maxhp();
		moxBest = my_buffedstat($stat[Moxie]);
		initBest = round(numeric_modifier("Initiative"));
		foreach term in $strings[hp, Moxie, initiative]
		{
			if(need[term] <= 0) continue;		// initiative alone won't do
			autokol_maximize(stmt + "," + autokol_gateTerms(term, need[term]), false);
			hpBest = max(hpBest, my_maxhp());
			moxBest = max(moxBest, my_buffedstat($stat[Moxie]));
			initBest = max(initBest, round(numeric_modifier("Initiative")));
			if(autokol_zoneSurvivable(loc, named))
			{
				safe = true;
				print("autokol: " + loc + " is safe in gear weighted for " + term + " (wants " + need[term] + ").", "blue");
				if(my_hp() < need["hp"]) cli_execute("try; ash restore_hp(" + min(my_maxhp(), need["hp"]) + ");");
				break;
			}
		}
		if(!safe)
		{
			autokol_maximize(stmt, false);		// autoscend's gear back, and the figures from it
			safe = autokol_zoneSurvivable(loc, named);
		}
	}
	// Gear first, then potions (autokol_dangerDial), and only then the hold (user, 2026-12-23: "the level of buffing the dial
	// to turn for danger"): while the fight could still take over half our max HP.
	if(task != "" && !autokol_inTower() && autokol_dangerDial("autokol", loc, named, AUTOKOL_DIAL_TURN_CAP) && !safe)
	{
		safe = autokol_zoneSurvivable(loc, named);
		hpBest = max(hpBest, my_maxhp());
		moxBest = max(moxBest, my_buffedstat($stat[Moxie]));
		initBest = max(initBest, round(numeric_modifier("Initiative")));
		if(safe && my_hp() < my_maxhp()) cli_execute("try; ash restore_hp(" + my_maxhp() + ");");
	}
	if(!safe)
	{
		// Not a stop (user, 2026-12-22: "stopping is wrong, it should trigger the gate"): the hold is recorded and only this
		// adventure is cancelled. An abort here stops autoscend, and the restart around it failed twice that day; an error
		// state instead makes adv1 return false with no turn spent, and autoscend goes on to its next task (as it did that
		// morning when this script failed to load on grimwiz), where the task gate holds this one. ASH has no plain
		// "fail", so a command that doesn't exist sets the error state, after the reason is printed.
		autokol_noteTaskZone(task, loc);
		autokol_holdForDanger(task, loc, hpBest, moxBest, initBest);
		set_property("_autokol_dangerStop", my_turncount() + "@" + loc);
		print("autokol: not going into " + loc + " for " + task + ": a " + autokol_unsafeMonster + " can kill us in one hit ("
			+ autokol_maxHitOn(autokol_unsafeMonster) + " against our " + my_maxhp() + " max HP). It wants " + autokol_needHp
			+ " max HP, or " + autokol_needMox + " Moxie (we have " + my_buffedstat($stat[Moxie]) + ")"
			+ (autokol_needInit <= 0 ? "" : ", or " + autokol_needInit + " initiative (we have " + round(numeric_modifier("Initiative")) + ")") + ". The task waits behind the gate.", "red");
		cli_execute("autokol_safety_gate_cancels_this_adventure");
		return;
	}
	autokol_hoverboardTurns(false);		// count this adventure if it's worn
	set_property("_autokol_preAdvMs", ours + "|" + (now_to_int() - before));
}
