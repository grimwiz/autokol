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
// none, which only means the store's price is still kept). autokol_ownsStore = true says so by hand.
boolean ownsStore()
{
	return get_property("autokol_ownsStore").to_boolean() || count(get_shop()) > 0;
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
	// from level 9. Buying it isn't automated yet; that comes before a new account reaches level 9.
	if(!ownsStore())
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
boolean wantBonePet()
{
	return !have_familiar($familiar[Misshapen Animal Skeleton]) && item_amount($item[misshapen animal skeleton]) == 0;
}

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
	if(keepList contains it)
	{
		keep = keepList[it] < 0 ? n : keepList[it];
	}
	else if(onlyGear)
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
	// inventory, never autosold.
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
			if(!ownsStore)
			{
				print("autokol: queued for the mall (no store yet): " + spare + " " + it + " at about " + mall + " each (" + (spare * mall) + "), keeping " + keep + ".", "blue");
			}
			else
			{
				print("autokol: would mall (listing not automated yet) " + spare + " " + it + " at about " + mall + " each (" + (spare * mall) + "), keeping " + keep + ".", "blue");
			}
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
		print("autokol: " + autoTotal + " Meat autosold; " + mallTotal + " Meat for the mall" + (ownsStore ? " (listing isn't automated yet)" : ", queued until we have a store") + ".", "blue");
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

// An item's parts for the planners: autokol's gear recipes first (mafia hides smithing from get_ingredients without a
// hammer), else whatever KoLmafia can make it from, so a part of a part is planned however it's made (user, 2026-11-26:
// "planners need to be iterative"). The Sandcastle is 20 bricks of sand, and a brick is 5 handfuls of sand (MUSE), which
// the house planner, reading only a dwelling's own parts, never got down to.
int[item] autokol_partsOf(item it)
{
	if(autokol_recipes contains it) return recipeParts(it);
	return get_ingredients(it);
}

// How an item is made: autokol's recipe's method, else from KoLmafia's description of it.
string autokol_recipeMethod(item it)
{
	if(autokol_recipes contains it) return split_string(autokol_recipes[it], "\\|")[0];
	string how = craft_type(it);
	if(how.contains_text("Smithing")) return "SMITH";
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

float autokol_pointMeat();
float autokol_lifeShare(item it, float[string] w);
float autokol_pullValue();
float autokol_pullMinScore();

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
		if(autokol_pasteRecipe(it)) plan.meat += 10 * n;
		plan.turns += autokol_craftTurns(it, n);
		planTool(it, depth, claimed, plan);
		foreach part, q in parts planPart(part, q * n, depth + 1, claimed, plan);
		return;
	}
	plan.farm[it] += n;		// not held, no NPC sells it, no recipe: farm it if something we can reach drops it
}

autokol_plan planCraft(item it)
{
	autokol_plan plan;
	plan.ok = true;
	int[item] claimed;
	int[item] parts = autokol_partsOf(it);
	if(autokol_pasteRecipe(it)) plan.meat += 10;
	plan.turns += autokol_craftTurns(it, 1);
	planTool(it, 0, claimed, plan);
	foreach part, q in parts planPart(part, q, 1, claimed, plan);
	return plan;
}

