// Selling what drops, shared by autokol and the other auto scripts (user, 2026-12-19: "tie autosea into the
// selling/mall code, thats why we're losing money": autosea farmed pearls and thingpouches all day and sold none).
// Moved from autokol_upgrade.ash and autokol_tasks.ash. Plain ASH only, like autokol_common.ash: no autoscend import.
// A script sets autokol_sellPrefix to its own message prefix, and passes sellDrops what each of its adventures dropped.
import <autokol/autokol_common.ash>

string autokol_sellPrefix = "autokol: ";

item autokol_gourdItem()
{
	// the Captain of the Gourd wants an item from the zone that matches your main stat
	switch(my_primestat())
	{
		case $stat[Muscle]: return $item[Knob Goblin firecracker];
		case $stat[Mysticality]: return $item[razor-sharp can lid];
	}
	return $item[spider web];
}

// How many of an item the side quests autokol runs still need, so sellDrops keeps at least that many (user, 2026-11-19:
// "just keep what the quest needs"). On 2026-11-23 grimwiz spent 18 turns in the Outskirts for the Captain of the
// Gourd, who wanted 5 Knob Goblin firecrackers, while sellDrops autosold every 4th one down to its usual 3.
int autokol_sideQuestNeed(item it)
{
	if(get_property("questM06Gourd") == "started" && get_property("gourdItemCount").to_int() <= 5 && it == autokol_gourdItem())
	{
		return get_property("gourdItemCount").to_int();
	}
	if(get_property("questM02Artist") == "started"
		&& $items[pretentious paintbrush, pretentious palette, pail of pretentious paint] contains it)
	{
		return 1;
	}
	if(get_property("questM23Meatsmith") == "started" && it == $item[Check to the Meatsmith]) return 1;
	if(get_property("questM01Untinker") == "started" && it == $item[rusty screwdriver]) return 1;
	return 0;
}

// Whether this account has its own mall store: anything listed in it says so, for any account (an empty store reads as
// none). autokol_ownsStore = true says so by hand, and buyStore sets it when it buys one.
boolean ownsStore()
{
	return get_property("autokol_ownsStore").to_boolean() || count(get_shop()) > 0;
}

// The store at a glance (user, 2026-12-20: "add a store check"; autogrim's 300k+ Meat came from pearl sales the session
// logs never show): Meat on hand, the store's 12 most valuable listings at our price against the mall's cheapest, and
// the latest of KoL's store log, which records the sales.
record autokol_listing
{
	item it;
	int n;
	int price;
};

void autokol_storeReport()
{
	print("Store: " + my_meat() + " Meat on hand.", "blue");
	if(!ownsStore())
	{
		print("  nothing listed (or no store).", "black");
		return;
	}
	autokol_listing[int] rows;
	int total = 0;
	foreach it, n in get_shop()
	{
		autokol_listing r;
		r.it = it;
		r.n = n;
		r.price = shop_price(it);
		rows[count(rows)] = r;
		total += n * r.price;
	}
	sort rows by -value.n * value.price;
	print("  " + count(rows) + " kinds listed, " + total + " Meat at our prices" + (count(rows) > 12 ? "; the 12 worth most:" : ":"), "black");
	foreach i, r in rows
	{
		if(i >= 12) break;
		print("  " + r.n + " " + r.it + " at " + r.price + " (mall's cheapest " + mall_price(r.it) + ")", "black");
	}
	string[int] log = get_shop_log();
	print("  store log: " + count(log) + " entries" + (count(log) > 0 ? ", the latest 10:" : "."), "black");
	for(int i = 0; i < min(10, count(log)); i++)		// newest first
	{
		print("    " + log[i].replace_string("<br>", " "), "black");
	}
}

