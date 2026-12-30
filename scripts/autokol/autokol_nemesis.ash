script "autokol_nemesis.ash";
since r29000;
import <autoscend.ash>
import <autokol/autokol_tasks.ash>
import <autokol/autokol_upgrade.ash>

// The rest of the Nemesis quest (Me and My Nemesis), after the King (user, 2026-12-27: "migrate the nemesis.ash
// functionality to autokol so that the separate nemesis.ash script can be dropped"). The run itself gets as far as the
// cave (autokol_nemesisTask, autokol_tasks.ash) and the four assassins find us as wanderers; this file does what
// nemesis.ash was called for: the secret tropical island volcano lair (each class's own task), the Nemesis' Lair, the
// lava maze, both forms of the Nemesis, the guild's reward and the regalia tattoo. It runs one step a call from
// autokol_play's turn loop, so a turn limit, the diet and the upgrade check hold as for any other turn (nemesis.ash
// could keep to none of them), and gear, HP and MP are autoscend's pre-adventure script's, with each step's own terms.
//
// Written from the quest's mechanics (KoL wiki pages in wiki_cache, summary in wiki_cache/_Nemesis_island_summary.md)
// and from our own commits to github.com/grimwiz/nemesis (the lair's fight retry, the maze's last hop, the Spaghetti
// Demon and Demonic Hellseal fights, the guild hand-in, the tattoo). slyz's nemesis.ash has no licence: none of it is here.
//
// Played live once (2026-12-27, autogrim, Pastamancer): from the island to the tattoo in turns 1515 to 1551, with
// nemesis.ash no longer called. The other classes haven't been played with this file yet: the Seal Clubber and
// Sauceror steps follow what worked in grimwiz's and autogrim's logs (2026-12-19, 2026-12-14); Turtle Tamer, Disco
// Bandit and Accordion Thief are from the wiki's mechanics, checked offline only (the barracks' marks, the maze page).

int AUTOKOL_NEM_STOP = 0;		// a class step couldn't do anything: the reason is printed, the Nemesis waits
int AUTOKOL_NEM_DID = 1;		// it spent a turn or moved its task on
int AUTOKOL_NEM_READY = 2;		// its task is done: try the lair's door

string AUTOKOL_NEM_NPC = "volcanoisland.php?action=npc";		// the class's helper on the island
string AUTOKOL_NEM_ZONE = "volcanoisland.php?action=tuba";	// The Island Barracks, the Accordion Thief's zone only
string AUTOKOL_NEM_LAIR = "volcanoisland.php?action=tniat";	// the Nemesis' Lair: its door, its guards, then the lava maze

// said once a session, not once a turn
boolean[string] autokol_nemesisSaid;
void autokol_nemesisSay(string what)
{
	if(autokol_nemesisSaid contains what) return;
	autokol_nemesisSaid[what] = true;
	print("autokol: Nemesis: " + what, "blue");
}

string autokol_nemesisPlain(string page)
{
	string text = create_matcher("<[^>]*>", page).replace_all(" ");
	text = create_matcher("\\s+", text).replace_all(" ");
	return text.length() > 400 ? text.substring(0, 400) : text;
}

// ---------------------------------------------------------------- fights that start from a page

string autokol_nemesisPage;	// the last page autokol_nemesisVisit loaded, for the door's or an NPC's answer

// autoscend's pre-adventure script for a zone whose fight starts from a page and not KoLmafia's own adventure link (as
// its autoAdvBypass does it): this turn's statement goes on, with the familiar, HP and MP. The hoverboard is kept off
// and counted as autokol's pre-adventure script does it, which only runs for KoLmafia's own adventures: nemesis.ash
// dressed itself, wore the board uncounted and walked autogrim into its warning on 2026-12-27.
void autokol_nemesisDress(location loc)
{
	set_property("nextAdventure", loc);
	autokol_hoverboardTurns(true);
	autokol_stripExcluded(get_property("auto_maximize_current"));
	cli_execute("call scripts/autoscend/auto_pre_adv.ash");
	autokol_hoverboardTurns(false);
}

// Plays the fight a page started, with `combat` ("" is autoscend's own combat). run_combat sometimes hands the page
// back unplayed on the first fight after a page visit (nemesis fork 7561b99: in run 107 the same hellseal guardian was
// asked for 4,300 times without a turn going by), so a fight still open gets fight.php loaded again and a second try.
string autokol_nemesisFightOn(string page, string combat)
{
	int turns = my_turncount();
	if(combat == "") combat = "auto_combatHandler";
	remove_property("_auto_combatState");
	set_property("auto_diag_round", 0);
	page = run_combat(combat);
	if(current_round() > 0 || (my_turncount() == turns && !page.contains_text("WINWINWIN")))
	{
		string again = visit_url("fight.php");
		if(current_round() > 0 || again.contains_text("fight.php")) page = run_combat(combat);
	}
	return page;
}

// Loads a page and plays the fight it starts, then autoscend's post-adventure script. True if a turn went by. Call
// autokol_nemesisDress first: the fight starts as the page loads.
boolean autokol_nemesisVisit(string url, string combat)
{
	int turns = my_turncount();
	string page = visit_url(url);
	autokol_nemesisPage = page;
	if(page.contains_text(">Combat") || current_round() > 0)
	{
		autokol_nemesisFightOn(page, combat);
		cli_execute("auto_post_adv");
	}
	return my_turncount() > turns;
}

// A fight where anything but our own blows spoils it (a mother hellseal's parts, a French guard turtle that has to
// walk away alive): a familiar that deals no damage (the Levitating Potato, which blocks, or the Blood-Faced Volleyball
// an HP farm makes for this, autokol_makeVolleyball; none otherwise) with nothing in its paw, and no gear or effect
// that hits back. KoLmafia's Thorns and Damage Aura modifiers name those. False when
// an effect that hits back can't be removed.
boolean autokol_nemesisOwnBlowsOnly()
{
	familiar fam = $familiar[none];
	foreach f in $familiars[Blood-Faced Volleyball, Levitating Potato]
	{
		if(auto_have_familiar(f)) fam = f;
	}
	if(my_familiar() != fam) use_familiar(fam);
	if(fam != $familiar[none] && familiar_equipped_equipment(fam) != $item[none]) equip($slot[familiar], $item[none]);
	set_property("auto_disableFamiliarChanging", true);
	addToMaximize("-familiar,-1000thorns,-1000sporadic thorns,-1000damage aura,-1000sporadic damage aura");
	foreach eff in my_effects()
	{
		if(numeric_modifier(eff, "Thorns") + numeric_modifier(eff, "Sporadic Thorns") + numeric_modifier(eff, "Damage Aura")
			+ numeric_modifier(eff, "Sporadic Damage Aura") <= 0)
		{
			continue;
		}
		if(!uneffect(eff))
		{
			autokol_nemesisSay(eff + " hits back and can't be removed, so this fight would be spoiled. It waits until the effect has run out.");
			return false;
		}
	}
	return true;
}