string trimSpaces(string s)
{
	return create_matcher("^\\s+|\\s+$", s).replace_all("");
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
		string tok = trimSpaces(raw.to_lower_case());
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

// What an item gives of a modifier, with a stat's percent bonus as points of the base stat and armour's power as its
// damage absorption.
float gearValue(item it, string mod)
{
	if(it == $item[none]) return 0;
	float v = numeric_modifier(it, mod);
	if(mod == "Muscle") v += numeric_modifier(it, "Muscle Percent") * my_basestat($stat[Muscle]) / 100.0;
	if(mod == "Mysticality") v += numeric_modifier(it, "Mysticality Percent") * my_basestat($stat[Mysticality]) / 100.0;
	if(mod == "Moxie") v += numeric_modifier(it, "Moxie Percent") * my_basestat($stat[Moxie]) / 100.0;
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
			float others = numeric_modifier(mod) - gearValue(equipped_item(sl), mod);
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
boolean gearFits(item it)
{
	slot sl = to_slot(it);
	return !(sl == $slot[none] || sl == $slot[familiar] || !can_equip(it) || !is_unrestricted(it)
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
// The max HP an item moves, on a base max HP: its own max HP and max HP percent, and the max HP that its Muscle percent
// and all-stats percent move (max HP comes from Muscle: about 1.5 a point for Seal Clubbers and Turtle Tamers, 1 for
// the rest). The red shirt (+20 ML, -50% to all stats; grimwiz holds 65 in Hagnk's) halves Muscle, so it moves max
// HP about as much as the scrubs, the other way (user, 2026-11-23: "red shirt limits stats to 50%, big ml bonus ... can
// get worn when needing ml").
float autokol_itemHp(item it, float base)
{
	if(it == $item[none]) return 0;
	float perMuscle = ($classes[Seal Clubber, Turtle Tamer] contains my_class()) ? 1.5 : 1.0;
	float statPct = numeric_modifier(it, "Muscle Percent") + numeric_modifier(it, "All Attributes Percent");
	return numeric_modifier(it, "Maximum HP") + numeric_modifier(it, "Maximum HP Percent") * base / 100.0
		+ statPct * my_basestat($stat[Muscle]) * perMuscle / 100.0;
}

boolean autokol_poisonousGear(item it)
{
	if(can_interact()) return false;
	slot sl = to_slot(it);
	if(sl == $slot[none] || sl == $slot[familiar]) return false;
	// a quarter or more off the main stat weakens every fight, whatever ML it brings: the red shirt (-50% to all stats)
	string mainPct = my_primestat().to_string() + " Percent";
	if(numeric_modifier(it, mainPct) + numeric_modifier(it, "All Attributes Percent") <= -25) return true;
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

boolean autokol_skillFirst(float gain, int cost)
{
	if(autokol_skillPick == $skill[none] || cost <= 0) return false;
	int price = autokol_skillPick.traincost;
	return autokol_skillPickGain / price > gain / cost && price <= autokol_budget * (autokol_skillPickGain > 200.0 ? 75 : (autokol_skillPickGain > 100.0 ? 50 : 25)) / 100;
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

// The tests autokol's fallback uses (autokol_zoneOk), so a zone chosen here is one the fallback will actually go to.
boolean farmableZone(location loc)
{
	return autokol_zoneOk(loc);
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
		if(!farmableZone(loc)) continue;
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

location bestDropZone(item part, float itemBonus)
{
	autokol_lastNcPick = "";
	if(!autokol_dropTableBuilt) autokol_buildDropTable(itemBonus);
	location best = autokol_dropZoneOf[part];
	float bestChance = autokol_dropChanceOf[part];
	if(autokol_ncRewards contains part)
	{
		boolean[string] spent;
		foreach i, s in split_string(get_property("_auto_ncPickSpent"), ",") spent[s] = true;
		foreach i, r in autokol_ncRewards[part]
		{
			if(spent contains (r.choice + ":" + r.option) || !farmableZone(r.loc)) continue;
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
// get now (parts still to farm, gear a non-combat gives, a store not open yet) can't be asked about this way, so it's
// judged on autokol's own score (gearScore) until it can.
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
// forward (user, 2026-11-19). autokol_lastFarmTurns and autokol_lastFarmCost are left for the caller's log line.
float autokol_lastFarmTurns;
float autokol_lastFarmCost;
boolean autokol_buyBeatsFarm(item p, int n, location z, float chance, int price, int budget, location ref, float bias)
{
	float refMeat = ref == $location[none] ? 0.0 : autokol_zoneMeatPerTurn(ref);
	float refExp = ref == $location[none] ? 0.0 : autokol_zoneExpScore(ref);
	autokol_lastFarmTurns = n / max(chance, 0.0001);
	float lostMeat = max(0.0, refMeat - autokol_zoneMeatPerTurn(z));
	float lostExp = refExp > 0 ? max(0.0, 1.0 - autokol_zoneExpScore(z) / refExp) : 0.0;
	autokol_lastFarmCost = autokol_lastFarmTurns * (lostMeat + 50.0 * lostExp);
	return price > 0 && price * n <= budget && autokol_lastFarmCost > bias * price * n;
}

boolean upgradePass(boolean act)
{
	autokol_budget = my_meat();
	autokol_waitingRate = 0;
	clear(autokol_barCache);		// what the last pass made or bought raises the bar
	autokol_askMaximizer();			// and changes what the maximizer would pick
	float[string] w = autokol_weights;
	float[item] gain;
	boolean[item] fromStore;
	foreach it in autokol_recipes
	{
		if(!gearCandidate(it) || !autokol_worthGetting(it)) continue;
		float g = slotGain(it, w);
		if(g > 0) gain[it] = g;
	}
	foreach it in autokol_stores
	{
		if(gain contains it || !gearCandidate(it) || !autokol_worthGetting(it)) continue;
		float g = slotGain(it, w);
		if(g > 0) { gain[it] = g; fromStore[it] = true; }
	}
	// gear a non-combat gives, such as the Black Forest blacksmith's or Whitey's Grove's, or a monster drops in a zone we
	// can farm (user, 2026-11-29: "recipe parts ARE pieces of gear"): planned like a part, by where a turn likeliest gives it
	boolean[item] fromNc;
	boolean[item] farmable;
	foreach it in autokol_ncRewards farmable[it] = true;
	if(!autokol_dropTableBuilt) autokol_buildDropTable(1.0 + numeric_modifier("Item Drop") / 100.0);
	foreach it in autokol_dropZoneOf
	{
		if(to_slot(it) != $slot[none]) farmable[it] = true;
	}
	foreach it in farmable
	{
		if(gain contains it || !gearCandidate(it)) continue;
		float g = slotGain(it, w);
		if(g > 0) { gain[it] = g; fromNc[it] = true; }
	}
	item[int] order;
	foreach it in gain order[count(order)] = it;
	// Crafts first, and gear a non-combat gives, best gain first; store gear after them all (user, 2026-11-19: craft over
	// buy, since the parts can be farmed, which early on is far better value for Meat than buying).
	sort order by (fromStore[value] ? 1000000.0 : 0.0) - gain[value];
	if(!act)
	{
		print("autokol: " + count(order) + " upgrades over the best we own.", "blue");
	}

	float itemBonus = 1.0 + numeric_modifier("Item Drop") / 100.0;
	location ref = autokol_fallbackZone();		// where the fallback would go if not farming (Meat or experience)
	float refMeat = ref == $location[none] ? 0.0 : autokol_zoneMeatPerTurn(ref);
	float refExp = ref == $location[none] ? 0.0 : autokol_zoneExpScore(ref);
	float bias = autokol_farmBias();
	int logged = 0;
	boolean farmSet = autokol_farmTaken;		// a dwelling's part has the farm target (planDwelling)
	// A hole (user, 2026-11-29: "farming for gear we cant buy depends on realising that farming is the only way out of a
	// hole"): a need is in force (a quest check refused us, or a provider was left short) and this listing pass runs only
	// when nothing could be made or bought. Then the drop or non-combat gear that gives most of what the needs ask a turn,
	// at our item drop now, is farmed ahead of the quests (auto_farmFirst, as a dwelling's part).
	string holes = "";
	foreach key, v in autokol_lifeMap("autokol_zoneNeedTerms", "autokol_zoneNeeds", ":", false)
	{
		holes += (holes == "" ? "" : ",") + v.substring(v.index_of("@") + 1).replace_string(";", ",");
	}
	if(!act && !farmSet && holes != "")
	{
		float[string] hw = statementWeights(holes);
		item pick = $item[none];
		float pickRate = 0;
		location pickZone = $location[none];
		string pickNc = "";
		foreach it in fromNc
		{
			location z = bestDropZone(it, itemBonus);
			float r = z == $location[none] ? 0 : slotGain(it, hw) * autokol_lastDropChance;
			if(r > pickRate) { pick = it; pickRate = r; pickZone = z; pickNc = autokol_lastNcPick; }
		}
		statementWeights(autokol_baselineStatement() + autokol_kitTerms());		// the check's caps back
		if(pick != $item[none])
		{
			set_property("auto_farmZone", pickZone);
			set_property("auto_farmItem", pick);
			set_property("auto_ncPick", pickNc);
			set_property("auto_farmFirst", true);
			farmSet = true;
			print("autokol: nothing to buy or make for what the quests are stuck on (" + holes + "), so farming " + pick
				+ " in " + pickZone + " ahead of the quests.", "blue");
		}
	}
	boolean[item] watch;		// parts the listed upgrades are short of: a drop of one reruns the check at once
	boolean[slot] craftSlot;	// slots with a craft (or non-combat gear) on the way: no store gear is bought for them
	foreach i, it in order
	{
		string verdict;
		string label = it + " (" + to_slot(it) + ", +" + gain[it] + ")";
		int budget = autokol_budgetFor(gain[it]);
		if(fromStore[it])
		{
			int price = npc_price(it);
			if(price <= 0 && !(autokol_opener contains it)) continue;		// no quest opens its store for us
			if(price > my_meat() + 1000)		// aspirational: not listed, but it sets the value bar
			{
				autokol_noteWaiting(gain[it], price);
				continue;
			}
			if(price <= 0)
			{
				verdict = "sold in " + autokol_stores[it] + ", which isn't open yet: a reason to do " + autokol_opener[it];
			}
			else if(craftSlot contains to_slot(it))
			{
				verdict = price + " Meat from " + autokol_stores[it] + " - not bought: a crafted upgrade for this slot comes first";
			}
			else if(act && price <= budget && !autokol_skillFirst(gain[it], price) && !autokol_valueHeld(gain[it], price))
			{
				print("autokol: buying " + label + " for " + price + " Meat from " + autokol_stores[it] + " (budget " + budget + ").", "blue");
				buy(1, it);
				if(available_amount(it) > 0) return true;
				verdict = "couldn't buy it";
			}
			else
			{
				if(price > budget) autokol_noteWaiting(gain[it], price);		// waiting for Meat
				verdict = price + " Meat from " + autokol_stores[it] + (autokol_skillFirst(gain[it], price) ? " - waiting: " + autokol_skillPick
					+ " from the guild is more per Meat" : autokol_valueHeld(gain[it], price) ? " - waiting: an upgrade worth more per Meat comes first"
					: " - waiting for it to fit the budget (" + budget + ")");
			}
		}
		else if(fromNc[it])
		{
			location z = bestDropZone(it, itemBonus);
			if(z == $location[none]) continue;		// no zone we can reach gives it
			verdict = (autokol_lastNcPick == "" ? "drops" : "a non-combat gives it") + " in " + z + ", about 1 turn in "
				+ round(1 / max(autokol_lastDropChance, 0.0001));
			if(!act && !farmSet)
			{
				set_property("auto_farmZone", z);
				set_property("auto_farmItem", it);
				set_property("auto_ncPick", autokol_lastNcPick);
				farmSet = true;
				verdict += " (farming it now)";
				print("autokol: farming " + label + " in " + z + (autokol_lastNcPick == "" ? "" : " (non-combat steps " + autokol_lastNcPick + ")") + ".", "blue");
			}
		}
		else
		{
			autokol_plan plan = planCraft(it);
			if(!plan.ok)
			{
				verdict = "a part we keep or only the mall has";
			}
			else if(count(plan.farm) == 0)
			{
				if(plan.meat > my_meat() + 1000)		// aspirational: over 1,000 Meat beyond what we have; sets the value bar
				{
					autokol_noteWaiting(gain[it], plan.meat);
					continue;
				}
				int pulls = pullsNeeded(plan);
				string fromHagnks = count(plan.pull) == 0 ? "" : " and parts from Hagnk's" + (pulls > 0 ? " (" + pulls + " pulls)" : "");
				// Its pulls and crafting turns are costs too (user, 2026-11-30: "each pull incurs a virtual 1000 meat cost,
				// the 2nd pull to make one item should therefore count as expensive. was there a turn cost crafting too ?
				// that counts as a cost - even if all the components are free"; then "allocate costs as discussed"): each
				// pull at a direct pull's bar (autokol_pullMinScore, auto_pullValue over a point's Meat), each crafting
				// adventure at a turn's value over a point's Meat. In the value-per-Meat tests they count as Meat. On
				// 2026-11-30 grimwiz made a Bonerdagon necklace from 2 pulls priced at nothing.
				int turns = max(0, plan.turns - free_crafts());
				float turnMeat = turns * autokol_turnValue(my_meat());
				float bar = pulls * autokol_pullMinScore() + (turns == 0 ? 0 : autokol_pointMeat() <= 0 ? 999999.0 : turnMeat / autokol_pointMeat());
				int cost = plan.meat + pulls * autokol_pullValue() + turnMeat.to_int();
				if(turns > 0) fromHagnks += " and " + turns + " crafting turn" + (turns == 1 ? "" : "s");
				if(pulls > 0 && pulls > pulls_remaining())		// pulls_remaining() is -1 when unlimited
				{
					verdict = "makeable for " + plan.meat + " Meat" + fromHagnks + " - " + pulls_remaining() + " pulls left today";
				}
				else if(bar > 0 && gain[it] * autokol_lifeShare(it, w) < bar)		// its gain for as long as it lasts
				{
					verdict = "makeable for " + plan.meat + " Meat" + fromHagnks + " - those need +" + to_string(bar, "%.1f") + " for as long as it lasts ("
						+ to_string(100 * autokol_lifeShare(it, w), "%.0f") + "% of the run) to be worth it";
				}
				else if(act && plan.meat <= my_meat() && !autokol_skillFirst(gain[it], cost) && !autokol_valueHeld(gain[it], cost))
				{
					print("autokol: making " + label + " for about " + plan.meat + " Meat of parts" + fromHagnks + ".", "blue");
					if(makeCraft(it, plan)) return true;
					verdict = "couldn't make it";
				}
				else
				{
					if(plan.meat > my_meat()) autokol_noteWaiting(gain[it], plan.meat);		// waiting for Meat
					verdict = "makeable for " + plan.meat + " Meat" + fromHagnks
						+ (plan.meat <= my_meat() && autokol_valueHeld(gain[it], cost) ? " - waiting: an upgrade worth more per Meat comes first" : "");
				}
			}
			else
			{
				// Parts some reachable zone drops are farmed, unless farming would cost more than autokol_farmBias()
				// times buying (the turns the drop takes, times the Meat and experience a turn the farm zone gives up
				// against where we'd otherwise go). The rest come from the mall once they fit the budget (a share of
				// Meat on hand by the upgrade's worth, autokol_budgetFor) and nothing is left to farm.
				string farms = "";
				location zone = $location[none];
				item part = $item[none];
				int[item] mallParts;
				int mallMeat = 0;
				// In Ronin the mall still sells, but what it sells goes to Hagnk's, paid with the Meat there, and each item
				// costs one of the day's pulls to take out (user, 2026-11-19), so the fork's pullXWhenHaveY buys and pulls.
				// Hardcore has no pulls, so no mall.
				boolean viaPulls = inRonin();
				boolean mallOk = !in_hardcore() || can_interact();
				int mallUnits = 0;
				string partPick = "";		// the non-combat steps for the part farmed, if a non-combat gives it
				foreach p, n in plan.farm
				{
					location z = bestDropZone(p, itemBonus);
					string ncPick = autokol_lastNcPick;
					if(z != $location[none] && is_tradeable(p))
					{
						int price = mall_price(p);
						if(autokol_buyBeatsFarm(p, n, z, autokol_lastDropChance, price, budget, ref, bias))
						{
							farms += (farms == "" ? "" : ", ") + p + " (buying: " + round(autokol_lastFarmTurns) + " turns in " + z
								+ " would cost ~" + round(autokol_lastFarmCost) + ", over " + bias + "x its mall price " + price + ")";
							mallParts[p] = n;
							mallMeat += price * n;
							mallUnits += n;
							continue;
						}
					}
					if(z == $location[none])
					{
						int price = is_tradeable(p) ? mall_price(p) : 0;
						if(price <= 0) mallOk = false;
						mallParts[p] = n;
						mallMeat += price * n;
						mallUnits += n;
						farms += (farms == "" ? "" : ", ") + p + (price > 0 ? " (mall " + price + ")" : " (nothing we reach drops it)");
						continue;
					}
					farms += (farms == "" ? "" : ", ") + p + " in " + z + (ncPick == "" ? "" : " (a non-combat)");
					if(part == $item[none]) { zone = z; part = p; partPick = ncPick; }
				}
				if(plan.meat + mallMeat > my_meat() + 1000)		// aspirational: sets the value bar
				{
					if(part == $item[none] && mallOk) autokol_noteWaiting(gain[it], plan.meat + mallMeat);
					continue;
				}
				foreach p in plan.farm watch[p] = true;
				verdict = "farm " + farms + (plan.meat > 0 ? ", plus " + plan.meat + " Meat" : "");
				if(viaPulls && mallUnits > 0 && part == $item[none])
				{
					int pulls = mallUnits + pullsNeeded(plan);
					item several = $item[none];		// Hagnk's gives one of each item a day in Ronin
					foreach p, n in mallParts
					{
						if(n > 1 || pulledToday(p)) several = p;
					}
					if(several != $item[none])
					{
						mallOk = false;
						verdict += " - it needs " + mallParts[several] + " " + several + " through Hagnk's, which gives one of each item a day in Ronin";
					}
					else if(pulls > pulls_remaining())
					{
						mallOk = false;
						verdict += " - the mall and Hagnk's parts need " + pulls + " pulls and " + pulls_remaining() + " are left today";
					}
					else if(mallMeat > my_storage_meat())
					{
						mallOk = false;
						verdict += " - the mall parts cost " + mallMeat + " Meat and Hagnk's has " + my_storage_meat();
					}
				}
				if(part == $item[none] && mallOk && act && plan.meat + mallMeat <= budget
					&& !autokol_skillFirst(gain[it], plan.meat + mallMeat) && !autokol_valueHeld(gain[it], plan.meat + mallMeat))
				{
					print("autokol: buying " + count(mallParts) + " part(s) from the mall for " + mallMeat + " Meat (budget " + budget + ")"
						+ (viaPulls ? ", pulling them from Hagnk's (" + mallUnits + " of " + pulls_remaining() + " pulls left)" : "")
						+ " to make " + label + ".", "blue");
					boolean got = true;
					foreach p, n in mallParts
					{
						int before = item_amount(p);
						if(viaPulls)
						{
							pullXWhenHaveY(p, n, before);
						}
						else
						{
							buy(n, p, max(mall_price(p) * 6 / 5, mall_price(p) + 10));
						}
						if(item_amount(p) < before + n) got = false;
					}
					if(got && makeCraft(it, plan)) return true;
					verdict = "couldn't buy or make it";
				}
				else if(part == $item[none] && mallOk)
				{
					if(plan.meat + mallMeat > budget) autokol_noteWaiting(gain[it], plan.meat + mallMeat);		// waiting for Meat
					verdict += autokol_skillFirst(gain[it], plan.meat + mallMeat) ? " - waiting: " + autokol_skillPick + " from the guild is more per Meat"
						: plan.meat + mallMeat <= budget && autokol_valueHeld(gain[it], plan.meat + mallMeat) ? " - waiting: an upgrade worth more per Meat comes first"
						: " - waiting for " + (plan.meat + mallMeat) + " Meat to fit the budget (" + budget + ")";
				}
				if(!act && !farmSet && zone != $location[none])
				{
					// the best-scoring upgrade with a part to farm: gear is replaced long before a run ends, so its use is
					// its score, not the turns left (user, 2026-11-19)
					set_property("auto_farmZone", zone);
					set_property("auto_farmItem", part);
					set_property("auto_ncPick", partPick);
					farmSet = true;
					verdict += " (farming it now)";
					print("autokol: farming " + part + " in " + zone + (partPick == "" ? "" : " (non-combat steps " + partPick + ")") + " to make " + label + ".", "blue");
				}
			}
		}
		if(!fromStore[it] && !verdict.starts_with("a part we keep") && !verdict.contains_text("nothing we reach drops"))
		{
			craftSlot[to_slot(it)] = true;
		}
		if(!act && logged < 12 && !verdict.contains_text("nothing we reach drops"))	// the unreachable ones are noise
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
//   - bought whole (mall or NPC) within the budget (a quarter of Meat on hand)
//   - made from parts held, sold by an NPC, or (out of Ronin) bought from the mall, within the budget
//   - every step down (user, 2026-11-26: "planners need to be iterative"): a part that's made is planned from its own
//     parts, as the gear planner does (planCraft), so the Sandcastle is 100 handfuls of sand, not 20 bricks nothing drops
//   - farmed: its missing parts come from zones we can reach (at the farm planner's drop chances) and its bought parts
//     are within 1,000 Meat of what we have, as the gear planner. Parts from the same zone come in the same turns, so the
//     zone counts its longest wait (the Barskin Tent's bar skin and wooden stakes both come from the Spooky Forest).
//     It takes the farm target ahead of gear, and auto_farmFirst puts the farm ahead of the quests: resting in a house we
//     know is too small is half the HP a turn (user, 2026-11-21).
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
	float itemBonus = 1.0 + numeric_modifier("Item Drop") / 100.0;
	int budget = my_meat() / 4;
	boolean mall = can_interact();

	item held = $item[none];
	item now = $item[none];				// the best we can buy or make now
	boolean nowBuy = false;
	int nowMeat = 0;
	autokol_plan nowPlan;				// and how it's made (nowBuy false)
	int[item] nowMall;					// its parts only the mall has
	item farm = $item[none];			// the one whose parts take the fewest turns
	float farmTurns = 0;
	location farmZone = $location[none];
	item farmPart = $item[none];
	string farmPick = "";
	string farmParts = "";
	autokol_plan farmPlan;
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
		// bought whole
		int price = npc_price(d);
		if(mall && is_tradeable(d) && mall_price(d) > 0 && (price <= 0 || mall_price(d) < price)) price = mall_price(d);
		if(price > 0 && price <= budget && (now == $item[none] || hp > dwellingRestHp(now)))
		{
			now = d; nowBuy = true; nowMeat = price;
		}
		// made, from its parts' parts as far down as they go (planCraft: held, Hagnk's, NPCs, then what drops or the mall)
		if(count(autokol_partsOf(d)) == 0) continue;
		autokol_plan plan = planCraft(d);
		if(!plan.ok) continue;		// it takes a quest item, a bone pet part or something worn
		int pulls = 0;
		if(inRonin()) foreach p, q in plan.pull pulls += q;
		if(pulls > max(0, pulls_remaining())) continue;		// today's pulls can't fetch its Hagnk's parts (as the gear planner)
		int meat = plan.meat;
		int[item] mallParts;
		float[location] zoneTurns;
		location zone = $location[none];
		item part = $item[none];
		string pick = "";
		string farms = "";
		boolean ok = true;
		foreach p, missing in plan.farm
		{
			location z = bestDropZone(p, itemBonus);
			if(z != $location[none])
			{
				zoneTurns[z] = max(zoneTurns[z], missing / max(autokol_lastDropChance, 0.0001));
				farms += (farms == "" ? "" : ", ") + p + " in " + z;
				// a non-combat's part first: its pick is only taken while it's the farm item, and the drops come anyway
				if(part == $item[none] || (pick == "" && autokol_lastNcPick != "")) { zone = z; part = p; pick = autokol_lastNcPick; }
				continue;
			}
			if(mall && is_tradeable(p) && mall_price(p) > 0) { meat += mall_price(p) * missing; mallParts[p] = missing; continue; }
			ok = false;		// nothing sells it and nothing we reach gives it
			break;
		}
		if(!ok) continue;
		if(part == $item[none])
		{
			if(meat <= budget && (now == $item[none] || hp > dwellingRestHp(now) || (hp == dwellingRestHp(now) && meat < nowMeat)))
			{
				now = d; nowBuy = false; nowMeat = meat; nowPlan = plan; nowMall = mallParts;
			}
			continue;
		}
		if(meat > my_meat() + 1000) continue;		// aspirational, as the gear planner
		float turns = 0;
		foreach z, t in zoneTurns turns += t;
		if(farm == $item[none] || hp > dwellingRestHp(farm) || (hp == dwellingRestHp(farm) && turns < farmTurns))
		{
			farm = d; farmTurns = turns; farmZone = zone; farmPart = part; farmPick = pick; farmPlan = plan;
			farmParts = farms + (meat > 0 ? ", plus " + meat + " Meat of parts" : "");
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
		if(!autokol_fromHagnks(held))
		{
			print("autokol: no pull left today for the " + held + "; it goes up once one is.", "blue");
			return;
		}
		putUpDwelling(held);
		return;
	}
	if(now != $item[none])
	{
		print("autokol: " + why + ", so " + (nowBuy ? "buying" : "making") + " a " + now + " (" + round(dwellingRestHp(now))
			+ " HP a rest) for " + nowMeat + " Meat.", "blue");
		if(nowBuy)
		{
			buy(1, now, max(nowMeat * 6 / 5, nowMeat + 10));
		}
		else
		{
			// its whole plan, every step down: mall parts first, then makeCraft takes Hagnk's parts (a pull each in Ronin),
			// buys the NPC ones and makes it, and KoLmafia's create makes the parts in between (bricks of sand from sand)
			foreach p, q in nowMall
			{
				buy(q, p, max(mall_price(p) * 6 / 5, mall_price(p) + 10));
			}
			makeCraft(now, nowPlan);
		}
		if(item_amount(now) > 0) putUpDwelling(now);
		else print("autokol: couldn't get the " + now + ".", "red");
		return;
	}
	if(farm != $item[none])
	{
		set_property("auto_farmZone", farmZone);
		set_property("auto_farmItem", farmPart);
		set_property("auto_ncPick", farmPick);
		set_property("auto_farmFirst", true);		// the fork farms it ahead of the quests (auto_farmFirstAdventure)
		autokol_farmTaken = true;
		foreach p in farmPlan.farm
		{
			autokol_dwellingWatch += (autokol_dwellingWatch == "" ? "" : ",") + p.to_int();
		}
		print("autokol: " + why + ", so farming for a " + farm + " (" + round(dwellingRestHp(farm)) + " HP a rest): "
			+ farmParts + ", about " + round(farmTurns) + " turns. " + farmPart + " in " + farmZone + " first"
			+ (farmPick == "" ? "" : " (non-combat steps " + farmPick + ")") + ".", "blue");
		return;
	}
	print("autokol: " + why + ", but no better dwelling is in reach yet.", "blue");
}

// A set of items autoscend's quests need (a war outfit, the Wossname's flaregun), priced at what the missing ones cost to
// buy: bought once the Meat on hand past autoscend's reserve covers them, and until then farmed for in the best zone that
// drops one, which brings Meat and stats as well as maybe the pieces themselves (user, 2026-11-26: "autokol needs to
// price up the items based upon the purchase cost for the set - farm until the bits that are missing can be bought").
// autoscend's own L12_getOutfit buys or pulls a war outfit at once outside hardcore: autogrim paid 1,949 Meat for two
// pieces of the Frat Warrior Fatigues and was left with 911, then couldn't afford its restores.
// items: names separated by "|" (callers in autokol_tasks.ash reach this with `call`). True when it bought or spent a
// turn; false when the set is held (or nothing sells or drops a missing piece, or the pulls it needs are used up today,
// logged).
boolean autokol_getSet(string items, string what)
{
	int cost = 0;
	int[item] missing;
	boolean sold = true;
	int pullsNeeded = 0;	// in Ronin a piece from Hagnk's, or bought in the mall (it lands in Hagnk's), is a pull
	foreach i, name in split_string(items, "\\|")
	{
		item it = name.to_item();
		if(it == $item[none] || item_amount(it) + equipped_amount(it) > 0) continue;
		if(closet_amount(it) > 0 && take_closet(1, it)) continue;
		if(autokol_fromHagnks(it)) continue;
		int price = 0;
		if(storage_amount(it) == 0 || in_hardcore())		// in Hagnk's, it costs a pull, not Meat
		{
			price = npc_price(it) > 0 ? npc_price(it) : (is_tradeable(it) ? mall_price(it) : 0);
			if(price <= 0 || (in_hardcore() && npc_price(it) <= 0)) sold = false;
		}
		if(inRonin() && npc_price(it) <= 0) pullsNeeded += 1;
		missing[it] = price;
		cost += price;
	}
	if(count(missing) == 0) return false;
	string names = "";
	foreach it in missing names += (names == "" ? "" : ", ") + it;
	boolean pullsShort = pullsNeeded > pulls_remaining();
	if(sold && !pullsShort && cost <= my_meat() - meatReserve())
	{
		print("autokol: buying the rest of the " + what + " (" + names + ") for " + cost + " Meat.", "blue");
		foreach it, price in missing
		{
			if(npc_price(it) > 0) buy(1, it);
			else if(inRonin()) pullXWhenHaveY(it, 1, 0);		// bought into Hagnk's and pulled
			else buy(1, it, max(price * 6 / 5, price + 10));
		}
		return true;
	}
	float itemBonus = 1.0 + numeric_modifier("Item Drop") / 100.0;
	location zone = $location[none];
	item part = $item[none];
	float chance = 0;
	string pick = "";
	foreach it in missing
	{
		location z = bestDropZone(it, itemBonus);
		if(z != $location[none] && autokol_lastDropChance > chance)
		{
			zone = z; part = it; chance = autokol_lastDropChance; pick = autokol_lastNcPick;
		}
	}
	// Out of pulls (user, 2026-11-27: "fatal bug. cant buy if no pulls left"): Meat can't get the missing pieces today, so
	// no Meat farm for them. Only a zone that drops a piece is worth a turn, or the caller's own way of farming the set
	// (autokol_warOutfitTask: autokol_farmWarOutfit). On
	// 2026-11-27 grimwiz farmed Meat for 40 turns for the distressed denim pants and bejeweled pledge pin, both in
	// Hagnk's, after autoscend spent the day's last pull on the beer helmet.
	if(zone == $location[none] && pullsShort)
	{
		if(get_property("_autokol_setWaitsForPulls") != what)
		{
			print("autokol: the rest of the " + what + " (" + names + ") needs " + pullsNeeded + " pulls and we have "
				+ pulls_remaining() + ", and nothing we can reach drops it, so it can't be had today by buying or pulling.",
				"blue");
			set_property("_autokol_setWaitsForPulls", what);
		}
		return false;
	}
	if(zone == $location[none] && !sold)
	{
		print("autokol: nothing we can reach drops the rest of the " + what + " (" + names + ") and nothing sells it.", "red");
		return false;
	}
	if(zone == $location[none]) zone = autokol_meatZone() != $location[none] ? autokol_meatZone() : autokol_fallbackZone();
	if(part != $item[none])
	{
		set_property("auto_farmZone", zone);
		set_property("auto_farmItem", part);
		set_property("auto_ncPick", pick);
	}
	print("autokol: the rest of the " + what + " (" + names + ") costs " + cost + " Meat and we have " + my_meat() + ", so "
		+ (part != $item[none] ? "farming " + part + " in " + zone + " (about 1 turn in " + round(1 / max(chance, 0.0001)) + ")"
		: "farming Meat in " + zone) + " until the rest can be bought.", "blue");
	return autokol_fallbackAdventure(zone);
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
// we craft something we want"): planned down its recipes (planCraft: held, Hagnk's, NPCs, then what drops or the mall),
// each missing part farmed in its best zone or bought by the pass's rule (autokol_buyBeatsFarm, weighed again each turn
// as parts arrive), and made once what's left to buy fits the Meat past autoscend's reserve. True when it made the item
// or spent a turn on it. On 2026-12-02 autogrim (out of Ronin) couldn't afford a wet stew at 5,999 with 480 Meat, so
// autoscend went on without the wet stunt nut stew and aborted in the Palindome; a bird rib (2,495) and lion oil
// (2,400) make it.
boolean autokol_getCrafted(item it, string what)
{
	if(available_amount(it) > 0) return false;
	autokol_plan plan = planCraft(it);
	if(!plan.ok)
	{
		print("autokol: the " + what + " takes a part we keep or can't get, so autoscend is left to it.", "red");
		return false;
	}
	int budget = my_meat() - meatReserve();
	float itemBonus = 1.0 + numeric_modifier("Item Drop") / 100.0;
	location ref = autokol_fallbackZone();
	float bias = autokol_farmBias();
	int[item] mallParts;
	int mallMeat = 0;
	location zone = $location[none];
	item part = $item[none];
	float chance = 0;
	string pick = "";
	string farms = "";
	foreach p, n in plan.farm
	{
		location z = bestDropZone(p, itemBonus);
		float c = autokol_lastDropChance;
		string nc = autokol_lastNcPick;
		int price = (can_interact() || !in_hardcore()) && is_tradeable(p) ? mall_price(p) : 0;
		if(z == $location[none] || autokol_buyBeatsFarm(p, n, z, c, price, budget - mallMeat - plan.meat, ref, bias))
		{
			if(price <= 0)
			{
				print("autokol: nothing we can reach drops " + p + " for the " + what + " and nothing sells it.", "red");
				return false;
			}
			mallParts[p] = n;
			mallMeat += price * n;
			continue;
		}
		farms += (farms == "" ? "" : ", ") + p + " in " + z;
		if(c > chance) { zone = z; part = p; chance = c; pick = nc; }
	}
	string buys = "";
	foreach p, n in mallParts buys += (buys == "" ? "" : ", ") + n + " " + p;
	if(part == $item[none])
	{
		if(plan.meat + mallMeat <= budget)
		{
			print("autokol: making the " + what + (buys == "" ? "" : ", buying " + buys) + " for " + (plan.meat + mallMeat) + " Meat.", "blue");
			foreach p, n in mallParts buy(n, p, max(mall_price(p) * 6 / 5, mall_price(p) + 10));
			if(makeCraft(it, plan)) return true;
			print("autokol: couldn't make the " + what + ".", "red");
			return false;
		}
		zone = autokol_meatZone() != $location[none] ? autokol_meatZone() : autokol_fallbackZone();
		print("autokol: the " + what + " needs " + buys + " for " + (plan.meat + mallMeat) + " Meat and we can spend " + budget
			+ ", so farming Meat in " + zone + " until it can be bought.", "blue");
		return autokol_fallbackAdventure(zone);
	}
	set_property("auto_farmZone", zone);
	set_property("auto_farmItem", part);
	set_property("auto_ncPick", pick);
	print("autokol: the " + what + ": farming " + farms + (buys == "" ? "" : "; then buying " + buys) + ". " + part + " in "
		+ zone + " now (about 1 turn in " + round(1 / max(chance, 0.0001)) + ").", "blue");
	return autokol_fallbackAdventure(zone);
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
		float rate = bestGain / best.traincost;
		autokol_budget = my_meat();
		int budget = autokol_budgetFor(bestGain);
		if(rate < max(autokol_waitingRate, autokol_bestRate) * 0.999)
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
	loadNcRewards();
	loadStores();
	planDwelling();
	autokol_weights = statementWeights(autokol_baselineStatement() + autokol_kitTerms());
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
	matcher form = create_matcher("(?s)<form([^>]*)>(.*?)</form>", page);
	while(form.find())
	{
		if(!form.group(2).to_lower_case().contains_text("whisker")) continue;
		matcher act = create_matcher("action=\"?([^\" >]+)", form.group(1));
		string url = act.find() ? act.group(1) : "place.php";
		matcher field = create_matcher("<input[^>]*name=\"?([^\" >]+)\"?[^>]*value=\"?([^\" >]*)\"?", form.group(2));
		boolean hasQuantity = false;
		while(field.find())
		{
			string value = field.group(2);
			if($strings[quantity, howmany, qty, amount] contains field.group(1).to_lower_case())
			{
				value = whiskers;
				hasQuantity = true;
			}
			url += (url.contains_text("?") ? "&" : "?") + field.group(1) + "=" + value;
		}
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
//   - The gain has to pay for the pull, as the fork had it (auto_pullMinScore): a pull's worth (auto_pullValue, 1,000
//     Meat) over a point's Meat for the fights left in the run, and at least auto_pullMinScorePerLevel (2) a level.
//   - auto_levelUpPullReserve (5) pulls are kept for planned pulls; auto_levelUpPulls = false turns it off. The fork's
//     settings keep their names, so tuned values carry over.
float autokol_pointMeat()
{
	int runTurns = get_property("auto_expectedRunTurns") == "" ? 900 : get_property("auto_expectedRunTurns").to_int();
	float baseMeat = get_property("auto_baseMeatPerFight") == "" ? 35.0 : get_property("auto_baseMeatPerFight").to_float();
	return max(0, runTurns - my_turncount()) * 0.93 * baseMeat / 100.0;
}

// An upgrade's lifespan (user, 2026-11-30: "autokol's upgrades measure how something is better than what is worn, the
// weakness is the gap to the next item in hagnk that will replace it, e.g. when stats rise"): the turns until a better
// piece for its slot that we hold or have in Hagnk's, kept off now by its base-stat requirement (autokol_equip_reqs.txt,
// equip_reqs.py), becomes wearable at this run's average gain of that stat a turn; else the rest of the run. Its gain
// counts for that share of the run, against the bars that price a pull or a crafting turn over the whole run
// (autokol_pointMeat). On 2026-11-30 grimwiz wore a Bonerdagon necklace, 2 pulls, on 13% of the day's turns.
stat[item] autokol_reqStat;
int[item] autokol_reqValue;
boolean autokol_reqsLoaded = false;

float autokol_lifeShare(item it, float[string] w)
{
	int runTurns = get_property("auto_expectedRunTurns") == "" ? 900 : get_property("auto_expectedRunTurns").to_int();
	int runLeft = runTurns - my_turncount();
	if(runLeft <= 0) return 1.0;
	if(!autokol_reqsLoaded)
	{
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
	slot sl = to_slot(it);
	float score = gearScore(it, w);
	int life = runLeft;
	boolean[item] pool;
	foreach r in get_inventory() pool[r] = true;
	foreach r in get_storage() pool[r] = true;
	foreach r in pool
	{
		if(r == it || to_slot(r) != sl || !(autokol_reqValue contains r) || can_equip(r)) continue;
		stat st = autokol_reqStat[r];
		int short = autokol_reqValue[r] - my_basestat(st);
		float rate = my_basestat(st) / max(1.0, my_turncount().to_float());
		if(short <= 0 || rate <= 0 || gearScore(r, w) <= score) continue;
		life = min(life, ceil(short / rate));
	}
	return life / to_float(runLeft);
}

float autokol_pullValue()
{
	return get_property("auto_pullValue") == "" ? 1000.0 : get_property("auto_pullValue").to_float();
}

float autokol_pullMinScore()
{
	if(get_property("auto_levelUpPullMinScore") != "")
	{
		return get_property("auto_levelUpPullMinScore").to_float();
	}
	float pullValue = autokol_pullValue();
	float perLevel = get_property("auto_pullMinScorePerLevel") == "" ? 2.0 : get_property("auto_pullMinScorePerLevel").to_float();
	float pointMeat = autokol_pointMeat();
	return pointMeat <= 0 ? 999999.0 : max(pullValue / pointMeat, perLevel * my_level());
}

// Whether the current familiar can wear an item.
boolean autokol_familiarWears(item it)
{
	return my_familiar() != $familiar[none] && to_slot(it) == $slot[familiar]
		&& (boolean_modifier(it, "Generic") || familiar_equipment(my_familiar()) == it) && auto_is_valid(it);
}

void autokol_gearPull()
{
	if(!inRonin() || get_property("auto_levelUpPulls") == "false")
	{
		return;
	}
	int reserve = get_property("auto_levelUpPullReserve") == "" ? 5 : get_property("auto_levelUpPullReserve").to_int();
	if(pulls_remaining() <= reserve)
	{
		return;
	}
	string stmt = autokol_wearStatement() + autokol_kitTerms();
	float bonus = get_property("autokol_emptySlotBonus") == "" ? 2.0 : get_property("autokol_emptySlotBonus").to_float();
	float minScore = autokol_pullMinScore();
	float[string] lw = statementWeights(stmt);		// for each pull's lifespan (autokol_lifeShare)
	string best = "";			// what to pull, as the command to run
	string bestWhat = "";
	float bestGain = minScore;
	string runnerUp = "";
	float runnerUpGain = -999999.0;
	maximize(stmt, false);		// the best owned gear on first: the suggestions are gains over what's worn
	string mallSetting = get_property("autoSatisfyWithMall");
	set_property("autoSatisfyWithMall", "false");
	try
	{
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
			boolean empty = equipped_item(sl) == $item[none];
			float share = autokol_lifeShare(entry.item, lw);
			float gain = entry.score * (empty ? bonus : 1.0) * share;
			string what = entry.item + " (" + sl + ", +" + to_string(entry.score, "%.1f") + (empty ? ", an empty slot" : "")
				+ (share < 1 ? ", lasting " + to_string(100 * share, "%.0f") + "% of the run" : "") + ")";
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
		float[string] w = statementWeights(stmt);
		item worn = equipped_item($slot[familiar]);
		float wornScore = gearScore(worn, w);
		foreach it, n in get_storage()
		{
			if(!autokol_familiarWears(it) || available_amount(it) > 0 || pulledToday(it) || !canPull(it)) continue;
			float raw = gearScore(it, w) - wornScore;
			float gain = raw * (worn == $item[none] && raw > 0 ? bonus : 1.0) * (raw > 0 ? autokol_lifeShare(it, w) : 1.0);
			string what = it + " (familiar, +" + to_string(raw, "%.1f") + (worn == $item[none] ? ", an empty slot" : "") + ")";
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
		if(runnerUp != "")
		{
			print("autokol: nothing in Hagnk's that autoscend would wear gains enough for a pull (best is " + runnerUp
				+ ", a pull needs +" + to_string(minScore, "%.1f") + ").", "blue");
		}
		return;
	}
	print("autokol: pulling from Hagnk's what autoscend would wear: " + bestWhat + ", a pull needs +"
		+ to_string(minScore, "%.1f") + ". " + (pulls_remaining() - 1) + " pulls left today.", "blue");
	cli_execute(best);
}

void autokol_upgrade()
{
	openContainers();
	hatchNewFamiliars();
	buyPermanent();
	autokol_stashPoisonousGear();		// before anything is scored, so the maximizer and the bars never see it
	craftAndPlanUpgrades();
	autokol_gearPull();		// after the upgrade check, so gear made or bought this check raises the bar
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
// Turtle Tamer, Pastamancer and Accordion Thief). The main stat is the next run's class (autokol_ascendClass) when set.
float autokol_statTurns(item it, int level)
{
	class next = get_property("autokol_ascendClass").to_class();
	stat main = next != $class[none] ? next.primestat : my_primestat();
	string gain = main == $stat[Muscle] ? it.muscle : main == $stat[Mysticality] ? it.mysticality : it.moxie;
	string[int] r = split_string(gain, "-");
	float subs = count(r) == 2 ? (r[0].to_float() + r[1].to_float()) / 2.0 : gain.to_float();
	return max(0.0, subs) / (level <= 8 ? 17.5 : level <= 11 ? 23.2 : 31.1);
}

// The turns a consumable gives a speed run at a level: its adventures (autoscend's expectedAdventuresFrom) and its stats.
float autokol_speedTurns(item it, int level)
{
	return expectedAdventuresFrom(it) + autokol_statTurns(it, level);
}

// The food, drink and spleen items a speed run will want, chosen the way autoscend's diet chooses (user, 2026-12-02:
// "pretend that you're a level with 5k to spend, not use logs that are for a different situation", then "priced at
// 500/turn recovered rather than a fixed 5000"): at each level, the items it could have then (auto_is_valid, the level
// requirement, under level 13 as its canChew, under its consumable price limit and 500 Meat a turn they give), valued
// by its expectedAdventuresFrom plus their stats as turns (autokol_speedTurns) and picked by its knapsack for that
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
				value[n] = turns;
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
	int keep = get_property("auto_pullForMeatKeep") == "" ? 3 : get_property("auto_pullForMeatKeep").to_int();
	int minSell = get_property("auto_pullForMeatMin") == "" ? 4000 : get_property("auto_pullForMeatMin").to_int();
	int meatPulls = 0;
	foreach it, n in get_storage()
	{
		if(autosell_price(it) >= minSell && !it.quest && n > keep) meatPulls += min(AUTOKOL_SPEEDRUN_DAYS, n - keep);
	}
	print("autokol speedprep: done. Earned " + (autokol_speedprepEarned() + spent) + " Meat (pearls at autosell), spent "
		+ spent + "; scrip held " + autokol_heldAnywhere(scrip) + " of " + wantScrip + "; Meat-pull items in Hagnk's for "
		+ meatPulls + " pulls" + (meatPulls < AUTOKOL_SPEEDRUN_DAYS ? ", short of one a day for " + AUTOKOL_SPEEDRUN_DAYS + " days" : "")
		+ ". Next: autokol ascend, then autokol speedrun.", "blue");
}