// A page's form as a request: the first form whose text mentions `mention`, as its action with every named input's
// value. fill gives a value to the inputs it names (in lower case). "" when the page has no such form. For the pages KoLmafia has no
// command for (the Artist's whisker sale, buying a mall store).
string autokol_formUrl(string page, string mention, string fallbackAction, string[string] fill)
{
	matcher form = create_matcher("(?s)<form([^>]*)>(.*?)</form>", page);
	while(form.find())
	{
		if(!form.group(2).to_lower_case().contains_text(mention.to_lower_case())) continue;
		matcher act = create_matcher("action=\"?([^\" >]+)", form.group(1));
		string url = act.find() ? act.group(1) : fallbackAction;
		matcher field = create_matcher("<input[^>]*name=\"?([^\" >]+)\"?[^>]*value=\"?([^\" >]*)\"?", form.group(2));
		while(field.find())
		{
			string name = field.group(1);
			string value = (fill contains name.to_lower_case()) ? fill[name.to_lower_case()] : field.group(2);
			url += (url.contains_text("?") ? "&" : "?") + name + "=" + value;
		}
		return url;
	}
	return "";
}

// KoL's lowest mall price for an item: 100 Meat or twice its autosell value, whichever is higher (KoL wiki, Mall of
// Loathing).
int autokol_mallFloor(item it)
{
	return max(100, 2 * autosell_price(it));
}

// Lists n of an item in our mall store at a price (user, 2026-12-04: "create the function to put items in the mall"),
// with KoLmafia's put_shop. Never the last one held (user: "Never sell the last item"), and never under KoL's lowest
// price (autokol_mallFloor). True when the store holds n more of it.
boolean autokol_mallList(item it, int n, int price)
{
	if(!ownsStore())
	{
		print(autokol_sellPrefix + "no mall store, so " + it + " isn't listed.", "red");
		return false;
	}
	int lowest = autokol_mallFloor(it);
	if(price < lowest)
	{
		print(autokol_sellPrefix + "" + price + " Meat is under the mall's lowest price for " + it + " (" + lowest + "), so it isn't listed.", "red");
		return false;
	}
	n = min(n, item_amount(it) - 1);
	if(n <= 0 || !is_tradeable(it))
	{
		print(autokol_sellPrefix + "" + it + " isn't listed: " + (is_tradeable(it) ? "we'd be left without one" : "it can't be traded") + ".", "red");
		return false;
	}
	int before = shop_amount(it);
	put_shop(price, 0, n, it);
	boolean ok = shop_amount(it) >= before + n;
	print(autokol_sellPrefix + "" + (ok ? "listed " + n + " " + it + " in our store at " + price + " Meat each."
		: "listing " + n + " " + it + " at " + price + " Meat didn't take (the store holds " + shop_amount(it) + ")."), ok ? "blue" : "red");
	return ok;
}

// Sells n of an item (user, 2026-12-04: "list for 95% of the lowest price, and if thats below the minimum then sell"):
// listed in our store at 95% of the cheapest the mall has it for (mall_price), or autosold when that's under KoL's lowest
// mall price (autokol_mallFloor), nobody lists it, it can't be traded or we have no store. Never the last one held.
// True when they were listed or sold.
boolean autokol_sellOrList(item it, int n)
{
	// one we already list joins our listing at its price, so our own listing isn't undercut by 5% at each drop
	int price = shop_amount(it) > 0 ? shop_price(it) : is_tradeable(it) ? floor(max(0, mall_price(it)) * 0.95) : 0;
	if(ownsStore() && price >= autokol_mallFloor(it)) return autokol_mallList(it, n, price);
	n = min(n, item_amount(it) - 1);
	if(n <= 0 || autosell_price(it) <= 0) return false;
	int before = item_amount(it);
	autosell(n, it);
	int sold = before - item_amount(it);
	string why = !is_tradeable(it) ? "it can't be traded" : !ownsStore() ? "we have no store"
		: "95% of the mall's cheapest (" + price + ") is under the lowest it can be listed for (" + autokol_mallFloor(it) + ")";
	print(autokol_sellPrefix + "autosold " + sold + " " + it + " for " + autosell_price(it) + " each (" + (sold * autosell_price(it)) + "): " + why + ".", "blue");
	return sold > 0;
}