// ---------------------------------------------------------------- Seal Clubber: the Broodling Grounds
// Six each of hellseal brain, hide and sinew, from mother hellseals killed with a club and nothing but weapon blows
// (anything else bursts the parts), for Phineas's hellseal disguise. Mothers only turn up once pups have wailed: a pup
// hurt but not killed sometimes wails, and each wail (10 at most, gone at rollover) brings mothers more often and
// multiplies her attack by 1.385 (150 at none). So pups are prodded with the stall item until one wails, while the
// next mother's first blow would stay under 40% of our max HP, counted from the biggest blow a mother has landed today.
string autokol_nemesisHellsealCombat(int round, monster enemy, string text)
{
	if(enemy == $monster[hellseal pup])
	{
		string turn = my_turncount().to_string();
		if(text.contains_text("screeching wail") && get_property("_autokol_hellsealWailTurn") != turn)
		{
			set_property("_autokol_hellsealWailTurn", turn);
			set_property("_autokol_hellsealWails", get_property("_autokol_hellsealWails").to_int() + 1);
		}
		int wails = get_property("_autokol_hellsealWails").to_int();
		int blow = get_property("_autokol_hellsealBlow").to_int();
		float next = blow + 150.0 * (1.385 ** (wails + 1) - 1.385 ** wails);
		boolean wanted = wails < 10 && (blow == 0 ? wails < 2 : next < 0.4 * my_maxhp());
		item prod = autokol_stallItem();
		if(wanted && get_property("_autokol_hellsealWailTurn") != turn && prod != $item[none] && round < 25) return "item " + prod;
		return "attack";
	}
	if(enemy == $monster[mother hellseal])
	{
		matcher blow = create_matcher("You lose ([\\d,]+) hit points", text);
		while(blow.find())
		{
			int lost = blow.group(1).replace_string(",", "").to_int();
			if(lost > get_property("_autokol_hellsealBlow").to_int()) set_property("_autokol_hellsealBlow", lost);
		}
		foreach sk in $skills[Lunging Thrust-Smack, Thrust-Smack]
		{
			if(have_skill(sk) && my_mp() >= mp_cost(sk)) return "skill " + sk;
		}
		return "attack";
	}
	return auto_combatHandler(round, enemy, text);
}

int autokol_nemesisSealClubber()
{
	if(available_amount($item[hellseal disguise]) > 0) return AUTOKOL_NEM_READY;
	boolean parts = true;
	foreach it in $items[hellseal brain, hellseal hide, hellseal sinew]
	{
		if(item_amount(it) < 6) parts = false;
	}
	if(parts)
	{
		string page = visit_url(AUTOKOL_NEM_NPC);
		if(available_amount($item[hellseal disguise]) > 0) return AUTOKOL_NEM_DID;
		autokol_nemesisSay("Phineas didn't hand over the hellseal disguise for six of each part. He said: " + autokol_nemesisPlain(page));
		return AUTOKOL_NEM_STOP;
	}
	item club = $item[none];
	foreach it in $items[]
	{
		if(item_type(it) == "club" && available_amount(it) > 0 && can_equip(it) && get_power(it) > get_power(club)) club = it;
	}
	if(club == $item[none])
	{
		autokol_nemesisSay("no club to wear, and only a club's blows leave a mother hellseal's parts whole.");
		return AUTOKOL_NEM_STOP;
	}
	if(!autokol_nemesisOwnBlowsOnly()) return AUTOKOL_NEM_STOP;
	autokol_getStallItem();		// something to prod a pup with (a seal tooth)
	autoForceEquip($slot[weapon], club);
	addToMaximize("5weapon damage,1weapon damage percent");
	autokol_nemesisSay("hellseal parts for the disguise: " + item_amount($item[hellseal brain]) + " brain, " + item_amount($item[hellseal hide])
		+ " hide and " + item_amount($item[hellseal sinew]) + " sinew of 6 each, with the " + club + ".");
	return autoAdv($location[The Broodling Grounds], "autokol_nemesisHellsealCombat") ? AUTOKOL_NEM_DID : AUTOKOL_NEM_STOP;
}

// ---------------------------------------------------------------- Turtle Tamer: the Outer Compound
// The Guy in the Bushes hands over the fouet de tortue-dressage; holding it gives Apprivoisez la tortue, and five
// casts of that free a French guard turtle (the ones with little hats), which has to walk away alive. Six freed and
// he opens the gate. Plain guard turtles are just fought.
boolean autokol_nemesisAskBushes = true;	// his count is read at the start and after each turtle freed

string autokol_nemesisTurtleCombat(int round, monster enemy, string text)
{
	if(text.contains_text("escort it out of the compound")) autokol_nemesisAskBushes = true;
	skill tame = $skill[Apprivoisez la tortue];
	if(enemy.to_string().to_lower_case().contains_text("french") && my_mp() >= mp_cost(tame)) return "skill " + tame;
	return auto_combatHandler(round, enemy, text);
}

int autokol_nemesisTurtleTamer()
{
	if(autokol_nemesisAskBushes)
	{
		string npc = visit_url(AUTOKOL_NEM_NPC);
		// Allow 6-8 Weeks For Delivery (439), the snail's one-option choice, is shown by every page here until taken
		if(handling_choice() && last_choice() == 439)
		{
			run_choice(1);
			npc = visit_url(AUTOKOL_NEM_NPC);
		}
		if(npc.contains_text("swings open") || npc.contains_text("practice their backflips")) return AUTOKOL_NEM_READY;
		autokol_nemesisAskBushes = false;
		autokol_nemesisSay("the Guy in the Bushes: " + autokol_nemesisPlain(npc));
	}
	item whip = $item[fouet de tortue-dressage];
	if(available_amount(whip) == 0)
	{
		autokol_nemesisSay("no fouet de tortue-dressage from the Guy in the Bushes, so no turtle can be freed.");
		return AUTOKOL_NEM_STOP;
	}
	if(!autokol_nemesisOwnBlowsOnly()) return AUTOKOL_NEM_STOP;
	autoForceEquip($slot[weapon], whip);
	return autoAdv($location[The Outer Compound], "autokol_nemesisTurtleCombat") ? AUTOKOL_NEM_DID : AUTOKOL_NEM_STOP;
}

