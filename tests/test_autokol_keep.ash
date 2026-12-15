// Fixed cases for sellDrops' keep rule (autokol_keepFor), run offline in a verify sandbox: `call test_autokol_keep.ash`.
// Each line prints PASS or FAIL; the last line counts the failures.
import <autokol/autokol_upgrade.ash>

int failures = 0;
void check(string what, boolean ok)
{
	if(!ok) failures += 1;
	print((ok ? "PASS " : "FAIL ") + what);
}

void main()
{
	int[int] named;
	file_to_map("autokol/autokol_named_items.txt", named);
	int[item] keepList;
	file_to_map("autokol/autokol_keep.txt", keepList);
	int[int] useful;
	file_to_map("autokol/autokol_useful_items.txt", useful);
	check("the useful list loads (" + count(useful) + " items)", count(useful) > 10000);
	// ingredients: never sold below the recipe's count plus 20 (100 until 2026-11-27)
	foreach it in $items[red pixel, white pixel, brown pixel, blue pixel, green pixel, black pixel,
		turtlemail bits, loose teeth, skeleton bone, goat cheese, Knob Goblin firecracker]
	{
		int keep = autokol_keepFor(it, 20, named, keepList, useful);
		check(it + ": keep " + keep + " of 20 (nothing sold)", keep >= 21 && 20 - keep <= 0);
	}
	check("red pixel keeps 20 + 20", autokol_keepFor($item[red pixel], 500, named, keepList, useful) == 40);
	check("white pixel keeps 50 + 20", autokol_keepFor($item[white pixel], 500, named, keepList, useful) == 70);
	check("turtlemail bits keep 8 + 20", autokol_keepFor($item[turtlemail bits], 500, named, keepList, useful) == 28);
	// things with a use are kept too: seal figurines, spore pods, sand, combat items, drinks
	foreach it in $items[figurine of a cold seal, hard spore pod, paisley spore pod, handful of sand, throwing knife, mini-martini]
	{
		int keep = autokol_keepFor(it, 10, named, keepList, useful);
		check(it + ": keep " + keep + " of 10 (nothing sold)", keep >= 20);
	}
	// meat stacks are Meat: all sold
	// the pyramid wants wheels + ratchets >= 10 (named_items.py reads sums and totals, 2026-12-05: grimwiz listed every ratchet over 3)
	check("tomb ratchet keeps 10 (" + autokol_keepFor($item[tomb ratchet], 20, named, keepList, useful) + ")", autokol_keepFor($item[tomb ratchet], 20, named, keepList, useful) >= 10);
	check("crumbling wooden wheel keeps 10", autokol_keepFor($item[crumbling wooden wheel], 20, named, keepList, useful) >= 10);
	// the keep list's number is final (user, 2026-12-05: "use the list number as documented"), no 20 spare
	check("drum machine keeps 3 (" + autokol_keepFor($item[drum machine], 20, named, keepList, useful) + ")", autokol_keepFor($item[drum machine], 20, named, keepList, useful) == 3);
	check("star keeps 30 (" + autokol_keepFor($item[star], 50, named, keepList, useful) + ")", autokol_keepFor($item[star], 50, named, keepList, useful) == 30);
	check("line keeps 30", autokol_keepFor($item[line], 50, named, keepList, useful) == 30);
	check("star chart keeps 30", autokol_keepFor($item[star chart], 50, named, keepList, useful) == 30);
	check("11-leaf clover keeps all", autokol_keepFor($item[11-leaf clover], 50, named, keepList, useful) == 50);
	check("meat stack: keep 0", autokol_keepFor($item[meat stack], 10, named, keepList, useful) == 0);
	check("dense meat stack: keep 0", autokol_keepFor($item[dense meat stack], 10, named, keepList, useful) == 0);
	// gear that's only gear: as many as can be worn
	check("flimsy clipboard (off-hand): keep 1", autokol_keepFor($item[flimsy clipboard], 10, named, keepList, useful) == 1);
	check("bugbear beanie (hat): keep 1", autokol_keepFor($item[bugbear beanie], 10, named, keepList, useful) == 1);
	check("slicksilver ring (accessory): keep 3", autokol_keepFor($item[slicksilver ring], 10, named, keepList, useful) == 3);
	check("Knob Goblin tongs (one-handed weapon): keep 2", autokol_keepFor($item[Knob Goblin tongs], 10, named, keepList, useful) == 2);
	// gear that's a component keeps its recipe count plus 20
	check("turtlemail bits are a component: keep 28", autokol_keepFor($item[turtlemail bits], 500, named, keepList, useful) == 28);
	// what an ingredient goes into (autokol_item_uses.txt): offline nothing is owned, so the breeches are still wanted
	check("the item uses load (" + count(autokol_loadItemUses()) + " items)", count(autokol_loadItemUses()) > 10000);
	check("turtlemail bits go into something wanted", autokol_madeIntoWanted($item[turtlemail bits]));
	check("a red pixel is an ingredient only", autokol_loadItemUses()[$item[red pixel].to_int()].kind == "i");
	check("a bugbear beanie is gear", autokol_loadItemUses()[$item[bugbear beanie].to_int()].kind == "g");
	// no use, no recipe, no script: still goes, keeping 1
	check("drum of tommy ammo: keep 1", autokol_keepFor($item[drum of tommy ammo], 10, named, keepList, useful) == 1);
	// the keep list still rules: 11-leaf clovers are all kept
	check("11-leaf clover keeps all", autokol_keepFor($item[11-leaf clover], 7, named, keepList, useful) >= 7);
	// the planners go every step down (user, 2026-11-26: "planners need to be iterative")
	loadRecipes();
	check("a Sandcastle's own parts are 20 bricks of sand", autokol_partsOf($item[sandcastle])[$item[brick of sand]] == 20);
	autokol_plan castle = planCraft($item[sandcastle]);
	check("turtlemail breeches are planned from turtlemail bits (" + planCraft($item[turtlemail breeches]).farm[$item[turtlemail bits]] + ")",
		planCraft($item[turtlemail breeches]).farm[$item[turtlemail bits]] > 0);
	// all the way down unless a part costs less bought whole (user, 2026-12-15, the Grand Flambé's wine): 20 bricks
	// against 100 handfuls at their last known prices
	boolean bricksWhole = historical_price($item[brick of sand]) > 0 && historical_price($item[handful of sand]) > 0
		&& historical_price($item[brick of sand]) < 5 * historical_price($item[handful of sand]);
	check("a Sandcastle is planned as " + (bricksWhole ? "20 bricks of sand bought whole (" + castle.farm[$item[brick of sand]]
		: "100 handfuls of sand (" + castle.farm[$item[handful of sand]]) + ")",
		castle.ok && (bricksWhole ? castle.farm[$item[brick of sand]] == 20 && !(castle.farm contains $item[handful of sand])
			: castle.farm[$item[handful of sand]] == 100 && !(castle.farm contains $item[brick of sand])));
	// a tool is a part, not a gate (user, 2026-11-26): smithing without a hammer plans the hammer
	item smithed = 943.to_item();
	autokol_plan smith = planCraft(smithed);
	check(smithed + " (smithed) is planned with a tenderizing hammer as a part", recipeMethodOk("SMITH") && smith.ok
		&& (smith.tools contains $item[tenderizing hammer]) && (smith.buy[$item[tenderizing hammer]] + smith.farm[$item[tenderizing hammer]]
		+ smith.pull[$item[tenderizing hammer]] == 1 || available_amount($item[tenderizing hammer]) > 0));
	check("cooking plans a Dramatic range", autokol_methodTool("COOK") == $item[Dramatic&trade; range] || get_property("hasRange").to_boolean());
	check("mixing plans a cocktail kit", autokol_methodTool("MIX") == $item[Queue Du Coq cocktailcrafting kit] || get_property("hasCocktailKit").to_boolean());
	// food and drink count what they restore and their effects (user, 2026-11-26)
	check("Imp Ale restores 9 MP (" + autokol_consumableRestores($item[Imp Ale], "MP") + ")", autokol_consumableRestores($item[Imp Ale], "MP") == 9.0);
	check("Imp Ale restores no HP", autokol_consumableRestores($item[Imp Ale], "HP") == 0.0);
	check("the beer restores nothing", autokol_consumableRestores($item[overpriced &quot;imported&quot; beer], "MP") == 0.0);
	check("Imp Ale's extras are 9 MP at the MP price (" + autokol_consumableExtras($item[Imp Ale]) + " = 9 x " + autokol_meatPerMp() + ")",
		autokol_consumableExtras($item[Imp Ale]) - 9.0 * autokol_meatPerMp() < 0.01 && 9.0 * autokol_meatPerMp() - autokol_consumableExtras($item[Imp Ale]) < 0.01);
	print("Spirit Beer's effect (" + effect_modifier($item[Spirit Beer], "Effect") + ") costs " + autokol_effectTurnPrice(effect_modifier($item[Spirit Beer], "Effect")) + " a turn");
	// sets (user, 2026-11-26): the outfit lists and the by-name call autokol_tasks.ash makes into this file
	check("frat outfit pieces", autokol_outfitItems("fratboy") == "beer helmet|distressed denim pants|bejeweled pledge pin");
	check("a flaregun isn't held here", !autokol_setHeld("flaregun"));
	string byName = "autokol_setHeld";
	check("call by name with an argument works", !(call boolean byName("flaregun")));
	// a refused zone's real need (user, 2026-11-26): the disguised Wartime Hippy Camp is 165
	check("Wartime Hippy Camp wants 165 (" + autokol_refusedZoneStat($location[Wartime Hippy Camp]) + ")", autokol_refusedZoneStat($location[Wartime Hippy Camp]) == 165);
	check("the Haunted Pantry wants its own (" + autokol_refusedZoneStat($location[The Haunted Pantry]) + ")", autokol_refusedZoneStat($location[The Haunted Pantry]) == $location[The Haunted Pantry].recommended_stat);
	// stuck needs (user, 2026-11-28): what a refusing quest check wants, from what's still to do
	string lodge = "Can't complete any task at the Great Overlook Lodge";
	check("Twin Peak at 4 wants item drop and stench (" + autokol_stuckTerms(lodge, 4) + ")", autokol_stuckTerms(lodge, 4) == "10item 50max,10stench resistance 4max");
	check("Twin Peak at 5 wants item drop (" + autokol_stuckTerms(lodge, 5) + ")", autokol_stuckTerms(lodge, 5) == "10item 50max");
	check("Twin Peak at 7 wants initiative (" + autokol_stuckTerms(lodge, 7) + ")", autokol_stuckTerms(lodge, 7) == "10initiative 40max");
	// the form reader (the whisker sale, the store purchase): the form that mentions the text, its inputs, a filled one
	string formPage = "<form action=other.php><input type=hidden name=a value=1>Sell a thing</form>"
		+ "<form action=\"managestore.php\" method=post><input type=hidden name=action value=\"buystore\"><input type=hidden name=pwd value=abc>"
		+ "Buy a store for 50,000 Meat<input type=text name=qty value=\"\"></form>";
	string[string] formFill;
	check("the form naming the price (" + autokol_formUrl(formPage, "50,000", "x.php", formFill) + ")",
		autokol_formUrl(formPage, "50,000", "x.php", formFill) == "managestore.php?action=buystore&pwd=abc&qty=");
	formFill["qty"] = "3";
	check("a filled input", autokol_formUrl(formPage, "50,000", "x.php", formFill) == "managestore.php?action=buystore&pwd=abc&qty=3");
	check("no such form", autokol_formUrl(formPage, "whisker", "x.php", formFill) == "");
	check("A-Boo Peak wants cold, spooky and HP", autokol_stuckTerms("Nevermind, that peak is too scary!", 90) == "10cold resistance,10spooky resistance,1hp");
	check("other lines want nothing", autokol_stuckTerms("Twin Peak", 0) == "");
	// shortfalls (user, 2026-11-29): a provider's goal left short is a need
	string orchard = "> [INFO] Trying to provide 900 item, without equipment, familiar, and limited buffs\n> [DEBUG] We currently have 5.0, so we need an extra 895.0\n> [INFO] Doing the orchard.";
	check("the orchard's 900 item is short (" + autokol_shortfallTerms(orchard) + ")", autokol_shortfallTerms(orchard) == "10item 900max");
	string kitchen = "[INFO] Trying to provide 9 hot resistance, 9 stench resistance, with equipment and everything else like spleen.\n[DEBUG] With gear we can get to 2 hot resistance, 2 stench resistance\n[DEBUG] We can gain Elemental Saucesphere, now we have 4 hot resistance, 4 stench resistance";
	string ks = autokol_shortfallTerms(kitchen);
	check("the Kitchen's resistances are short, one at a time (" + ks + ")", ks == "10hot resistance 9max");
	check("a term's cap (" + autokol_termCap("10cold resistance 5max") + ")", autokol_termCap("10cold resistance 5max") == 5);
	string met = "[INFO] Trying to provide 9 hot resistance, 9 stench resistance, with equipment and everything else like spleen.\n[DEBUG] With gear we can get to 2 hot resistance, 2 stench resistance\n[DEBUG] We can gain Cyber Resist x2000, now we have 10 hot resistance, 10 stench resistance";
	check("goals reached are no need (" + autokol_shortfallTerms(met) + ")", autokol_shortfallTerms(met) == "");
	string nc = "[INFO] Trying to provide 25 negative combat rate, with equipment\n[DEBUG] With gear we can get to 10";
	check("combat rate is left to autoscend (" + autokol_shortfallTerms(nc) + ")", autokol_shortfallTerms(nc) == "");
	string merged = autokol_mergeTerms("10cold resistance 5max,10spooky resistance 5max,10cold resistance,1hp");
	check("merged terms keep one cold resistance, uncapped (" + merged + ")", merged == "10cold resistance,10spooky resistance 5max,1hp");
	autokol_term ml = autokol_parseTerm("-1ml");
	check("-1ml is weight -1 on ml", ml.ok && ml.weight == -1.0 && ml.key == "ml" && !ml.capped);
	autokol_term res = autokol_parseTerm("10cold resistance 5max");
	check("10cold resistance 5max", res.ok && res.weight == 10.0 && res.key == "cold resistance" && res.capped && res.cap == 5.0);
	float[string] sw = statementWeights("5item,0.5all res,10item 50max");
	check("statementWeights adds repeated item weights (" + sw["Item Drop"] + ")", sw["Item Drop"] == 15.0);
	// the per-life record store (autokol_lifeMapFrom, autokol_lifeMapText) reads every form already in the prefs
	string life = my_ascensions() + "|";
	string[string] recs = autokol_lifeMapFrom(life + "The Spooky Forest=11011|Noob Cave=1:2,3:4|");	// the old list form, trailing "|"
	check("a record with a trailing separator reads", recs["The Spooky Forest"] == "11011" && recs["Noob Cave"] == "1:2,3:4" && count(recs) == 2);
	recs = autokol_lifeMapFrom(life + "The Hidden Park|The Haunted Pantry");		// the old one-hit zone list
	check("keys with no value read as keys", (recs contains "The Haunted Pantry") && (recs contains "The Hidden Park") && count(recs) == 2);
	recs["Noob Cave"] = "1";
	string text = autokol_lifeMapText(recs);
	recs = autokol_lifeMapFrom(text);
	check("written text reads back the same (" + text + ")", recs["Noob Cave"] == "1" && (recs contains "The Hidden Park") && count(recs) == 3);
	check("another life's record reads empty", count(autokol_lifeMapFrom((my_ascensions() + 1) + "|Noob Cave=1")) == 0);
	print("autokol keep tests: " + failures + " failed");
}