// Selling what isn't useful (user, 2026-11-19: "autokol must sell or mall items aggressively if they are not useful").
// Autosells for real (user, 2026-11-19: "enable selling"); mall items are queued until we own a store, and listing
// them isn't automated yet. At least 1 of everything is kept. Useful means:
//   - named by a script: autokol_named_items.txt lists every item the autoscend fork and autokol name (made by
//     named_items.py from their source), with how many to keep: 3, or the most any script checks it holds
//     ("item_amount($item[Star]) >= 8"), so every quest keeps what it needs (user, 2026-11-23: "check all quests, not
//     just the ones in autokol"). A finished meatcar's 16 spare tires still mostly go.
//   - food, booze and spleen items, for the diet
//   - equipment that's only gear (no recipe takes it): as many as can be worn at once, 3 of an accessory, 2 of a
//     one-handed weapon, else 1 (user, 2026-11-26: "keep as many pieces of gear as can be worn if its just gear and not a
//     component"); gear that is a component is kept as one below
//   - bone pet parts: 1 of each while collecting the pet, none once it's ours
//   - hatchlings: hatched (hatchNewFamiliars) unless we have the familiar, when the hatchling is a duplicate
//   - anything with a use, and every ingredient of something useful at any depth (autokol_useful_items.txt, made by
//     useful_items.py from KoLmafia's items, recipes and shop trades): gear, food, drink, spleen items, potions,
//     usables (seal figurines), combat items (spore pods, sand), restores and quest items, and what goes into them.
//     Kept: the most one recipe takes plus 20 spare (user, 2026-11-26: "iterate to keep all craftable gear not just
//     one step and only sell craftable items when you have 100 spare", cut to 20 on 2026-11-27 as 100 held up Meat on a
//     first ascension), but an ingredient only while something it goes into is still wanted: gear we already own isn't,
//     so what only makes owned gear is sold (autokol_madeIntoWanted); "your instruction is to keep useful things ...
//     keep seal items and spore pods and similar"). Until then the list knew only items a script names, and sold 42
//     white, 24 red and 22 brown pixels, turtlemail bits, loose teeth, skeleton bones, seal figurines, spore pods and
//     sand as junk.
//   - never meat stacks or dense meat stacks: they're Meat (user, 2026-11-26: "sell meat stacks")
// Everything else (no use, no recipe takes it, no script names it) goes: to the mall at its historical price when that's
// above the 100 floor and at least twice the autosell price (the Philter rule), otherwise autosold. Mall items wait in
// inventory until we own a store.
void sellWhiskers(int whiskers);

// How many of a dropped item to keep, holding n, by the rules above (named: autokol_named_items.txt, keepList:
// autokol_keep.txt, useful: autokol_useful_items.txt).
// How many of a piece of gear can be worn at once.
int autokol_wearable(item it)
{
	slot s = to_slot(it);
	if(s == $slot[acc1]) return 3;
	if(s == $slot[weapon] && weapon_hands(it) == 1) return 2;		// one in each hand
	return 1;
}

// What each useful item is and what it's made into (autokol_item_uses.txt, by useful_items.py): kind u has a use of its
// own besides wearing it, g is gear with no other use, i only goes into recipes; products are the useful items its
// recipes make. Loaded once.
record autokol_itemUse
{
	string kind;
	string products;
};
autokol_itemUse[int] autokol_itemUses;

autokol_itemUse[int] autokol_loadItemUses()
{
	if(count(autokol_itemUses) == 0) file_to_map("autokol/autokol_item_uses.txt", autokol_itemUses);
	return autokol_itemUses;
}

