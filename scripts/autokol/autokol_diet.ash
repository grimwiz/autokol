// The diet shared by the auto scripts: spleen, food and drink for more adventures, The Ode to Booze, and the bedtime
// top-up and nightcap. Moved whole from autosea, which the others ran as "autosea diet" (user, 2026-12-17: "move diet
// whole, with variables to enable things like fishy to be taken into account"). Plain ASH, like autokol_common.ash.
//
// Spleen first and straight away (nothing waits on it): spleen items you own that give adventures, best per spleen
// first, then (farming for Meat) a lustrous oyster egg. Never Instant Karma, never anything worth more than
// <prefs>_spleenMaxValue. Food and drink only when adventures run low, so organs stay open for quest steps: drinks in
// a batch under The Ode to Booze, food after, and autokol_dietFullnessReserve fullness kept back.

import <autokol/autokol_common.ash>

// ---------------------------------------------------------------- the caller's switches
// Set these before calling; each caller's own state goes in here, so the diet itself has no script's code in it.

string autokol_dietScript = "autosea";	// whose name the messages carry
string autokol_dietPrefs = "autosea";		// settings are read as <prefs>_<name> (autosea_dietAt, autosea_booze, ...), so
										// the settings every script used through "autosea diet" keep working
// Sea adventures: judge food and drink by the sea turns they buy (2 turns each without Fishy), keep spleen for sea
// jelly, and roll sushi at bedtime (its Fishy lasts into tomorrow). Off, food and drink are judged on adventures alone.
boolean autokol_dietFishy = false;
int autokol_dietFullnessReserve = 0;	// fullness held back for quest steps (autosea: the worktea clue)
int autokol_dietAt = -1;				// eat and drink from this many adventures left; -1: <prefs>_dietAt (6)
boolean autokol_dietTurnLimit = false;	// a run with a turn limit: the day isn't over, so no bedtime top-up or nightcap
boolean autokol_dietEggOk = false;		// a lustrous oyster egg's +50% Meat (50 turns) pays where the caller farms
string autokol_dietGetter = "";		// a boolean f(int qty, item it) of the caller's to get items; "" fetches, then buys
int autokol_turnValueFloor = 0;		// while collecting a wanted item, a turn is worth at least its share of that item

string autokol_dietSetting(string name, string fallback)
{
	return autokol_setting(autokol_dietPrefs, name, fallback);
}

void autokol_dietInfo(string msg)
{
	autokol_info(autokol_dietScript, msg);
}

void autokol_dietWarn(string msg)
{
	autokol_warn(autokol_dietScript, msg);
}

// ---------------------------------------------------------------- what a turn earns
// The best a turn earns in the sea zones autosea farms: what spending adventures (drinks, food, spleen) and collecting
// instead of farming are measured against. Calculated now by autosea's zone value (it names its function here,
// autokol_seaZoneValueFn), never remembered (user, 2026-12-21: "i've vetoed remembered stats as dropping into an
// outdated hole"); without autosea loaded, autosea_defaultTurnValue.
string autokol_seaZoneValueFn = "";
int autokol_seaTurnValue()
{
	int best = 0;
	if(autokol_seaZoneValueFn != "")
	{
		foreach loc in $locations[The Briny Deeps, The Briniest Deepests, The Coral Corral, The Mer-Kin Outpost,
			The Marinara Trench, Anemone Mine, Madness Reef, The Dive Bar]
		{
			if(can_adventure(loc)) best = max(best, call int autokol_seaZoneValueFn(loc));
		}
	}
	return max(autokol_turnValueFloor, best > 0 ? best : autokol_setting("autosea", "defaultTurnValue", "400").to_int());
}

// autokol_fetch and autokol_getUnder are in autokol_common.ash

boolean autokol_dietFetch(int qty, item it)
{
	return autokol_fetch(autokol_dietScript, qty, it, autokol_dietSetting("useShop", "true").to_boolean());
}

boolean autokol_dietBuyingAllowed()
{
	return can_interact() && autokol_dietSetting("buy", "true").to_boolean();
}