// ---------------------------------------------------------------- Pastamancer: the Temple Portico
// The Protestor hands over encoded cult documents; with those held, the cult's middle-managers drop cult memos, and
// five memos decode them, which teaches Bind Spaghetti Elemental. A middle-manager beaten with that thrall bound, at
// level 3 or more, drops the spaghetti cult robe, and the robe gets us into the lair. The thrall is bound after
// autoscend's pre-adventure script, which binds its own choice of thrall.
int autokol_nemesisPastamancer()
{
	if(available_amount($item[spaghetti cult robe]) > 0) return AUTOKOL_NEM_READY;
	skill bind = $skill[Bind Spaghetti Elemental];
	location portico = $location[The Temple Portico];
	if(!have_skill(bind))
	{
		if(item_amount($item[decoded cult documents]) > 0)
		{
			use(1, $item[decoded cult documents]);
			if(have_skill(bind)) return AUTOKOL_NEM_DID;
			autokol_nemesisSay("the decoded cult documents didn't teach " + bind + ".");
			return AUTOKOL_NEM_STOP;
		}
		if(item_amount($item[cult memo]) >= 5)
		{
			use(1, $item[cult memo]);
			if(item_amount($item[decoded cult documents]) > 0) return AUTOKOL_NEM_DID;
			autokol_nemesisSay("five cult memos didn't decode the cult documents.");
			return AUTOKOL_NEM_STOP;
		}
		if(item_amount($item[encoded cult documents]) == 0)
		{
			string npc = visit_url(AUTOKOL_NEM_NPC);
			if(item_amount($item[encoded cult documents]) == 0)
			{
				autokol_nemesisSay("the Protestor didn't hand over the encoded cult documents. They said: " + autokol_nemesisPlain(npc));
				return AUTOKOL_NEM_STOP;
			}
		}
		autokol_nemesisSay("cult memos from the middle-managers, to decode the cult documents (" + item_amount($item[cult memo]) + " of 5 held).");
		return autoAdv(portico) ? AUTOKOL_NEM_DID : AUTOKOL_NEM_STOP;
	}
	autokol_nemesisDress(portico);
	thrall elemental = $thrall[Spaghetti Elemental];
	if(my_thrall() != elemental)
	{
		if(my_mp() < mp_cost(bind)) acquireMP(mp_cost(bind));
		if(my_mp() >= mp_cost(bind)) use_skill(1, bind);
	}
	if(my_thrall() != elemental)
	{
		autokol_nemesisSay("couldn't bind the Spaghetti Elemental (" + my_mp() + " MP of the " + mp_cost(bind) + " it costs).");
		return AUTOKOL_NEM_STOP;
	}
	item additive = $item[experimental carbon fiber pasta additive];
	if(elemental.level < 3 && item_amount(additive) > 0 && !get_property("_pastaAdditive").to_boolean()) use(1, additive);
	autokol_nemesisSay("the spaghetti cult robe: a middle-manager beaten with the Spaghetti Elemental bound at level 3 or more (it is level "
		+ elemental.level + ").");
	// by its page, not autoAdv: autoscend's pre-adventure script (run in autokol_nemesisDress, before the bind) may bind
	// another thrall. Not the Barracks' link: on 2026-12-27 that gave a Pastamancer no fight and the Nemesis stopped.
	return autokol_nemesisVisit(to_url(portico), "") ? AUTOKOL_NEM_DID : AUTOKOL_NEM_STOP;
}

// ---------------------------------------------------------------- Sauceror: the Convention Hall Lobby
// Earl (A Boat) hands over the bottle of Gü-Gone. A slime dissolved with it drops a vial of its colour about one time
// in three, if the Gü-Gone is used in the fight's last round: so it is used every round. Two primaries cook into a
// secondary and that with one of its primaries into a tertiary; one tertiary, different each ascension, gives
// Slimeform, which the lair's door wants. KoLmafia records what each vial did this ascension (lastSlimeVial<item>).
item autokol_nemesisGone()
{
	return 3898.to_item();	// bottle of Gü-Gone: by number, its name has an accent
}

string autokol_nemesisSlimeCombat(int round, monster enemy, string text)
{
	item gone = autokol_nemesisGone();
	// by number: its name comes out as "G&uuml;-Gone", and KoLmafia sends any command with a ; in it as a macro (grimwiz,
	// 2026-12-30: the first slime fight stopped the run)
	if(item_amount(gone) > 0 && round < 28) return gone.to_int().to_string();
	return auto_combatHandler(round, enemy, text);
}

int autokol_nemesisSauceror()
{
	location lobby = $location[Convention Hall Lobby];
	if(have_effect($effect[Slimeform]) > 0)
	{
		// A Swag in Your Step, the lobby's non-combat while in Slimeform: the convention's swag bag, once
		if(get_property("autokol_nemesisSwag") != my_ascensions().to_string())
		{
			set_property("autokol_nemesisSwag", my_ascensions());
			if(autoAdv(lobby)) return AUTOKOL_NEM_DID;
		}
		return AUTOKOL_NEM_READY;
	}
	item gone = autokol_nemesisGone();
	if(item_amount(gone) == 0)
	{
		string npc = visit_url(AUTOKOL_NEM_NPC);
		if(item_amount(gone) == 0)
		{
			autokol_nemesisSay("Earl didn't hand over the " + gone + ". He said: " + autokol_nemesisPlain(npc));
			return AUTOKOL_NEM_STOP;
		}
	}
	boolean[item] tertiary = $items[vial of vermilion slime, vial of amber slime, vial of chartreuse slime, vial of teal slime,
		vial of purple slime, vial of indigo slime];
	item known = $item[none];
	foreach vial in tertiary
	{
		if(get_property("lastSlimeVial" + vial.to_int()) == "slimeform") known = vial;
	}
	foreach vial in tertiary
	{
		// the one known to give Slimeform, else each one not yet tried this ascension
		if(known != $item[none] ? vial != known : get_property("lastSlimeVial" + vial.to_int()) != "") continue;
		if(item_amount(vial) == 0 && (creatable_amount(vial) == 0 || !create(1, vial))) continue;
		use(1, vial);
		return AUTOKOL_NEM_DID;
	}
	autokol_nemesisSay("slime vials for a Slimeform potion: " + item_amount($item[vial of red slime]) + " red, "
		+ item_amount($item[vial of blue slime]) + " blue and " + item_amount($item[vial of yellow slime]) + " yellow held"
		+ (known == $item[none] ? "" : "; the " + known + " is the one that works") + ".");
	return autoAdv(lobby, "autokol_nemesisSlimeCombat") ? AUTOKOL_NEM_DID : AUTOKOL_NEM_STOP;
}

// In Slimeform nearly every skill and every item is shut off, and a plain blow (the pseudopod) kills the lair's
// security slimes in one (autogrim, 2026-12-14).
string autokol_nemesisSlimeformCombat(int round, monster enemy, string text)
{
	if(have_effect($effect[Slimeform]) > 0) return "attack";
	return auto_combatHandler(round, enemy, text);
}

// ---------------------------------------------------------------- Disco Bandit: Outside the Club
// The Girl in a Black Dress teaches Gothy Handwave. Cast straight after a raver's own move, it studies it; a few
// fights with each kind of raver teach Break It On Down, Pop and Lock It and Run Like the Wind. Those three in the
// right order (different each ascension; KoLmafia tries the orders and records them, raveCombo1-6) are Rave Steal,
// which shakes a raver's gear loose. Seven Raveosity of that gear worn gets us past the club's bouncer.
int autokol_nemesisRavesKnown()
{
	int known = 0;
	foreach sk in $skills[Break It On Down, Pop and Lock It, Run Like the Wind]
	{
		if(have_skill(sk)) known += 1;
	}
	return known;
}