// Whether we still want an item made: one with a use of its own, or gear we don't own yet (a quest item counts as a
// use), or anything that goes into such an item, to any depth (8 steps). Gear we already own isn't wanted again, so
// what only makes such gear isn't either (user, 2026-11-27: "some things which, for example make non-quest equipment
// that is already owned, are no longer useful").
boolean autokol_madeIntoWanted(int id, int depth, boolean[int] seen);
boolean autokol_stillWanted(int id, int depth, boolean[int] seen)
{
	autokol_itemUse[int] uses = autokol_loadItemUses();
	if(depth > 8 || (seen contains id) || !(uses contains id)) return false;
	seen[id] = true;
	if(uses[id].kind == "u") return true;
	if(uses[id].kind == "g" && available_amount(id.to_item()) == 0) return true;
	return autokol_madeIntoWanted(id, depth, seen);
}

// Whether anything this item goes into is still wanted (autokol_stillWanted). Without the uses file, anything a recipe
// takes counts as wanted, as before it.
boolean autokol_madeIntoWanted(int id, int depth, boolean[int] seen)
{
	autokol_itemUse[int] uses = autokol_loadItemUses();
	if(count(uses) == 0) return true;
	if(!(uses contains id)) return false;
	foreach i, p in split_string(uses[id].products, ",")
	{
		if(p != "" && autokol_stillWanted(p.to_int(), depth + 1, seen)) return true;
	}
	return false;
}

boolean autokol_madeIntoWanted(item it)
{
	boolean[int] seen;
	return autokol_madeIntoWanted(it.to_int(), 0, seen);
}

boolean autokol_sellOnly(item it, int[int] named, int[item] keepList, int[int] useful);

// Items whose only purpose is to be sold are kept only once all our Meat (on hand, closet and Hagnk's) reaches 100,000
// (user, 2026-12-02): below it their keep is 0.
boolean autokol_sellOnlyDue()
{
	return my_meat() + my_closet_meat() + my_storage_meat() < 100000;
}

int autokol_keepFor(item it, int n, int[int] named, int[item] keepList, int[int] useful)
{
	// keep 0, conditionally: an item whose only purpose is to be sold, while we're under 100,000 Meat (user, 2026-12-02:
	// "Set the retained number for all items to be sold to zero or a magic tag to indicate a conditional")
	if(autokol_sellOnlyDue() && autokol_sellOnly(it, named, keepList, useful)) return 0;
	if($items[meat stack, dense meat stack] contains it) return 0;
	int keep = 1;
	boolean isUseful = useful contains it.to_int();
	// Whether it goes into anything still wanted (autokol_madeIntoWanted); only asked of what a recipe takes
	boolean component = isUseful && useful[it.to_int()] > 0 && autokol_madeIntoWanted(it);
	// gear that's only gear (no recipe takes it, or what takes it is no longer wanted): as many as can be worn, whatever
	// count a script's name for it would give (named_items.py gives 3 to anything a script names)
	boolean onlyGear = to_slot(it) != $slot[none] && isUseful && !component;
	// the keep list's number is final, as autokol_keep.txt documents (user, 2026-12-05: "use the list number as
	// documented"): no 20 spare, only an open side quest's need can raise it
	if(keepList contains it)
	{
		return max(keepList[it] < 0 ? n : keepList[it], autokol_sideQuestNeed(it));
	}
	if(onlyGear)
	{
		keep = autokol_wearable(it);
	}
	else if(named contains it.to_int())
	{
		keep = max(3, named[it.to_int()]);
	}
	else if(it.fullness > 0 || it.inebriety > 0 || it.spleen > 0)
	{
		keep = 3;
	}
	keep = max(keep, max(1, autokol_sideQuestNeed(it)));		// at least what an open side quest needs
	// the most one recipe takes, plus 20 spare (user, 2026-11-27: "keeping 100 of many things is too much for a first
	// ascension and will hold up meat, reduce the 100 to 20"): for what has a use of its own, and for a component of
	// something still wanted. An ingredient whose products are all owned gear keeps only what the rules above give.
	if(isUseful && !onlyGear && (component || autokol_loadItemUses()[it.to_int()].kind == "u" || count(autokol_loadItemUses()) == 0))
	{
		keep = max(keep, useful[it.to_int()]) + 20;
	}
	return keep;
}

