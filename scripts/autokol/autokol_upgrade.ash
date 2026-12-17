script "autokol_upgrade.ash";
since r29000;
import <autoscend.ash>
import <autokol/autokol_tasks.ash>

// autokol's upgrade check, used by autostart at the start of each run and by autokol_check.ash every 10 turns (the
// fork's auto_periodicScript): about 10 turns of farming earn the price of a recipe (user, 2026-11-19), so the check
// shouldn't wait for the next run or level. It hatches new familiars, sells spares, makes the permanent purchases, and
// makes or plans crafted upgrades.

// Permanent purchases come first (user, 2026-11-19): with few permanent items owned, they pay off for many ascensions,
// while a potion is gone in 20 turns. autostart buys them before autoscend runs, so autoscend only spends what's left.
// What it can't afford yet is protected by auto_permanentReserve, which the fork's buffMaintain won't spend on a buff
// item. The purchases happen one at a time, cheapest affordable first, so the reserve is the largest outstanding price,
// not the sum (user, 2026-11-19).
// The list: the tenderizing hammer for meatsmithing, and our mall store. The Meatsmith's kits and recipes join it with
// the crafting planner.
// Whether this account has its own mall store: anything listed in it says so, for any account (an empty store reads as
// none). autokol_ownsStore = true says so by hand, and buyStore sets it when it buys one.
boolean ownsStore()
{
	return get_property("autokol_ownsStore").to_boolean() || count(get_shop()) > 0;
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

// Our own mall store (user, 2026-12-03: "add mall buying"; KoL wiki, Mall of Loathing: from level 9, 50,000 Meat, not
// in Ronin or Hardcore). KoLmafia has no command for it, so the store page's buy form (named buystore) is sent, filled in
// (user, 2026-12-04: "name it <name>'s autostore. random picture. text is 'stuff i've come across that you might want
// more than me'", "<name>'s clerk"): the store and shopkeeper pictures picked at random from the form's choices. KoL
// wants every field ("All fields must be filled in."). On 2026-12-04 the form was looked for by "50,000", which is
// outside it, and autogrim's store wasn't bought. A page
// without the form is quoted, not guessed at (an empty store we already own reads as none to ownsStore, and its page
// isn't known here: autokol_ownsStore = true settles that by hand). True when the purchase went through.
boolean buyStore()
{
	string page = visit_url("managestore.php");
	matcher form = create_matcher("(?s)<form name=\"?buystore\"?[^>]*>(.*?)</form>", page);
	if(!form.find())
	{
		string text = create_matcher("\\s+", create_matcher("(?s)<script.*?</script>|<[^>]*>", page).replace_all(" ")).replace_all(" ");
		print("autokol: the mall's store page has no form to buy a store, so no store is bought and the Meat stays kept. It says: "
			+ text.substring(0, min(300, length(text))), "red");
		return false;
	}
	int[int] pictures;
	matcher pic = create_matcher("name=\"?picture\"? value=\"?(\\d+)", form.group(1));
	while(pic.find()) pictures[count(pictures)] = pic.group(1).to_int();
	int[int] keepers;
	matcher opt = create_matcher("<option value=\"?(\\d+)", form.group(1));
	while(opt.find()) keepers[count(keepers)] = opt.group(1).to_int();
	string url = "managestore.php?action=buystore&storename=" + url_encode(my_name() + "'s autostore");
	if(count(pictures) > 0) url += "&picture=" + pictures[count(pictures) > 1 ? random(count(pictures)) : 0];
	if(count(keepers) > 0) url += "&keeperpicture=" + keepers[count(keepers) > 1 ? random(count(keepers)) : 0];
	url += "&keepername=" + url_encode(my_name() + "'s clerk")
		+ "&storetext=" + url_encode("stuff i've come across that you might want more than me") + "&pwd";
	int before = my_meat();
	print("autokol: buying our own mall store (50,000 Meat), a permanent purchase.", "blue");
	string reply = visit_url(url);
	cli_execute("refresh status");		// the store page's purchase doesn't update our Meat by itself
	if(before - my_meat() < 50000)
	{
		string said = create_matcher("\\s+", create_matcher("(?s)<script.*?</script>|<style.*?</style>|<[^>]*>", reply).replace_all(" ")).replace_all(" ");
		print("autokol: the store purchase didn't take; the 50,000 Meat stays kept. KoL said: " + said.substring(0, min(200, length(said))), "red");
		return false;
	}
	set_property("autokol_ownsStore", true);
	return true;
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
		print("autokol: no mall store, so " + it + " isn't listed.", "red");
		return false;
	}
	int lowest = autokol_mallFloor(it);
	if(price < lowest)
	{
		print("autokol: " + price + " Meat is under the mall's lowest price for " + it + " (" + lowest + "), so it isn't listed.", "red");
		return false;
	}
	n = min(n, item_amount(it) - 1);
	if(n <= 0 || !is_tradeable(it))
	{
		print("autokol: " + it + " isn't listed: " + (is_tradeable(it) ? "we'd be left without one" : "it can't be traded") + ".", "red");
		return false;
	}
	int before = shop_amount(it);
	put_shop(price, 0, n, it);
	boolean ok = shop_amount(it) >= before + n;
	print("autokol: " + (ok ? "listed " + n + " " + it + " in our store at " + price + " Meat each."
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
	print("autokol: autosold " + sold + " " + it + " for " + autosell_price(it) + " each (" + (sold * autosell_price(it)) + "): " + why + ".", "blue");
	return sold > 0;
}

void buyPermanent()
{
	int reserve = 0;
	foreach it in $items[tenderizing hammer]
	{
		if(available_amount(it) > 0)
		{
			continue;
		}
		// one in Hagnk's (an earlier life's) is pulled, never bought again (user, 2026-12-05: "buypermanent should
		// check hagnk", after autogrim's second life bought a 1,000 Meat tenderizing hammer with one in storage);
		// with no pull left today it's bought (user: "using the pull is good. buy if no pull")
		if(storage_amount(it) > 0 && pulls_remaining() != 0 && take_storage(1, it))
		{
			print("autokol: pulled the " + it + " from Hagnk's instead of buying one.", "blue");
			continue;
		}
		int price = npc_price(it);
		if(price <= 0)
		{
			print("autokol: no store sells us a " + it + " yet.", "blue");
			continue;
		}
		if(my_meat() >= price)
		{
			print("autokol: buying a " + it + " (" + price + " Meat), a permanent purchase.", "blue");
			buy(1, it);
			if(available_amount(it) > 0)
			{
				continue;
			}
		}
		reserve = max(reserve, price);
	}
	// Our own mall store (level 9, 50,000 Meat on the wiki): the queued mall items only turn into Meat once we have it,
	// and every temporary buff before then delays it (user, 2026-11-19). So its price is kept from the start, not only
	// from level 9, and it's bought as soon as the game sells it to us and the Meat is there (buyStore).
	if(!ownsStore() && !(my_level() >= 9 && can_interact() && my_meat() >= 50000 && buyStore()))
	{
		reserve = max(reserve, 50000);
	}
	set_property("auto_permanentReserve", reserve);
	if(reserve > 0)
	{
		print("autokol: keeping " + reserve + " Meat for permanent purchases before any temporary buffs.", "blue");
	}
}

// Familiars are permanent (user, 2026-11-19: "use the smiling rat if we dont have that pet. if its a duplicate then
// mall"). Hatch any hatchling whose familiar we don't have; a duplicate is excess, which sellDrops offers to the
// mall. Quest hatchlings (the mosquito larva) are left to their quest. Hatching needs a familiar already owned, since
// the terrarium comes with the first one.
familiar auto_hatchesInto(item it)
{
	foreach fam in $familiars[]
	{
		if(fam.hatchling == it)
		{
			return fam;
		}
	}
	return $familiar[none];
}

void hatchNewFamiliars()
{
	boolean ownsFamiliar = false;
	foreach fam in $familiars[]
	{
		if(have_familiar(fam))
		{
			ownsFamiliar = true;
			break;
		}
	}
	if(!ownsFamiliar)
	{
		return;
	}
	foreach it, n in get_inventory()
	{
		familiar fam = auto_hatchesInto(it);
		if(fam == $familiar[none] || it.quest || have_familiar(fam) || !is_unrestricted(it))
		{
			continue;
		}
		print("autokol: hatching " + it + " into a " + fam + ", a familiar we don't have.", "blue");
		use(1, it);
	}
}

// The bone pet: while it's being collected (a fork side quest), each of the 100 dusty bone parts (items 1800-1899,
// from piles of dusty animal bones) is needed once; duplicates are excess. Once the Misshapen Animal Skeleton is ours,
// every part is excess.
boolean isBonePart(item it)
{
	return it.to_int() >= 1799 && it.to_int() <= 1899;		// 1799 is the assembled dusty animal skull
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
		if(sold > 0) print("autokol: autosold " + sold + " " + it + " for " + (sold * autosell_price(it)) + " Meat: its only use is to be sold, and we have under 100,000 Meat.", "blue");
	}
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
			print("autokol: autosold " + held + " " + it + " for " + (held * autosell_price(it)) + " Meat.", "blue");
		}
	}
	boolean sellOnlyDue = autokol_sellOnlyDue();
	if(count(dropped) == 0 && !sellOnlyDue) return;
	int[int] named;		// items the scripts use, and how many to keep (named_items.py)
	file_to_map("autokol/autokol_named_items.txt", named);
	if(count(named) == 0)
	{
		print("autokol: autokol_named_items.txt is missing or empty, so nothing is sold.", "red");
		return;
	}
	int[item] keepList;			// items kept in a set number, -1 for all (autokol_keep.txt)
	file_to_map("autokol/autokol_keep.txt", keepList);
	int[int] useful;			// useful items, and the most one recipe takes (useful_items.py)
	file_to_map("autokol/autokol_useful_items.txt", useful);
	if(count(useful) == 0)
	{
		print("autokol: autokol_useful_items.txt is missing or empty, so nothing is sold.", "red");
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
			print("autokol: queued for the mall (no store yet): " + spare + " " + it + " at about " + mall + " each (" + (spare * mall) + "), keeping " + keep + ".", "blue");
			mallTotal += spare * mall;
		}
		else if(sell > 0)
		{
			int before = item_amount(it);
			autosell(spare, it);
			int sold = before - item_amount(it);
			print("autokol: autosold " + sold + " " + it + " for " + sell + " each (" + (sold * sell) + "), keeping " + keep + ".", "blue");
			autoTotal += sold * sell;
		}
	}
	if(autoTotal > 0 || mallTotal > 0)
	{
		print("autokol: " + autoTotal + " Meat autosold; " + mallTotal + " Meat for the mall, queued until we have a store.", "blue");
	}
}

// Crafted upgrades (user, 2026-11-19): "gear happens by questing if you make the most of what you have", recipes are
// permanent purchases, and "farmable parts should get the zones they drop in prioritised rather than buying, farming
// gains meat and stats as well as the drop". The candidates come from the recipes, not the maximizer: its buyable scope
// only offers the best mall item a slot, never cheap craftable gear, and nothing untradeable at all.
//   - recipes: autokol_gear_recipes.txt, every meatpasting, smithing, multi-use, cooking and mixing recipe (gear_recipes.py,
//     from mafia's data, planned every step down; mafia
//     hides smithing recipes from get_ingredients without a hammer)
//   - candidates: gear we can equip and don't own, whose recipe method we can use (Super-Advanced Meatsmithing for
//     weapons, Armorcraftiness for armour); a hammer, oven or cocktail kit we lack is one more part of the plan
//   - value: its modifiers under the weights of autoscend's last maximizer statement, less what's in that slot now (an
//     empty slot is 0). An approximation of the maximizer's sum, not the maximizer.
//   - parts: held, or bought from an NPC, or meat paste and meat stacks from Meat; a part some monster drops in a zone we
//     can enter is farmed; a part only the mall has is bought once everything else is in and the mall parts fit a
//     quarter of Meat on hand (the meatcar rule). Never uses quest items, bone pet parts or anything worn.
//   - upgrades whose purchases cost more than 1,000 Meat beyond what we have are aspirational and left out
//   - makes up to 3 affordable upgrades a check, best gain first; the best one needing a farmed part sets auto_farmZone
//     and auto_farmItem for the fork's experience fallback.

string[int] autokol_recipeLines;
string[item] autokol_recipes;		// output -> "method|id:qty,id:qty" (the first recipe we can use)
boolean[item] autokol_manualRecipes;	// recipes create() won't make (MANUAL in mafia's data): smithed on the crafting page

// The methods we can plan with. A tool isn't a gate: the hammer, the oven and the cocktail kit are parts the recipe
// needs once, bought or made like any other (autokol_methodTool; user, 2026-11-26: "the hammer, oven and drinks cabinet
// are just unlisted components needed to make, not a gate"). Skills are: weapon and armour smithing need them.
boolean recipeMethodOk(string method)
{
	switch(method)
	{
	case "COMBINE":
	case "SMITH":
	case "MUSE":		// using several (the bricks of sand, turtlemail gear) or one of something
	case "SUSE":
	case "COOK":
	case "MIX": return true;
	case "WSMITH": return have_skill($skill[Super-Advanced Meatsmithing]);
	case "ASMITH": return have_skill($skill[Armorcraftiness]);
	}
	return false;
}

// The tool a method needs that we don't have yet, else none: a tenderizing hammer to smith (the Knoll's smith needs
// none), a Dramatic range to cook, a cocktailcrafting kit to mix.
item autokol_methodTool(string method)
{
	switch(method)
	{
	case "SMITH":
	case "WSMITH":
	case "ASMITH": return knoll_available() ? $item[none] : $item[tenderizing hammer];
	case "COOK": return get_property("hasRange").to_boolean() || get_property("auto_haveoven").to_boolean() ? $item[none]
		: $item[Dramatic&trade; range];
	case "MIX": return get_property("hasCocktailKit").to_boolean() ? $item[none] : $item[Queue Du Coq cocktailcrafting kit];
	}
	return $item[none];
}

void loadRecipes()
{
	if(count(autokol_recipes) > 0) return;
	file_to_map("autokol/autokol_gear_recipes.txt", autokol_recipeLines);
	foreach i, line in autokol_recipeLines
	{
		string[int] f = split_string(line, "\\|");
		item out = f[0].to_int().to_item();
		if(count(f) < 3 || out == $item[none] || (autokol_recipes contains out) || !recipeMethodOk(f[1])) continue;
		autokol_recipes[out] = f[1] + "|" + f[2];
		if(count(f) > 3 && f[3] == "MANUAL") autokol_manualRecipes[out] = true;
	}
}

int[item] recipeParts(item it)
{
	int[item] parts;
	if(!(autokol_recipes contains it)) return parts;
	string[int] f = split_string(autokol_recipes[it], "\\|");
	foreach i, pq in split_string(f[1], ",")
	{
		string[int] x = split_string(pq, ":");
		parts[x[0].to_int().to_item()] += x[1].to_int();
	}
	return parts;
}

// Whether autokol can carry out KoLmafia's way of making an item (its craft_type): smithing, cooking, mixing, meatpasting,
// or using one or several, with any skill or item the method names held; a Coin Master's trade only while that Coin
// Master is open to us. Anything else (a Coin Master we can't reach, the Still, the Floundry, Rodoric, jewelry pliers,
// ...) isn't a recipe for the planners. On 2026-12-09 grimwiz bought 500 warbear whosits (484,269 Meat) for a warbear
// laser bowtie and 36 Xiblaxian parts (30,080 Meat) for a Xiblaxian residence-cube: the chunk and the cube are trades at
// a Warbear Black Box and a Xiblaxian 5D printer it doesn't own, so create() made neither (user: "buying items not to
// use is a deadly bug").
//
// A crafter the character reaches through its class or a zone it has opened counts too (user, 2026-12-15: "for classes
// that have class based access to crafters or where a character has access to a zone unlock them"): Rodoric, the
// Staffcrafter (chefstaves, Saucerors and Pastamancers at their guild), Nash Crosby's Still (Moxie classes), the Malus of
// Forethought (Muscle classes), Supertinkering (the Gnomish Gnomads Camp, gnome signs) and Phineas. KoLmafia decides the
// access: it gives a recipe's ingredients only to a character who can use the crafter (get_ingredients), so on autogrim,
// a Sauceror without a gnome sign, all 21 of Rodoric's recipes showed and none of the Still's, the Malus's or
// Supertinkering's. Before this the planners never made a chefstaff, and the Staff of the Well-Tempered Cauldron (+125%
// spell damage, Mysticality +15) went unseen as an upgrade (2026-12-15). Tool, clan, seasonal and Item of the Month
// crafters stay out.
string[int] AUTOKOL_ACCESS_CRAFTERS = {0: "Rodoric, the Staffcrafter", 1: "Nash Crosby's Still", 2: "Malus of Forethought",
	3: "Supertinkering", 4: "Phineas"};

boolean autokol_canMakeAsMafia(item it)
{
	string how = craft_type(it);
	if(how.starts_with("Coin Master")) return it.seller != $coinmaster[none] && is_accessible(it.seller);
	boolean known = false;
	foreach base in $strings[Meatsmithing, Cooking, Mixing, Meatpasting, multi-use, single-use]
	{
		if(how.starts_with(base)) known = true;
	}
	if(!known)
	{
		foreach i, crafter in AUTOKOL_ACCESS_CRAFTERS
		{
			if(how.starts_with(crafter)) return count(get_ingredients(it)) > 0;
		}
		return false;
	}
	matcher m = create_matcher("\\(([^)]*)\\)", how);
	while(m.find())
	{
		string note = m.group(1);
		if($strings[fancy, not Innabox, not untinkerable, Unavailable in Beecore] contains note) continue;	// the oven and kit are planTool's
		if(note.contains_text("only")) return false;	// males or females only
		skill sk = note.to_skill();
		item tool = note.to_item();
		if(sk != $skill[none]) { if(!have_skill(sk)) return false; }
		else if(tool != $item[none]) { if(available_amount(tool) == 0) return false; }
		else return false;		// a need we can't check
	}
	return true;
}

// An item's parts for the planners: autokol's gear recipes first (mafia hides smithing from get_ingredients without a
// hammer), else whatever KoLmafia can make it from, so a part of a part is planned however it's made (user, 2026-11-26:
// "planners need to be iterative"). The Sandcastle is 20 bricks of sand, and a brick is 5 handfuls of sand (MUSE), which
// the house planner, reading only a dwelling's own parts, never got down to.
//
// KoLmafia's recipe counts only when autokol can carry out its method (autokol_canMakeAsMafia); otherwise the item has no
// parts, and only buying it whole or farming it are left.
int[item] autokol_partsOf(item it)
{
	if(autokol_recipes contains it) return recipeParts(it);
	int[item] none;
	if(!autokol_canMakeAsMafia(it)) return none;
	return get_ingredients(it);
}

// How an item is made: autokol's recipe's method, else from KoLmafia's description of it.
string autokol_recipeMethod(item it)
{
	if(autokol_recipes contains it) return split_string(autokol_recipes[it], "\\|")[0];
	string how = craft_type(it);
	if(how.to_lower_case().contains_text("smithing")) return "SMITH";		// KoLmafia's "Meatsmithing"
	if(how.contains_text("Cooking")) return "COOK";
	if(how.contains_text("Mixing")) return "MIX";
	if(how.contains_text("Meatpasting")) return "COMBINE";
	return "";
}

// The adventures n crafts of an item take: smithing, and cooking and mixing without a chef or bartender in the box, an
// adventure each (meatpasting and using take none). Free crafts come off the plan's total (autokol_planCost).
int autokol_craftTurns(item it, int n)
{
	switch(autokol_recipeMethod(it))
	{
	case "SMITH":
	case "WSMITH":
	case "ASMITH": return n;
	case "COOK": return get_property("hasChef").to_boolean() ? 0 : n;
	case "MIX": return get_property("hasBartender").to_boolean() ? 0 : n;
	}
	return 0;
}

// Crafting adventures that cost nothing now: `autokol prevalhalla` sets this to the adventures not yet planned while it
// plans and makes, as a run's last adventures, falling-down drunk after the nightcap, are lost at ascension (user,
// 2026-12-15: "use the nighttime drunken turns to craft next ascention's helpful items"). 0 otherwise. On 2026-12-15 its
// plan used none of grimwiz's 22: at a turn's value (800) a crafting adventure always lost to buying.
int autokol_freeCraftTurns = 0;

// Crafting adventures as Meat: those past the free ones at a turn's value.
float autokol_craftTurnCost(int turns)
{
	return max(0, turns - autokol_freeCraftTurns) * autokol_turnValue(my_meat());
}

int autokol_valueCap(item it, float gain, float[string] w);
int autokol_dayTurns();
int autokol_statSpan(item it, float[string] w);
void autokol_spanReset();
float autokol_pullValue();
float autokol_valueMeat();
void autokol_loadReqs();
int autokol_reqMain(item it);
boolean autokol_getNow(item it, int budget, string what);
int autokol_totalMeat();

// Meatpasting takes a meat paste (10 Meat) on top of its parts.
boolean autokol_pasteRecipe(item it)
{
	if(autokol_recipes contains it) return autokol_recipes[it].starts_with("COMBINE");
	return craft_type(it).contains_text("Meatpasting");
}

record autokol_plan
{
	boolean ok;			// false: a part only the mall has, or one we keep
	int meat;			// NPC parts, meat paste and meat stacks
	int[item] buy;		// NPC parts to buy
	int stacks;			// meat stacks to make
	int[item] farm;		// parts to farm
	int[item] pull;		// parts to take from Hagnk's (in Ronin, a pull each)
	int[item] closet;	// parts to take from the closet (create() won't: autoSatisfyWithCloset is off)
	boolean[item] tools;	// the hammer, oven or cocktail kit its recipes need and we lack, planned once as parts
	int turns;			// crafting adventures, before free crafts (autokol_craftTurns)
};