// the caller's getter (autosea's as_acquire also makes, collects and asks Big Brother), or else fetch, then buy at no
// more than <prefs>_maxPrice
boolean autokol_dietGet(int qty, item it)
{
	if(autokol_dietGetter != "")
	{
		return call boolean autokol_dietGetter(qty, it);
	}
	if(autokol_dietFetch(qty, it))
	{
		return true;
	}
	if(!autokol_dietBuyingAllowed())
	{
		return false;
	}
	return autokol_getUnder(autokol_dietScript, qty, it, autokol_dietSetting("maxPrice", "25000").to_int(),
		autokol_dietSetting("useShop", "true").to_boolean(), autokol_dietPrefs + "_maxPrice");
}

// ---------------------------------------------------------------- adventures left
int autokol_dietAdvReserve()
{
	return max(0, autokol_dietSetting("advReserve", "0").to_int());
}

// enough left for another adventure: never overdrunk (every adventure is "Gutterbound" and the turn is lost, autosea
// 378ae53), and with autokol_dietFishy a sea adventure without Fishy costs 2
boolean autokol_dietHaveAdventures()
{
	return autokol_haveAdventures(autokol_dietAdvReserve(), autokol_dietFishy);
}

boolean autokol_sushiMatInstalled()
{
	return get_property("hasSushiMat").to_boolean() || (get_campground() contains $item[sushi-rolling mat]);
}

// ---------------------------------------------------------------- spleen
boolean autokol_spleenCandidate(item it, int room)
{
	if(it.spleen <= 0 || it.spleen > room || it.levelreq > my_level() || it == $item[Instant Karma])
	{
		return false;	//Instant Karma is worth more as Karma at ascension
	}
	if(it.notes.contains_text("Vampyre") || it.notes.contains_text("Zombie"))
	{
		return false;
	}
	int maxValue = autokol_dietSetting("spleenMaxValue", "5000").to_int();
	return !it.tradeable || mall_price(it) <= maxValue;
}

// spleen items that give adventures and sell in quantity (4 spleen, 7-8 adventures each)
boolean[item] AUTOKOL_SPLEEN_BUY = $items[strange paste, demonic paste, ectoplasmic paste, elemental paste, Crimbo paste,
	grim fairy tale, Unconscious Collective Dream Jar, powdered gold];

string autokol_spleenWhy;	//why nothing was bought, for the report

// the cheapest of those to buy, if its cost per adventure is below what a turn earns
item autokol_spleenToBuy(int room)
{
	if(!autokol_dietSetting("buySpleen", "true").to_boolean())
	{
		autokol_spleenWhy = "buying spleen items is off (" + autokol_dietPrefs + "_buySpleen)";
		return $item[none];
	}
	if(!autokol_dietBuyingAllowed())
	{
		autokol_spleenWhy = can_interact() ? "buying is off (" + autokol_dietPrefs + "_buy)" : "no mall access yet";
		return $item[none];
	}
	item best = $item[none];
	float turnValue = autokol_seaTurnValue();
	float bestCost = turnValue;
	item cheapest = $item[none];
	float cheapestCost = 999999;
	foreach it in AUTOKOL_SPLEEN_BUY
	{
		if(it.spleen > room || it.levelreq > my_level() || autokol_avgAdventures(it) <= 0)
		{
			continue;
		}
		int price = mall_price(it);
		if(price <= 0)
		{
			continue;
		}
		float perAdv = price / autokol_avgAdventures(it);
		if(perAdv < cheapestCost)
		{
			cheapest = it;
			cheapestCost = perAdv;
		}
		if(price <= autokol_dietSetting("spleenMaxValue", "5000").to_int() && perAdv < bestCost)
		{
			best = it;
			bestCost = perAdv;
		}
	}
	if(best == $item[none])
	{
		autokol_spleenWhy = cheapest == $item[none] ? "no mall price for any spleen item that fits in " + room
			: "the cheapest, " + cheapest + ", is about " + round(cheapestCost) + " meat an adventure, more than a turn earns (" + round(turnValue) + ")";
		return $item[none];
	}
	if(!autokol_dietGet(1, best))
	{
		autokol_spleenWhy = "couldn't buy " + best + " (see above)";
		return $item[none];
	}
	return best;
}