string autokol_nemesisRaveLearnCombat(int round, monster enemy, string text)
{
	skill wave = $skill[Gothy Handwave];
	string turn = my_turncount().to_string();
	skill teaches = $skill[none];
	boolean moved = false;
	if(enemy == $monster[breakdancing raver])
	{
		teaches = $skill[Break It On Down];
		moved = text.contains_text("raver drops to the ground");
	}
	else if(enemy == $monster[pop-and-lock raver])
	{
		teaches = $skill[Pop and Lock It];
		moved = text.contains_text("spastic and jerky");
	}
	else if(enemy == $monster[running man])
	{
		teaches = $skill[Run Like the Wind];
		moved = text.contains_text("raver turns and runs away") || text.contains_text("raver turns around and flees");
	}
	if(teaches == $skill[none] || have_skill(teaches) || get_property("_autokol_raveWaveTurn") == turn || round > 25 || my_mp() < mp_cost(wave))
	{
		return auto_combatHandler(round, enemy, text);
	}
	if(moved)
	{
		set_property("_autokol_raveWaveTurn", turn);
		return "skill " + wave;
	}
	// wait for its move without killing it
	item prod = autokol_stallItem();
	if(prod != $item[none]) return "item " + prod;
	if(have_skill($skill[Suckerpunch]) && my_mp() > mp_cost($skill[Suckerpunch]) + mp_cost(wave)) return "skill Suckerpunch";
	return "attack";
}

string autokol_nemesisRaveStealCombat(int round, monster enemy, string text)
{
	string turn = my_turncount().to_string();
	if(get_property("_autokol_raveComboTurn") != turn && $monsters[breakdancing raver, pop-and-lock raver, running man] contains enemy && my_mp() >= 6)
	{
		set_property("_autokol_raveComboTurn", turn);
		boolean known = get_property("raveCombo5") != "" && get_property("lastNemesisReset") == get_property("knownAscensions");
		return known ? "combo Rave Steal" : "combo Random Rave";	// KoLmafia sends all three moves at once
	}
	return auto_combatHandler(round, enemy, text);
}

int autokol_nemesisDiscoBandit()
{
	location club = $location[Outside the Club];
	if(!have_skill($skill[Gothy Handwave]))
	{
		string npc = visit_url(AUTOKOL_NEM_NPC);
		if(!have_skill($skill[Gothy Handwave]))
		{
			autokol_nemesisSay("the Girl in a Black Dress didn't teach Gothy Handwave. She said: " + autokol_nemesisPlain(npc));
			return AUTOKOL_NEM_STOP;
		}
	}
	if(autokol_nemesisRavesKnown() < 3)
	{
		autokol_getStallItem();		// something to prod a raver with while waiting for its move
		autokol_nemesisSay("learning the ravers' moves with Gothy Handwave (" + autokol_nemesisRavesKnown() + " of 3 known).");
		return autoAdv(club, "autokol_nemesisRaveLearnCombat") ? AUTOKOL_NEM_DID : AUTOKOL_NEM_STOP;
	}
	maximize("1000raveosity 7max", true);
	int wearable = numeric_modifier("Generated:_spec", "Raveosity").to_int();
	if(wearable >= 7) return AUTOKOL_NEM_READY;
	autokol_nemesisSay("rave gear from the ravers with Rave Steal, for 7 Raveosity (" + wearable + " wearable now).");
	return autoAdv(club, "autokol_nemesisRaveStealCombat") ? AUTOKOL_NEM_DID : AUTOKOL_NEM_STOP;
}

// ---------------------------------------------------------------- Accordion Thief: the Island Barracks
// Five hacienda keys open Lopez's front door. Six rooms of three places each: in every room one place has a mariachi
// and one has a key or a clue to a key; four rooms' special places hold keys, and the clues name the two
// lowest-numbered of those, so the rooms are searched from the parlour down. The fifth key is picked from a mariachi's
// pocket (an alert or sleepy one; a surprised one has none), and a mariachi whose pocket gave nothing is run from, to
// be there for another try. Each ascension's layout is kept in autokol_nemesisBarracks, 18 marks in the order kitchen
// (cupboards, pantry, fridges), dining room, storeroom, bedroom, library, parlour:
// ? unknown, - nothing left, k its key taken, c a clue was here, g a clue points here, m a mariachi, s a surprised one.
string[int] autokol_nemesisClues = {
	0: "a potato peeler", 1: "an empty sardine can", 2: "an apple core", 3: "a silver pepper-mill",
	4: "the lid from a can of sterno", 5: "an empty teacup", 6: "a small crowbar", 7: "a pair of needle-nose pliers",
	8: "an empty rifle cartridge", 9: "a long nightcap with a pom-pom on the end", 10: "a dirty sock", 11: "a toothbrush"
};

string autokol_nemesisBarracks()
{
	string[int] f = split_string(get_property("autokol_nemesisBarracks"), ":");
	if(count(f) == 2 && f[0] == my_ascensions().to_string() && f[1].length() == 18) return f[1];
	return "??????????????????";
}

string autokol_nemesisBarracksMark(string marks, int place, string mark)
{
	marks = marks.substring(0, place) + mark + marks.substring(place + 1);
	// a room's third place follows from the other two: one special, one mariachi, one with nothing
	int room = place / 3;
	string here = marks.substring(room * 3, room * 3 + 3);
	boolean special = here.contains_text("k") || here.contains_text("c") || here.contains_text("g");
	boolean mariachi = here.contains_text("m") || here.contains_text("s");
	int unknown = here.index_of("?");
	if(unknown >= 0 && unknown == here.last_index_of("?") && special && (mariachi || here.contains_text("-")))
	{
		int third = room * 3 + unknown;
		marks = marks.substring(0, third) + (mariachi ? "-" : "m") + marks.substring(third + 1);
	}
	set_property("autokol_nemesisBarracks", my_ascensions() + ":" + marks);
	return marks;
}

// The next place to search, -1 when nothing more can be learned or won.
int autokol_nemesisBarracksNext(string marks, boolean needPocket)
{
	int clued = marks.index_of("g");
	if(clued >= 0) return clued;
	int found = 0;
	for place from 0 to 17
	{
		if(marks.substring(place, place + 1) == "k") found += 1;
	}
	if(found < 4)
	{
		for room from 5 downto 0
		{
			string here = marks.substring(room * 3, room * 3 + 3);
			if(here.contains_text("k") || here.contains_text("c")) continue;		// its special place is known
			if(here.index_of("?") >= 0) return room * 3 + here.index_of("?");
		}
	}
	if(needPocket)
	{
		if(marks.index_of("m") >= 0) return marks.index_of("m");
		if(marks.last_index_of("?") >= 0) return marks.last_index_of("?");	// look for a mariachi
	}
	return -1;
}

string autokol_nemesisMariachiCombat(int round, monster enemy, string text)
{
	string turn = my_turncount().to_string();
	item key = $item[hacienda key];
	set_property("_autokol_mariachiKind", enemy);
	boolean wanted = get_property("autokol_nemesisPocketKey") != my_ascensions().to_string() && enemy != $monster[surprised mariachi];
	if(wanted && get_property("_autokol_mariachiPickTurn") != turn && text.contains_text("value=\"steal\""))
	{
		set_property("_autokol_mariachiPickTurn", turn);
		set_property("_autokol_mariachiKeys", item_amount(key));
		return "pickpocket";
	}
	if(wanted && get_property("_autokol_mariachiPickTurn") == turn)
	{
		if(item_amount(key) > get_property("_autokol_mariachiKeys").to_int()) set_property("autokol_nemesisPocketKey", my_ascensions());
		else if(round < 6) return "runaway";
	}
	return auto_combatHandler(round, enemy, text);
}

