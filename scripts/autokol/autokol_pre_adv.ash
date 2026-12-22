script "autokol_pre_adv.ash";
since r29000;
import <autokol/autokol_tasks.ash>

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
	}
	autokol_hoverboardTurns(true);		// kept off once it has done its day's adventures
	autokol_stripExcluded(get_property("auto_maximize_current"));	// -equip pieces off, so autoscend fills their slots
	int ours = now_to_int() - started;
	int before = now_to_int();
	cli_execute("call scripts/autoscend/auto_pre_adv.ash");
	autokol_hoverboardTurns(false);		// count this adventure if it's worn
	set_property("_autokol_preAdvMs", ours + "|" + (now_to_int() - before));
}