// ---------------------------------------------------------------- Fishy (autokol_dietFishy)
// Fishy turns today's sources other than spleen will give: Fishy already running, the Skate Park lutz, the fishy pipe,
// and sushi while there's stomach room
float autokol_fishyCovered()
{
	float covered = have_effect($effect[Fishy]);
	if(get_property("skateParkStatus") == "ice" && !get_property("_skateBuff1").to_boolean())
	{
		covered += 30;
	}
	if(!get_property("_fishyPipeUsed").to_boolean() && available_amount($item[fishy pipe]) > 0)
	{
		covered += 10;
	}
	if(autokol_dietSetting("eatSushi", "true").to_boolean() && autokol_sushiMatInstalled())
	{
		int room = fullness_limit() - my_fullness() - autokol_dietFullnessReserve;
		covered += 45 * floor(room / 3) + (room % 3 == 2 ? 20 : 0);	//maki, and a nigiri for 2 left over
	}
	return covered;
}

// Spleen to keep for sea jelly (1 spleen, 10 turns of Fishy). Without Fishy every sea adventure costs 2 turns, so 1
// spleen of jelly saves up to 10 turns, more than any spleen item gives in adventures. Keep enough to cover today's
// adventures (plus moreAdventures about to be gained) that the other Fishy sources won't. None without
// autokol_dietFishy, or with <prefs>_jellySpleen = false.
int autokol_jellySpleenReserve(float moreAdventures)
{
	if(!autokol_dietFishy || !autokol_dietSetting("useSpleen", "true").to_boolean()
		|| !autokol_dietSetting("jellySpleen", "true").to_boolean())
	{
		return 0;
	}
	float uncovered = my_adventures() + moreAdventures - autokol_fishyCovered();
	return uncovered <= 0 ? 0 : ceil(uncovered / 10);
}

// sea adventures that adv adventures buy with fishy turns of Fishy: 1 turn each with Fishy, 2 without
float autokol_seaTurns(float adv, float fishy)
{
	return fishy >= adv ? adv : (adv + fishy) / 2;
}

// Fishy turns to come: the other sources, and sea jelly for the spleen that's left (kept for it). Without
// autokol_dietFishy, Fishy is treated as covering everything, so food and drink are judged on adventures alone.
float autokol_fishyAhead()
{
	if(!autokol_dietFishy)
	{
		return 999999;
	}
	float fishy = autokol_fishyCovered();
	if(autokol_dietSetting("useSpleen", "true").to_boolean() && autokol_dietSetting("jellySpleen", "true").to_boolean())
	{
		fishy += 10 * (spleen_limit() - my_spleen_use());
	}
	return fishy;
}

// everything that gives Fishy, found once in KoLmafia's data: booze (Haymaker, Herringtini, Centauri fish wine, ...),
// food (Aldebaran sardines, shoo-fish pie, old chum, fish meat), spleen items (sea jelly, fish sauce, fishy paste)
// and potions that take no organ (fish juice box, cuppa Gill tea, concentrated fish broth, ...)
boolean[item] autokol_fishySourceList;
boolean autokol_fishySourcesListed = false;

boolean[item] autokol_fishySources()
{
	if(!autokol_fishySourcesListed)
	{
		foreach it in $items[]
		{
			if(effect_modifier(it, "Effect") == $effect[Fishy])
			{
				autokol_fishySourceList[it] = true;
			}
		}
		autokol_fishySourcesListed = true;
	}
	return autokol_fishySourceList;
}

// the Fishy sources for one organ: "food", "booze", "spleen", or "none" for potions that take no organ
boolean[item] autokol_fishySources(string organ)
{
	boolean[item] list;
	foreach it in autokol_fishySources()
	{
		string its = it.fullness > 0 ? "food" : it.inebriety > 0 ? "booze" : it.spleen > 0 ? "spleen" : "none";
		if(its == organ)
		{
			list[it] = true;
		}
	}
	return list;
}

// turns of Fishy an item gives
int autokol_fishyTurns(item it)
{
	return effect_modifier(it, "Effect") == $effect[Fishy] ? numeric_modifier(it, "Effect Duration").to_int() : 0;
}

// ---------------------------------------------------------------- The Ode to Booze
// autokol_common.ash's buffbots (<prefs>_buffbotOde = false turns them off)
boolean autokol_dietBuffbotOdePossible()
{
	return autokol_dietSetting("buffbotOde", "true").to_boolean() && autokol_buffbotOdePossible();
}

// The Ode to Booze for at least this many turns before drinking: cast if you know it (shrugging the song with the
// fewest turns left when the slots are full; the caller's buff step recasts it later), else from a buffbot
void autokol_odeFor(int turns)
{
	autokol_ode(autokol_dietScript, turns, true, autokol_dietSetting("buffbotOde", "true").to_boolean());
}