// Items whose only purpose is to be sold (user, 2026-12-02: "Items whose only purpose is to be sold should not have a
// store of them kept whilst meat is less than 100k"): the wiki says so (autokol_sell_only.txt, by sell_only.py: no Uses
// section, not a currency, no use in its notes; user: "Use the wiki to see if something has a use. Scripts are no use
// for that"), and nothing has changed since: no use (KoLmafia's use type none, so not food, gear, a potion or a combat
// item), not a quest item or gift, worth Meat to autosell, not useful (autokol_useful_items.txt: an ingredient of
// anything, or a use), not on the keep list and not wanted by an open side quest. After autogrim won the war on
// 2026-12-02 it held a solid gold bowling ball (5,000) and 2 commemorative war steins (1,000 each, bought with the last
// quarters) on 278 Meat.
boolean[string] autokol_sellOnlyList;		// lower case (autokol_sell_only.txt)

boolean autokol_sellOnly(item it, int[int] named, int[item] keepList, int[int] useful)
{
	if(count(autokol_sellOnlyList) == 0) file_to_map("autokol/autokol_sell_only.txt", autokol_sellOnlyList);
	return (autokol_sellOnlyList contains it.to_string().to_lower_case())
		&& item_type(it) == "" && !it.combat && !it.quest && !it.gift && autosell_price(it) > 0
		&& !(useful contains it.to_int()) && !(keepList contains it) && autokol_sideQuestNeed(it) == 0;
}

// Every one held is autosold, not only what dropped (as for meat stacks), while all our Meat (on hand, closet and
// Hagnk's) is under 100,000. Autosold, not queued for the mall: queued is kept.
void autokol_sellSellOnly(int[int] named, int[item] keepList, int[int] useful)
{
	foreach it, held in get_inventory()
	{
		if(held <= 0 || !autokol_sellOnly(it, named, keepList, useful)) continue;
		int spare = held - autokol_keepFor(it, held, named, keepList, useful);
		if(spare <= 0) continue;
		int before = item_amount(it);
		autosell(spare, it);
		int sold = before - item_amount(it);
		if(sold > 0) print(autokol_sellPrefix + "autosold " + sold + " " + it + " for " + (sold * autosell_price(it)) + " Meat: its only use is to be sold, and we have under 100,000 Meat.", "blue");
	}
}

// Containers are opened when what they give is worth more than they sell for (user, 2026-12-19: "useable or openable
// items must be processed if worthwhile. i think briefcases are also meat items"; autogrim held 67 briefcases, 300 Meat
// or fat stacks of cash each, and 7 Mer-kin thingpouches of sand dollars, all unopened). autokol_openables.txt lists each
// container with what it gives on average, from the wiki, and how many to keep unopened (a briefcase for the
// Infiltrationist). Contents and container are valued alike (autokol_saleValue).
record autokol_openable
{
	int keep;
	int meat;
	string contents;
};
autokol_openable[item] autokol_openables;

void autokol_loadOpenables()
{
	if(count(autokol_openables) > 0) return;
	autokol_openable[string] raw;
	file_to_map("autokol/autokol_openables.txt", raw);
	foreach name, o in raw
	{
		item it = name.to_item();
		if(it != $item[none]) autokol_openables[it] = o;
	}
}

// What an item sells for: listed in our store at 95% of its mall price when the mall pays at least twice the autosell
// (sellDrops' rule), else autosold.
int autokol_saleValue(item it)
{
	int sell = autosell_price(it);
	int mall = is_tradeable(it) ? historical_price(it) : 0;
	return (mall > 100 && mall >= 2 * sell) ? floor(mall * 0.95) : sell;
}

// What opening one container gives, on average.
float autokol_openValue(item it)
{
	autokol_loadOpenables();
	if(!(autokol_openables contains it)) return 0.0;
	float value = autokol_openables[it].meat;
	foreach i, part in split_string(autokol_openables[it].contents, ",")
	{
		string[int] f = split_string(part, ":");
		if(count(f) == 2) value += f[1].to_float() * autokol_saleValue(f[0].to_item());
	}
	return value;
}