void planPart(item it, int n, int depth, int[item] claimed, autokol_plan plan);

// A recipe's tool, once a plan, as one more part (autokol_methodTool).
void planTool(item it, int depth, int[item] claimed, autokol_plan plan)
{
	item tool = autokol_methodTool(autokol_recipeMethod(it));
	if(tool == $item[none] || (plan.tools contains tool)) return;
	plan.tools[tool] = true;
	if(available_amount(tool) > 0) return;		// held, worn or closeted: nothing to get
	planPart(tool, 1, depth + 1, claimed, plan);
}

void planPart(item it, int n, int depth, int[item] claimed, autokol_plan plan)
{
	if(!plan.ok || n <= 0) return;
	if(it == $item[meat paste]) { plan.meat += 10 * n; return; }
	if(it.quest || isBonePart(it) || equipped_amount(it) > 0) { plan.ok = false; return; }
	int have = max(0, item_amount(it) - claimed[it]);
	int use = min(have, n);
	claimed[it] += use;
	n -= use;
	if(n <= 0) return;
	// then the closet: a part we have there is not short, so it's neither bought nor made
	int closeted = min(n, max(0, closet_amount(it) - plan.closet[it]));
	plan.closet[it] += closeted;
	n -= closeted;
	if(n <= 0) return;
	// An NPC store's part that costs less than a pull is worth is bought rather than pulled (user, 2026-12-10: "pulls get
	// prioritised for stuff that has to come in using them").
	if(inRonin() && npc_price(it) > 0 && npc_price(it) < autokol_pullValue())
	{
		plan.meat += npc_price(it) * n; plan.buy[it] += n; return;
	}
	// Parts in Hagnk's come first after what we hold (user, 2026-11-19: grimwiz has eel skins, brass gears and tophats
	// there by the hundred). Hardcore can't pull.
	if(!in_hardcore())
	{
		int stored = min(n, max(0, autokol_pullableToday(it) - plan.pull[it]));
		plan.pull[it] += stored;
		n -= stored;
		if(n <= 0) return;
	}
	if(it == $item[meat stack]) { plan.meat += 100 * n; plan.stacks += n; return; }
	if(npc_price(it) > 0) { plan.meat += npc_price(it) * n; plan.buy[it] += n; return; }
	int[item] parts = autokol_partsOf(it);
	if(count(parts) > 0 && depth < 8)		// down to what drops, sells or is held, however many steps (a cycle stops at 8)
	{
		// Bought whole when the mall has it for less than making it costs (user, 2026-12-15: "fix it"): the Staff of the
		// Grand Flambé's plan made its flaming mushroom wine from a 17,491 Meat mushroom fermenting solution when the wine
		// sold for 211, so the staff came to 65,366 instead of about 48,000. Making is priced the same way it's planned
		// (a scratch plan of its parts: Meat, crafting turns at autokol_turnValue, parts to farm at their price; with a part
		// of no known price making stays the plan), both sides at their last known price (historical_price, no mall search) and, in Ronin, a pull a
		// unit bought. A part bought whole goes to the plan's farm list, where autokol_planGet decides buy or farm for it,
		// as for any part with no recipe.
		int whole = is_tradeable(it) && !(in_hardcore() && !can_interact()) ? historical_price(it) : 0;
		if(whole > 0)
		{
			autokol_plan made;
			made.ok = true;
			int[item] scratch;
			foreach x, c in claimed scratch[x] = c;
			if(autokol_pasteRecipe(it)) made.meat += 10 * n;
			made.turns += autokol_craftTurns(it, n);
			planTool(it, depth, scratch, made);
			foreach part, q in parts planPart(part, q * n, depth + 1, scratch, made);
			float pull = inRonin() ? autokol_pullValue() : 0.0;
			float madeCost = made.meat + autokol_craftTurnCost(made.turns);
			boolean unpriced = false;		// a part with no known price: making stays the plan, as before
			foreach p, q in made.farm
			{
				int pp = is_tradeable(p) ? historical_price(p) : 0;
				if(pp <= 0) unpriced = true;
				madeCost += (pp + pull) * q;
			}
			foreach p, q in made.pull madeCost += pull * q;
			if(!made.ok || (!unpriced && (whole + pull) * n < madeCost))
			{
				plan.farm[it] += n;
				return;
			}
		}
		if(autokol_pasteRecipe(it)) plan.meat += 10 * n;
		plan.turns += autokol_craftTurns(it, n);
		planTool(it, depth, claimed, plan);
		foreach part, q in parts planPart(part, q * n, depth + 1, claimed, plan);
		return;
	}
	plan.farm[it] += n;		// not held, no NPC sells it, no recipe: farm it if something we can reach drops it
}

autokol_plan planCraft(item it, int n)
{
	autokol_plan plan;
	plan.ok = true;
	int[item] claimed;
	int[item] parts = autokol_partsOf(it);
	if(autokol_pasteRecipe(it)) plan.meat += 10 * n;
	plan.turns += autokol_craftTurns(it, n);
	planTool(it, 0, claimed, plan);
	foreach part, q in parts planPart(part, q * n, 1, claimed, plan);
	return plan;
}

autokol_plan planCraft(item it)
{
	return planCraft(it, 1);
}


// The cap a statement puts on a modifier ("4.0ml 94max": Monster Level counts up to 94 in all), by modifier name, as
// statementWeights last read them.
float[string] autokol_caps;

// The weight each modifier gets in a maximizer statement such as autoscend's
// "5item,meat,0.5initiative,0.1da 1000max,dr,0.5all res,1.5mainstat,-fumble,...", and its cap in autokol_caps.
float[string] statementWeights(string stmt)
{
	float[string] w;
	clear(autokol_caps);
	string[string] names = {"item": "Item Drop", "meat": "Meat Drop", "initiative": "Initiative", "da": "Damage Absorption",
		"dr": "Damage Reduction", "hp": "Maximum HP", "mp": "Maximum MP", "weapon damage": "Weapon Damage",
		"weapon damage percent": "Weapon Damage Percent", "familiar weight": "Familiar Weight",
		"familiar exp": "Familiar Experience", "exp": "Experience", "fumble": "Fumble", "spell damage": "Spell Damage",
		"spell damage percent": "Spell Damage Percent", "ml": "Monster Level", "muscle experience": "Muscle Experience",
		"muscle experience percent": "Muscle Experience Percent", "mysticality experience": "Mysticality Experience",
		"mysticality experience percent": "Mysticality Experience Percent", "moxie experience": "Moxie Experience",
		"moxie experience percent": "Moxie Experience Percent", "mus": "Muscle", "mys": "Mysticality", "mox": "Moxie",
		"mp regen": "MP Regen Min", "hp regen": "HP Regen Min"};
	foreach i, raw in split_string(stmt, ",")
	{
		string tok = trim(raw.to_lower_case());
		if(tok == "" || tok.starts_with("+") || tok == "-tie" || tok == "effective" || tok.contains_text("equip")) continue;
		autokol_term t = autokol_parseTerm(tok);
		if(!t.ok) continue;
		float weight = t.weight;
		string key = t.key;
		boolean capped = t.capped;
		float cap = t.cap;
		if(key == "mainstat") key = my_primestat().to_string().substring(0, 3).to_lower_case();
		if(key == "all res")
		{
			foreach el in $strings[Hot, Cold, Spooky, Stench, Sleaze]
			{
				w[el + " Resistance"] += weight;
				if(capped) autokol_caps[el + " Resistance"] = cap;
			}
			continue;
		}
		matcher el = create_matcher("^(hot|cold|spooky|stench|sleaze) (dmg|damage|res|resistance)$", key);
		if(el.find())
		{
			string mod = el.group(1).substring(0, 1).to_upper_case() + el.group(1).substring(1)
				+ (el.group(2).starts_with("d") ? " Damage" : " Resistance");
			w[mod] += weight;
			if(capped) autokol_caps[mod] = cap;
			continue;
		}
		if(key == "elemental damage")
		{
			foreach el in $strings[Hot, Cold, Spooky, Stench, Sleaze]
			{
				w[el + " Damage"] += weight;
				if(capped) autokol_caps[el + " Damage"] = cap;
			}
			continue;
		}
		if(names contains key)
		{
			w[names[key]] += weight;
			if(capped) autokol_caps[names[key]] = cap;
		}
	}
	return w;
}

// Our own totals of the capped modifiers, read once a check (autokol_spanReset clears them, as what we wear changes).
float[string] autokol_totalCol;

// What an item gives of a modifier, with a stat's percent bonus as points of the base stat and armour's power as its
// damage absorption.
float gearValue(item it, string mod)
{
	if(it == $item[none]) return 0;
	float v = autokol_modValue(it, mod);
	if(mod == "Muscle") v += autokol_modValue(it, "Muscle Percent") * my_basestat($stat[Muscle]) / 100.0;
	if(mod == "Mysticality") v += autokol_modValue(it, "Mysticality Percent") * my_basestat($stat[Mysticality]) / 100.0;
	if(mod == "Moxie") v += autokol_modValue(it, "Moxie Percent") * my_basestat($stat[Moxie]) / 100.0;
	if(mod == "Damage Absorption" && ($slots[hat, shirt, pants] contains to_slot(it) || item_type(it) == "shield"))
	{
		v += get_power(it);
	}
	return v;
}

// A capped modifier counts only up to the room the cap leaves once the slot's present item is taken off (user,
// 2026-11-19): at ML 84 under autoscend's "4.0ml 94max", any item counts for at most 10 ML, and the candidates for a
// slot and the bar they're held to all get the same room. Without a cap, all of it counts.
float gearScore(item it, float[string] w)
{
	if(it == $item[none]) return 0;
	float score = 0;
	slot sl = to_slot(it);
	foreach mod, weight in w
	{
		float v = gearValue(it, mod);
		if(autokol_caps contains mod && v > 0)
		{
			if(!(autokol_totalCol contains mod)) autokol_totalCol[mod] = numeric_modifier(mod);
			float others = autokol_totalCol[mod] - gearValue(equipped_item(sl), mod);
			v = min(v, max(0.0, autokol_caps[mod] - others));
		}
		score += weight * v;
	}
	// a weapon hits for a tenth to a fifth of its power, 0.15 on average, so its power counts for as much as the
	// statement values weapon damage: a lot for a fighter, nothing for a statement without it (user, 2026-11-19)
	if(to_slot(it) == $slot[weapon])
	{
		score += w["Weapon Damage"] * 0.15 * get_power(it);
	}
	return score;
}

// Gear that fits what we wear: equippable now, allowed, a shirt only with Torso Awareness, no off-hand with a two-handed
// weapon. A weapon has to hit with the class's main stat (melee uses Muscle, ranged uses Moxie), by class rather than by
// what's wielded now, which can be a stopgap (user, 2026-11-19); a Mysticality class fights with spells, so it may take
// either. Otherwise any weapon type: the Smacks work with all of them.
// Who can wield a chefstaff (wiki_cache Chefstaff.md): Spirit of Rigatoni, the Avatar of Jarlsberg, or a Sauceror wearing
// a special sauce glove. KoLmafia's can_equip doesn't check it (true for the Staff of the Black Kettle on autogrim, a
// Sauceror with no glove, 2026-12-15). 0: can wield one; 1: can once a special sauce glove is got (the made route buys it,
// autokol_planGet); 2: can't.
int autokol_chefstaffWield()
{
	if(have_skill($skill[Spirit of Rigatoni]) || my_path() == $path[Avatar of Jarlsberg]) return 0;
	if(my_class() != $class[Sauceror]) return 2;
	item glove = $item[special sauce glove];
	return available_amount(glove) + (in_hardcore() ? 0 : storage_amount(glove)) > 0 ? 0 : 1;
}

boolean gearFits(item it)
{
	slot sl = to_slot(it);
	return !(sl == $slot[none] || sl == $slot[familiar] || !can_equip(it) || !is_unrestricted(it)
		|| (item_type(it) == "chefstaff" && autokol_chefstaffWield() == 2)
		|| (sl == $slot[shirt] && !have_skill($skill[Torso Awareness]) && !have_skill($skill[Best Dressed]))
		|| (sl == $slot[weapon] && my_primestat() != $stat[Mysticality] && weapon_type(it) != my_primestat())
		|| (sl == $slot[off-hand] && weapon_hands(equipped_item($slot[weapon])) > 1));
}

// How many of an item are in Hagnk's for this run: none in hardcore, where Hagnk's stays shut until the run ends.
int autokol_stored(item it)
{
	return in_hardcore() ? 0 : storage_amount(it);
}

// How many we own that this run can use: held or worn, or in Hagnk's (user, 2026-11-23: "Gear in Hagnk's is owned,
// dont duplicate it when looking for upgrades").
int autokol_owned(item it)
{
	return available_amount(it) + autokol_stored(it);
}

// ---- Poisonous gear (user, 2026-11-23) ----
// Gear that cuts the main stat by a quarter or more, or whose max HP swing as it goes on or comes off would leave us under
// 75%: "identify poisonous pulls, such as the ... salt shirt
// that should be blacklisted from pulls, and until the king is freed kept in the wardrobe safely out of the way". On
// 2026-11-23 grimwiz's sea salt scrubs (+400 max HP, against 531 without them) went on and off with the zone's gear: on,
// HP read 477/930, so the 75% heal and HP farming fired although nothing had hurt us; off, the HP bought above 531 was
// lost again. The gain counts the item's max HP and max HP percent over our max HP without what's in its slot now. While
// the King is captive, autokol never pulls, makes or buys such gear, and keeps what it owns in the closet, which
// autoscend doesn't use (autostart sets autoSatisfyWithCloset false). It comes back out once it's no longer poisonous
// (our max HP has grown past three times its HP) or the King is freed. Only what autokol put there is taken out.
//   autokol_closetedGear = "<ascension>|<item id>,<item id>,..."

// Off for a trial (user, 2026-12-12: "disable the closet rule to see if this logic fixes the flip flop in a better way"):
// the HP farm now pins worn +HP gear (autokol_hpPins). Off, closeted gear comes back out at the next check
// (autokol_stashPoisonousGear) and nothing is closeted or refused for its max HP swing.
boolean AUTOKOL_CLOSET_RULE = false;

boolean autokol_poisonousGear(item it)
{
	if(!AUTOKOL_CLOSET_RULE || can_interact()) return false;
	slot sl = to_slot(it);
	if(sl == $slot[none] || sl == $slot[familiar]) return false;
	// a quarter or more off the main stat weakens every fight, whatever ML it brings: the red shirt (-50% to all stats)
	string mainPct = my_primestat().to_string() + " Percent";
	if(autokol_modValue(it, mainPct) + autokol_modValue(it, "All Attributes Percent") <= -25) return true;
	// our max HP without it, and without what it would replace in its slot (an accessory replaces nothing we can name)
	float base = my_maxhp();
	if(equipped_amount(it) > 0) base -= autokol_itemHp(it, base);
	else if(sl != $slot[acc1]) base -= autokol_itemHp(equipped_item(sl), base);
	if(base <= 0) return false;
	float moved = autokol_itemHp(it, base);
	// on, up by over a third: full HP reads under 75%; on, down by over a quarter: off again, the HP left reads under 75%
	return moved * 3 > base || moved * 4 < -base;
}

int[int] autokol_closetedGear()
{
	int[int] ids;
	string raw = get_property("autokol_closetedGear");
	string prefix = my_ascensions() + "|";
	if(index_of(raw, prefix) != 0) return ids;
	foreach i, id in split_string(substring(raw, length(prefix)), ",")
	{
		if(id != "") ids[count(ids)] = id.to_int();
	}
	return ids;
}

void autokol_saveClosetedGear(boolean[int] ids)
{
	string out = my_ascensions() + "|";
	boolean first = true;
	foreach id in ids
	{
		out += (first ? "" : ",") + id;
		first = false;
	}
	set_property("autokol_closetedGear", out);
}

void autokol_stashPoisonousGear()
{
	boolean[int] kept;
	foreach i, id in autokol_closetedGear() kept[id] = true;
	// back out: no longer poisonous, or the King is freed
	foreach id in kept
	{
		item it = id.to_item();
		if(closet_amount(it) > 0 && !autokol_poisonousGear(it))
		{
			print("autokol: taking the " + it + " back out of the closet: its max HP no longer swings us under 75%.", "blue");
			take_closet(closet_amount(it), it);
		}
		if(closet_amount(it) == 0) remove kept[id];
	}
	foreach it, n in get_inventory()
	{
		if(!autokol_poisonousGear(it)) continue;
		print("autokol: putting the " + it + " in the closet until the King is freed: it cuts our " + my_primestat()
			+ " by a quarter or more, or moves our max HP by about " + autokol_itemHp(it, my_maxhp()).to_int()
			+ ", which swings us under 75% as it goes on or off.", "blue");
		put_closet(n, it);
		kept[it.to_int()] = true;
	}
	foreach sl in $slots[hat, weapon, off-hand, back, shirt, pants, acc1, acc2, acc3]
	{
		item it = equipped_item(sl);
		if(it == $item[none] || !autokol_poisonousGear(it)) continue;
		equip(sl, $item[none]);
		print("autokol: taking off the " + it + " and putting it in the closet until the King is freed (its max HP swings us under 75%).", "blue");
		put_closet(item_amount(it), it);
		kept[it.to_int()] = true;
	}
	autokol_saveClosetedGear(kept);
}

// An upgrade worth listing fits and isn't owned. Owned includes Hagnk's: gear in storage is never made or bought again
// (user, 2026-11-19, after grimwiz's check proposed making Steam-Hats it has there). Never poisonous gear.
boolean gearCandidate(item it)
{
	return gearFits(it) && autokol_owned(it) == 0 && !autokol_poisonousGear(it);
}

int autokol_budget;					// Meat on hand, set by each pass (autokol_budgetFor takes its share)

// Best benefit first, gear and guild skills alike (user, 2026-11-27: "buy best benefit first", after autogrim's
// guild check would have bought Rage of the Reindeer, +17 for 6,250 Meat, 368 a point, ahead of the nicksilver ring at
// 117 a point): the guild skill with the most gain per Meat (autokol_pickGuildSkill) holds back any gear upgrade worth
// less per Meat while the skill fits its budget, and a skill waits while a gear upgrade worth more per Meat is waiting
// for Meat (autokol_waitingRate, the best gain per Meat of those, from the last upgrade pass).
float autokol_waitingRate;
// The best gain per Meat of any upgrade waiting for Meat at the last check's listing pass, gear we can't come close to
// affording included (_autokol_bestRate). Nothing worth less per Meat is bought, gear or guild skill, so the bar doesn't
// fall as Meat on hand does (user, 2026-11-27: "dont reduce the best of value meat limit as meat drops, that will cause
// substandard gear to be purchased", after autogrim at 3,234 Meat left its silver rings out of the comparison as out of
// reach and bought Blubber Up, +2 for 500 Meat).
float autokol_bestRate;
skill autokol_skillPick;
float autokol_skillPickGain;

int autokol_budgetFor(float gain);

boolean autokol_skillFirst(float gain, int cost)
{
	if(autokol_skillPick == $skill[none] || cost <= 0) return false;
	int price = autokol_skillPick.traincost;
	return autokol_skillPickGain / price > gain / cost && price <= autokol_budgetFor(autokol_skillPickGain);
}

void autokol_noteWaiting(float gain, int cost)
{
	if(cost > 0) autokol_waitingRate = max(autokol_waitingRate, gain / cost);
}

// Whether something worth more per Meat is waiting (autokol_bestRate, or one met earlier in this pass).
boolean autokol_valueHeld(float gain, int cost)
{
	return cost > 0 && gain / cost < max(autokol_bestRate, autokol_waitingRate) * 0.999;
}

// The Meat an upgrade may take: a quarter of what's on hand (the meatcar rule), half for one worth over +100 and three
// quarters for one over +200 (user, 2026-11-26: "if an item upgrade is worth more than +100 then spend 50% of meat and if
// worth more than +200 then 75%"). autogrim's slicksilver ring (+230, the Sleaze Damage the ghosts want) cost 6,879 and
// waited for 27,500 Meat on hand at a quarter, while every quest left was held for ghosts.
int autokol_budgetFor(float gain)
{
	int share = gain > 200.0 ? 75 : (gain > 100.0 ? 50 : 25);
	return autokol_budget * share / 100;
}
float[slot] autokol_barCache;		// slotBar by slot, cleared by each pass