// a drink's adventures, with The Ode to Booze's 1 per drunkenness when you know it or a buffbot can cast it
float autokol_drinkAdventures(item it)
{
	return autokol_avgAdventures(it) + (have_skill($skill[The Ode to Booze]) || autokol_dietBuffbotOdePossible() ? it.inebriety : 0);
}

// a food's or drink's adventures (drinks with Ode)
float autokol_dietAdventures(item it)
{
	return it.inebriety > 0 ? autokol_drinkAdventures(it) : autokol_avgAdventures(it);
}

// ---------------------------------------------------------------- stats line
// Turns left today, as the turns-left skill counts them (user, 2026-12-20: "your log should include an estimate when a
// stop is reached, as per your skill, with natural and effective stats and turns"): adventures in hand, plus the unused
// stomach and liver at what the diet's usual food and drink give a point (<prefs>_food, <prefs>_booze; drinks with Ode),
// plus the unused spleen only once the King is freed (in a run spleen is usually left alone), at the spleen item the diet
// would buy cheapest an adventure. Over the drunk limit: none. A nightcap's adventures come after rollover: not counted.
string autokol_turnsLeftText()
{
	if(my_inebriety() > inebriety_limit()) return "turns left 0 (too drunk)";
	item food = autokol_dietSetting("food", "autumn-spice donut").to_item();
	item booze = autokol_dietSetting("booze", "elemental caipiroska").to_item();
	float perFull = food.fullness > 0 ? autokol_dietAdventures(food) / food.fullness : 0;
	float perDrunk = booze.inebriety > 0 ? autokol_dietAdventures(booze) / booze.inebriety : 0;
	int stomach = fullness_limit() - my_fullness();
	int liver = inebriety_limit() - my_inebriety();
	float total = my_adventures() + stomach * perFull + liver * perDrunk;
	string spleenText = "";
	if(get_property("kingLiberated").to_boolean())
	{
		int spleen = spleen_limit() - my_spleen_use();
		float perSpleen = 0;
		float cheapest = 999999;
		foreach it in AUTOKOL_SPLEEN_BUY
		{
			int price = mall_price(it);
			if(it.spleen <= 0 || it.levelreq > my_level() || autokol_avgAdventures(it) <= 0 || price <= 0) continue;
			if(price / autokol_avgAdventures(it) < cheapest)
			{
				cheapest = price / autokol_avgAdventures(it);
				perSpleen = autokol_avgAdventures(it) / it.spleen;
			}
		}
		total += spleen * perSpleen;
		spleenText = ", spleen " + spleen + " x " + to_string(perSpleen, "%.1f");
	}
	return "turns left about " + round(total) + " (" + my_adventures() + " in hand, stomach " + stomach + " x "
		+ to_string(perFull, "%.1f") + ", liver " + liver + " x " + to_string(perDrunk, "%.1f") + spleenText + ")";
}

// One log line of where the character stands (user, 2026-12-20: "it seems mad that you dont record stats and meat"):
// level, each stat natural/effective (base/buffed), max HP and MP, Meat on hand, and the turns left today
// (autokol_turnsLeftText). The scripts print it at their start, their stops and their checkpoints.
void autokol_logStats(string who, string when)
{
	print("AUTOKOL_STATS " + who + " " + when + " | turn " + my_turncount() + " | level " + my_level()
		+ " | Muscle " + my_basestat($stat[Muscle]) + "/" + my_buffedstat($stat[Muscle])
		+ " | Mysticality " + my_basestat($stat[Mysticality]) + "/" + my_buffedstat($stat[Mysticality])
		+ " | Moxie " + my_basestat($stat[Moxie]) + "/" + my_buffedstat($stat[Moxie])
		+ " | HP " + my_maxhp() + " | MP " + my_maxmp() + " | Meat " + my_meat() + " | " + autokol_turnsLeftText(), "blue");
}

