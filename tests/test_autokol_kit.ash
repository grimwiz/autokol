// Live check of the kit on a logged-in character, read-only: `call test_autokol_kit.ash`. Lists the kit's terms in order,
// every quest test as if still to do (as at the start of an ascension), with what our gear and buffs reach of each
// (autoscend's speculative providers), and the one autokol_noteKit would pick: the first that wouldn't pass. Then the same for this run's
// quest state. Plays no turns and changes no gear or settings.
import <autokol/autokol_upgrade.ash>

void main()
{
	print("kit test: level " + my_level() + ", questM20Necklace " + get_property("questM20Necklace") + ", questL08Trapper "
		+ get_property("questL08Trapper") + ", questL09Topping " + get_property("questL09Topping") + ", twinPeakProgress "
		+ get_property("twinPeakProgress") + ", booPeakProgress " + get_property("booPeakProgress"));
	foreach allPending in $booleans[true, false]
	{
		string pick = "";
		foreach i, entry in autokol_kitNeeds(allPending)
		{
			string term = entry.substring(entry.index_of("|") + 1);
			float reach = autokol_kitReaches(entry);
			int cap = autokol_termCap(term);
			boolean met = reach >= cap;
			print("kit test" + (allPending ? " (all pending)" : " (this run)") + ": " + entry + " - gear and buffs reach " + reach
				+ " of " + cap + (met ? ", met" : ", not met"));
			if(!met && pick == "") pick = entry;
		}
		print("kit test" + (allPending ? " (all pending)" : " (this run)") + ": the pick is " + (pick == "" ? "nothing" : pick));
	}
}