// The bar an upgrade has to beat: the best gear we have for the slot (user, 2026-11-19). That's what we hold, worn or
// not (so something just made or bought raises the bar for the rest), and what's in Hagnk's, which is ours already
// (user, 2026-11-23: "Gear in Hagnk's is owned, dont duplicate it when looking for upgrades"), even on a day whose pulls
// are spent: tomorrow's pulls reach it (autokol_gearPull). Not in hardcore, where Hagnk's stays shut until the run ends.
// Not what the mall sells: crafting comes before buying (user, 2026-11-19). For accessories, the third best, since three
// are worn.
float slotBar(slot sl, float[string] w)
{
	if(autokol_barCache contains sl) return autokol_barCache[sl];
	float[int] scores;
	boolean[item] seen;
	foreach s in (sl == $slot[acc1] ? $slots[acc1, acc2, acc3] : $slots[none])
	{
		item e = equipped_item(s);
		if(e != $item[none] && !(seen contains e)) { seen[e] = true; scores[count(scores)] = gearScore(e, w); }
	}
	if(sl != $slot[acc1] && equipped_item(sl) != $item[none])
	{
		seen[equipped_item(sl)] = true;
		scores[count(scores)] = gearScore(equipped_item(sl), w);
	}
	foreach it, n in get_inventory()
	{
		if(to_slot(it) == sl && !(seen contains it) && can_equip(it))
		{
			seen[it] = true;
			scores[count(scores)] = gearScore(it, w);
			if(sl == $slot[acc1] && n > 1 && !boolean_modifier(it, "Single Equip")) scores[count(scores)] = gearScore(it, w);
		}
	}
	if(!in_hardcore())
	{
		foreach it, n in get_storage()
		{
			if(to_slot(it) == sl && !(seen contains it) && gearFits(it))
			{
				seen[it] = true;
				scores[count(scores)] = gearScore(it, w);
				if(sl == $slot[acc1] && n > 1 && !boolean_modifier(it, "Single Equip")) scores[count(scores)] = gearScore(it, w);
			}
		}
	}
	sort scores by -value;
	int k = sl == $slot[acc1] ? 2 : 0;
	float bar = count(scores) > k ? scores[k] : 0.0;
	autokol_barCache[sl] = bar;
	return bar;
}

float slotGain(item it, float[string] w)
{
	return gearScore(it, w) - slotBar(to_slot(it), w);
}


// The pulls a plan's Hagnk's parts take: one an item in Ronin, none otherwise.
int pullsNeeded(autokol_plan plan)
{
	if(!inRonin()) return 0;
	int n = 0;
	foreach part, q in plan.pull n += q;
	return n;
}

// A smithing recipe KoLmafia won't make (MANUAL: the Clothing of Loathing from a Hatred and a Violence piece, the V-11
// items), made on the crafting page the way the game does it: a tenderizing hammer in inventory and the two parts
// (user, 2026-11-22: the Loathing offer "should not be a special case, it should happen automatically when gear is
// considered for upgrades"). The fork's once-an-ascension prompt did run, but defaulted to No when nobody was at the
// screen: the Belt of Loathing was passed over that way on 2026-10-18 and 2026-10-24.
boolean smithManual(item it)
{
	int[item] parts = recipeParts(it);
	if(count(parts) != 2) return false;
	if(item_amount($item[tenderizing hammer]) == 0 && !retrieve_item(1, $item[tenderizing hammer])) return false;
	string url = "craft.php?action=craft&mode=smith&pwd&qty=1";
	string ab = "a";
	foreach part in parts
	{
		if(item_amount(part) == 0) return false;
		url += "&" + ab + "=" + part.to_int();
		ab = "b";
	}
	int before = item_amount(it);
	visit_url(url);
	return item_amount(it) > before;
}

boolean makeCraft(item it, autokol_plan plan)
{
	foreach part, n in plan.closet
	{
		int before = item_amount(part);
		take_closet(n, part);
		if(item_amount(part) < before + n)
		{
			print("autokol: couldn't take " + n + " " + part + " from the closet.", "red");
			return false;
		}
	}
	foreach part, n in plan.pull
	{
		int before = item_amount(part);
		if(inRonin()) pullXWhenHaveY(part, n, before);
		else take_storage(n, part);
		if(item_amount(part) < before + n)
		{
			print("autokol: couldn't take " + n + " " + part + " from Hagnk's.", "red");
			return false;
		}
	}
	foreach part, n in plan.buy
	{
		buy(n, part);
	}
	if(plan.stacks > 0)
	{
		create(plan.stacks, $item[meat stack]);
	}
	foreach tool in plan.tools		// an oven or cocktail kit goes in the campground; the hammer just has to be held
	{
		if(tool != $item[tenderizing hammer] && item_amount(tool) > 0) use(1, tool);
	}
	string npcs = get_property("autoSatisfyWithNPCs");
	set_property("autoSatisfyWithNPCs", true);
	boolean done = (autokol_manualRecipes contains it) ? smithManual(it) : (create(1, it) && available_amount(it) > 0);
	set_property("autoSatisfyWithNPCs", npcs);
	return done;
}

boolean autokol_farmTaken;			// planDwelling set the farm target, so upgradePass leaves it
string autokol_dwellingWatch;		// its farmed parts, for autokol_watchItems
float autokol_lastDropChance;		// bestDropZone's chance a turn of the drop, in the zone it returned
string autokol_lastNcPick;			// and when a non-combat there gives it, the fork's auto_ncPick for it, else ""

// What non-combats give (autokol_nc_rewards.txt, written by nc_rewards.py from KoLmafia's own choice data), by item:
// noncombats are often the only source, as for white rice and wooden stakes (user, 2026-11-19).
record autokol_ncReward
{
	location loc;
	int choice;
	int option;
	string path;		// the steps before it, "choice:option,choice:option"
	int roots;			// how many choices the zone gives directly, to split its non-combat rate between
};
string[int] autokol_ncLines;
autokol_ncReward[item][int] autokol_ncRewards;

void loadNcRewards()
{
	if(count(autokol_ncRewards) > 0) return;
	file_to_map("autokol/autokol_nc_rewards.txt", autokol_ncLines);
	foreach i, line in autokol_ncLines
	{
		string[int] f = split_string(line, "\\|");
		if(count(f) < 6) continue;
		autokol_ncReward r;
		r.loc = f[0].to_location();
		r.choice = f[1].to_int();
		r.option = f[2].to_int();
		r.path = f[4];
		r.roots = max(1, f[5].to_int());
		item it = f[3].to_int().to_item();
		if(r.loc == $location[none] || it == $item[none]) continue;
		int n = (autokol_ncRewards contains it) ? count(autokol_ncRewards[it]) : 0;
		autokol_ncRewards[it][n] = r;
	}
}

// The zone where a turn is likeliest to give the part: a monster's drop, or a non-combat's reward (the zone's
// non-combat rate, split evenly between the choices it gives directly). A non-combat option that gave nothing today (the
// fork's _auto_ncPickSpent, such as a once-a-day reward already taken) doesn't count.
// Every drop's best farmable zone and its chance a turn, built in one pass over the zones the first time a check asks
// (cleared at the start of each check, as our zones and item drop change): asked once per part or piece of gear, the
// pass over every zone took minutes once drop gear was a source (2026-11-29).
location[item] autokol_dropZoneOf;
float[item] autokol_dropChanceOf;
boolean autokol_dropTableBuilt;

void autokol_buildDropTable(float itemBonus)
{
	clear(autokol_dropZoneOf);
	clear(autokol_dropChanceOf);
	foreach loc in $locations[]
	{
		if(!autokol_zoneOk(loc)) continue;		// the fallback's own test, so a zone chosen here is one it will go to
		float[item] here;
		foreach mob, rate in appearance_rates(loc, false)
		{
			if(mob == $monster[none] || rate <= 0) continue;
			foreach i, d in item_drops_array(mob) here[d.drop] += rate / 100.0 * autokol_dropChance(d.rate, d.type, itemBonus);
		}
		foreach it, chance in here
		{
			if(chance > autokol_dropChanceOf[it])
			{
				autokol_dropChanceOf[it] = chance;
				autokol_dropZoneOf[it] = loc;
			}
		}
	}
	autokol_dropTableBuilt = true;
}

// ---- The Around the World Quest (user, 2026-12-15: "add the around the world quest to autokol, try for the cauldron
// staff") ----
// around the world, untradeable booze, is a part of the Staff of the Black Kettle and so of the Well-Tempered Cauldron
// (+125% spell damage, Rodoric). The quest (wiki_cache Around_the_World_Quest.md):
//   1. undisguised at the Orcish Frat House or its bombed version, until "I Just Wanna Fly" / "Me Just Want Fly"
//      (KoLmafia STOP encounters);
//   2. the Obligatory Pirate's Cove until "Remembarrr the Main", which gives the Spanish fly trap;
//   3. with the trap in the off-hand, the Hippy Camp or its bombed version (never in the hippy disguise) until 5 Spanish
//      flies, a 25% base drop a fight (KoLmafia's "c25");
//   4. the Frat House again: "Lording Over The Flies" / "Chieftain of the Flies" turns 5 flies into an around the world,
//      as often as there are flies.
// Planned like a farmed part (bestDropZone: the step's zone, at one over the turns left), played by autokol_farmRoute
// through autokol_atwTurn. KoLmafia keeps no property for step 1: autokol_atwHeard holds the ascension it was heard in.
item AUTOKOL_ATW = $item[around the world];

location autokol_atwFrat()
{
	foreach loc in $locations[The Orcish Frat House (Bombed Back to the Stone Age), The Orcish Frat House]
	{
		if(can_adventure(loc)) return loc;
	}
	return $location[none];
}

location autokol_atwCamp()
{
	foreach loc in $locations[The Hippy Camp (Bombed Back to the Stone Age), The Hippy Camp]
	{
		if(can_adventure(loc)) return loc;
	}
	return $location[none];
}

boolean autokol_atwHeard()
{
	return get_property("autokol_atwHeard") == my_ascensions().to_string();
}

