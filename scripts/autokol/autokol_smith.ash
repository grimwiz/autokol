// autokol's recipe table (autokol_gear_recipes.txt, written by gear_recipes.py from KoLmafia's data) and the smithing
// KoLmafia won't do (MANUAL recipes), moved from autokol_upgrade.ash so autosea can smith the Clothing of Loathing too
// (user, 2026-12-19: "implement the code changes that the audit identified"; the audit found Dad's outfit was only
// checked for, never smithed). Plain ASH only, like autokol_common.ash: no autoscend import.

string[int] autokol_recipeLines;
string[item] autokol_recipes;		// output -> "method|id:qty,id:qty" (the first recipe we can use)
boolean[item] autokol_manualRecipes;	// recipes create() won't make (MANUAL in mafia's data): smithed on the crafting page
boolean[item] autokol_blockedRecipes;	// NEEDS:<effect> recipes without the effect: no parts at all, not even KoLmafia's (autokol_partsOf)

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
	case "MIX":
	// using a material and picking what to make (create() does it): grubby wool, a burning newspaper, a glob of melted
	// wax, a metal meteoroid; the leaves need the campground's Burning Leaves pile
	case "WOOL":
	case "NEWSPAPER":
	case "WAX":
	case "METEOROID": return true;
	case "BURNING_LEAVES": return get_campground() contains $item[A Guide to Burning Leaves];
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
		// NEEDS:<effect>: the recipe only works under that effect (gear_recipes.py: the house of twigs and spit in
		// Form of...Bird!); without it the parts would be bought for nothing
		boolean manual = false;
		boolean blocked = false;
		foreach n, field in f
		{
			if(n < 3) continue;
			if(field == "MANUAL") manual = true;
			if(field.starts_with("NEEDS:") && have_effect(field.substring(6).to_effect()) == 0) blocked = true;
		}
		if(blocked)
		{
			autokol_blockedRecipes[out] = true;
			continue;
		}
		autokol_recipes[out] = f[1] + "|" + f[2];
		if(manual) autokol_manualRecipes[out] = true;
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