int autokol_nemesisAccordionThief()
{
	item key = $item[hacienda key];
	if(item_amount(key) >= 5) return AUTOKOL_NEM_READY;
	string marks = autokol_nemesisBarracks();
	boolean needPocket = get_property("autokol_nemesisPocketKey") != my_ascensions().to_string();
	int place = autokol_nemesisBarracksNext(marks, needPocket);
	if(place < 0)
	{
		autokol_nemesisSay("the barracks have nothing more to give with " + item_amount(key) + " of 5 hacienda keys held (places: " + marks + ").");
		return AUTOKOL_NEM_STOP;
	}
	int room = place / 3;
	int turns = my_turncount();
	int keys = item_amount(key);
	addToMaximize("2initiative 200max");		// a pocket is only picked on winning initiative
	autokol_nemesisDress($location[The Island Barracks]);
	string page = visit_url(AUTOKOL_NEM_ZONE);
	// The Island Barracks (409), A Short Hallway (410: left, right), Hallway Left (411: kitchen, dining room, storeroom),
	// Hallway Right (412: bedroom, library, parlour), then the room (413-418) and its three places
	for hop from 1 to 6
	{
		if(!handling_choice()) break;
		int at = last_choice();
		if(at == 409) page = run_choice(1, false);
		else if(at == 410) page = run_choice(room < 3 ? 1 : 2, false);
		else if(at == 411 || at == 412) page = run_choice(room % 3 + 1, false);
		else if(at == 413 + room)
		{
			page = run_choice(place % 3 + 1, false);
			break;
		}
		else break;
	}
	autokol_nemesisPage = page;
	string mark = "-";
	if(current_round() > 0 || page.contains_text(">Combat"))
	{
		autokol_nemesisFightOn(page, "autokol_nemesisMariachiCombat");
		cli_execute("auto_post_adv");
		mark = get_property("_autokol_mariachiKind") == "surprised mariachi" ? "s" : "m";
		if(item_amount(key) > keys) set_property("autokol_nemesisPocketKey", my_ascensions());
	}
	else if(item_amount(key) > keys) mark = "k";
	else
	{
		foreach spot, clue in autokol_nemesisClues
		{
			if(!page.contains_text(clue)) continue;
			mark = "c";
			if(marks.substring(spot, spot + 1) == "?") marks = autokol_nemesisBarracksMark(marks, spot, "g");
		}
	}
	if(my_turncount() == turns && mark == "-" && handling_choice())
	{
		autokol_nemesisSay("couldn't reach place " + (place + 1) + " in the barracks: stuck at choice " + last_choice() + ".");
		return AUTOKOL_NEM_STOP;
	}
	autokol_nemesisBarracksMark(marks, place, mark);
	print("autokol: Nemesis: barracks place " + (place + 1) + ": " + (mark == "m" || mark == "s" ? "a " + get_property("_autokol_mariachiKind") : mark == "k" ? "a key" : mark == "c" ? "a clue" : "nothing")
		+ "; " + item_amount(key) + " of 5 hacienda keys.", "blue");
	return AUTOKOL_NEM_DID;
}

// ---------------------------------------------------------------- the Nemesis' Lair
// Past the door (each class's task above) are three to six guards and then the Nemesis, who gets away to the lava
// maze. The door stays open once passed (autokol_nemesisLairOpen, by ascension).
boolean autokol_nemesisLairOpen()
{
	return get_property("autokol_nemesisLairOpen") == my_ascensions().to_string();
}