// ---------------------------------------------------------------- choosing food and drink
// The food (food) or drink that buys the most sea adventures per organ point, given adv adventures and fishy turns of
// Fishy to come: the usual one (<prefs>_food, <prefs>_booze), or one that gives Fishy (fishyOnly: only those). Its
// Fishy only counts while Fishy is short of the adventures (never, without autokol_dietFishy: fishy is then 999999).
// Never one whose adventures cost more than a turn earns; a Fishy one must be owned or for sale at maxPrice or less.
// Fish meat is kept for sushi while the sushi-rolling mat is installed.
item autokol_bestConsumable(boolean food, int room, float adv, float fishy, boolean fishyOnly, int maxPrice)
{
	boolean[item] options;
	foreach it in autokol_fishySources(food ? "food" : "booze")
	{
		if(food && autokol_sushiMatInstalled() && $items[beefy fish meat, glistening fish meat, slick fish meat] contains it)
		{
			continue;
		}
		if(available_amount(it) > 0 || (autokol_dietBuyingAllowed() && mall_price(it) > 0 && mall_price(it) <= maxPrice))
		{
			options[it] = true;
		}
	}
	item usual = food ? autokol_dietSetting("food", "autumn-spice donut").to_item() : autokol_dietSetting("booze", "elemental caipiroska").to_item();
	if(!fishyOnly && usual != $item[none] && (available_amount(usual) > 0 || mall_price(usual) <= maxPrice))
	{
		options[usual] = true;
	}
	item best = $item[none];
	float bestGain = 0;
	foreach it in options
	{
		int size = food ? it.fullness : it.inebriety;
		if(size <= 0 || size > room || it.levelreq > my_level() || !is_unrestricted(it)
			|| it.notes.contains_text("Vampyre") || it.notes.contains_text("Zombie")
			|| mall_price(it) / max(1.0, autokol_dietAdventures(it)) >= autokol_seaTurnValue())
		{
			continue;
		}
		float gain = (autokol_seaTurns(adv + autokol_dietAdventures(it), fishy + autokol_fishyTurns(it)) - autokol_seaTurns(adv, fishy)) / size;
		if(gain > bestGain)
		{
			best = it;
			bestGain = gain;
		}
	}
	return best;
}

item autokol_bestDrink(int room, float adv, float fishy, boolean fishyOnly, int maxPrice)
{
	return autokol_bestConsumable(false, room, adv, fishy, fishyOnly, maxPrice);
}

item autokol_bestFood(int room, float adv, float fishy, boolean fishyOnly, int maxPrice)
{
	return autokol_bestConsumable(true, room, adv, fishy, fishyOnly, maxPrice);
}

// ---------------------------------------------------------------- spleen, food and drink
boolean autokol_dietSpleen()
{
	if(!autokol_dietSetting("diet", "true").to_boolean() || !autokol_dietSetting("useSpleen", "true").to_boolean())
	{
		return false;
	}
	string saidProp = "_" + autokol_dietPrefs + "_spleenWhySaid";
	boolean acted = false;
	while(spleen_limit() - my_spleen_use() > 0)
	{
		int keep = autokol_jellySpleenReserve(8);	//a typical spleen item gives about 7.5 adventures
		int room = spleen_limit() - my_spleen_use() - keep;
		if(room <= 0)
		{
			autokol_spleenWhy = "keeping it for sea jelly, since nothing else will give Fishy for today's adventures";
			if(!get_property(saidProp).to_boolean())
			{
				autokol_dietInfo("Leaving " + (spleen_limit() - my_spleen_use()) + " spleen free: " + autokol_spleenWhy + ".");
				set_property(saidProp, "true");
			}
			break;
		}
		item best = $item[none];
		float bestRatio = 0;
		foreach it, n in get_inventory()
		{
			if(autokol_spleenCandidate(it, room) && autokol_avgAdventures(it) > 0
				&& (!it.tradeable || mall_price(it) / autokol_avgAdventures(it) < autokol_seaTurnValue()))
			{
				float ratio = autokol_avgAdventures(it) / it.spleen;
				if(ratio > bestRatio)
				{
					best = it;
					bestRatio = ratio;
				}
			}
		}
		if(best == $item[none] && autokol_dietEggOk && room >= 1
			&& have_effect($effect[Lustre After Wealth]) == 0 && item_amount($item[lustrous oyster egg]) > 0)
		{
			best = $item[lustrous oyster egg];	//+50% Meat Drop for 50 turns
		}
		if(best == $item[none])
		{
			best = autokol_spleenToBuy(room);
		}
		if(best == $item[none])
		{
			if(!get_property(saidProp).to_boolean())
			{
				autokol_dietInfo("Leaving " + room + " spleen free: " + autokol_spleenWhy + ".");
				set_property(saidProp, "true");
			}
			break;
		}
		int before = my_spleen_use();
		chew(1, best);
		if(my_spleen_use() == before)
		{
			break;
		}
		acted = true;
	}
	return acted;
}