// The zone of the step we're on, or none while one the rest needs is closed (the island not open, the war on).
location autokol_atwZone()
{
	location frat = autokol_atwFrat();
	location camp = autokol_atwCamp();
	location cove = $location[The Obligatory Pirate's Cove];
	if(frat == $location[none] || camp == $location[none] || !can_adventure(cove)) return $location[none];
	if(item_amount($item[Spanish fly]) >= 5) return frat;
	if(available_amount($item[Spanish fly trap]) > 0) return camp;
	return autokol_atwHeard() ? cove : frat;
}

// The turns the rest of the quest takes: each of its non-combats at its zone's non-combat rate (KoLmafia's
// appearance_rates, counting it as the zone's only one), the flies at 25% a fight.
float autokol_atwTurnsLeft()
{
	float nc(location loc)
	{
		return max(0.02, appearance_rates(loc, false)[$monster[none]] / 100.0);
	}
	location frat = autokol_atwFrat();
	location camp = autokol_atwCamp();
	int flies = item_amount($item[Spanish fly]);
	float turns = 1.0 / nc(frat);
	if(flies < 5)
	{
		turns += (5 - flies) / (0.25 * (1.0 - min(0.9, appearance_rates(camp, false)[$monster[none]] / 100.0)));
		if(available_amount($item[Spanish fly trap]) == 0)
		{
			turns += 1.0 / nc($location[The Obligatory Pirate's Cove]);
			if(!autokol_atwHeard()) turns += 1.0 / nc(frat);
		}
	}
	return turns;
}

// One turn of the quest. True when an adventure was played.
boolean autokol_atwTurn()
{
	location zone = autokol_atwZone();
	if(zone == $location[none])
	{
		print("autokol: the Around the World Quest needs the Frat House, the Pirate's Cove and the Hippy Camp, and one is closed.", "red");
		return false;
	}
	if(autokol_statsTooLowFor(zone)) return false;
	item trap = $item[Spanish fly trap];
	boolean flies = zone == autokol_atwCamp();
	string step = item_amount($item[Spanish fly]) >= 5 ? "5 Spanish flies to the frat boys"
		: flies ? "Spanish flies (" + item_amount($item[Spanish fly]) + " of 5), with the fly trap on"
		: zone == $location[The Obligatory Pirate's Cove] ? "the Spanish fly trap" : "the frat boys' talk of flies";
	print("autokol: the Around the World Quest: " + step + " in " + zone + ", about " + round(autokol_atwTurnsLeft())
		+ " turns to an around the world.", "blue");
	// the trap goes on directly as well as into autoscend's statement: the statement is only applied by autoscend's
	// pre-adventure script, which a call from outside autokol's loop doesn't run (2026-12-15: 58 fights in the bombed Hippy
	// Camp, no trap on, no flies)
	if(flies)
	{
		addToMaximize("+equip " + trap);
		if(!have_equipped(trap)) equip($slot[off-hand], trap);
		if(!have_equipped(trap))
		{
			removeFromMaximize("+equip " + trap);
			print("autokol: the Spanish fly trap wouldn't go on (its reason is in the CLI above), so no fly hunt.", "red");
			return false;
		}
	}
	// the hand-in, Lording Over The Flies (choice 72) or Chieftain of the Flies (181), answered "give him the flies" (1)
	// for this turn only (wiki_cache Lording_Over_The_Flies.md, Chieftain_of_the_Flies.md): autogrim had choice 72 at 2,
	// "Keep 'Em", and kept its 5 flies twice on 2026-12-15. Neither answer uses an adventure.
	boolean handIn = item_amount($item[Spanish fly]) >= 5;
	string old72 = get_property("choiceAdventure72");
	string old181 = get_property("choiceAdventure181");
	if(handIn)
	{
		set_property("choiceAdventure72", "1");
		set_property("choiceAdventure181", "1");
	}
	boolean played;
	try
	{
		played = autokol_fallbackAdventure(zone);
	}
	finally
	{
		if(handIn)
		{
			set_property("choiceAdventure72", old72);
			set_property("choiceAdventure181", old181);
		}
	}
	if(flies) removeFromMaximize("+equip " + trap);
	string enc = get_property("lastEncounter");
	if(enc == "I Just Wanna Fly" || enc == "Me Just Want Fly")
	{
		set_property("autokol_atwHeard", my_ascensions());
		print("autokol: the frat boys want Spanish flies; next, the fly trap in the Pirate's Cove.", "blue");
	}
	return played;
}

location bestDropZone(item part, float itemBonus)
{
	autokol_lastNcPick = "";
	if(!autokol_dropTableBuilt) autokol_buildDropTable(itemBonus);
	location best = autokol_dropZoneOf[part];
	float bestChance = autokol_dropChanceOf[part];
	if(part == AUTOKOL_ATW && autokol_atwZone() != $location[none])
	{
		best = autokol_atwZone();
		bestChance = 1.0 / max(1.0, autokol_atwTurnsLeft());
	}
	if(autokol_ncRewards contains part)
	{
		boolean[string] spent;
		foreach i, s in split_string(get_property("_auto_ncPickSpent"), ",") spent[s] = true;
		foreach i, r in autokol_ncRewards[part]
		{
			if(spent contains (r.choice + ":" + r.option) || !autokol_zoneOk(r.loc)) continue;
			float chance = appearance_rates(r.loc, false)[$monster[none]] / 100.0 / r.roots;
			if(chance > bestChance)
			{
				best = r.loc;
				bestChance = chance;
				autokol_lastNcPick = (r.path == "" ? "" : r.path + ",") + r.choice + ":" + r.option + ":" + part.to_int();
			}
		}
	}
	autokol_lastDropChance = bestChance;
	return best;
}

// Shared by the passes of a check.
float[string] autokol_weights;
string[item] autokol_stores;		// item -> the NPC stores that sell it
string[item] autokol_opener;		// item -> the quest or unlock that opens its store, when one can

void loadStores()
{
	if(count(autokol_stores) > 0) return;
	// Stores a quest or unlock can open for us, by shop id, with what opens them. A locked store not listed here is one
	// no quest opens for this character (another guild's store, a moon sign's, a clan's, an Item of the Month's, a
	// seasonal or path store), so its gear isn't a reason to do anything and isn't logged. Never clan stores.
	string[string] questStores = {
		"guildstore3": "the guild test (Seal Clubbers and Turtle Tamers)",
		"unclep": "the Desert Beach (a bitchin' meatcar)"
	};
	string[int] storeLines;
	file_to_map("autokol/autokol_npc_gear.txt", storeLines);
	foreach i, line in storeLines
	{
		string[int] f = split_string(line, "\\|");
		item it = f[0].to_int().to_item();
		if(count(f) < 3 || it == $item[none] || f[2] == "fwshop") continue;
		autokol_stores[it] = (autokol_stores contains it) ? autokol_stores[it] + ", " + f[1] : f[1];
		if(questStores contains f[2]) autokol_opener[it] = questStores[f[2]];
	}
}

// One pass over every upgrade, crafted or from an NPC store, best gain first, each against the best we own for its slot.
// With act, it does the first thing it can (make, buy the mall parts and make, or buy from a store) and returns true, so
// the caller ranks again with that item in hand (user, 2026-11-19). Without act it buys and makes nothing: it logs the
// list, sets the farm target and writes the parts the fork watches for.
// autoscend's baseline statement (resetMaximize's: the user's auto_maximize_baseline, else defaultMaximizeStatement), not
// auto_maximize_current, which holds whatever the last zone or quest added: the Typical Tavern's "500ml 98max" made
// every +ML item the best upgrade on grimwiz (2026-11-19). Gear is kept for the whole run, not one zone.
string autokol_baselineStatement()
{
	string stmt = get_property("auto_maximize_baseline");
	if(stmt == "" || stmt.to_lower_case() == "default" || stmt.to_lower_case() == "disabled")
	{
		stmt = defaultMaximizeStatement();
	}
	return stmt;
}

// The statement autoscend wears gear by this turn: auto_maximize_current, or the baseline when it's empty.
string autokol_wearStatement()
{
	string stmt = get_property("auto_maximize_current");
	return stmt == "" ? autokol_baselineStatement() : stmt;
}

// The kit's terms (autokol_noteKit), for what the upgrade check gets and pulls but not for what autoscend wears.
string autokol_kitTerms()
{
	string kit = get_property("_autokol_kitTerms");
	return kit == "" ? "" : "," + kit;
}

// Only gear autoscend will wear is worth getting (user, 2026-11-23: "gear is only useful if it gets worn, if autokol pulls
// things that autoscend wont wear that is an awful bug as it burns meat/turns acquiring and burns a valuable pull").
// autoscend's maximizer, with this turn's statement (autokol_wearStatement) and everything it can make, buy or pull now,
// is asked once a pass which items it would equip. An upgrade it could get now but doesn't pick is dropped. One it can't
// get now (parts still to farm, a drop the mall can't supply us, a store not open yet) can't be asked about this way, so
// it's judged on autokol's own score (gearScore) until it can. Gear that drops is asked about too, since the getter can
// buy it (autokol_planGet): from 079e720 until this test it was bought on autokol's score alone.
boolean[item] autokol_wouldWear;

void autokol_askMaximizer()
{
	clear(autokol_wouldWear);
	foreach i, entry in maximize(autokol_wearStatement() + autokol_kitTerms(), 0, 0, 3, "equip")
	{
		if(entry.item != $item[none] && entry.score > 0) autokol_wouldWear[entry.item] = true;
	}
}

boolean autokol_worthGetting(item it)
{
	boolean gettableNow = creatable_amount(it) > 0 || npc_price(it) > 0 || (can_interact() && mall_price(it) > 0);
	return !gettableNow || (autokol_wouldWear contains it);
}

// Whether buying n of a part beats farming it in zone z, where a turn gives it with chance (the upgrade pass's rule):
// farming costs the turns the drop takes, times the Meat and experience a turn there gives up against where we'd
// otherwise go (ref, autokol_fallbackZone), and buying wins only when it fits the budget and farming costs more than bias
// times its price (autokol_farmBias). A part the budget can't cover yet is farmed, since farming is then the only way
// forward (user, 2026-11-19).
boolean autokol_buyBeatsFarm(item p, int n, location z, float chance, int price, int budget, location ref, float bias)
{
	float refMeat = ref == $location[none] ? 0.0 : autokol_zoneMeatPerTurn(ref);
	float refExp = ref == $location[none] ? 0.0 : autokol_zoneExpScore(ref);
	float farmTurns = n / max(chance, 0.0001);
	float lostMeat = max(0.0, refMeat - autokol_zoneMeatPerTurn(z));
	float lostExp = refExp > 0 ? max(0.0, 1.0 - autokol_zoneExpScore(z) / refExp) : 0.0;
	float farmCost = farmTurns * (lostMeat + 50.0 * lostExp);
	// a mall buy in Ronin takes a pull each, at a pull's worth (user, 2026-12-10: "pulls get prioritised for stuff that
	// has to come in using them"); an NPC store's takes none
	float buyCost = price * n + (inRonin() && npc_price(p) <= 0 ? n * autokol_pullValue() : 0.0);
	return price > 0 && price * n <= budget && farmCost > bias * buyCost;
}

// ---- Getting an item (user, 2026-12-03: "make a consistent 'get something' function. it can buy, craft, farm or
// acquire in various ways, and if its made of components they can too. its treating things differently and duplicating
// code that is poisonous"; "farming gives stats and often meat, that needs including in the weighting") ----
// One planner (autokol_planGet) and one way of carrying it out (autokol_doGet, autokol_get) for everything that gets an
// item: the gear upgrades (upgradePass), the dwelling (planDwelling), a quest's set (autokol_getSet) and a quest's
// crafted item (autokol_getCrafted). They differ only in the budget they pass. For n of an item:
//   1. held, then the closet, then Hagnk's (in Ronin a pull each, one of each item a day: autokol_pullableToday).
//   2. bought whole: an NPC store, else the mall (out of Ronin outright; in Ronin into Hagnk's and pulled, a pull each,
//      as KoLmafia's pull does it; never in hardcore). Where something we reach drops it, buying must also beat farming.
//   3. made from its parts (planCraft, every step down, each part the same way): a part some zone drops is farmed unless
//      buying it beats farming; one nothing drops is bought.
//   4. farmed: the item itself, or the parts a craft still farms, whichever takes fewer turns.
// Buying beats farming by autokol_buyBeatsFarm: farming costs the turns the drop takes times what a turn there gives up
// against the fallback zone (its Meat and experience), and that counts autokol_farmBias() times the price (3 under 9k
// Meat), since a farm turn brings stats and Meat too. What can be had now within the budget is had now, the cheapest
// (Meat, plus pulls at autokol_pullValue and crafting turns at a turn's value) first. Re-planned every check, so farming
// stops as soon as buying wins and the Meat is there. On 2026-12-03 autogrim farmed a Tuesday's ruby (mall 400) at 1 turn
// in 64 ahead of the quests, because dropped gear was only ever farmed, and autoscend bought ~22k of item-drop potions
// for the Oasis.
record autokol_route
{
	boolean ok;				// some way exists, now or by farming
	string how;				// "held", "closet", "Hagnk's", "NPC", "mall", "made", "farm", "Meat" (farm Meat until it fits)
	boolean now;			// can be had now, within the budget
	int meat;				// Meat it costs: the whole price, or the plan's Meat plus its mall parts
	int waitMeat;			// farming: what buying it would take, when buying wins once the Meat is there
	float cost;				// that, plus pulls and crafting turns as Meat, to compare routes by
	int pulls;				// pulls it takes (Ronin)
	int turns;				// crafting adventures, before free crafts
	autokol_plan plan;		// how == "made"
	int[item] mallParts;	// a craft's parts from the mall (into Hagnk's and pulled in Ronin)
	location zone;			// farming: where
	item part;				// farming: what (the item itself or a part)
	string pick;			// farming: its non-combat steps
	float farmTurns;		// farming: the turns everything still farmed takes
	string farms;			// farming: what's farmed, for the log
	string why;				// why it can't be had now, or at all
};

// The mall's price for one of an item, when the mall can supply us (out of Ronin, or into Hagnk's in Ronin; not hardcore).
int autokol_mallPrice(item it)
{
	if(!is_tradeable(it) || (in_hardcore() && !can_interact())) return 0;
	return max(0, mall_price(it));
}

// Why Ronin stops the mall units and Hagnk's pulls a route takes today, or "": the pulls it takes against those left,
// and Hagnk's one of each item a day, as KoLmafia reports them (pulls_remaining, pulledToday). What pays for a purchase
// isn't second-guessed (user, 2026-12-10: "Don't guess controls that are
// part of the tool, carry out the call and handle the result"): autokol refused every mall buy while Hagnk's held 12
// Meat, by its own rule, where KoLmafia was never asked.
string autokol_roninBlocks(item it, int n, autokol_route r)
{
	if(!inRonin()) return "";
	foreach p, q in r.mallParts
	{
		if(q > 1 || pulledToday(p)) return "it needs " + q + " " + p + " through Hagnk's, which gives one of each item a day in Ronin";
	}
	if(r.how == "mall")
	{
		if(n > 1 || pulledToday(it)) return "Hagnk's gives one of each item a day in Ronin";
	}
	if(r.pulls > pulls_remaining()) return "it needs " + r.pulls + " pulls and " + pulls_remaining() + " are left today";
	return "";
}

float autokol_routeCost(autokol_route r)
{
	return r.meat + r.pulls * autokol_pullValue() + autokol_craftTurnCost(max(0, r.turns - free_crafts()));
}

// Every part of an item's recipes, all the way down (as the planners walk them: depth 8).
void autokol_allParts(item it, int depth, boolean[item] seen)
{
	if(depth > 8) return;
	foreach p in autokol_partsOf(it)
	{
		if(seen contains p) continue;
		seen[p] = true;
		autokol_allParts(p, depth + 1, seen);
	}
}

autokol_route autokol_planGet(item it, int n, int budget)
{
	autokol_route r;
	r.ok = true;
	int need = n - item_amount(it);
	if(need <= 0) { r.how = "held"; r.now = true; return r; }
	if(closet_amount(it) >= need) { r.how = "closet"; r.now = true; return r; }
	autokol_route best;			// the cheapest route we can take now
	// Hagnk's is one route among the rest, at its pulls' cost (user, 2026-12-10: "there should be still a preference to
	// acquiring without using a pull ... so that pulls get prioritised for stuff that has to come in using them"): an NPC
	// store or making it from what we hold wins when that costs less than the pulls. Out of Ronin it costs nothing.
	if(autokol_pullableToday(it) >= need && (!inRonin() || pulls_remaining() >= need))
	{
		best.ok = true; best.how = "Hagnk's"; best.now = true; best.pulls = inRonin() ? need : 0; best.cost = autokol_routeCost(best);
		if(best.pulls == 0) return best;
	}
	float itemBonus = 1.0 + numeric_modifier("Item Drop") / 100.0;
	location ref = autokol_fallbackZone();
	float bias = autokol_farmBias();
	autokol_route farm;			// the farm with the fewest turns
	autokol_route waiting;		// a buy that waits for Meat (or Ronin), the cheapest
	string whyNot = "";
	// the item itself, where something we reach drops it or a non-combat gives it
	location z = bestDropZone(it, itemBonus);
	float chance = autokol_lastDropChance;
	string pick = autokol_lastNcPick;
	// bought whole
	int price = npc_price(it);
	string how = "NPC";
	if(price <= 0) { price = autokol_mallPrice(it); how = "mall"; }
	if(price > 0)
	{
		autokol_route w;
		w.ok = true; w.how = how; w.part = it; w.meat = price * need;
		w.pulls = how == "mall" && inRonin() ? need : 0;
		w.cost = autokol_routeCost(w);
		w.why = autokol_roninBlocks(it, need, w);
		// the weighting alone (any budget): where farming wins it's farmed; where buying wins it's bought once the Meat is
		// there, and farmed meanwhile if something drops it
		boolean farmWins = z != $location[none] && !autokol_buyBeatsFarm(it, need, z, chance, price, 2000000000, ref, bias);
		if(!farmWins)
		{
			if(w.why == "" && w.meat <= budget)
			{
				w.now = true;
				if(!best.now || w.cost < best.cost) best = w;
			}
			else waiting = w;
		}
	}
	if(z != $location[none])
	{
		farm.ok = true; farm.how = "farm"; farm.zone = z; farm.part = it; farm.pick = pick;
		farm.farmTurns = need / max(chance, 0.0001);
		farm.farms = it + " in " + z;
	}
	// made from its parts
	if(count(autokol_partsOf(it)) > 0)
	{
		autokol_plan plan = planCraft(it, need);
		if(!plan.ok) whyNot = "it takes a part we keep or can't get";
		else
		{
			autokol_route c;
			c.ok = true; c.how = "made"; c.plan = plan; c.meat = plan.meat; c.turns = plan.turns;
			c.pulls = pullsNeeded(plan);
			// a chefstaff a Sauceror can only wield with a special sauce glove: the glove goes with it, once (the staffs it's
			// made from are parts, planned by planCraft, not here)
			if(item_type(it) == "chefstaff" && autokol_chefstaffWield() == 1)
			{
				item glove = $item[special sauce glove];
				int gp = autokol_mallPrice(glove);
				if(gp <= 0) { c.ok = false; whyNot = "wielding it takes a special sauce glove, which can't be bought now"; }
				else
				{
					c.mallParts[glove] += 1;
					c.meat += gp;
					if(inRonin()) c.pulls += 1;
				}
			}
			float[location] zoneTurns;
			float partChance = 0;
			// Different parts of this recipe that one zone drops (user, 2026-12-10: "it should have been one farm and one
			// fetch"): waiting there for both takes far longer than for either, about 16.7 turns against 5.5 for a wet
			// stew's bird rib and lion oil at +70% item. With none of them held, the zone is farmed until the first drops,
			// even where Hagnk's or the mall has them (grimwiz's run 114 pulled both, 2 pulls, at turn 238); once one is held
			// the rest are fetched: pulled from Hagnk's as planned, or bought as soon as that can be done (user: "it should
			// leap to the buy and pull path when the first item drops, if its affordable"). On 2026-12-02/03 autogrim farmed
			// 18 more turns in Whitey's Grove for a 2,500 Meat bird rib after its lion oil dropped, with up to 88,098 Meat,
			// since autokol_buyBeatsFarm counts only the Meat and experience a turn there gives up. The same part wanted
			// twice farms on as before.
			boolean[item] allParts;
			if(count(plan.farm) + count(plan.pull) > 0) autokol_allParts(it, 0, allParts);
			float[location] firstChance;
			string[location] firstParts;
			foreach p in allParts
			{
				if(!(plan.farm contains p) && !(plan.pull contains p)) continue;
				location pz = bestDropZone(p, itemBonus);
				if(pz == $location[none]) continue;
				firstChance[pz] += autokol_lastDropChance;
				firstParts[pz] += (firstParts[pz] == "" ? "" : " or ") + p;
			}
			foreach fz, chance in firstChance
			{
				boolean heldOne = false;
				foreach sib in allParts if(item_amount(sib) > 0 && bestDropZone(sib, itemBonus) == fz) heldOne = true;
				if(heldOne || best.how == "Hagnk's" || !contains_text(firstParts[fz], " or ")) continue;	// the whole one in Hagnk's: one pull
				c.how = "farm"; c.zone = fz; c.farmTurns = 1 / max(chance, 0.0001); c.farms = firstParts[fz] + " in " + fz;
				foreach p in allParts
				{
					if(((plan.farm contains p) || (plan.pull contains p)) && c.part == $item[none] && bestDropZone(p, itemBonus) == fz)
					{
						c.part = p;
					}
				}
				c.cost = autokol_routeCost(c);
				return c;
			}
			foreach p, q in plan.farm
			{
				location pz = bestDropZone(p, itemBonus);
				float pc = autokol_lastDropChance;
				string pnc = autokol_lastNcPick;
				int pp = autokol_mallPrice(p);
				boolean firstGot = false;		// another part from the same zone held: the rest is fetched (above)
				if(pz != $location[none] && pp > 0 && pp * q <= budget - c.meat)
				{
					foreach sib in allParts
					{
						if(sib != p && item_amount(sib) > 0 && bestDropZone(sib, itemBonus) == pz) firstGot = true;
					}
					if(firstGot)
					{
						autokol_route b;
						b.how = "mall"; b.meat = pp * q; b.pulls = inRonin() ? q : 0;
						firstGot = autokol_roninBlocks(p, q, b) == "";		// buyable now (in Ronin: a pull)
					}
				}
				if(pz == $location[none] || firstGot || autokol_buyBeatsFarm(p, q, pz, pc, pp, budget - c.meat, ref, bias))
				{
					if(pp <= 0) { c.ok = false; whyNot = "nothing we can reach drops " + p + " and nothing sells it"; break; }
					c.mallParts[p] = q;
					c.meat += pp * q;
					if(inRonin()) c.pulls += q;
					continue;
				}
				zoneTurns[pz] = max(zoneTurns[pz], q / max(pc, 0.0001));
				c.farms += (c.farms == "" ? "" : ", ") + p + " in " + pz;
				// a non-combat's part first (its pick is only taken while it's the farm item), else the likeliest drop
				if(c.part == $item[none] || (c.pick == "" && pnc != "") || (pnc == "" && c.pick == "" && pc > partChance))
				{
					c.zone = pz; c.part = p; c.pick = pnc; partChance = pc;
				}
			}
			if(c.ok)
			{
				c.cost = autokol_routeCost(c);
				if(c.part != $item[none])
				{
					foreach fz, t in zoneTurns c.farmTurns += t;
					c.how = "farm";
					if(!farm.ok || c.farmTurns < farm.farmTurns) farm = c;
				}
				else
				{
					c.why = autokol_roninBlocks(it, need, c);
					if(c.why == "" && c.meat <= budget)
					{
						c.now = true;
						if(!best.now || c.cost < best.cost) best = c;
					}
					else if(waiting.how == "" || c.cost < waiting.cost) waiting = c;
				}
			}
		}
	}
	if(best.now) return best;
	if(farm.ok)
	{
		farm.waitMeat = waiting.meat;		// what buying would take, for the caller's waiting note
		farm.why = waiting.why;
		return farm;
	}
	if(waiting.ok)
	{
		waiting.how = waiting.why == "" ? "Meat" : waiting.how;
		return waiting;
	}
	r.ok = false;
	r.why = whyNot != "" ? whyNot : "nothing we can reach drops it and nothing sells it";
	return r;
}

// Carry out a route autokol_planGet says can be had now; true when we hold n.
boolean autokol_doGet(item it, int n, autokol_route r)
{
	int need = n - item_amount(it);
	if(need <= 0) return true;
	switch(r.how)
	{
	case "closet":
		take_closet(need, it);
		break;
	case "Hagnk's":
		if(inRonin()) pullXWhenHaveY(it, need, item_amount(it));
		else take_storage(need, it);
		break;
	case "NPC":
		buy(need, it);
		break;
	case "mall":
		if(inRonin()) pullXWhenHaveY(it, need, item_amount(it));		// bought into Hagnk's and pulled
		else
		{
			int each = r.meat / need;
			buy(need, it, max(each * 6 / 5, each + 10));
		}
		break;
	case "made":
		foreach p, q in r.mallParts
		{
			int before = item_amount(p);
			if(inRonin()) pullXWhenHaveY(p, q, before);
			else buy(q, p, max(autokol_mallPrice(p) * 6 / 5, autokol_mallPrice(p) + 10));
			if(item_amount(p) < before + q)
			{
				print("autokol: KoLmafia couldn't buy " + q + " " + p + " (its reason is in the CLI output above).", "red");
				return false;
			}
		}
		makeCraft(it, r.plan);
		break;
	}
	return item_amount(it) >= n;
}

// How a route gets the item, for the log.
string autokol_routeText(autokol_route r)
{
	string buys = "";
	foreach p, q in r.mallParts buys += (buys == "" ? "" : ", ") + q + " " + p;
	switch(r.how)
	{
	case "closet": return "from the closet";
	case "Hagnk's": return "from Hagnk's" + (r.pulls > 0 ? " (" + r.pulls + " pull" + (r.pulls == 1 ? "" : "s") + ")" : "");
	case "NPC": return "bought from " + (autokol_stores contains r.part ? autokol_stores[r.part] : "an NPC store") + " for " + r.meat + " Meat";
	case "mall": return "bought from the mall for " + r.meat + " Meat" + (inRonin() ? " through Hagnk's" : "");
	case "made": return "made for " + r.meat + " Meat" + (buys == "" ? "" : " (buying " + buys + ")")
		+ (r.plan.turns > 0 ? " and " + r.plan.turns + " crafting turn" + (r.plan.turns == 1 ? "" : "s") : "");
	case "farm": return "farm " + r.farms + ", about " + round(r.farmTurns) + " turns" + (buys == "" ? "" : ", then buy " + buys);
	case "Meat": return "buying for " + r.meat + " Meat once it fits";
	}
	return r.how;
}

boolean autokol_farmRoute(autokol_route r, string what, int budget);

// The farm target a route farms (auto_farmZone, auto_farmItem, auto_ncPick), read by the fallback and the choice script;
// first puts it ahead of the quests (auto_farmFirst, autokol_farmFirstTask).
void autokol_setFarmTarget(autokol_route r, boolean first)
{
	set_property("auto_farmZone", r.zone);
	set_property("auto_farmItem", r.part);
	set_property("auto_ncPick", r.pick);
	if(first) set_property("auto_farmFirst", true);
}

// Get n of an item for a quest (what names it in the log): had now when the route allows within the budget, else one
// turn of farming its route's drop, or Meat (autokol_bestZone("meat"), else the fallback) until buying fits. True when it got
// the item or spent a turn; false when held, or when no way exists (logged).
boolean autokol_get(item it, int n, int budget, string what)
{
	autokol_route r = autokol_planGet(it, n, budget);
	if(r.how == "held") return false;
	if(!r.ok)
	{
		print("autokol: the " + what + ": " + r.why + ", so autoscend is left to it.", "red");
		return false;
	}
	if(r.now)
	{
		print("autokol: the " + what + ": " + autokol_routeText(r) + ".", "blue");
		if(autokol_doGet(it, n, r)) return true;
		print("autokol: couldn't get the " + what + ".", "red");
		return false;
	}
	return autokol_farmRoute(r, what, budget);
}

// The Blood-Faced Volleyball, the familiar that does no damage which nemesis.ash wants for the Seal Clubber's Mother
// Hellseals (its choose_potato), made on an HP farm (user, 2026-12-05: "add the craft to autokol during an hp farm so it
// happens naturally next game", after autogrim's Nemesis stopped for want of one). A seal tooth used out of combat gives
// Bloody Hand and is used up; a volleyball used under Bloody Hand becomes a blood-faced volleyball (wiki_cache
// Bloody_Hand.md, Blood-faced_volleyball.md), which hatchNewFamiliars hatches. The HP farm holds a seal tooth for its
// stall (autokol_getStallItem), so another is got for the stall after. A volleyball only comes from the mall (a pull in
// Ronin), through the one getter.
void autokol_makeVolleyball()
{
	if(have_familiar($familiar[Blood-Faced Volleyball]) || item_amount($item[seal tooth]) == 0) return;
	if(item_amount($item[blood-faced volleyball]) == 0)
	{
		autokol_route r = autokol_planGet($item[volleyball], 1, 1000);
		if(!r.now || !autokol_doGet($item[volleyball], 1, r)) return;
		print("autokol: making a blood-faced volleyball (a seal tooth for Bloody Hand, then the volleyball), the familiar the"
			+ " Seal Clubber's Nemesis wants.", "blue");
		if(have_effect($effect[Bloody Hand]) == 0) use(1, $item[seal tooth]);
		use(1, $item[volleyball]);
		retrieve_item(1, $item[seal tooth]);		// the stall's, again
	}
	hatchNewFamiliars();
}

// Restores KoLmafia's own recovery can use but won't buy, for a script that heals with it (nemesis.ash): its recovery
// buys only from NPCs, but uses what we hold from hpAutoRecoveryItems and mpAutoRecoveryItems. The cheapest restore by
// Meat a point, the mall's included (autokol_cheapestRestore), where an NPC doesn't sell it: n of it got through the one
// getter, and its name put first in the list. On 2026-12-05 autogrim's Nemesis healed every Mother Hellseal's ~700 HP
// with Tongue of the Walrus on soda water (about 3,500 Meat each) while a scroll of drastic healing was about 214.
void autokol_stockRestores(int n)
{
	foreach hp in $booleans[true, false]
	{
		item it = autokol_cheapestRestore(hp, true);
		if(it == $item[none] || npc_price(it) > 0) continue;		// an NPC one KoLmafia buys itself
		autokol_route r = autokol_planGet(it, n, my_meat() / 4);
		if(r.how != "held" && (!r.now || !autokol_doGet(it, n, r))) continue;
		string prop = hp ? "hpAutoRecoveryItems" : "mpAutoRecoveryItems";
		string list = get_property(prop);
		if(!list.to_lower_case().contains_text(it.to_string().to_lower_case()))
		{
			set_property(prop, it.to_string().to_lower_case() + ";" + list);
		}
		print("autokol: " + item_amount(it) + " " + it + " held for " + (hp ? "HP" : "MP") + " recovery, the cheapest a point.", "blue");
	}
}

// One turn towards a route that can't be had now: its farm target (auto_farmZone, auto_farmItem, auto_ncPick) and a
// turn there, or Meat until the purchase fits. False when Ronin stops the purchase and nothing drops it.
boolean autokol_farmRoute(autokol_route r, string what, int budget)
{
	location zone = r.zone;
	if(r.how == "farm" && r.part == AUTOKOL_ATW)
	{
		print("autokol: the " + what + ": " + autokol_routeText(r) + ".", "blue");
		return autokol_atwTurn();
	}
	if(r.how == "farm")
	{
		autokol_setFarmTarget(r, false);
		print("autokol: the " + what + ": " + autokol_routeText(r) + ". " + r.part + " in " + zone + " now.", "blue");
		return autokol_fallbackAdventure(zone);
	}
	if(r.why != "")
	{
		print("autokol: the " + what + " can't be bought today: " + r.why + ", and nothing we can reach drops it.", "blue");
		return false;
	}
	zone = autokol_bestZone("meat");
	if(zone == $location[none]) zone = autokol_fallbackZone();
	print("autokol: the " + what + " costs " + r.meat + " Meat and we can spend " + budget + ", so farming Meat in " + zone
		+ " until it can be bought.", "blue");
	if(autokol_vmfFarm(zone)) return true;
	return autokol_fallbackAdventure(zone);
}

// The wish list (user, 2026-12-10: "items identified as would have been used if it had been owned through the ascension
// should be captured through the run and affordable ones can be obtained here rather than the separate buying function"):
// gear we don't own whose value in Meat (gain x stat span x autokol_valueMeat, as every upgrade) covers its price and a
// pull, kept for this ascension in autokol_wishList ("<ascension>|<id>:<value>:<price>:<gain>:<main stat when seen>,...",
// each item at its best value). Two sources: every upgrade the pass found worth its cost and didn't get (Meat short, Ronin's pulls, waiting
// behind a better buy, farming it), and the mall's gear the maximizer would wear on the baseline statement, asked once a level (autokol_noteWishes).
// The set is limited to gear costing at most a tenth of all our Meat, Hagnk's included (user, 2026-12-10: "limit this
// set on 10% of total meat because when the king is freed and the purchase is queued we have hagnk's meat to buy it
// with which opens the idea of buying things for a run which cant be purchased during it"). The baseline, not a zone's statement: the fork's zone-by-zone list
// valued a 262 Meat tin foil hat at 2.1 million from one zone's own terms. Gear a need gate wants is got in the run as
// the need arises (user: "that happens in the run - meat allowing"). Bought after the King by autokol_buyWishes.
// Each entry also keeps the gain (the statement's improvement) and our main stat when it was seen: the shop buys in order
// of gain over that stat, so an early +10 at stat 20 counts as much as a +50 at stat 100 (user, 2026-12-10: "the choice
// of items need to be weighted so that lower levels count smaller improvements higher"; "purchased in order of
// improvement deltas weighed by stat so early items arent ignored"). An item keeps its best value and its best weighed
// gain.
void autokol_noteWish(item it, int value, int price, float gain)
{
	if(it == $item[none] || price <= 0 || value < price + autokol_pullValue() || price > autokol_totalMeat() / 10) return;
	int seenAt = max(1, my_basestat(my_primestat()));
	string[int] f = split_string(get_property("autokol_wishList"), "\\|");
	string list = count(f) == 2 && f[0].to_int() == my_ascensions() ? f[1] : "";
	string out = "";
	boolean found = false;
	foreach i, e in split_string(list, ",")
	{
		string[int] p = split_string(e, ":");
		if(count(p) < 5) continue;
		if(p[0].to_int() == it.to_int())
		{
			found = true;
			boolean better = gain / seenAt > p[3].to_float() / max(1, p[4].to_int());
			e = it.to_int() + ":" + max(value, p[1].to_int()) + ":" + price + ":"
				+ (better ? to_string(gain, "%.1f") + ":" + seenAt : p[3] + ":" + p[4]);
		}
		out += (out == "" ? "" : ",") + e;
	}
	if(!found)
	{
		out += (out == "" ? "" : ",") + it.to_int() + ":" + value + ":" + price + ":" + to_string(gain, "%.1f") + ":" + seenAt;
		print("autokol: wish list: " + it + " (" + to_slot(it) + ", +" + to_string(gain, "%.1f") + " at " + seenAt + " "
			+ my_primestat() + "), worth " + value + " Meat, " + price + " to buy: got after the King if still unowned.", "blue");
	}
	set_property("autokol_wishList", my_ascensions() + "|" + out);
}

// The mall's part of the wish list: once a level, in or out of Ronin (user, 2026-12-11: "the shopping list was not to be
// gated on ronin"; autogrim left Ronin at level 11 and noted nothing after), the maximizer is asked what it would buy and wear on the
// baseline statement (price caps of 10,000 and a tenth of all our Meat, so each slot names its best at each: with no cap
// it names gear listed for hundreds of millions), over the best owned gear,
// and each suggestion is valued as a gear pull is (an empty slot's gain twice).
void autokol_noteWishes()
{
	string key = my_ascensions() + ":" + my_level();
	if(get_property("autokol_wishLevel") == key) return;
	set_property("autokol_wishLevel", key);
	autokol_spanReset();
	string stmt = autokol_baselineStatement();
	float[string] w = statementWeights(stmt);
	float bonus = get_property("autokol_emptySlotBonus") == "" ? 2.0 : get_property("autokol_emptySlotBonus").to_float();
	string mallSetting = get_property("autoSatisfyWithMall");
	set_property("autoSatisfyWithMall", "true");
	try
	{
		maximize(stmt, false);		// the best owned gear on first: the suggestions are gains over it
		int[int] caps = {0: 10000, 1: max(10000, autokol_totalMeat() / 10)};
		foreach c, cap in caps
		foreach i, entry in maximize(stmt, cap, 1, 2, "equip")
		{
			if(entry.item == $item[none] || entry.score <= 0 || !(entry.command.starts_with("buy") || entry.command.starts_with("acquire")))
			{
				continue;
			}
			matcher m = create_matcher("equip (\\S+) ", entry.command);
			slot sl = m.find() ? m.group(1).to_slot() : $slot[none];
			if(sl == $slot[none] || (sl == $slot[familiar] && my_familiar() == $familiar[none])) continue;
			boolean empty = equipped_item(sl) == $item[none];
			int value = autokol_valueCap(entry.item, entry.score * (empty ? bonus : 1.0), w);
			autokol_noteWish(entry.item, value, mall_price(entry.item), entry.score * (empty ? bonus : 1.0));
		}
	}
	finally
	{
		set_property("autoSatisfyWithMall", mallSetting);
	}
}

// After the King (Hagnk's emptied): the wish list's gear still unowned, most valuable first, each through the getter
// within its value, cap and the Meat past autoscend's reserve. Capped (user, 2026-12-10: "we should also cap the list"):
// one per slot (three accessories) for each 25 main-stat points of requirement (an off-stat one as main stat,
// autokol_reqMain), so near-equal gear for the same levels isn't bought twice. Tried once: the list is cleared after.
void autokol_buyWishes(int budget)
{
	string[int] f = split_string(get_property("autokol_wishList"), "\\|");
	if(count(f) < 2 || f[0].to_int() != my_ascensions()) return;
	remove_property("autokol_wishList");
	autokol_loadReqs();
	int[item] worth;
	float[item] weighed;
	item[int] order;
	foreach i, e in split_string(f[1], ",")
	{
		string[int] p = split_string(e, ":");
		item it = count(p) >= 5 ? p[0].to_int().to_item() : $item[none];
		if(it == $item[none] || available_amount(it) + closet_amount(it) + storage_amount(it) + display_amount(it) + shop_amount(it) > 0) continue;
		worth[it] = p[1].to_int();
		weighed[it] = p[3].to_float() / max(1, p[4].to_int());
		order[count(order)] = it;
	}
	sort order by -weighed[value];
	int[string] taken;
	int spent = 0;
	foreach i, it in order
	{
		slot s = to_slot(it);
		boolean acc = $slots[acc1, acc2, acc3] contains s;
		string band = (acc ? "acc" : s.to_string()) + "#" + autokol_reqMain(it) / 25;
		if(taken[band] >= (acc ? 3 : 1)) continue;
		int before = my_meat();
		if(autokol_getNow(it, min(min(worth[it], budget - spent), my_meat() - meatReserve()),
			it + " from the wish list (worth " + worth[it] + " Meat) for the next ascension"))
		{
			taken[band] += 1;
		}
		spent += max(0, before - my_meat());
	}
	if(spent > 0) print("autokol: the wish list cost " + spent + " Meat of the shop's " + budget + ".", "blue");
}

// The gear an upgrade check can consider at all, built once a session (user, 2026-12-10: "acquiring the list should be
// done once, and out of scope items can be filtered out, and static calculations can be done once"): every item for a
// slot other than the familiar's (scored apart, in the gear pull) that this path allows and that some route can give us,
// whether made (KoLmafia or autokol knows a recipe), sold (the mall, an NPC store), dropped by a monster or given by a
// non-combat. About 3,000 of KoLmafia's items go in a slot; what no route gives, quest gear and the like, never comes up.
item[int] autokol_allGearList;
item[int] autokol_allGear()
{
	if(count(autokol_allGearList) > 0) return autokol_allGearList;
	boolean[item] drops;
	foreach mob in $monsters[]
	{
		foreach i, d in item_drops_array(mob) drops[d.drop] = true;
	}
	foreach it in $items[]
	{
		slot sl = to_slot(it);
		if(sl == $slot[none] || sl == $slot[familiar] || !is_unrestricted(it)) continue;
		if(is_tradeable(it) || (autokol_recipes contains it) || count(get_ingredients(it)) > 0 || (autokol_stores contains it)
			|| (drops contains it) || (autokol_ncRewards contains it))
		{
			autokol_allGearList[count(autokol_allGearList)] = it;
		}
	}
	return autokol_allGearList;
}

// A check's candidates, found once a check (autokol_findCandidates, from craftAndPlanUpgrades) and re-scored by each pass
// after one that made or bought something (autokol_candStale): an upgrade only raises the bar for its slot, so gains can
// only fall and nothing new turns up. Every piece of gear we could get, by any route (user, 2026-12-10: "add mall-only
// gear as in-run possibilities, the update should be generic without blind spots"): the getter picks each one's way
// (made, farmed, an NPC store, the mall). Until then only autokol's own recipes, NPC store gear and gear we can farm were
// looked at, each added as it came up (crafting 2026-11-19, stores, drops 2026-11-29), so gear only the mall sells, and
// gear KoLmafia can make that autokol had no recipe for, never were. A non-combat's gear, such as the Black Forest
// blacksmith's, or a drop in a zone we can farm (user, 2026-11-29: "recipe parts ARE pieces of gear") is planned like a
// part, by where a turn likeliest gives it. Gear only the mall has is first weighed at its last known price
// (historical_price, no mall search): what can't pay for itself there isn't looked up.
float[item] autokol_candGain;
boolean[item] autokol_candFromStore;		// bought whole (an NPC store or the mall): for the log's store-not-open note
boolean autokol_candStale;

void autokol_findCandidates(float[string] w)
{
	clear(autokol_candGain);
	clear(autokol_candFromStore);
	autokol_spanReset();
	clear(autokol_barCache);
	autokol_askMaximizer();
	boolean[item] farmable;
	foreach it in autokol_ncRewards farmable[it] = true;
	if(!autokol_dropTableBuilt) autokol_buildDropTable(1.0 + numeric_modifier("Item Drop") / 100.0);
	foreach it in autokol_dropZoneOf
	{
		if(to_slot(it) != $slot[none]) farmable[it] = true;
	}
	foreach i, it in autokol_allGear()
	{
		if(!gearCandidate(it)) continue;
		float g = slotGain(it, w);
		if(g <= 0) continue;
		boolean made = count(autokol_partsOf(it)) > 0;
		boolean farmed = farmable contains it;
		boolean store = autokol_stores contains it;
		if(!made && !farmed && !store)
		{
			if(!is_tradeable(it) || (in_hardcore() && !can_interact())) continue;		// no way to get it
			int last = historical_price(it);
			if(last > 0 && autokol_valueCap(it, g, w) < last + autokol_pullValue()) continue;
		}
		if(!autokol_worthGetting(it)) continue;
		autokol_candGain[it] = g;
		if(!made && !farmed) autokol_candFromStore[it] = true;
	}
	autokol_candStale = false;
}

// After a pass made or bought something: the owned gear, the bars and what autoscend would wear are read again, and the
// candidates re-scored (the one got, or any now outscored, drop out).
void autokol_rescoreCandidates(float[string] w)
{
	autokol_spanReset();
	clear(autokol_barCache);
	autokol_askMaximizer();
	foreach it in autokol_candGain
	{
		float g = gearCandidate(it) ? slotGain(it, w) : 0.0;
		if(g > 0 && autokol_worthGetting(it)) autokol_candGain[it] = g;
		else remove autokol_candGain[it];
	}
	autokol_candStale = false;
}

boolean upgradePass(boolean act)
{
	autokol_budget = my_meat();
	autokol_waitingRate = 0;
	float[string] w = autokol_weights;
	if(autokol_candStale) autokol_rescoreCandidates(w);
	float[item] gain = autokol_candGain;
	boolean[item] fromStore = autokol_candFromStore;
	item[int] order;
	foreach it in gain order[count(order)] = it;
	// Best gain first, however it's got: crafted and farmed gear earn their place by costing less, as parts usually do
	// (user, 2026-12-10: "they should not need an artificial tweak"). Until then bought-whole gear was listed after all
	// of it, and a slot with a craft on the way bought nothing whole.
	sort order by -gain[value];
	if(!act)
	{
		print("autokol: " + count(order) + " upgrades over the best we own.", "blue");
	}

	int logged = 0;
	boolean farmSet = autokol_farmTaken;		// a dwelling's part has the farm target (planDwelling)
	// each upgrade's route (autokol_planGet) at its own budget, planned when first needed
	autokol_route[item] route;
	// A hole (user, 2026-11-29: "farming for gear we cant buy depends on realising that farming is the only way out of a
	// hole"): a need is in force (a quest check refused us, or a provider was left short) and this listing pass runs only
	// when nothing could be made or bought. Then of the gear whose route farms, the one that gives most of what the needs
	// ask a farm turn is farmed ahead of the quests (auto_farmFirst, as a dwelling's part).
	string holes = autokol_needTerms();
	if(!act && !farmSet && holes != "")
	{
		foreach i, it in order
		{
			if(!(route contains it)) route[it] = autokol_planGet(it, 1, min(autokol_budgetFor(gain[it]), autokol_valueCap(it, gain[it], w)));
		}
		float[string] hw = statementWeights(holes);
		item pick = $item[none];
		float pickRate = 0;
		foreach it, r in route
		{
			if(r.how != "farm") continue;		// what can be bought or made now isn't farmed
			float rate = slotGain(it, hw) / max(r.farmTurns, 1.0);
			if(rate > pickRate) { pick = it; pickRate = rate; }
		}
		statementWeights(autokol_baselineStatement() + autokol_kitTerms());		// the check's caps back
		if(pick != $item[none])
		{
			autokol_route r = route[pick];
			autokol_setFarmTarget(r, true);
			farmSet = true;
			print("autokol: nothing to buy or make for what the quests are stuck on (" + holes + "), so farming " + r.part
				+ " in " + r.zone + (r.part == pick ? "" : " for the " + pick) + " ahead of the quests.", "blue");
		}
	}
	boolean[item] watch;		// parts the listed upgrades are short of: a drop of one reruns the check at once
	foreach i, it in order
	{
		string verdict;
		string label = it + " (" + to_slot(it) + ", +" + gain[it] + ")";
		int cap = autokol_valueCap(it, gain[it], w);
		int budget = min(autokol_budgetFor(gain[it]), cap);
		if(!(route contains it)) route[it] = autokol_planGet(it, 1, budget);
		autokol_route r = route[it];
		string text = autokol_routeText(r);
		if(!r.ok)
		{
			if(!fromStore[it]) verdict = r.why;
			else if(autokol_opener contains it) verdict = "sold in " + autokol_stores[it] + ", which isn't open yet: a reason to do " + autokol_opener[it];
			else continue;		// no quest opens its store for us
		}
		else if(r.how != "farm" && r.meat > my_meat() + 1000)		// aspirational: not listed, but it sets the value bar
		{
			autokol_noteWaiting(gain[it], r.meat);
			autokol_noteWish(it, cap, r.meat, gain[it]);
			continue;
		}
		else if(r.now)
		{
			// Its pulls and crafting turns are costs too (user, 2026-11-30: "each pull incurs a virtual 1000 meat cost, the
			// 2nd pull to make one item should therefore count as expensive. was there a turn cost crafting too ? that counts
			// as a cost - even if all the components are free"): its value in Meat (autokol_valueCap, gain x stat span) has to
			// cover its Meat, each pull at auto_pullValue and each crafting adventure at a turn's value (user, 2026-12-09: one
			// measure, "the math looks better"). On 2026-11-30 grimwiz made a Bonerdagon necklace from 2 pulls priced at nothing.
			int turns = max(0, r.turns - free_crafts());
			float costs = r.meat + r.pulls * autokol_pullValue() + turns * autokol_turnValue(my_meat());
			if(cap < costs)		// its value doesn't cover its Meat, pulls and crafting turns
			{
				verdict = text + " - worth " + cap + " Meat (+" + to_string(gain[it], "%.1f") + " over " + autokol_statSpan(it, w)
					+ " stat points), less than its " + round(costs) + " in Meat, pulls and crafting turns";
			}
			else if(act && !autokol_skillFirst(gain[it], r.cost) && !autokol_valueHeld(gain[it], r.cost))
			{
				print("autokol: getting " + label + ": " + text + " (budget " + budget + ").", "blue");
				if(autokol_doGet(it, 1, r))
				{
					autokol_candStale = true;		// the next pass re-scores
					return true;
				}
				verdict = text + " - couldn't get it";
			}
			else
			{
				verdict = text + (autokol_skillFirst(gain[it], r.cost) ? " - waiting: " + autokol_skillPick + " from the guild is more per Meat"
					: autokol_valueHeld(gain[it], r.cost) ? " - waiting: an upgrade worth more per Meat comes first" : "");
				autokol_noteWish(it, cap, r.meat, gain[it]);
			}
		}
		else if(r.how == "farm")
		{
			if(r.meat > my_meat() + 1000) continue;		// aspirational: the parts it still buys are far beyond our Meat
			foreach p in r.plan.farm watch[p] = true;
			verdict = text;
			if(r.waitMeat > 0)
			{
				autokol_noteWaiting(gain[it], r.waitMeat);
				autokol_noteWish(it, cap, r.waitMeat, gain[it]);
				verdict += " - buying it for " + r.waitMeat + " Meat once " + (r.why != "" ? "Ronin allows (" + r.why + ")" : "it fits the budget (" + budget + ")");
			}
			if(!act && !farmSet)
			{
				// the best-scoring upgrade with something to farm: gear is replaced long before a run ends, so its use is
				// its score, not the turns left (user, 2026-11-19)
				autokol_setFarmTarget(r, false);
				farmSet = true;
				verdict += " (farming it now)";
				print("autokol: farming " + r.part + " in " + r.zone + (r.pick == "" ? "" : " (non-combat steps " + r.pick + ")")
					+ (r.part == it ? "" : " to make " + label) + ".", "blue");
			}
		}
		else		// a purchase waiting for Meat, or for Ronin's pulls, with nothing to farm meanwhile
		{
			if(r.meat > cap)		// never fits: what it's worth doesn't grow with our Meat
			{
				if(!act && logged < 12)
				{
					logged += 1;
					print("autokol: upgrade " + label + ": " + text + " - worth at most " + cap + " Meat (+" + to_string(gain[it], "%.1f")
						+ " over " + autokol_statSpan(it, w) + " stat points), so not bought.", "blue");
				}
				continue;
			}
			if(r.why != "")
			{
				verdict = text + " - " + r.why;
				autokol_noteWish(it, cap, r.meat, gain[it]);		// Ronin's pulls: bought after the King if still unowned
			}
			else
			{
				autokol_noteWaiting(gain[it], r.meat);
				autokol_noteWish(it, cap, r.meat, gain[it]);
				verdict = text + " - waiting for it to fit the budget (" + budget + ")";
			}
		}
		if(!act && logged < 12 && (r.ok || fromStore[it]))	// the unreachable ones are noise
		{
			logged += 1;
			print("autokol: upgrade " + label + ": " + verdict + ".", "blue");
		}
	}
	if(!act)
	{
		// The parts autostart watches the drops for (autokol_watchItems): one dropping reruns the check at once.
		string ids = autokol_dwellingWatch;
		foreach p in watch
		{
			ids += (ids == "" ? "" : ",") + p.to_int();
		}
		set_property("autokol_watchItems", ids);
	}
	return false;
}

// Dwellings (user, 2026-11-21): a house is kit, got as soon as we know it will be needed, not after the rests have been
// paid for: "when hp > 2 x house hp recovery". Once max HP is over twice what a rest heals here (autokol_restHp: the
// dwelling plus Bonus Resting HP), refilling takes three rests or more, so get a better dwelling: the best achievable
// one, most HP a rest (user, 2026-11-21: "dont farm for an obsolete house", "get the best that is achievable"), so nothing
// is got on the way that it would replace. Achievable means:
//   - held: put up
//   - got now or farmed by autokol_planGet, with a quarter of Meat on hand as the budget: bought whole, or made every step
//     down (user, 2026-11-26: "planners need to be iterative": the Sandcastle is 100 handfuls of sand, not 20 bricks
//     nothing drops), each part bought or farmed by the same weighing as all gear
//   - farmed only while the parts it still buys are within 1,000 Meat of what we have, as the gear planner. Parts from the
//     same zone come in the same turns, so the zone counts its longest wait (the Barskin Tent's bar skin and wooden
//     stakes both come from the Spooky Forest). It takes the farm target ahead of gear, and auto_farmFirst puts the farm
//     ahead of the quests: resting in a house we know is too small is half the HP a turn (user, 2026-11-21).
// At equal HP: held, then got now, then the fewest turns.
// Each new dwelling raises the bar, so the next check moves up again while max HP outgrows it.

float dwellingRestHp(item d)
{
	__RestorationMetadata[string] known = __restoration_methods();
	string name = d.to_string().to_lower_case();
	return (known contains name) ? known[name].hp_restored : 0.0;
}

boolean putUpDwelling(item d)
{
	print("autokol: putting up the " + d + ".", "blue");
	use(1, d);
	if(get_dwelling() == d) return true;
	print("autokol: using the " + d + " didn't make it our dwelling (still " + get_dwelling() + ").", "red");
	return false;
}


void planDwelling()
{
	autokol_farmTaken = false;
	autokol_dwellingWatch = "";
	if(isActuallyEd() || in_darkGyffte() || in_nuclear() || in_wereprof() || in_robot() || in_amw() || in_small())
	{
		return;		// paths whose dwelling is locked or that rest elsewhere (as the fork's auto_restInDwelling)
	}
	float restHp = autokol_restHp();
	if(my_maxhp() <= 2 * restHp) return;
	item home = get_dwelling();
	float homeHp = home == $item[none] ? 0.0 : dwellingRestHp(home);
	if(homeHp <= 0) homeHp = dwellingRestHp($item[big rock]);
	int budget = my_meat() / 4;

	item held = $item[none];
	item now = $item[none];				// the best we can get now
	autokol_route nowRoute;
	item farm = $item[none];			// the one whose route farms in the fewest turns
	autokol_route farmRoute;
	foreach name, m in __restoration_methods()
	{
		if(m.type != "dwelling") continue;
		item d = name.to_item();
		if(d == $item[none] || d == home || ($items[Distant Woods Getaway Brochure, Chateau Mantegna room key] contains d)
			|| !auto_is_valid(d) || m.hp_restored <= homeHp)
		{
			continue;		// the Getaway and the Chateau aren't dwellings: autoscend rests there on its own
		}
		float hp = m.hp_restored;
		if(autokol_owned(d) > 0)
		{
			if(held == $item[none] || hp > dwellingRestHp(held)) held = d;
			continue;
		}
		if(held != $item[none] && dwellingRestHp(held) >= hp) continue;
		// bought whole, made from its parts' parts as far down as they go, or farmed (autokol_planGet)
		autokol_route r = autokol_planGet(d, 1, budget);
		if(!r.ok) continue;
		if(r.now)
		{
			if(now == $item[none] || hp > dwellingRestHp(now) || (hp == dwellingRestHp(now) && r.cost < nowRoute.cost))
			{
				now = d; nowRoute = r;
			}
			continue;
		}
		if(r.how != "farm" || r.meat > my_meat() + 1000) continue;		// aspirational, as the gear planner
		if(farm == $item[none] || hp > dwellingRestHp(farm) || (hp == dwellingRestHp(farm) && r.farmTurns < farmRoute.farmTurns))
		{
			farm = d; farmRoute = r;
		}
	}
	string why = "max HP " + my_maxhp() + " is over twice a rest's " + round(restHp) + " HP in the " + home;
	// the best achievable wins: a farmed one only when it beats what we hold or can get now, and something got now only
	// when it beats what we hold
	float heldHp = held == $item[none] ? 0.0 : dwellingRestHp(held);
	float nowHp = now == $item[none] ? 0.0 : dwellingRestHp(now);
	float farmHp = farm == $item[none] ? 0.0 : dwellingRestHp(farm);
	if(farmHp > max(heldHp, nowHp))
	{
		held = $item[none];
		now = $item[none];
	}
	else
	{
		farm = $item[none];
		if(nowHp > heldHp) held = $item[none];
		else now = $item[none];
	}
	if(held != $item[none])
	{
		boolean inHagnks = item_amount(held) == 0;
		print("autokol: " + why + ", and we own a " + held + (inHagnks ? " in Hagnk's" : "") + " ("
			+ round(dwellingRestHp(held)) + " HP a rest).", "blue");
		autokol_route hr = autokol_planGet(held, 1, budget);
		if(!($strings[held, closet, Hagnk's] contains hr.how) || !autokol_doGet(held, 1, hr))
		{
			print("autokol: no pull left today for the " + held + "; it goes up once one is.", "blue");
			return;
		}
		putUpDwelling(held);
		return;
	}
	if(now != $item[none])
	{
		print("autokol: " + why + ", so getting a " + now + " (" + round(dwellingRestHp(now)) + " HP a rest): "
			+ autokol_routeText(nowRoute) + ".", "blue");
		if(autokol_doGet(now, 1, nowRoute)) putUpDwelling(now);
		else print("autokol: couldn't get the " + now + ".", "red");
		return;
	}
	if(farm != $item[none])
	{
		autokol_setFarmTarget(farmRoute, true);		// farmed ahead of the quests
		autokol_farmTaken = true;
		autokol_dwellingWatch = farmRoute.part.to_int();
		foreach p in farmRoute.plan.farm
		{
			if(p != farmRoute.part) autokol_dwellingWatch += "," + p.to_int();
		}
		print("autokol: " + why + ", so farming for a " + farm + " (" + round(dwellingRestHp(farm)) + " HP a rest): "
			+ autokol_routeText(farmRoute) + ". " + farmRoute.part + " in " + farmRoute.zone + " first"
			+ (farmRoute.pick == "" ? "" : " (non-combat steps " + farmRoute.pick + ")") + ".", "blue");
		return;
	}
	print("autokol: " + why + ", but no better dwelling is in reach yet.", "blue");
}

// A set of items autoscend's quests need (a war outfit, the Wossname's flaregun), each planned by autokol_planGet with the
// Meat on hand past autoscend's reserve as the budget: what's ours (closet, Hagnk's) is taken at once, the rest bought
// together once every piece can be had now and the Meat covers them all, and until then the piece whose route farms in
// the fewest turns is farmed, which brings Meat and stats as well as maybe the pieces themselves (user, 2026-11-26:
// "autokol needs to price up the items based upon the purchase cost for the set - farm until the bits that are missing
// can be bought"); with nothing to farm, Meat.
// autoscend's own L12_getOutfit buys or pulls a war outfit at once outside hardcore: autogrim paid 1,949 Meat for two
// pieces of the Frat Warrior Fatigues and was left with 911, then couldn't afford its restores.
// items: names separated by "|" (callers in autokol_tasks.ash reach this with `call`). True when it bought or spent a
// turn; false when the set is held (or nothing sells or drops a missing piece, or the pulls it needs are used up today,
// logged).
boolean autokol_getSet(string items, string what)
{
	int budget = my_meat() - meatReserve();
	autokol_route[item] route;
	int cost = 0;
	int pulls = 0;
	boolean allNow = true;
	string names = "";
	foreach i, name in split_string(items, "\\|")
	{
		item it = name.to_item();
		if(it == $item[none] || item_amount(it) + equipped_amount(it) > 0) continue;
		autokol_route r = autokol_planGet(it, 1, budget);
		if(r.how == "closet" || r.how == "Hagnk's")		// ours already: taken at once
		{
			if(autokol_doGet(it, 1, r)) continue;
		}
		route[it] = r;
		names += (names == "" ? "" : ", ") + it;
		cost += r.meat;
		pulls += r.pulls;
		if(!r.now) allNow = false;
	}
	if(count(route) == 0) return false;
	boolean pullsShort = inRonin() && pulls > pulls_remaining();
	if(allNow && !pullsShort && cost <= budget)
	{
		print("autokol: buying the rest of the " + what + " (" + names + ") for " + cost + " Meat.", "blue");
		foreach it, r in route autokol_doGet(it, 1, r);
		return true;
	}
	// farmed until the rest can be bought: the missing piece whose route farms in the fewest turns
	autokol_route farm;
	string blocked = "";
	boolean unsold = false;
	foreach it, r in route
	{
		if(r.how == "farm" && (!farm.ok || r.farmTurns < farm.farmTurns)) farm = r;
		if(r.ok && r.why != "" && r.how != "farm") blocked = r.why;
		if(!r.ok) unsold = true;
	}
	if(farm.ok) return autokol_farmRoute(farm, what + " (missing " + names + ")", budget);
	// Out of pulls (user, 2026-11-27: "fatal bug. cant buy if no pulls left"): Meat can't get the missing pieces today, so
	// no Meat farm for them. Only a zone that drops a piece is worth a turn, or the caller's own way of farming the set
	// (autokol_warOutfitTask: autokol_farmWarOutfit). On 2026-11-27 grimwiz farmed Meat for 40 turns for the distressed
	// denim pants and bejeweled pledge pin, both in Hagnk's, after autoscend spent the day's last pull on the beer helmet.
	if(pullsShort || blocked != "")
	{
		if(get_property("_autokol_setWaitsForPulls") != what)
		{
			print("autokol: the rest of the " + what + " (" + names + ") can't be had today by buying or pulling ("
				+ (blocked != "" ? blocked : pulls + " pulls needed, " + pulls_remaining() + " left") + "), and nothing we can reach drops it.", "blue");
			set_property("_autokol_setWaitsForPulls", what);
		}
		return false;
	}
	if(unsold)
	{
		print("autokol: nothing we can reach drops the rest of the " + what + " (" + names + ") and nothing sells it.", "red");
		return false;
	}
	autokol_route meat;
	meat.ok = true;
	meat.how = "Meat";
	meat.meat = cost;
	return autokol_farmRoute(meat, "rest of the " + what + " (" + names + ")", budget);
}

// A side's war outfit farmed by autoscend's hardcore route (L12_getOutfit, L12_preOutfit): the other side's disguise worn
// in the other side's camp, where its soldiers drop the pieces; without the disguise, its own camp's non-combats give
// that first. autoscend takes this route only in hardcore: in softcore, out of pulls, its L12_getOutfit returns false
// to wait for tomorrow. autokol farms instead (user, 2026-11-27: "the inability to buy or pull should farm the item").
// False when the zone's stat gate stops us (autokol_statsTooLowFor).
boolean autokol_farmWarOutfit(string side)
{
	boolean frat = side != "hippy";
	string disguise = frat ? "Filthy Hippy Disguise" : "Frat Boy Ensemble";
	location zone = frat ? $location[Wartime Frat House (Hippy Disguise)] : $location[Wartime Hippy Camp (Frat Disguise)];
	if(possessOutfit(disguise))
	{
		if(autokol_statsTooLowFor(zone)) return false;
		print("autokol: farming the " + (frat ? "Frat Warrior Fatigues" : "War Hippy Fatigues") + " in " + zone
			+ " wearing the " + disguise + ".", "blue");
		autoOutfit(disguise);
		return autoAdv(1, zone);
	}
	location camp = frat ? $location[Wartime Hippy Camp] : $location[Wartime Frat House];
	if(internalQuestStatus("questL12War") < 0) camp = frat ? $location[The Hippy Camp] : $location[The Orcish Frat House];
	if(autokol_statsTooLowFor(camp)) return false;
	print("autokol: farming the " + disguise + " in " + camp + ", to wear for the war outfit.", "blue");
	return autoAdv(1, camp);
}

// An item a quest needs, got the way the upgrade pass gets a wanted craft (user, 2026-12-02: "farming one item and then
// when it drops the 2nd can be bought cheap, and we will have more meat by then. essentially making this item just like
// we craft something we want"): autokol_get, with the Meat past autoscend's reserve as the budget, re-planned each turn
// as parts arrive. True when it made the item
// or spent a turn on it. On 2026-12-02 autogrim (out of Ronin) couldn't afford a wet stew at 5,999 with 480 Meat, so
// autoscend went on without the wet stunt nut stew and aborted in the Palindome; a bird rib (2,495) and lion oil
// (2,400) make it.
boolean autokol_getCrafted(item it, string what)
{
	if(available_amount(it) > 0) return false;
	return autokol_get(it, 1, my_meat() - meatReserve(), what);
}

// Mr. Alarm's wet stunt nut stew, for the Mega Gem (autokol_palindomeTask routes L11_palindome here while it's missing).
boolean autokol_palindomeStew()
{
	return autokol_getCrafted($item[wet stunt nut stew], "wet stunt nut stew for Mr. Alarm's Mega Gem");
}

// The war outfit for autoscend's side, before autoscend's L12_getOutfit buys or pulls it (autokol_getSet); farmed
// when it can't be bought or pulled today (autokol_farmWarOutfit).
boolean autokol_warOutfitTask()
{
	string side = auto_warSide();
	string items = autokol_outfitItems(side);
	if(autokol_getSet(items, side == "hippy" ? "War Hippy Fatigues" : "Frat Warrior Fatigues")) return true;
	return !autokol_setHeld(items) && autokol_farmWarOutfit(side);
}

// Guild skills (user, 2026-11-27: "autokol should identify guild skills that are important and acquire the ones that
// help the ascension. this one seems an easy choice, some are less clear"). autoscend's auto_buySkills buys a fixed few
// per class (for a Seal Clubber: Lunge Smack, Fortitude of the Muskox, Cold Shoulder, Wrath of the Wolverine, Club
// Foot, Ire of the Orca, Batter Up!) and never a healing skill: on 2026-11-27 autogrim, a level 12 Seal Clubber with its
// MP full and unused, had no Tongue of the Walrus (30-40 HP for 10 MP, 4,000 Meat at level 9), so autoscend found no
// restore it would use and autokol farmed HP for turns on end. Each guild skill of our class that we're of a level for
// and don't have, priced by KoLmafia (traincost), is valued like a gear upgrade and bought under the same budget rule
// (autokol_budgetFor: a quarter of Meat on hand, half over +100, three quarters over +200), best gain per Meat first
// against the gear upgrades too (autokol_skillFirst, autokol_waitingRate):
//   - a skill that heals HP for MP (Tongue of the Walrus, Lasagna Bandages, Cannelloni Cocoon, Disco Nap): counted as
//     +250, the "easy choice", so it gets three quarters of Meat on hand. Hibernate, which costs an adventure, isn't.
//   - a passive skill: its modifiers under autoscend's baseline statement, as gear is scored (gearScore).
//   - a buff: its effect's modifiers at half that, as they cost MP, and only one whose effect autoscend asks for
//     (autokol_cast_buffs.txt): the rest are never cast.
//   - combat skills are left to autoscend's own list, as are passives with no modifiers to score (Double-Fisted Skull
//     Smashing, Super-Advanced Meatsmithing): "less clear", so not bought here.
// Meat on hand is read again after each purchase.
float autokol_skillValue(skill sk, string mod)
{
	effect e = to_effect(sk);
	boolean buff = !sk.passive && e != $effect[none];
	float v = buff ? numeric_modifier(e, mod) : numeric_modifier(sk, mod);
	foreach st in $stats[Muscle, Mysticality, Moxie]
	{
		if(mod == st.to_string())
		{
			v += (buff ? numeric_modifier(e, st + " Percent") : numeric_modifier(sk, st + " Percent")) * my_basestat(st) / 100.0;
		}
	}
	return v;
}

boolean[string] autokol_castBuffs;		// effects autoscend asks for, lower case (autokol_cast_buffs.txt)

float autokol_skillGain(skill sk, float[string] w)
{
	if(sk.combat) return 0;
	// the guild's HP-for-MP skills, as KoLmafia's restores list has them
	if($skills[Tongue of the Walrus, Lasagna Bandages, Cannelloni Cocoon, Disco Nap] contains sk) return 250.0;
	if(!sk.passive && to_effect(sk) == $effect[none]) return 0;
	// a buff only if autoscend (or autokol) asks for its effect (autokol_cast_buffs.txt, by cast_buffs.py; user,
	// 2026-11-27: "skip buffs that autoscend doesnt cast", after grimwiz bought Stiff Upper Lip and Blessing of
	// She-Who-Was and nothing cast them)
	if(!sk.passive)
	{
		if(count(autokol_castBuffs) == 0) file_to_map("autokol/autokol_cast_buffs.txt", autokol_castBuffs);
		if(!(autokol_castBuffs contains to_effect(sk).to_string().to_lower_case())) return 0;
	}
	float score = 0;
	foreach mod, weight in w
	{
		score += weight * autokol_skillValue(sk, mod);
	}
	return sk.passive ? score : score / 2;
}

// The guild skill with the most gain per Meat (autokol_skillPick, and its gain in autokol_skillPickGain), or none.
void autokol_pickGuildSkill(float[string] w)
{
	autokol_skillPick = $skill[none];
	autokol_skillPickGain = 0;
	if(!guild_store_available()) return;
	// none after the King (user, 2026-12-05: "after king, dont buy any more skills unless you need it for perming", after
	// autogrim paid 2,500 for Hide of the Walrus at +5): a perm pick is bought by the ascend step (autokol_ascendPerms)
	if(get_property("kingLiberated").to_boolean()) return;
	float bestRate = 0;
	foreach sk in $skills[]
	{
		if(sk.class != my_class() || sk.level <= 0 || sk.level > my_level() || have_skill(sk) || sk.traincost <= 0) continue;
		float gain = autokol_skillGain(sk, w);
		if(gain > 0 && gain / sk.traincost > bestRate)
		{
			autokol_skillPick = sk;
			autokol_skillPickGain = gain;
			bestRate = gain / sk.traincost;
		}
	}
}

// Buys the best guild skill per Meat while it fits its budget and no gear upgrade waiting for Meat is worth more per
// Meat (autokol_waitingRate, from the upgrade pass just run).
void autokol_buyGuildSkills(float[string] w)
{
	for n from 1 to 5
	{
		autokol_pickGuildSkill(w);
		skill best = autokol_skillPick;
		if(best == $skill[none]) return;
		float bestGain = autokol_skillPickGain;
		autokol_budget = my_meat();
		int budget = autokol_budgetFor(bestGain);
		if(autokol_valueHeld(bestGain, best.traincost))
		{
			print("autokol: guild skill " + best + " (+" + bestGain.to_int() + " for " + best.traincost + " Meat) waits: a gear"
				+ " upgrade waiting for Meat is worth more per Meat.", "blue");
			return;
		}
		if(best.traincost > budget)
		{
			print("autokol: guild skill " + best + " (+" + bestGain.to_int() + ") costs " + best.traincost
				+ " Meat - waiting for it to fit the budget (" + budget + ").", "blue");
			return;
		}
		print("autokol: buying " + best + " from the guild for " + best.traincost + " Meat (+" + bestGain.to_int() + ").", "blue");
		visit_url("guild.php?action=buyskill&skillid=" + (best.to_int() % 1000), true);
		if(!have_skill(best))
		{
			print("autokol: the guild didn't sell " + best + ".", "red");
			return;
		}
	}
}

void craftAndPlanUpgrades()
{
	remove_property("auto_farmZone");
	remove_property("auto_farmItem");
	remove_property("auto_ncPick");
	remove_property("auto_farmFirst");
	loadRecipes();
	autokol_dropTableBuilt = false;
	clear(autokol_zoneOpenSeen);
	autokol_zoneCacheOn = true;		// each zone asked once this check (autokol_zoneOpen)
	loadNcRewards();
	loadStores();
	planDwelling();
	autokol_weights = statementWeights(autokol_baselineStatement() + autokol_kitTerms());
	int started = now_to_int();
	autokol_findCandidates(autokol_weights);
	// make or buy one upgrade at a time, ranking again after each, up to 3 a check; a guild skill worth more per Meat
	// holds gear back (autokol_skillFirst), and is bought after unless gear waiting for Meat is worth more per Meat
	autokol_bestRate = get_property("_autokol_bestRate").to_float();
	autokol_pickGuildSkill(autokol_weights);
	for n from 1 to 3
	{
		if(!upgradePass(true)) break;
		autokol_pickGuildSkill(autokol_weights);
	}
	autokol_buyGuildSkills(autokol_weights);
	upgradePass(false);
	set_property("_autokol_bestRate", autokol_waitingRate);		// the bar for the next check (autokol_bestRate)
	autokol_zoneCacheOn = false;
	print("autokol: upgrade check took " + (now_to_int() - started) + " ms (" + count(autokol_allGear()) + " gear in scope, "
		+ count(autokol_candGain) + " candidates left).", "blue");
}

// Items to use as soon as we have them (user, 2026-11-19): containers and Meat items that nothing holds back. A
// briefcase autoscend already opens after each fight; the Knob Goblin lunchbox and the bag of park garbage are left
// alone because autoscend uses them on purpose.
void openContainers()
{
	foreach it in $items[Toot Oriole care package, briefcase, old coin purse, old leather wallet, ancient vinyl coin purse,
		black pension check, Gnollish toolbox]
	{
		if(item_amount(it) > 0 && is_unrestricted(it))
		{
			print("autokol: opening " + item_amount(it) + " " + it + ".", "blue");
			use(item_amount(it), it);
		}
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
		print("autokol: couldn't find the Artist's hovel to sell " + whiskers + " rat whiskers.", "red");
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
			print("autokol: the Artist's form sells every whisker, not just the " + whiskers + " that dropped, so none are sold.", "blue");
			return;
		}
		int before = item_amount($item[rat whisker]);
		visit_url(url);
		int sold = before - item_amount($item[rat whisker]);
		print("autokol: sold " + sold + " rat whiskers to the Artist" + (sold > 0 ? " for about " + (50 * sold) + " Meat." : ": the form didn't take (" + url + ")."), sold > 0 ? "blue" : "red");
		return;
	}
	print("autokol: the Artist's hovel has no whisker form we recognise; " + whiskers + " rat whiskers stay.", "red");
}

// ---- Pulling gear from Hagnk's (user, 2026-11-23) ----
// The grimwiz fork's level-up pull (auto_levelUpPull, once a level) and familiar item pull (auto_familiarEquipPull, once a
// day), as one check here: "auto familiar equip should be folded into the equipment pull, which should add a bonus to
// filling empty slots", and "we need to move away from one per level to one every 10 turns". autokol runs vanilla's
// doTasks(), so the fork's ones stopped on 2026-11-21. This runs with the upgrade check (every 10 turns and the day's first
// turn, autostart's checkDue) and pulls at most one item a check, in Ronin.
//   - Only what autoscend will wear (user, 2026-11-23: "gear is only useful if it gets worn, if autokol pulls things that
//     autoscend wont wear that is an awful bug"): autoscend's maximizer is asked, with this turn's statement
//     (auto_maximize_current, which carries the zone's ML and anything else it wants) and Hagnk's included, what it would
//     pull and wear, as the fork's pull did. autokol's own arithmetic picked sea salt scrubs that day (+400 max HP and MP)
//     and the maximizer kept the astral shirt on. Its suggestions are gains over what's worn, so the best owned gear is put
//     on first. "buy & pull" suggestions are left out: mall buying is off while asking.
//   - The familiar slot is scored here, as the fork's familiar pull did, since the maximizer doesn't offer familiar gear
//     from Hagnk's: the statement's terms on what the item gives, over what the familiar wears.
//   - A slot with nothing in it counts its gain autokol_emptySlotBonus times (2).
//   - The best value is pulled when its value in Meat (gain x autokol_statSpan x autokol_valueMeat) covers a pull's
//     worth (auto_pullValue, 1,000 Meat) (user, 2026-12-09: "there will be a 'best item' and if it is worthwhile then the
//     logic should pick it"). It replaced a bar from a point's Meat over the run's fights left and 2 a level, which on
//     182 logged passes refused 129 best candidates worth over 1,000 (water wings for babies, +74 over 250 stat points).
//   - Gear pulls are paced through the day (autokol_gearPullDue), so small upgrades don't take them all early.
//   - auto_levelUpPullReserve (5) pulls are kept for planned pulls; auto_levelUpPulls = false turns it off. The fork's
//     settings keep their names, so tuned values carry over.
// Base-stat requirements (autokol_equip_reqs.txt, equip_reqs.py), for autokol_statSpan.
stat[item] autokol_reqStat;
int[item] autokol_reqValue;
boolean autokol_reqsLoaded = false;

void autokol_loadReqs()
{
	if(autokol_reqsLoaded) return;
	string[int] lines;
	file_to_map("autokol/autokol_equip_reqs.txt", lines);
	foreach i, line in lines
	{
		string[int] f = split_string(line, "\\|");
		item r = f[0].to_int().to_item();
		if(count(f) < 3 || r == $item[none]) continue;
		autokol_reqStat[r] = f[1] == "Mus" ? $stat[Muscle] : f[1] == "Mys" ? $stat[Mysticality] : $stat[Moxie];
		autokol_reqValue[r] = f[2].to_int();
	}
	autokol_reqsLoaded = true;
}

// The stat points an item serves (user, 2026-12-09: "estimating how long something is used is useless, use a value for
// the bonus between that item and the better one times the stat increase it requires to wear"): from its own base-stat
// requirement (autokol_equip_reqs.txt; none is 0; an off-stat one as main stat, autokol_reqMain) to the lowest requirement of a better piece for its slot that we hold
// or have in Hagnk's and can't wear yet, else to stat 250 ("if nothing owned in that slot is better"). E.g. +10 at a
// requirement of 7, next replaced by an owned piece needing 15: 8 stat points, a value of 80. An accessory is only pushed
// out when three better ones can be worn (user, 2026-12-09: "we have 3 slots, so that may need to be measured against not
// just the next, but the 2nd one after that"): better ones we can wear already count towards the three.
// The owned gear by slot (inventory and Hagnk's) and each item's span, built once a check (user, 2026-12-09: "trim
// repeated work"): every candidate of the upgrade check and the gear pull read both again before. autokol_spanReset
// starts a check: the weights and what we own may differ from the last one.
boolean[slot, item] autokol_spanPool;
int[item] autokol_spanCache;
boolean autokol_spanPoolBuilt = false;

void autokol_spanReset()
{
	clear(autokol_totalCol);
	clear(autokol_spanPool);
	clear(autokol_spanCache);
	autokol_spanPoolBuilt = false;
}

// A base-stat requirement as the main stat it takes (user, 2026-12-09: "the off-stat limit can be emulated by estimating
// the main stat required for the off stat to be achieved... i think they're about 1/2"): an off-stat requirement over
// autokol_offStatRatio (0.5). The combat logs agree: from 2026-11-24 to 12-09 grimwiz's and autogrim's off-stats ran
// 0.32-0.84 of the main stat, the lower of the two about 0.5. None is 0.
int autokol_reqMain(item it)
{
	if(!(autokol_reqValue contains it)) return 0;
	if(autokol_reqStat[it] == my_primestat()) return autokol_reqValue[it];
	float ratio = get_property("autokol_offStatRatio") == "" ? 0.5 : get_property("autokol_offStatRatio").to_float();
	return ceil(autokol_reqValue[it] / max(0.1, ratio));
}

int autokol_statSpan(item it, float[string] w)
{
	if(autokol_spanCache contains it) return autokol_spanCache[it];
	autokol_loadReqs();
	if(!autokol_spanPoolBuilt)
	{
		foreach r in get_inventory() if(to_slot(r) != $slot[none]) autokol_spanPool[to_slot(r), r] = true;
		foreach r in get_storage() if(to_slot(r) != $slot[none]) autokol_spanPool[to_slot(r), r] = true;
		autokol_spanPoolBuilt = true;
	}
	int req = autokol_reqMain(it);		// in main stat
	slot sl = to_slot(it);
	int slots = sl == $slot[acc1] || sl == $slot[acc2] || sl == $slot[acc3] ? 3 : 1;
	float score = gearScore(it, w);
	int ahead = 0;		// better ones we can wear now
	int[int] later;		// the requirements of better ones we can't wear yet, in main stat
	foreach r in autokol_spanPool[sl]
	{
		if(r == it || gearScore(r, w) <= score) continue;
		if(can_equip(r)) ahead += 1;
		else if(autokol_reqValue contains r) later[count(later)] = autokol_reqMain(r);
	}
	int more = slots - ahead;		// better ones still to come before it's pushed out
	int span = 0;
	if(more > 0)
	{
		sort later by value;
		int next = count(later) >= more ? later[more - 1] : 250;
		span = max(0, min(250, next) - req);
	}
	autokol_spanCache[it] = span;
	return span;
}

// The most Meat an upgrade may cost (user, 2026-12-09: "we want to buy meaningful upgrades but not waste meat"): its value,
// gain x autokol_statSpan, at autokol_valueMeat (default 1) Meat a unit; autokol_budgetFor's share of our Meat stays the
// outer limit. In autokol's purchases up to then every useful upgrade cost under 0.6 Meat a unit (sponge helmet +115 at
// Moxie 85: 10,994 Meat, 0.58) and the wasted ones 86 to 263: the warbear laser bowtie, +7.5 over 240 stat points, took
// 474,000 Meat of whosits on 2026-12-09 (it was never made).
float autokol_valueMeat()
{
	return get_property("autokol_valueMeat") == "" ? 1.0 : get_property("autokol_valueMeat").to_float();
}

// Gear worn for only part of a day is worth that part of the day (user, 2026-12-12: "is a hoverboard worth wearing for
// just 40 turns out of almost 200, its value should be reduced appropriately"): the hoverboard comes off after
// AUTOKOL_HOVERBOARD_TURNS adventures a day (autokol_hoverboardTurns), out of the day's turns (autokol_dayTurns).
float autokol_wearShare(item it)
{
	if(it != $item[hoverboard]) return 1.0;
	return min(1.0, AUTOKOL_HOVERBOARD_TURNS / max(1.0, to_float(autokol_dayTurns())));
}

int autokol_valueCap(item it, float gain, float[string] w)
{
	return floor(max(0.0, gain) * autokol_statSpan(it, w) * autokol_valueMeat() * autokol_wearShare(it));
}

// ---- Recovery and ML in Meat, for the gear pull (user, 2026-12-10: "score ml and mana regen. you suggested hp regen -
// consider where recovery is paid for to weight"; "recovery is never free. you are only deferring cost") ----
// grimwiz's run 114 bought all its MP (203 Galaktik tonics, about 5.5 Meat an MP), restored HP mostly with Disco Nap
// on that MP, and spent 38% of it on ML buffs (Ur-Kel's, Puffin, Drescher's), while autoscend's statement weighs MP
// regen at its own 8 and HP regen not at all. So the pull scores a turn of regen at what the same MP or HP costs from
// the cheapest paid source, and a point of ML at what the cheapest ML buff costs a turn, always (regen beyond today's
// spending still saves recovery later). Each is put in statement points through the statement's own Meat term: 1 point
// is 1% Meat Drop, a hundredth of the base Meat a fight where we adventure (at least 20).

// Base Meat a fight's hundredth where we adventure: what a point of the statement is worth a turn.
float autokol_pointMeatPerTurn()
{
	float meat = 0;
	float fights = 0;
	foreach mob, rate in appearance_rates(my_location(), false)
	{
		if(mob == $monster[none] || rate <= 0) continue;
		meat += rate * meat_drop(mob);
		fights += rate;
	}
	return max(20.0, fights > 0 ? meat / fights : 0.0) / 100.0;
}

// Meat a turn of one point of ML costs from the cheapest ML buff we can cast (its MP at what MP costs, over its ML and
// turns): Ur-Kel's at level 10 is 30 MP for 20 ML over 10 turns. 0 if we have none.
float autokol_meatPerMlTurn()
{
	float mp = autokol_meatPerMp();
	float best = 0;
	if(mp <= 0) return best;
	foreach sk in $skills[]
	{
		if(!sk.buff || mp_cost(sk) <= 0 || turns_per_cast(sk) <= 0 || !auto_have_skill(sk)) continue;
		float ml = numeric_modifier(sk.to_effect(), "Monster Level");
		if(ml <= 0) continue;
		float per = mp_cost(sk) * mp / (ml * turns_per_cast(sk));
		if(best <= 0 || per < best) best = per;
	}
	return best;
}

// The statement the gear pull scores with: autoscend's, its MP and HP regen terms replaced by their Meat weights, and a
// positive ML term by ML's, keeping autoscend's cap (an ML term it left out, or a negative one, stays as it is). A cost
// with no price (nothing sold, no buff) keeps autoscend's term. autokol_pricedWhy says what the weights are.
string autokol_pricedWhy = "";
string autokol_pricedStatement(string stmt)
{
	float point = autokol_pointMeatPerTurn();
	float mp = autokol_meatPerMp();
	float hp = autokol_meatPerHp();
	float ml = autokol_meatPerMlTurn();
	string out = "";
	string extra = "";
	foreach i, raw in split_string(stmt, ",")
	{
		autokol_term t = autokol_parseTerm(raw);
		if(t.ok && ((t.key == "mp regen" && mp > 0) || (t.key == "hp regen" && hp > 0))) continue;
		if(t.ok && t.key == "ml" && t.weight > 0 && ml > 0)
		{
			extra += "," + to_string(ml / point, "%.2f") + "ml" + (t.capped ? " " + round(t.cap) + "max" : "");
			continue;
		}
		out += (out == "" ? "" : ",") + raw;
	}
	if(mp > 0) extra += "," + to_string(mp / point, "%.2f") + "mp regen";
	if(hp > 0) extra += "," + to_string(hp / point, "%.2f") + "hp regen";
	autokol_pricedWhy = "a point " + to_string(point, "%.2f") + " Meat a turn; MP " + to_string(mp, "%.1f") + ", HP "
		+ to_string(hp, "%.1f") + ", ML " + to_string(ml, "%.2f") + " Meat a turn";
	return out + extra;
}

float autokol_pullValue()
{
	return get_property("auto_pullValue") == "" ? 1000.0 : get_property("auto_pullValue").to_float();
}

// Whether the current familiar can wear an item.
boolean autokol_familiarWears(item it)
{
	return my_familiar() != $familiar[none] && to_slot(it) == $slot[familiar]
		&& (boolean_modifier(it, "Generic") || familiar_equipment(my_familiar()) == it) && auto_is_valid(it);
}

// Whether a gear pull is due now (user, 2026-12-09: "at each pull option it grabs the single best so small upgrades can be
// stopped by reducing the pull frequency so that the usable pulls of daily pulls - (quest pulls + 5) is spread through the
// run"). The usable ones are the day's 20 less the quest pulls made so far today (every pull that wasn't a gear pull: diet,
// quest items, autoscend's own) and the reserve, which keeps 5 for those still to come; by now, their share in proportion to
// the day's turns played, over those played and left (adventures, and 5 a point of stomach and liver room). A first version
// also took off 13 expected quest pulls, the median of grimwiz's Ronin days, which counted the reserve's pulls twice and
// left 2 (user: "2 free is clearly wrong").
// The day's turns played so far, and the day's turns in all: played, and left (adventures, and 5 a point of stomach and
// liver room).
int autokol_dayTurnsPlayed()
{
	if(get_property("_autokol_dayStartTurn") == "") set_property("_autokol_dayStartTurn", my_turncount());
	return my_turncount() - get_property("_autokol_dayStartTurn").to_int();
}

int autokol_dayTurns()
{
	return autokol_dayTurnsPlayed() + my_adventures() + 5 * (max(0, fullness_limit() - my_fullness()) + max(0, inebriety_limit() - my_inebriety()));
}

boolean autokol_gearPullDue(int reserve)
{
	int played = autokol_dayTurnsPlayed();
	int left = autokol_dayTurns() - played;
	int gearPulls = get_property("_autokol_gearPulls").to_int();
	int questPulls = max(0, 20 - pulls_remaining() - gearPulls);
	int usable = 20 - questPulls - reserve;
	float share = min(1.0, (played + 1) / max(1.0, to_float(played + left)));
	return gearPulls < ceil(usable * share);
}

// What an item adds to a need's terms over what its slot wears now, at the need's own weights and caps.
float autokol_needGain(item it, slot sl, float[string] needW, float[string] needCaps)
{
	float[string] keep;
	foreach k, v in autokol_caps keep[k] = v;
	clear(autokol_caps);
	foreach k, v in needCaps autokol_caps[k] = v;
	float g = gearScore(it, needW) - gearScore(equipped_item(sl), needW);
	clear(autokol_caps);
	foreach k, v in keep autokol_caps[k] = v;
	return g;
}

// spare: after bedtime (user, 2026-12-09: "if a day ends with spare pulls, after bedtime, then use them"): no pacing and no
// reserve, since pulls don't carry over, and the rollover gear bedtime put on is put back after (checkpoint). True when it
// pulled.
boolean autokol_gearPull(boolean spare)
{
	if(!inRonin() || get_property("auto_levelUpPulls") == "false")
	{
		return false;
	}
	int reserve = get_property("auto_levelUpPullReserve") == "" ? 5 : get_property("auto_levelUpPullReserve").to_int();
	string chance = spare ? "" : get_property("_autokol_pullChance");		// a gate or a death (autokol_pullChance)
	if(spare ? pulls_remaining() <= 0 : (pulls_remaining() <= reserve || (chance == "" && !autokol_gearPullDue(reserve))))
	{
		return false;
	}
	string chanceTerms = spare ? "" : get_property("_autokol_pullChanceTerms");		// a need's terms (autokol_addNeed)
	remove_property("_autokol_pullChance");		// one pull's chance, taken or not
	remove_property("_autokol_pullChanceTerms");
	if(spare) cli_execute("checkpoint");
	autokol_spanReset();		// this check's owned gear and weights
	string stmt = autokol_wearStatement() + autokol_kitTerms();
	if(chanceTerms != "" && !contains_text(stmt, chanceTerms)) stmt += "," + chanceTerms;		// the need, before autoscend wears it
	float bonus = get_property("autokol_emptySlotBonus") == "" ? 2.0 : get_property("autokol_emptySlotBonus").to_float();
	float minValue = autokol_pullValue();		// a pull's worth in Meat
	string priced = autokol_pricedStatement(stmt);	// what each suggestion is worth (regen, ML in Meat)
	// A need's chance pull goes to what helps the need most (user, 2026-12-10: "ensure that a need pull doesnt get shadowed
	// by good gear"): its terms alone rank the suggestions, with no bar of a pull's worth, so gear worth more in general
	// can't take the pull the need earned, nor can a small need gain miss it for want of general value.
	boolean needMode = chanceTerms != "";
	float[string] needW;
	float[string] needCaps;
	if(needMode)
	{
		needW = statementWeights(chanceTerms);
		foreach k, v in autokol_caps needCaps[k] = v;
	}
	float[string] lw = statementWeights(priced);		// for each pull's stat span (autokol_statSpan)
	string best = "";			// what to pull, as the command to run
	string bestWhat = "";
	float bestGain = needMode ? 0.0 : minValue;	// the best value in Meat so far, or a need's gain
	string runnerUp = "";
	float runnerUpGain = -999999.0;
	try
	{
	maximize(stmt, false);		// the best owned gear on first: the suggestions are gains over what's worn
	string mallSetting = get_property("autoSatisfyWithMall");
	set_property("autoSatisfyWithMall", "false");
	try
	{
		// the gains at the priced weights, over the same worn gear; autoscend's own list below still decides what's worn
		float[item] pricedGain;
		foreach i, entry in maximize(priced, 0, 0, 2, "equip")
		{
			if(entry.item != $item[none] && entry.score > pricedGain[entry.item]) pricedGain[entry.item] = entry.score;
		}
		foreach i, entry in maximize(stmt, 0, 0, 2, "equip")
		{
			// one pull of each item a day (KoLmafia refuses a second), never a purchase
			if(!entry.command.contains_text("pull ") || entry.command.contains_text("buy") || pulledToday(entry.item)
				|| autokol_poisonousGear(entry.item))
			{
				continue;
			}
			matcher m = create_matcher("equip (\\S+) ", entry.command);
			slot sl = m.find() ? m.group(1).to_slot() : $slot[none];
			// an empty off-hand beside a two-handed weapon is empty on purpose; so is the familiar slot with no familiar
			if(sl == $slot[none] || (sl == $slot[off-hand] && weapon_hands(equipped_item($slot[weapon])) > 1)
				|| (sl == $slot[familiar] && my_familiar() == $familiar[none]))
			{
				continue;
			}
			if(!needMode && !(pricedGain contains entry.item)) continue;		// no gain at the priced weights
			float score = pricedGain[entry.item];
			boolean empty = equipped_item(sl) == $item[none];
			int span = autokol_statSpan(entry.item, lw);
			float gain = autokol_valueCap(entry.item, score * (empty ? bonus : 1.0), lw);		// its value in Meat
			string what = entry.item + " (" + sl + ", +" + to_string(score, "%.1f") + (empty ? ", an empty slot" : "")
				+ " over " + span + " stat points: worth " + round(gain) + " Meat)";
			if(needMode)
			{
				gain = autokol_needGain(entry.item, sl, needW, needCaps);
				what = entry.item + " (" + sl + ", +" + to_string(gain, "%.1f") + " to the need's " + chanceTerms + ")";
			}
			if(gain > bestGain)
			{
				best = entry.command;
				bestWhat = what;
				bestGain = gain;
			}
			if(gain > runnerUpGain)
			{
				runnerUp = what;
				runnerUpGain = gain;
			}
		}
	}
	finally
	{
		set_property("autoSatisfyWithMall", mallSetting);
	}
	// the familiar slot, which the maximizer doesn't offer from Hagnk's
	if(my_familiar() != $familiar[none])
	{
		float[string] aw = statementWeights(stmt);		// autoscend's, for whether it would wear it
		float[string] w = statementWeights(priced);
		item worn = equipped_item($slot[familiar]);
		float wornScore = gearScore(worn, w);
		float wornOwn = gearScore(worn, aw);
		foreach it, n in get_storage()
		{
			if(!autokol_familiarWears(it) || available_amount(it) > 0 || pulledToday(it) || !canPull(it)
				|| gearScore(it, aw) <= wornOwn) continue;
			float raw = gearScore(it, w) - wornScore;
			int span = autokol_statSpan(it, w);
			float gain = raw * (worn == $item[none] && raw > 0 ? bonus : 1.0) * (raw > 0 ? span * autokol_valueMeat() : 1.0);
			string what = it + " (familiar, +" + to_string(raw, "%.1f") + (worn == $item[none] ? ", an empty slot" : "")
				+ " over " + span + " stat points: worth " + round(gain) + " Meat)";
			if(needMode)
			{
				gain = autokol_needGain(it, $slot[familiar], needW, needCaps);
				what = it + " (familiar, +" + to_string(gain, "%.1f") + " to the need's " + chanceTerms + ")";
			}
			if(gain > bestGain)
			{
				best = "pull 1 " + it + "; equip familiar " + it;
				bestWhat = what;
				bestGain = gain;
			}
			if(gain > runnerUpGain)
			{
				runnerUp = what;
				runnerUpGain = gain;
			}
		}
	}
	if(best == "")
	{
		if(needMode)
		{
			print("autokol: nothing in Hagnk's that autoscend would wear helps the need's " + chanceTerms
				+ (runnerUp == "" ? "" : " (best is " + runnerUp + ")") + ", so its pull isn't taken.", "blue");
		}
		else if(runnerUp != "")
		{
			print("autokol: nothing in Hagnk's that autoscend would wear is worth a pull (best is " + runnerUp
				+ ", a pull is worth " + round(minValue) + " Meat; " + autokol_pricedWhy + ").", "blue");
		}
		return false;
	}
	print("autokol: pulling from Hagnk's what autoscend would wear" + (spare ? ", with a spare pull after bedtime"
		: chance != "" ? " (" + chance + ")" : "") + ": "
		+ bestWhat + ", a pull is worth " + round(minValue) + " Meat (" + autokol_pricedWhy + "). " + (pulls_remaining() - 1)
		+ " pulls left today.", "blue");
	set_property("_autokol_gearPulls", get_property("_autokol_gearPulls").to_int() + 1);
	int before = pulls_remaining();
	cli_execute(best);
	return pulls_remaining() < before;
	}
	finally
	{
		if(spare) cli_execute("outfit checkpoint");		// bedtime's rollover gear back on
	}
}

// The Wand of Nagamar, which autoscend's L13_towerNSNagamar pulls as WA and ND, got through the getter first once the
// Sorceress's third form sends autoscend for it (auto_wandOfNagamar), so making or pulling is decided in one place (user,
// 2026-12-10: "fetch items in preparation for autoscend as recommended", with the fork's auto_craftInsteadOfPull gone).
// Only what the getter can get now (held, Hagnk's, a store, the mall, or made from those); farming the letters stays
// autoscend's, with its clover in the Castle basement. Mr. Alarm's stew goes the same way from the Palindome's step
// (autokol_palindomeTask).
// One of an item through the getter, only by a route it can take now (held, Hagnk's, a store, the mall, or made from
// those), never by farming; what names it in the log. True when it got one. autokol_tasks.ash reaches it with `call`.
boolean autokol_getNow(item it, int budget, string what)
{
	autokol_route r = autokol_planGet(it, 1, max(0, budget));
	if(!r.ok || !r.now || r.how == "held" || r.how == "farm") return false;
	print("autokol: the " + what + ": " + autokol_routeText(r) + ".", "blue");
	return autokol_doGet(it, 1, r);
}

void autokol_prefetchWand()
{
	item wand = $item[Wand of Nagamar];
	if(!get_property("auto_wandOfNagamar").to_boolean() || internalQuestStatus("questL13Final") < 11
		|| internalQuestStatus("questL13Final") > 12 || available_amount(wand) > 0)
	{
		return;
	}
	autokol_getNow(wand, my_meat() - meatReserve(), "Wand of Nagamar for the Sorceress, ahead of autoscend");
}

void autokol_upgrade()
{
	openContainers();
	hatchNewFamiliars();
	buyPermanent();
	autokol_stashPoisonousGear();		// before anything is scored, so the maximizer and the bars never see it
	craftAndPlanUpgrades();
	autokol_gearPull(false);		// after the upgrade check, so gear made or bought this check raises the bar
	autokol_noteWishes();			// the mall's gear for the wish list, once a level
}

// ---- Speed-run preparation (`autokol speedprep`) ----
// The tail of a run's last day, after the King, gets the next run ready to be a speed run (user, 2026-12-01: "if a run
// finishes in 3.1 days, we can spend 0.9 day preparing for a fast run, then do the next one faster, 2.x, so each pair of
// runs which currently take 7 days ... will now only take 6 days"). In order:
//   1. Ship Trip Scrip by Shore vacations (3 turns and 500 Meat each), up to one for each day of the next run (each saves
//      3 of its turns, and Ronin pulls one of an item a day): the island's dinghy and the desert's compass.
//   2. `autosea farm` with the day's other turns: the sea's pearl zones (3 pearls), then Meat.
//   3. With what that earned, and no more (user: "the speedprep must not be meat negative"): the hero key lime pies, an
//      enchanted bean, and the food, drink and spleen items autoscend's diet would choose at each level, at up to 500
//      Meat an adventure (autokol_planDiet). Bought into inventory, they go to Hagnk's at the ascension, where
//      the speed run pulls them (autokol_speedrunPulls) and autoscend's diet eats them.
// Earnings are total Meat (on hand, closet and Hagnk's) and pearls (at autosell: the run sells them for Meat) since the
// day's first speedprep (_autokol_speedprepStart).

int AUTOKOL_SPEEDRUN_DAYS = 3;	// the speed run's target

int autokol_totalMeat()
{
	return my_meat() + my_closet_meat() + my_storage_meat();
}

int autokol_heldAnywhere(item it)
{
	return item_amount(it) + closet_amount(it) + storage_amount(it) + equipped_amount(it);
}

int autokol_speedprepEarned()
{
	string[int] start = split_string(get_property("_autokol_speedprepStart"), ",");
	item pearl = $item[unblemished pearl];
	return autokol_totalMeat() - start[0].to_int() + (autokol_heldAnywhere(pearl) - start[1].to_int()) * autosell_price(pearl);
}

// Stat food counts as powerlevelling (user, 2026-12-02: "what about stat food, it counts as powerlevelling"): the
// main-stat substats an item gives, as the run turns they'd take to earn. A turn gave 17.5 substats of the class's main
// stat at levels 1-8, 23.2 at 9-11 and 31.1 from 12: the average of grimwiz's runs 104-111 (all turns; Seal Clubber,
// Turtle Tamer, Pastamancer and Accordion Thief).
// Each stat counts equally (user, 2026-12-15: "count each stat equally when weighing as you dont know the next class"):
// any of the three may be the main stat, in full (1 in 3), or another, at half as loathers/autoscend #1799 weighs them
// (2 in 3), so each substat counts 2/3. Its effect's Experience counts over its duration (all of it: fights share it out).
float autokol_statSubstats(item it)
{
	effect e = effect_modifier(it, "Effect");
	float duration = numeric_modifier(it, "Effect Duration");
	float total = e != $effect[none] ? numeric_modifier(e, "Experience") * duration : 0.0;
	foreach st in $stats[Muscle, Mysticality, Moxie]
	{
		string gain = st == $stat[Muscle] ? it.muscle : st == $stat[Mysticality] ? it.mysticality : it.moxie;
		string[int] r = split_string(gain, "-");
		total += count(r) == 2 ? (r[0].to_float() + r[1].to_float()) / 2.0 : gain.to_float();
		if(e != $effect[none]) total += numeric_modifier(e, st + " Experience") * duration;
	}
	return total * 2.0 / 3.0;
}

float autokol_statTurns(item it, int level)
{
	return max(0.0, autokol_statSubstats(it)) / (level <= 8 ? 17.5 : level <= 11 ? 23.2 : 31.1);
}

// A food or drink's worth as autoscend's diet chooses with loathers/autoscend #1799: its adventures, plus every 100
// substats (autokol_statSubstats) as one more.
float autokol_dietScore(item it)
{
	return expectedAdventuresFrom(it) + autokol_statSubstats(it) / 100.0;
}

// The turns a consumable gives a speed run at a level: its adventures (autoscend's expectedAdventuresFrom) and its stats.
float autokol_speedTurns(item it, int level)
{
	return expectedAdventuresFrom(it) + autokol_statTurns(it, level);
}

// The food, drink and spleen items a speed run will want, chosen the way autoscend's diet chooses (user, 2026-12-02:
// "pretend that you're a level with 5k to spend, not use logs that are for a different situation", then "priced at
// 500/turn recovered rather than a fixed 5000"): at each level, the items it could have then (auto_is_valid, the level
// requirement, under level 13 as its canChew, under its consumable price limit and 500 Meat a turn they give, their
// stats counted as turns, autokol_speedTurns), valued as its diet will value them (autokol_dietScore: "we need to buy
// what would get used", user 2026-12-15) and picked by its knapsack for that
// level's organ points. The points come from grimwiz's runs 104-111, days 1-3: what was eaten and drunk at each level
// (stomach about 40, liver about 68 a run; autoscend drinks first each day, and ends with a nightcap), with a full
// spleen at each day's start; what a level can't fill carries over. Ronin pulls one of an item a day and the levels
// fall into days (day 1 levels 4-8, day 2 9-10, day 3 11 and up), so an item is picked once a day. The hero pies are
// bought for their keys and take their stomach first, from the level they can be eaten.
item[int] autokol_planDiet()
{
	int limit = auto_getConsumablePriceLimit();
	float perTurn = 500.0;
	int[int] food = {4: 1, 6: 5, 7: 6, 9: 8, 10: 7, 11: 10, 12: 3};
	int[int] drink = {4: 5, 5: 4, 7: 2, 8: 12, 9: 6, 10: 17, 11: 15, 12: 7};
	int[int] chew = {4: spleen_limit(), 9: spleen_limit(), 11: spleen_limit()};
	boolean[item] pies;
	int pieFill = 0;
	int pieLevel = 1;
	foreach key, pie in autokol_heroPies()
	{
		pies[pie] = true;
		if(!auto_is_valid(pie)) continue;
		pieFill += pie.fullness;
		pieLevel = max(pieLevel, pie.levelreq);
	}
	item[int] wants;
	foreach organ in $strings[stomach, liver, spleen]
	{
		int[int] demand = organ == "stomach" ? food : organ == "liver" ? drink : chew;
		int[item] sizeOf;
		foreach it in $items[]
		{
			int size = organ == "stomach" ? it.fullness : organ == "liver" ? it.inebriety : it.spleen;
			if(size <= 0 || it.fullness + it.inebriety + it.spleen != size || it.levelreq >= 13 || (pies contains it)
				|| !it.tradeable || !auto_is_valid(it)) continue;
			int price = historical_price(it);
			if(price <= 0 || price >= limit) continue;
			sizeOf[it] = size;
		}
		int room = 0;
		int pieLeft = organ == "stomach" ? pieFill : 0;
		boolean[item] today;
		for level from 1 to 12
		{
			if(level == 9 || level == 11) clear(today);	// a new day's pulls
			room += demand[level];
			if(level >= pieLevel && pieLeft > 0)
			{
				int take = min(room, pieLeft);
				room -= take;
				pieLeft -= take;
			}
			if(room <= 0) continue;
			item[int] cand;
			int[int] weight;
			float[int] value;
			foreach it, size in sizeOf
			{
				float turns = autokol_speedTurns(it, level);
				if(it.levelreq > level || size > room || (today contains it) || turns <= 0
					|| historical_price(it) > turns * perTurn) continue;
				int n = count(cand);
				cand[n] = it;
				weight[n] = size;
				value[n] = autokol_dietScore(it);
			}
			if(count(cand) == 0) continue;
			foreach i in knapsack(room, count(cand), weight, value)
			{
				wants[count(wants)] = cand[i];
				today[cand[i]] = true;
				room -= weight[i];
			}
		}
	}
	return wants;
}

void autokol_speedprep()
{
	if(!get_property("kingLiberated").to_boolean())
	{
		print("autokol speedprep: the King isn't free yet; speedprep is for the rest of a run's last day.", "red");
		return;
	}
	item pearl = $item[unblemished pearl];
	if(get_property("_autokol_speedprepStart") == "")
	{
		set_property("_autokol_speedprepStart", autokol_totalMeat() + "," + autokol_heldAnywhere(pearl));
	}

	// 1. scrip
	item scrip = $item[Shore Inc. Ship Trip Scrip];
	location shore = $location[The Shore\, Inc. Travel Agency];
	int wantScrip = AUTOKOL_SPEEDRUN_DAYS;
	if(autokol_heldAnywhere(scrip) < wantScrip && can_adventure(shore))
	{
		string was = get_property("choiceAdventure793");
		set_property("choiceAdventure793", my_primestat() == $stat[Muscle] ? 1 : my_primestat() == $stat[Mysticality] ? 2 : 3);
		try
		{
			while(autokol_heldAnywhere(scrip) < wantScrip && my_adventures() >= 3 && my_meat() >= 500)
			{
				int before = autokol_heldAnywhere(scrip);
				print("autokol speedprep: a Shore vacation for Ship Trip Scrip (" + before + " of " + wantScrip + ").", "blue");
				if(!adv1(shore, -1, "") || autokol_heldAnywhere(scrip) <= before) break;
			}
		}
		finally
		{
			set_property("choiceAdventure793", was);
		}
	}

	// 2. pearls, then Meat
	if(my_adventures() > 0)
	{
		cli_execute("autosea farm");
	}

	// 3. the shopping, within what was earned: the pies and the bean, then the diet (autokol_planDiet), lowest level first
	item[int] wants;
	foreach key, pie in autokol_heroPies()
	{
		if(is_unrestricted(pie)) wants[count(wants)] = pie;
	}
	if(is_unrestricted($item[enchanted bean])) wants[count(wants)] = $item[enchanted bean];
	foreach i, it in autokol_planDiet()
	{
		wants[count(wants)] = it;
	}
	int[item] wanted;
	int spent = 0;
	int limit = auto_getConsumablePriceLimit();
	foreach i, it in wants
	{
		wanted[it] += 1;
		if(autokol_heldAnywhere(it) >= wanted[it] || !it.tradeable) continue;
		int earned = autokol_speedprepEarned();
		int price = mall_price(it);
		// today's mall price, by the plan's rule: under autoscend's limit and 500 Meat a turn the item gives (at the lowest
		// level it could be eaten, where its stats count most). A pie is
		// bought for its key (user, 2026-12-02: "the pies pass for entirely different reasons than their food value"): the
		// Daily Dungeon's 11 turns a key in grimwiz's runs 104-111, at 500 Meat a turn, plus what it gives as food.
		boolean pie = false;
		foreach key, p in autokol_heroPies() if(p == it) pie = true;
		float turns = pie ? 11 + expectedAdventuresFrom(it) : autokol_speedTurns(it, max(it.levelreq, 4));
		if(price <= 0 || price > earned || (it.fullness + it.inebriety + it.spleen > 0
			&& ((!pie && price >= limit) || price > turns * 500))) continue;
		if(buy(1, it, price) > 0)
		{
			spent += price;
			print("autokol speedprep: bought " + it + " for " + price + " (" + (earned - price) + " Meat earned today still unspent).", "blue");
		}
	}

	// the Meat-pull items for each run day (autokol_pullItemForMeat), from what Hagnk's holds
	int keep = get_property("auto_pullForMeatKeep") == "" ? 0 : get_property("auto_pullForMeatKeep").to_int();
	int meatPulls = 0;
	foreach it, n in get_storage()
	{
		if(autokol_meatPullItem(it) && n > keep) meatPulls += min(AUTOKOL_SPEEDRUN_DAYS, n - keep);
	}
	print("autokol speedprep: done. Earned " + (autokol_speedprepEarned() + spent) + " Meat (pearls at autosell), spent "
		+ spent + "; scrip held " + autokol_heldAnywhere(scrip) + " of " + wantScrip + "; Meat-pull items in Hagnk's for "
		+ meatPulls + " pulls" + (meatPulls < AUTOKOL_SPEEDRUN_DAYS ? ", short of one a day for " + AUTOKOL_SPEEDRUN_DAYS + " days" : "")
		+ ". Next: autokol ascend.", "blue");
}

// ---- Before Valhalla (`autokol prevalhalla`) ----
// A run's last adventures, after the nightcap, are free for crafting: falling-down drunk, KoL still lets you cook, mix and
// smith (wiki, Drunkenness). User, 2026-12-12: "pre-valhalla add... drinks should be free to make whilst the bartender is
// in place ... spare drinks will be used in dreadsylvania ... spread out the crafting because ronin can only pull 1
// unique/day. use turns crafting things on the useful list that were identified, then the rest cooking what may get eaten
// after ascending"; the lists are "all the above" (the next run's stock, the wish list, the speed run's diet plan); "spend
// half the profit from the ascension, dont make more then 3 of each recipe as pulling 1/day should only need 3. model what
// it would make so we can validate the plan". In order, within half of what this ascension's turns made
// (autokol_ascensionProfit) and the adventures left:
//   1. the lists' items whose cheapest route is making them (autokol_planGet);
//   2. drinks, while the bartender-in-the-box mixes them for no adventures (it goes at ascension anyway, and lasts 80-100
//      mixes before it explodes into 3-4 drinks and some of its parts);
//   3. the speed run's diet plan's food and drink (autokol_planDiet), as many as it uses (3 at most), bought or made
//      (user, 2026-12-15: "spend the half gain budget on food", from the plan as "classes change so the old list is no
//      good to figure a new one").
// The adventures left cost nothing while it plans and makes (autokol_freeCraftTurns), so making beats buying on Meat alone.
// Drinks go by quality, adventures per organ point (autoscend's expectedAdventuresFrom); drinks and food at no more than
// 500 Meat a turn, their stats counted as turns (autokol_speedTurns, speedprep's rule), and 3 of each at most, held
// anywhere: the next run pulls one a day.
int AUTOKOL_PREVALHALLA_EACH = 3;

record autokol_craftPick
{
	item it;
	int n;			// how many to make
	int each;		// Meat each (the route's)
	int turns;		// crafting adventures each
	string why;		// which list or kind
	string how;		// the route, for the log
	boolean buy;	// bought or made (step 3); otherwise only made
};

// What this ascension has made: the Meat its turns earned, autokol's running total (autokol_ascensionMeat, kept by
// autokol_addAscensionMeat in autokol.ash). Not the change in total Meat held, which store sales, buying and pulls also
// move (user, 2026-12-15: "mall sales are not ascention meat").
int autokol_ascensionProfit()
{
	string[int] s = split_string(get_property("autokol_ascensionMeat"), ":");
	if(count(s) != 2 || s[0].to_int() != my_ascensions()) return 0;
	return s[1].to_int();
}

float autokol_organQuality(item it)
{
	int size = it.fullness + it.inebriety;
	return size > 0 ? expectedAdventuresFrom(it) / size : 0.0;
}

// Adds a pick when making it is the cheapest route (or, with buy, whatever route is cheapest) and it fits the Meat and
// adventures left; returns the Meat it takes.
int autokol_addCraftPick(autokol_craftPick[int] picks, item it, int want, string why, int meatLeft, int turnsLeft, boolean freeOnly, boolean buy)
{
	int planned = 0;
	foreach i, p in picks if(p.it == it) planned += p.n;
	int n = want - autokol_heldAnywhere(it) - planned;
	if(n <= 0 || meatLeft <= 0) return 0;
	autokol_freeCraftTurns = max(0, turnsLeft);		// the adventures left are free (autokol_freeCraftTurns)
	autokol_route r = autokol_planGet(it, item_amount(it) + 1, meatLeft);
	autokol_freeCraftTurns = 0;
	if(!r.ok || !r.now || (!buy && r.how != "made")) return 0;
	if(freeOnly && r.plan.turns > 0) return 0;
	if(it.fullness + it.inebriety > 0 && r.meat > 500 * autokol_speedTurns(it, max(it.levelreq, 4))) return 0;
	if(r.meat > 0) n = min(n, meatLeft / r.meat);
	if(r.plan.turns > 0) n = min(n, turnsLeft / r.plan.turns);
	if(n <= 0) return 0;
	autokol_craftPick p;
	p.it = it; p.n = n; p.each = r.meat; p.turns = r.plan.turns; p.why = why; p.how = autokol_routeText(r); p.buy = buy;
	picks[count(picks)] = p;
	return n * r.meat;
}

// The best-quality drinks that are mixed, best first, at most `limit` of them.
item[int] autokol_mixables(int limit)
{
	item[int] all;
	foreach it in $items[]
	{
		if(it.inebriety <= 0 || autokol_recipeMethod(it) != "MIX" || count(autokol_partsOf(it)) == 0) continue;
		all[count(all)] = it;
	}
	sort all by -autokol_organQuality(value);
	item[int] best;
	foreach i, it in all
	{
		if(count(best) >= limit) break;
		best[count(best)] = it;
	}
	return best;
}

autokol_craftPick[int] autokol_planPrevalhalla(int budget)
{
	autokol_craftPick[int] picks;
	int meatLeft = budget;
	int turnsLeft = my_adventures();
	int each = AUTOKOL_PREVALHALLA_EACH;
	int turnsUsed()
	{
		int t = 0;
		foreach i, p in picks t += p.n * p.turns;
		return t;
	}
	// 1. the lists
	foreach it in $items[cottage, wet stew, WA, ND, bartender-in-the-box]
	{
		meatLeft -= autokol_addCraftPick(picks, it, 1, "stock", meatLeft, turnsLeft - turnsUsed(), false, false);
	}
	string[int] f = split_string(get_property("autokol_wishList"), "\\|");
	if(count(f) == 2 && f[0].to_int() == my_ascensions())
	{
		foreach i, e in split_string(f[1], ",")
		{
			item it = split_string(e, ":")[0].to_int().to_item();
			if(it != $item[none]) meatLeft -= autokol_addCraftPick(picks, it, 1, "wish list", meatLeft, turnsLeft - turnsUsed(), false, false);
		}
	}
	int[item] dietWant;
	foreach i, it in autokol_planDiet() dietWant[it] = min(each, dietWant[it] + 1);
	foreach it, n in dietWant
	{
		meatLeft -= autokol_addCraftPick(picks, it, n, "speed run diet", meatLeft, turnsLeft - turnsUsed(), false, false);
	}
	// 2. drinks, free while the bartender mixes
	if(get_property("hasBartender").to_boolean())
	{
		foreach i, it in autokol_mixables(30)
		{
			meatLeft -= autokol_addCraftPick(picks, it, each, "drink (bartender)", meatLeft, turnsLeft - turnsUsed(), true, false);
		}
	}
	// 3. the diet plan's food and drink, as many as it uses, bought or made
	foreach it, n in dietWant
	{
		if(it.fullness + it.inebriety > 0) meatLeft -= autokol_addCraftPick(picks, it, n, "diet plan", meatLeft, turnsLeft - turnsUsed(), false, true);
	}
	return picks;
}

// `autokol prevalhalla`: prints the plan; `autokol prevalhalla make` makes it (each one re-planned as it's made). A Meat
// figure after either sets the budget instead of half the profit (user, 2026-12-12: "test ... with a 100k budget").
void autokol_prevalhalla(boolean make, int budgetOverride)
{
	if(!get_property("kingLiberated").to_boolean())
	{
		print("autokol prevalhalla: the King isn't free yet; this is for a run's last adventures.", "red");
		return;
	}
	int profit = autokol_ascensionProfit();
	print("autokol prevalhalla: this ascension's turns made " + profit + " Meat" + (profit == 0
		? " (no autokol_ascensionMeat recorded, so nothing to spend)" : "") + "; half is " + max(0, profit / 2) + ". "
		+ my_adventures() + " adventures left; bartender-in-the-box " + (get_property("hasBartender").to_boolean() ? "in" : "not in")
		+ " the kitchen, chef " + (get_property("hasChef").to_boolean() ? "in" : "not in") + ".", "blue");
	int budget = budgetOverride > 0 ? budgetOverride : max(0, profit / 2);
	if(budgetOverride > 0) print("autokol prevalhalla: budget set to " + budget + " Meat.", "blue");
	autokol_craftPick[int] picks = autokol_planPrevalhalla(budget);
	int meat = 0;
	int turns = 0;
	foreach i, p in picks
	{
		meat += p.n * p.each;
		turns += p.n * p.turns;
		print("  " + p.why + ": " + p.n + " " + p.it + (p.it.fullness + p.it.inebriety > 0 ? " (" + to_string(autokol_organQuality(p.it), "%.1f")
			+ " adventures a point)" : "") + ", " + p.how + " each", "blue");
	}
	print("autokol prevalhalla: " + count(picks) + " recipes, " + meat + " Meat and " + turns + " adventures in all.", "blue");
	if(!make) return;
	foreach i, p in picks
	{
		for k from 1 to p.n
		{
			autokol_freeCraftTurns = my_adventures();
			autokol_route r = autokol_planGet(p.it, item_amount(p.it) + 1, p.each * 6 / 5 + 10);
			boolean made = r.ok && r.now && (p.buy || r.how == "made") && r.plan.turns <= my_adventures() && autokol_doGet(p.it, item_amount(p.it) + 1, r);
			autokol_freeCraftTurns = 0;
			if(!made) break;
		}
	}
}