boolean autokol_nemesisLair()
{
	location lair = $location[The Nemesis' Lair];
	int status = internalQuestStatus("questG04Nemesis");
	boolean open = autokol_nemesisLairOpen();
	string combat = "";
	if(!open && my_class() == $class[Pastamancer]) autoForceEquip($item[spaghetti cult robe]);
	if(!open && my_class() == $class[Disco Bandit]) addToMaximize("1000raveosity 7max");
	if(my_class() == $class[Sauceror]) combat = "autokol_nemesisSlimeformCombat";
	autokol_nemesisDress(lair);
	boolean spent = autokol_nemesisVisit(AUTOKOL_NEM_LAIR, combat);
	string page = autokol_nemesisPage;
	if(!spent && page.contains_text("bouncer") && current_round() == 0)		// the club's doorman: try to get his attention
	{
		spent = autokol_nemesisVisit(AUTOKOL_NEM_LAIR + "&action2=try", combat);
		page = autokol_nemesisPage;
	}
	if(spent)
	{
		set_property("autokol_nemesisLairOpen", my_ascensions());
		if(!($monsters[hellseal guardian, warehouse worker, evil spaghetti cult zealot, security slime, daft punk, mariachi bruiser] contains last_monster()))
		{
			cli_execute("refresh quests");	// the Nemesis itself: on to the maze
		}
		return true;
	}
	if(page.contains_text("volcanomaze") || page.contains_text("fiendish final puzzle") || page.contains_text("Legendary Epic Weapon"))
	{
		cli_execute("refresh quests");
		if(internalQuestStatus("questG04Nemesis") > status) return true;
		autokol_nemesisSay("the lava maze is open, but the quest log still has the lair to do (step " + status + ").");
		return false;
	}
	if(!open && (page.contains_text("RIP AND TEAR") || page.contains_text("the hood of your robe") || page.contains_text("wobble up")
		|| page.contains_text("opens the door") || page.contains_text("unlock the front door") || page.contains_text("swings open")))
	{
		set_property("autokol_nemesisLairOpen", my_ascensions());
		print("autokol: Nemesis: the lair's door is open.", "blue");
		return true;
	}
	autokol_nemesisSay("the lair gave no fight and no way on. It said: " + autokol_nemesisPlain(page));
	return false;
}

boolean autokol_nemesisIsland()
{
	if(autokol_nemesisLairOpen()) return autokol_nemesisLair();
	int did = AUTOKOL_NEM_STOP;
	switch(my_class())
	{
		case $class[Seal Clubber]: did = autokol_nemesisSealClubber(); break;
		case $class[Turtle Tamer]: did = autokol_nemesisTurtleTamer(); break;
		case $class[Pastamancer]: did = autokol_nemesisPastamancer(); break;
		case $class[Sauceror]: did = autokol_nemesisSauceror(); break;
		case $class[Disco Bandit]: did = autokol_nemesisDiscoBandit(); break;
		case $class[Accordion Thief]: did = autokol_nemesisAccordionThief(); break;
	}
	if(did == AUTOKOL_NEM_READY) return autokol_nemesisLair();
	return did == AUTOKOL_NEM_DID;
}

// ---------------------------------------------------------------- the lava maze and the Nemesis
// Where we are in the Volcano Maze and where its goal is, read from the maze page; -1 for what it doesn't show.
int[string] autokol_nemesisMazeSpots(string page)
{
	int[string] spot;
	foreach k in $strings[you x, you y, goal x, goal y] spot[k] = -1;
	matcher m = create_matcher("class=\"sq (?:no|yes)\\s+(you|goal)\\s*lv\\d+\" rel=\"(\\d+),(\\d+)\"", page);
	while(m.find())
	{
		spot[m.group(1) + " x"] = m.group(2).to_int();
		spot[m.group(1) + " y"] = m.group(3).to_int();
	}
	return spot;
}

// KoLmafia's "volcano solve" hops across the maze and stops on a square next to the goal. Solving again from there can
// hop away to where the goal can't be reached from (run 107), so it solves only when we aren't next to it; the last
// hop is KoLmafia's own move, which the game turns down unless the Legendary Epic Weapon is in hand, and it starts the
// fight (nemesis fork 99b72f5, 3073418). A solve that leaves us short of the goal found no way across from where we
// stood: swim back to shore and solve from there. Both go through "try": KoLmafia's "You can't get there from here"
// is an error, and its error state would fail the page loads that follow. True when a fight or a choice came of it.
boolean autokol_nemesisMazeHop()
{
	item lew = epicWeapons[my_class()];
	boolean solved = false;		// the last thing tried was a solve
	for attempt from 1 to 5
	{
		int[string] spot = autokol_nemesisMazeSpots(visit_url("volcanomaze.php?start=1"));
		int dx = spot["you x"] - spot["goal x"];
		int dy = spot["you y"] - spot["goal y"];
		boolean beside = spot["you x"] >= 0 && spot["goal x"] >= 0 && dx * dx <= 1 && dy * dy <= 1;
		print("autokol: Nemesis: lava maze, try " + attempt + ": at " + spot["you x"] + "," + spot["you y"] + ", goal at " + spot["goal x"] + ","
			+ spot["goal y"] + (beside ? ", next to it." : "."), "blue");
		if(!beside)
		{
			cli_execute("try; volcano " + (solved ? "jump" : "solve"));
			solved = !solved;
			continue;
		}
		if(equipped_item($slot[weapon]) != lew) equip($slot[weapon], lew);
		cli_execute("volcano move " + spot["goal x"] + " " + spot["goal y"]);
		autokol_nemesisPage = visit_url("fight.php");
		if(current_round() > 0 || handling_choice()) return true;
	}
	return false;
}

// The Spaghetti Demon's own attack takes a third of our HP every round it isn't entangled, and it can be entangled
// again and again: two casts of Entangling Noodles, then one damaging round, and repeat (nemesis fork 43c2328,
// c08337e). KoLmafia allows one cast of Entangling Noodles a fight, so the rounds are sent to fight.php directly.
string autokol_nemesisNoodleDemon(string page)
{
	skill noodles = $skill[Entangling Noodles];
	int noodled = 0;
	for round from 1 to 40
	{
		if(page.contains_text("WINWINWIN") || !page.contains_text("fight.php")) break;
		skill sk = $skill[none];
		if(noodled < 2 && my_mp() >= mp_cost(noodles))
		{
			sk = noodles;
			noodled += 1;
		}
		else
		{
			noodled = 0;
			// heal while it's held, if one more of its own attacks would take us down
			if(my_hp() <= 350 && have_skill($skill[Lasagna Bandages]) && my_mp() >= mp_cost($skill[Lasagna Bandages]) + 2 * mp_cost(noodles))
			{
				sk = $skill[Lasagna Bandages];
			}
			else foreach it in $skills[Weapon of the Pastalord, Saucegeyser, Cannelloni Cannon, Saucestorm, Ravioli Shurikens]
			{
				if(sk == $skill[none] && have_skill(it) && my_mp() >= mp_cost(it) + 2 * mp_cost(noodles)) sk = it;
			}
		}
		print("autokol: Nemesis: Spaghetti Demon, round " + round + ": " + my_hp() + " HP, " + my_mp() + " MP, "
			+ (sk == $skill[none] ? "attack" : sk.to_string()) + ".", "blue");
		page = visit_url(sk == $skill[none] ? "fight.php?action=attack" : "fight.php?action=skill&whichskill=" + sk.to_int());
	}
	return page;
}

// Gorgolok, the Demonic Hellseal hides behind six bone shields, and a blow breaks one only if it does 101 or more
// after his damage reduction (60%, then a soft cap over 75). Plain attacks did 90-95 on autogrim (2026-12-05), broke
// none, and he won after 23 rounds. So Lunging Thrust-Smack each round while HP is at least two of the biggest blows
// he has dealt; under that, the best healing item held that works in a fight (nemesis fork af6fbcb, bd001bb).
string autokol_nemesisClubDemon(string page)
{
	skill lts = $skill[Lunging Thrust-Smack];
	int biggest = expected_damage();
	for round from 1 to 60
	{
		if(page.contains_text("WINWINWIN") || !page.contains_text("fight.php")) break;
		matcher hit = create_matcher("You lose ([\\d,]+) hit points", page);
		while(hit.find()) biggest = max(biggest, hit.group(1).replace_string(",", "").to_int());
		item heal = $item[none];
		if(my_hp() < 2 * biggest)
		{
			foreach it in $items[pixel energy tank, sea gel, sew-on bandage, waterlogged scroll of healing, extra-strength red potion,
				plaid bandage, silk bandages, red pixel potion, red potion, filthy poultice, gauze garter, super deluxe mushroom,
				cotton bandages, cartoon heart, green pixel potion, Doc Galaktik's Ailment Ointment, palm-frond fan, linen bandages,
				deluxe mushroom]		// the most HP first
			{
				if(heal == $item[none] && item_amount(it) > 0) heal = it;
			}
		}
		string action = heal != $item[none] ? "useitem&whichitem=" + heal.to_int()
			: have_skill(lts) && my_mp() >= mp_cost(lts) ? "skill&whichskill=" + lts.to_int() : "attack";
		print("autokol: Nemesis: Demonic Hellseal, round " + round + ": " + my_hp() + "/" + my_maxhp() + " HP, biggest blow " + biggest + ", "
			+ (heal != $item[none] ? "heal with " + heal : action == "attack" ? "attack" : lts.to_string()) + ".", "blue");
		page = visit_url("fight.php?action=" + action);
	}
	return page;
}

// Lumpy, the Demonic Sauceblob: the 17-alarm Saucepan becomes the Windsor Pan of the Source for the fight, which
// gives Saucemageddon (24 MP), the spell that gets through his damage reduction. On 2026-12-14 autogrim had its
// saucespheres up and lost with plain attacks. Sent to fight.php directly while the fight page offers the spell.
string autokol_nemesisSauceDemon(string page)
{
	skill sauce = $skill[Saucemageddon];
	for round from 1 to 40
	{
		if(page.contains_text("WINWINWIN") || !page.contains_text("fight.php")) break;
		boolean offered = page.contains_text("value=\"" + sauce.to_int() + "\"") || page.contains_text("value=" + sauce.to_int() + " ");
		if(!offered || my_mp() < mp_cost(sauce)) return autokol_nemesisFightOn(page, "");
		print("autokol: Nemesis: Demonic Sauceblob, round " + round + ": " + my_hp() + " HP, " + my_mp() + " MP, " + sauce + ".", "blue");
		page = visit_url("fight.php?action=skill&whichskill=" + sauce.to_int());
	}
	return page;
}

// Somerset Lopez, Demon Mariachi gives Earworm, which takes a fifth of our max HP a round until it is sung away.
string autokol_nemesisMariachiDemonCombat(int round, monster enemy, string text)
{
	if(have_effect($effect[Earworm]) > 0 && have_skill($skill[Sing]) && my_mp() >= mp_cost($skill[Sing])) return "skill Sing";
	return auto_combatHandler(round, enemy, text);
}

// The gear and state for the Nemesis' two forms, before the page that starts the fight: the Legendary Epic Weapon in
// hand (it becomes the Ultimate one for the fight), more HP and Moxie than the baseline weighs (the demons hit every
// round), no added monster level, full HP, and each class's own readiness.
void autokol_nemesisBossDress()
{
	item lew = epicWeapons[my_class()];
	autoForceEquip($slot[weapon], lew);
	addToMaximize("1hp,1moxie,-10ml");
	if(my_class() == $class[Turtle Tamer])		// a turtle familiar blocks one of Stella's eight blows a round
	{
		foreach fam in $familiars[Untamed Turtle, Grinning Turtle, Syncopated Turtle, Wereturtle]
		{
			if(auto_have_familiar(fam))
			{
				handleFamiliar(fam);
				break;
			}
		}
	}
	autokol_nemesisDress($location[The Nemesis' Lair]);
	if(equipped_item($slot[weapon]) != lew) equip($slot[weapon], lew);
	if(my_class() == $class[Sauceror])		// Lumpy strips one saucesphere with each special attack; with none left we lose
	{
		int up = 0;
		foreach sk in $skills[Elemental Saucesphere, Jalape&ntilde;o Saucesphere, Antibiotic Saucesphere, Scarysauce]
		{
			if(have_skill(sk) && have_effect(sk.to_effect()) == 0 && my_mp() >= mp_cost(sk)) use_skill(1, sk);
			if(have_effect(sk.to_effect()) > 0) up += 1;
		}
		print("autokol: Nemesis: " + up + " of 4 saucespheres up for the Demonic Sauceblob.", up > 0 ? "blue" : "red");
	}
	acquireHP();
	acquireMP(min(my_maxmp(), 400));
}

// The Nemesis at the centre of the lava maze: the first form, then Flying In Circles (437) and the demon. A loss
// leaves the maze solved and the first form beaten, so it is the same call again once we're up to it.
boolean autokol_nemesisFinalFight()
{
	int turns = my_turncount();
	int status = internalQuestStatus("questG04Nemesis");
	string page = "";
	if(current_round() > 0) page = visit_url("fight.php");	// a fight left open: on with it, no gear changes
	else if(!handling_choice())
	{
		if(have_effect($effect[Beaten Up]) > 0 && !uneffect($effect[Beaten Up]))
		{
			autokol_nemesisSay("still Beaten Up, so the Nemesis waits.");
			return false;
		}
		autokol_nemesisBossDress();
		print("autokol: Nemesis: on to your Nemesis with " + my_hp() + " HP and " + my_mp() + " MP.", "blue");
		page = visit_url(AUTOKOL_NEM_LAIR);
		if(page.contains_text("fiendish final puzzle") || page.contains_text("volcanomaze"))
		{
			autokol_nemesisMazeHop();
			page = autokol_nemesisPage;
		}
	}
	int reentries = 0;
	for i from 1 to 8
	{
		if(get_property("questG04Nemesis") == "finished") break;
		if(!handling_choice() && choice_follows_fight()) page = visit_url("choice.php");
		if(handling_choice())
		{
			if(last_choice() != 437)	// only Flying In Circles is expected here; the hoverboard's warning is never answered
			{
				autokol_nemesisSay("choice " + last_choice() + " is open in the middle of the Nemesis fight, and it isn't one this answers.");
				break;
			}
			page = run_choice(1, false);	// false: the demon comes back unplayed, for its own fight below
		}
		else if(current_round() > 0)
		{
			if(!page.contains_text("fight.php")) page = visit_url("fight.php");
			string foe = last_monster().to_string() + " " + page;	// the page too: KoLmafia has been a fight behind here
			if(foe.contains_text("Spaghetti Demon") && have_skill($skill[Entangling Noodles])) page = autokol_nemesisNoodleDemon(page);
			else if(foe.contains_text("Demonic Hellseal") && have_skill($skill[Lunging Thrust-Smack])) page = autokol_nemesisClubDemon(page);
			else if(foe.contains_text("Demonic Sauceblob")) page = autokol_nemesisSauceDemon(page);
			else if(foe.contains_text("Demon Mariachi")) page = autokol_nemesisFightOn(page, "autokol_nemesisMariachiDemonCombat");
			else page = autokol_nemesisFightOn(page, "");
			if(current_round() > 0) page = autokol_nemesisFightOn(page, "");		// a class's own rounds ran out: autoscend's combat ends it
		}
		else if(reentries < 2 && have_effect($effect[Beaten Up]) == 0)
		{
			// the choice has also come from going back in after the first form (run 106)
			reentries += 1;
			page = visit_url(AUTOKOL_NEM_LAIR);
			if(page.contains_text("fiendish final puzzle") || page.contains_text("volcanomaze"))
			{
				autokol_nemesisMazeHop();
				page = autokol_nemesisPage;
			}
		}
		else break;
	}
	cli_execute("auto_post_adv");
	cli_execute("refresh quests");
	if(get_property("questG04Nemesis") == "finished")
	{
		print("autokol: Nemesis: your Nemesis is beaten.", "blue");
		return true;
	}
	if(have_effect($effect[Beaten Up]) > 0) print("autokol: Nemesis: your Nemesis won that one. It stays where it is, and more HP and Moxie would help.", "red");
	boolean moved = my_turncount() > turns || internalQuestStatus("questG04Nemesis") > status;
	if(!moved) autokol_nemesisSay("couldn't get to your Nemesis at the centre of the lava maze. The last page said: " + autokol_nemesisPlain(page));
	return moved;
}

// The lava maze, from the lair's far door: KoLmafia solves it, and the last hop starts the Nemesis fight, so the
// fight's gear goes on first.
boolean autokol_nemesisMaze()
{
	item lew = epicWeapons[my_class()];
	if(available_amount(lew) == 0)
	{
		autokol_nemesisSay("no " + lew + ", and the lava maze wants the Legendary Epic Weapon in hand.");
		return false;
	}
	return autokol_nemesisFinalFight();
}

// ---------------------------------------------------------------- after the Nemesis
// The guild's 6,000 Meat, once an ascension (nemesis fork d663ea0).
void autokol_nemesisHandIn()
{
	if(get_property("autokol_nemesisHandIn") == my_ascensions().to_string()) return;
	int meat = my_meat();
	visit_url("guild.php?place=scg");
	visit_url("guild.php?place=scg");
	set_property("autokol_nemesisHandIn", my_ascensions());
	print("autokol: Nemesis: handed in at the guild for " + (my_meat() - meat) + " Meat.", "blue");
}

// The class's Legendary Regalia tattoo (nemesis fork 7031e27, 9090344): some of the regalia are quest items gone at the
// next ascension, so this is the one chance each run. The Pretentious Artist only gives tattoos once his own quest is
// done this ascension; his quest starts with the getquest button, and his tools only turn up while it is running, so
// each is given 40 turns (the paintbrush hunt ran 241 turns in run 107, with the quest not started). One step a call;
// true while there is more to do. autokol_nemesisTattoo holds the ascension once it's settled either way.
boolean autokol_nemesisTattoo()
{
	string life = my_ascensions().to_string();
	if(get_property("autokol_nemesisTattoo") == life) return false;
	string[class] regalias = {
		$class[Seal Clubber]: "Legendary Regalia of the Seal Crusher",
		$class[Turtle Tamer]: "Legendary Regalia of the Chelonian Overlord",
		$class[Pastamancer]: "Legendary Regalia of the Pasta Master",
		$class[Sauceror]: "Legendary Regalia of the Saucemaestro",
		$class[Disco Bandit]: "Legendary Regalia of the Groovelord",
		$class[Accordion Thief]: "Legendary Regalia of the Master Squeezeboxer"
	};
	string regalia = regalias[my_class()];
	string gif = "/revclass" + my_class().to_int() + ".gif";
	if(regalia == "" || visit_url("account_tattoos.php").contains_text(gif) || !have_outfit(regalia))
	{
		if(regalia != "" && !have_outfit(regalia)) print("autokol: Nemesis: not all of the " + regalia + " is held, so there's no tattoo to collect.", "blue");
		set_property("autokol_nemesisTattoo", life);
		return false;
	}
	string artist = "place.php?whichplace=town_wrong&action=townwrong_artist_quest";
	if(get_property("questM02Artist") == "unstarted")
	{
		visit_url("place.php?whichplace=town_wrong&action=townwrong_artist_noquest&getquest=1");
		if(get_property("questM02Artist") == "unstarted")
		{
			print("autokol: Nemesis: the Pretentious Artist didn't give his quest, so no " + regalia + " tattoo.", "red");
			set_property("autokol_nemesisTattoo", life);
			return false;
		}
	}
	if(get_property("questM02Artist") != "finished")
	{
		location[item] tools = {
			$item[pail of pretentious paint]: $location[The Sleazy Back Alley],
			$item[pretentious palette]: $location[The Haunted Pantry],
			$item[pretentious paintbrush]: $location[The Outskirts of Cobb's Knob]
		};
		foreach tool, zone in tools
		{
			if(item_amount(tool) > 0) continue;
			string[int] f = split_string(get_property("autokol_nemesisArtistTurns"), ":");
			int spent = count(f) == 3 && f[0] == life && f[1] == tool.to_int().to_string() ? f[2].to_int() : 0;
			if(spent >= 40)
			{
				print("autokol: Nemesis: 40 turns in " + zone + " turned up no " + tool + ", so no " + regalia + " tattoo.", "red");
				set_property("autokol_nemesisTattoo", life);
				return false;
			}
			set_property("autokol_nemesisArtistTurns", life + ":" + tool.to_int() + ":" + (spent + 1));
			autokol_nemesisSay("the Pretentious Artist's " + tool + " in " + zone + ", so he'll give the " + regalia + " tattoo.");
			return autoAdv(zone);
		}
		visit_url(artist);
		if(get_property("questM02Artist") != "finished")
		{
			print("autokol: Nemesis: the Pretentious Artist didn't take his tools back, so no " + regalia + " tattoo.", "red");
			set_property("autokol_nemesisTattoo", life);
			return false;
		}
	}
	outfit(regalia);
	visit_url(artist);
	boolean got = visit_url("account_tattoos.php").contains_text(gif);
	print("autokol: Nemesis: " + (got ? "the " + regalia + " tattoo is ours." : "the Pretentious Artist didn't give the " + regalia + " tattoo."), got ? "blue" : "red");
	set_property("autokol_nemesisTattoo", life);
	return false;
}

// ---------------------------------------------------------------- the driver
// Whether the Nemesis still has something for autokol_nemesisStep to do: the quest itself (auto_nemesisInRun, the one
// setting for the whole Nemesis), then the hand-in and the tattoo.
boolean autokol_nemesisWanted()
{
	if(!autokol_nemesisInRun()) return false;
	if(internalQuestStatus("questG04Nemesis") < 999) return true;
	string life = my_ascensions().to_string();
	return get_property("autokol_nemesisHandIn") != life || get_property("autokol_nemesisTattoo") != life;
}

// What a step that could do nothing was waiting on: the quest's step, the island's map and Beaten Up. The turn loop
// asks again when it changes.
string autokol_nemesisWaitingOn()
{
	return get_property("questG04Nemesis") + "/" + item_amount($item[secret tropical island volcano lair map]) + "/" + (have_effect($effect[Beaten Up]) > 0);
}

// One step of the Nemesis after the King. True when it spent a turn or moved the quest on, so it is worth calling
// again; false when the Nemesis has nothing to do for now, with the reason said. Never true without one or the other:
// autokol's turn loop stops after thirty turns in a row with no adventure.
boolean autokol_nemesisStep()
{
	// what autoscend's loop does before its tasks: the statement back to its baseline and the turn's switches cleared.
	// Its loop no longer runs after the King, and its Sorceress fight leaves auto_disableAdventureHandling on, which
	// turns the pre-adventure script into a no-op.
	resetState();
	if(handling_choice() && last_choice() == 1597)
	{
		autokol_nemesisSay("the Hoverboard Warning is open, and no script answers it (it leads to the board exploding). The Nemesis waits for it.");
		return false;
	}
	int status = internalQuestStatus("questG04Nemesis");
	if(status >= 999)
	{
		autokol_nemesisHandIn();
		return autokol_nemesisTattoo();
	}
	if(status < 17) return autokol_nemesisTask();		// the Legendary Epic Weapon and the cave, as in the run
	item map = $item[secret tropical island volcano lair map];
	if(status < 26)
	{
		if(item_amount(map) == 0)
		{
			autokol_nemesisSay("the assassins haven't all come yet (they find us as we adventure); the last one drops the island's map.");
			return false;
		}
		// the map is the boat: no pirate ship needed since 2015
		use(1, map);
		visit_url("volcanoisland.php");
		cli_execute("refresh quests");
		if(internalQuestStatus("questG04Nemesis") >= 26)
		{
			print("autokol: Nemesis: landed on the secret tropical island volcano lair.", "blue");
			return true;
		}
		autokol_nemesisSay("the map didn't get us to the island (the quest is at step " + internalQuestStatus("questG04Nemesis") + ").");
		return false;
	}
	if(status == 26) return autokol_nemesisIsland();
	if(status == 27) return autokol_nemesisMaze();
	return autokol_nemesisFinalFight();
}