// eat or drink when adventures run low (autokol_dietAt, else <prefs>_dietAt); never touches the reserved fullness
boolean autokol_dietTopUp()
{
	int dietAt = autokol_dietAt >= 0 ? autokol_dietAt : autokol_dietSetting("dietAt", "6").to_int();
	if(!autokol_dietSetting("diet", "true").to_boolean() || my_adventures() > autokol_dietAdvReserve() + dietAt)
	{
		return false;
	}
	//an adventure is only worth buying for less than a turn earns
	int maxPrice = min(autokol_dietSetting("dietMaxPrice", "1000").to_int(), autokol_seaTurnValue() * 6);
	//drinks first, in a batch under The Ode to Booze: each the one that buys the most sea adventures per
	//drunkenness, so a drink that gives Fishy beats <prefs>_booze while Fishy is short of the adventures
	int batch = autokol_dietSetting("boozeBatch", "5").to_int();
	int liver = inebriety_limit() - my_inebriety();
	float adv = my_adventures();
	float fishy = autokol_fishyAhead();
	int[item] plan;
	int planned = 0;
	while(planned < batch)
	{
		item next = autokol_bestDrink(liver, adv, fishy, false, maxPrice);
		if(next == $item[none])
		{
			break;
		}
		plan[next] += 1;
		planned += 1;
		liver -= next.inebriety;
		adv += autokol_drinkAdventures(next);
		fishy += autokol_fishyTurns(next);
	}
	int drunkenness = 0;
	foreach it, n in plan
	{
		if(!autokol_dietFetch(n, it) && mall_price(it) <= maxPrice)
		{
			autokol_dietGet(n, it);
		}
		plan[it] = min(n, item_amount(it));
		drunkenness += plan[it] * it.inebriety;
	}
	if(drunkenness > 0)
	{
		autokol_odeFor(drunkenness);
		foreach it, n in plan
		{
			if(n > 0)
			{
				autokol_dietInfo("Drinking " + n + " " + it + (have_effect($effect[Ode to Booze]) > 0 ? " under The Ode to Booze." : "."));
				//drinksilent: never stop an unattended run on KoLmafia's "drink without Ode?" question
				drinksilent(n, it);
			}
		}
		return true;
	}
	//then food, keeping the reserved fullness: each the one that buys the most sea adventures per fullness, so a food
	//that gives Fishy (Aldebaran sardines, shoo-fish pie, ...) beats <prefs>_food while Fishy is short
	int room = fullness_limit() - my_fullness() - autokol_dietFullnessReserve;
	int[item] meals;
	int eats = 0;
	while(eats < 5)
	{
		item next = autokol_bestFood(room, adv, fishy, false, maxPrice);
		if(next == $item[none])
		{
			break;
		}
		meals[next] += 1;
		eats += 1;
		room -= next.fullness;
		adv += autokol_avgAdventures(next);
		fishy += autokol_fishyTurns(next);
	}
	boolean ate = false;
	foreach it, n in meals
	{
		if(!autokol_dietFetch(n, it) && mall_price(it) <= maxPrice)
		{
			autokol_dietGet(n, it);
		}
		int have = min(n, item_amount(it));
		if(have > 0)
		{
			autokol_dietInfo("Eating " + have + " " + it + ".");
			eatsilent(have, it);	//no "eat without milk?" question mid-run
			ate = true;
		}
	}
	return ate;
}

// ---------------------------------------------------------------- bedtime
// When there's not enough left for another adventure, nothing held back is needed today: stomach, liver and spleen all
// come back at rollover. Fill what's left with what you own (with autokol_dietFishy, sushi first, since its Fishy lasts
// into tomorrow), and if that gives enough for another adventure carry on. Otherwise drink a nightcap and wear
// rollover-adventure gear.

