// Live check of the kit on a logged-in character, read-only: `call test_autokol_kit.ash`. Lists the kit's terms in order
// with what our gear reaches of each (a simulated maximize), and the one autokol_noteKit would pick. Plays no turns and
// changes no gear or settings.
import <autokol/autokol_upgrade.ash>

void main()
{
	print("kit test: level " + my_level() + ", questM20Necklace " + get_property("questM20Necklace") + ", questL08Trapper "
		+ get_property("questL08Trapper") + ", questL09Topping " + get_property("questL09Topping") + ", twinPeakProgress "
		+ get_property("twinPeakProgress") + ", booPeakProgress " + get_property("booPeakProgress"));
	string pick = "";
	foreach i, entry in autokol_kitNeeds()
	{
		string term = entry.substring(entry.index_of("|") + 1);
		float reach = autokol_gearReaches(term);
		int cap = autokol_termCap(term);
		boolean met = reach >= cap;
		print("kit test: " + entry + " - gear reaches " + reach + " of " + cap + (met ? ", met" : ", not met"));
		if(!met && pick == "") pick = entry;
	}
	print("kit test: the pick is " + (pick == "" ? "nothing" : pick));
}