// Opens every held container worth opening, beyond those kept, and returns what came out (so sellDrops sells it).
int[item] autokol_openContainers()
{
	int[item] gained;
	autokol_loadOpenables();
	int[item] keepList;
	file_to_map("autokol/autokol_keep.txt", keepList);
	foreach it, o in autokol_openables
	{
		int keep = max(o.keep, max(keepList contains it ? keepList[it] : 0, autokol_sideQuestNeed(it)));
		int n = item_amount(it) - keep;
		float opened = autokol_openValue(it);
		if(n <= 0 || it.quest || opened <= autokol_saleValue(it)) continue;
		int[item] before = get_inventory();
		int meat = my_meat();
		use(n, it);
		int used = n - max(0, item_amount(it) - keep);
		string got = "";
		foreach thing, held in get_inventory()
		{
			int more = held - before[thing];
			if(more <= 0 || thing == it) continue;
			gained[thing] += more;
			got += (got == "" ? "" : ", ") + more + " " + thing;
		}
		print(autokol_sellPrefix + "opened " + used + " " + it + " (about " + round(opened) + " each opened, " + autokol_saleValue(it)
			+ " sold): " + (my_meat() - meat) + " Meat" + (got == "" ? "" : ", " + got) + ".", "blue");
	}
	return gained;
}

// Sells what just dropped (user, 2026-11-19: only what drops, so a player's own stock is never touched): of each item in
// `dropped`, at most the copies that dropped, after the keep rules. What the mall pays better for is queued instead.
// Items whose only use is to be sold are the exception: all of them, under 100,000 Meat (autokol_sellSellOnly).
void sellDrops(int[item] dropped)
{
	// Meat stacks are Meat, however they came: every one held is sold each turn, not only those that just dropped (user,
	// 2026-11-27: "sell meat stacks", after autogrim was found holding 5 dense meat stacks, 5,000 Meat)
	foreach it in $items[meat stack, dense meat stack]
	{
		int held = item_amount(it);
		if(held > 0 && autosell(held, it))
		{
			print(autokol_sellPrefix + "autosold " + held + " " + it + " for " + (held * autosell_price(it)) + " Meat.", "blue");
		}
	}
	// containers worth opening are opened first, and what they give is sold like a drop
	foreach thing, more in autokol_openContainers()
	{
		dropped[thing] += more;
	}
	boolean sellOnlyDue = autokol_sellOnlyDue();
	if(count(dropped) == 0 && !sellOnlyDue) return;
	int[int] named;		// items the scripts use, and how many to keep (named_items.py)
	file_to_map("autokol/autokol_named_items.txt", named);
	if(count(named) == 0)
	{
		print(autokol_sellPrefix + "autokol_named_items.txt is missing or empty, so nothing is sold.", "red");
		return;
	}
	int[item] keepList;			// items kept in a set number, -1 for all (autokol_keep.txt)
	file_to_map("autokol/autokol_keep.txt", keepList);
	int[int] useful;			// useful items, and the most one recipe takes (useful_items.py)
	file_to_map("autokol/autokol_useful_items.txt", useful);
	if(count(useful) == 0)
	{
		print(autokol_sellPrefix + "autokol_useful_items.txt is missing or empty, so nothing is sold.", "red");
		return;
	}
	if(sellOnlyDue) autokol_sellSellOnly(named, keepList, useful);
	if(count(dropped) == 0) return;
	// Listing needs our own store (level 9, 50,000 Meat on the wiki). Until it's bought, mall items stay queued: kept in
	// inventory, never autosold. With one, they go through autokol_sellOrList (user, 2026-12-04: "Selldrops can use this
	// function"): listed at 95% of the mall's cheapest, or autosold when that's under the lowest listing price.
	boolean ownsStore = ownsStore();
	set_property("auto_mallSelling", ownsStore);		// the fork values zone drops at mall prices only with a store
	int mallTotal = 0;
	int autoTotal = 0;
	foreach it, got in dropped
	{
		int n = item_amount(it);
		if(n <= 0) continue;
		if(it == $item[rat whisker] && get_property("questM02Artist") == "finished")
		{
			sellWhiskers(min(got, n));		// the Artist pays 50 each
			continue;
		}
		// How many to keep (user, 2026-11-19): the set number for an item on the list (all for -1), else 3 of anything
		// useful (a script names it, or it's food, drink or spleen) or the most a script checks for, else 1; never fewer
		// than an open side quest needs (autokol_sideQuestNeed); an ingredient, its recipe's count plus 20 spare.
		int keep = autokol_keepFor(it, n, named, keepList, useful);
		int spare = min(got, n - keep);
		if(spare <= 0 || it.quest || it.gift)
		{
			continue;
		}
		int sell = autosell_price(it);
		int mall = is_tradeable(it) ? historical_price(it) : 0;
		if(mall > 100 && mall >= 2 * sell)
		{
			if(ownsStore)
			{
				autokol_sellOrList(it, spare);
				continue;
			}
			print(autokol_sellPrefix + "queued for the mall (no store yet): " + spare + " " + it + " at about " + mall + " each (" + (spare * mall) + "), keeping " + keep + ".", "blue");
			mallTotal += spare * mall;
		}
		else if(sell > 0)
		{
			int before = item_amount(it);
			autosell(spare, it);
			int sold = before - item_amount(it);
			print(autokol_sellPrefix + "autosold " + sold + " " + it + " for " + sell + " each (" + (sold * sell) + "), keeping " + keep + ".", "blue");
			autoTotal += sold * sell;
		}
	}
	if(autoTotal > 0 || mallTotal > 0)
	{
		print(autokol_sellPrefix + "" + autoTotal + " Meat autosold; " + mallTotal + " Meat for the mall, queued until we have a store.", "blue");
	}
}