// the best food or drink you own that fits the room, by adventures per organ point (perOrgan) or in total. Never
// something worth more in the mall than the adventures it gives.
item autokol_bestOwnedConsumable(boolean food, int room, boolean perOrgan)
{
	item best = $item[none];
	float bestScore = 0;
	foreach it, n in get_inventory()
	{
		int size = food ? it.fullness : it.inebriety;
		float adv = autokol_avgAdventures(it);
		if(size <= 0 || size > room || adv <= 0 || it.levelreq > my_level()
			|| it.notes.contains_text("Vampyre") || it.notes.contains_text("Zombie")
			|| $items[beefy fish meat, glistening fish meat, slick fish meat, white rice, seaweed] contains it	//sushi makings
			|| $items[slimy sweetbreads, slimy fermented bile bladder] contains it)	//kept for their Slime Tube buffs (autoslime)
		{
			continue;
		}
		if(it.tradeable && mall_price(it) / adv >= autokol_seaTurnValue())
		{
			continue;
		}
		float score = perOrgan ? adv / size : adv;
		if(score > bestScore)
		{
			best = it;
			bestScore = score;
		}
	}
	return best;
}

// fill the organs that are left. Returns true if there's now enough for another adventure.
boolean autokol_bedtimeTopUp()
{
	if(!autokol_dietSetting("diet", "true").to_boolean() || autokol_dietHaveAdventures() || autokol_dietTurnLimit)
	{
		return false;
	}
	autokol_dietSpleen();
	while(autokol_dietFishy && autokol_dietSetting("eatSushi", "true").to_boolean() && autokol_sushiMatInstalled()
		&& fullness_limit() - my_fullness() >= 3 && autokol_dietGet(1, $item[beefy fish meat])
		&& autokol_dietGet(1, $item[white rice]) && autokol_dietGet(1, $item[seaweed]))
	{
		int before = my_fullness();
		autokol_dietInfo("Rolling and eating a beefy maki with the stomach that's left (its Fishy lasts into tomorrow).");
		cli_execute("create 1 beefy maki");
		if(my_fullness() == before)
		{
			break;
		}
	}
	while(fullness_limit() > my_fullness())
	{
		item food = autokol_bestOwnedConsumable(true, fullness_limit() - my_fullness(), true);
		if(food == $item[none])
		{
			break;
		}
		int before = my_fullness();
		autokol_dietInfo("Eating " + food + " with the stomach that's left.");
		eatsilent(1, food);
		if(my_fullness() == before)
		{
			break;
		}
	}
	while(inebriety_limit() > my_inebriety())
	{
		item booze = autokol_bestOwnedConsumable(false, inebriety_limit() - my_inebriety(), true);
		if(booze == $item[none])
		{
			break;
		}
		int before = my_inebriety();
		autokol_odeFor(booze.inebriety);
		autokol_dietInfo("Drinking " + booze + " with the liver that's left.");
		drinksilent(1, booze);
		if(my_inebriety() == before)
		{
			break;
		}
	}
	return autokol_dietHaveAdventures();
}

// what "autosea diet" did: the usual food and drink (fetched, or bought while an adventure from them costs less than a
// turn earns), or else the best you own for the room that's left
void autokol_dietNow()
{
	if(!autokol_dietTopUp())
	{
		autokol_bedtimeTopUp();
	}
}

// autokol_dietNow, saying how many adventures it gave or what room is left
void autokol_diet()
{
	int before = my_adventures();
	autokol_dietNow();
	autokol_dietInfo(my_adventures() > before ? "Ate and drank for " + (my_adventures() - before) + " more adventures."
		: "Nothing worth eating or drinking for more adventures (fullness " + my_fullness() + "/" + fullness_limit()
			+ ", drunkenness " + my_inebriety() + "/" + inebriety_limit() + ", spleen " + my_spleen_use() + "/" + spleen_limit() + ").");
}

// a nightcap and rollover gear, once the day's adventures are spent
void autokol_bedtime()
{
	if(autokol_dietHaveAdventures() || autokol_dietTurnLimit)
	{
		return;
	}
	if(autokol_dietSetting("diet", "true").to_boolean() && my_inebriety() <= inebriety_limit())
	{
		item cap = autokol_bestOwnedConsumable(false, 999, false);
		if(cap != $item[none])
		{
			autokol_odeFor(cap.inebriety);
			autokol_dietInfo("Drinking " + cap + " as a nightcap.");
			overdrink(1, cap);
		}
	}
	autokol_dietInfo("Wearing gear for extra adventures at rollover.");
	autokol_maximize("Adventures, -tie", false);
}