// Rat whiskers are quest items no script sells, but once the Pretentious Artist has his things back he buys them for
// 50 Meat each at his hovel (KoL wiki). Finds the hovel's link and its whisker form; if the form isn't recognised it
// says so, rather than guessing.
// Sells `whiskers` rat whiskers (the ones that just dropped) to the Artist.
void sellWhiskers(int whiskers)
{
	if(whiskers <= 0 || get_property("questM02Artist") != "finished")
	{
		return;
	}
	string town = visit_url("place.php?whichplace=town_wrong");
	matcher link = create_matcher("action=(townwrong_artist[a-z_]*)", town);
	if(!link.find())
	{
		print(autokol_sellPrefix + "couldn't find the Artist's hovel to sell " + whiskers + " rat whiskers.", "red");
		return;
	}
	string page = visit_url("place.php?whichplace=town_wrong&action=" + link.group(1));
	// the form's quantity field takes the count; a form without one would sell every whisker
	string[string] fill;
	foreach name in $strings[quantity, howmany, qty, amount] fill[name] = whiskers;
	string url = autokol_formUrl(page, "whisker", "place.php", fill);
	if(url != "")
	{
		boolean hasQuantity = create_matcher("(?i)[?&](quantity|howmany|qty|amount)=", url).find();
		if(!hasQuantity && item_amount($item[rat whisker]) > whiskers)
		{
			print(autokol_sellPrefix + "the Artist's form sells every whisker, not just the " + whiskers + " that dropped, so none are sold.", "blue");
			return;
		}
		int before = item_amount($item[rat whisker]);
		visit_url(url);
		int sold = before - item_amount($item[rat whisker]);
		print(autokol_sellPrefix + "sold " + sold + " rat whiskers to the Artist" + (sold > 0 ? " for about " + (50 * sold) + " Meat." : ": the form didn't take (" + url + ")."), sold > 0 ? "blue" : "red");
		return;
	}
	print(autokol_sellPrefix + "the Artist's hovel has no whisker form we recognise; " + whiskers + " rat whiskers stay.", "red");
}
