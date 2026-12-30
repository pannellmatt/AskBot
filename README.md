# AskBot

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell)

**Ask it instead of alt-tabbing: where things are, what to do next, what to sell.**

AskBot answers the questions you'd normally alt-tab to a database site for, without leaving the game. Type a question, get the nearest answer for *your* character, and click once to put a waypoint on it.

```
/ab where is my nearest skinning trainer
AskBot: Nearest Skinning trainer:
  Helene Peltskinner <Skinning Trainer> - Stormwind City 71.6, 62.8 (~2 min, fly Westfall > Stormwind City) [pin]
```

Built for **World of Warcraft: Forever**.

**Or don't type at all:** click the spyglass by the minimap (or type `/ab` on its own) for the Ask window. It has a question box (shift-click an item or quest into it) and clickable example questions by topic. Answers still appear in chat.

![The Ask window: a question box and example questions by topic](media/screenshots/ask-window.png)

**And on every item tooltip:** whether it's an upgrade for your spec, and where it drops or who sells it (see [Item tooltips](#item-tooltips)).

---

## What you can ask

**Typos are fine:** when a name isn't found, AskBot answers for the closest one and says so: *Showing copper for "coper"*.

### Levelling helper
- `/ab where should I quest next?`: the best zones for you right now, then the nearest quest givers.
- `/ab quickest route to Loch Modan` (or `how do I get to`, `fastest way to`, `directions to`): the quickest way to the zone's flight master (else its inn or a quest giver there), using your hearthstone, known flight paths, boats and zeppelins. `/ab how long to Stormwind` and `how far is …` give the same answer.
- `/ab how much xp to level` (or `how long to level`, `rested xp`): what's left to the next level, your rested XP, and about how many kills and minutes that is, going by your own recent kills.
- `/ab what level is Deadmines` (or `Westfall`, `Hogger`): the levels of a dungeon, zone, mob, item or quest.
- `/ab where should I level` (or `which region should I level in`, `best place to level`, `/ab zones for level 25`, `/ab where should I go at 24`): the zones with the most XP from quests *you* can still take within two levels of yours (plus the ones in your log), with the XP total, each with the quest giver to head for and, for zones you're not in, the flight path in its busiest town (marked "not learned" if you don't have it). Worked out from Questie's data and your own progress, not a fixed levelling guide. Town names appear once you've opened a flight map that shows them.
- `/ab levelling plan to 35` (or `leveling route to 35`, `how do I get to level 35`, `/ab level plan` for the next five levels): a route from your level to the target, one line per stop: the zone and its main quest giver, or a dungeon with its quest chain. Worked out quest by quest from Questie's data and your progress, with quest XP scaled to the level you'll be and follow-up quests opening as the plan does their lead-ins. Dungeons count only their quests' XP (dungeon mobs give none on Forever) and come in once you're at the level for most of their quests. It's an estimate: vanilla's XP needed per level, about 7 minutes a quest, and fixed allowances for travel.
- `/ab what should I do?` (or `what's next`, `what now`): one line each for your nearest hand-in, your nearest objective, the nearest new quests, a better zone if you're not in it, and a dungeon for your level.
- `/ab my quests`: everything in your quest log that's ready to hand in, then the nearest unfinished objectives across all your quests.
- `/ab hand in route`: every quest that's ready to hand in, as a route that always goes to the nearest stop next.
- `/ab which quests should I abandon` (or `/ab tidy quest log`): grey quests, quests that need a group (elite, dungeon) and quests whose next step is far away.
- `/ab best quests` (or `which quests give the most xp`): the quests in your log and the nearest ones you can pick up, ranked by XP per minute. The XP is Questie's real Forever figure for your level. The minutes are a rough estimate: travel to the quest giver, the objectives (kills, items that drop, things to click, what you've already done) and the walk back. Quests well above your level are left out.
- `/ab quests near The Grizzled Den` (or `what else can I do near …`): other quests whose objectives are in the same spot, ones to pick up (with their XP and a pin on the giver) and ones already in your log. Asking who gives a quest also adds a "Same area:" line, so you can grab them together.
- `/ab what quests take me to Ironforge` (or `quests that go to …`): quests in your log and ones you can pick up whose turn-in, or the nearest place to do an objective, is in that zone, plus a "Coming up" line for ones that open within two levels or after an earlier quest.
- `/ab kill only quests here` (or `kill quests`): quests in the zone you're in whose only objectives are killing mobs, nearest giver first, plus the ones in your log with mobs here. `/ab kill and loot quests` adds quests where you bring items that only mobs drop.
- `/ab what reagent quests are in my level range` (or `reagent quests`, `ah quests`): quests in your log and ones you can pick up whose only objectives are items that mobs drop, at least some of them crafting reagents you can buy on the auction house instead. Each shows how many of each item to buy (after what's in your bags and bank), anything you still have to farm, the cost and where to hand it in: your log first, then best XP per gold *(prices with Auctionator)*. It ends with one shopping list for all of them, each item's count added up, with the total. Add `log` (`ah quests in my log`) to list only quests you already have.
- `/ab cost to complete [quest]` (shift-click the quest, or type its name): what's left to buy for a quest's items, the price of each, the total, and where to get and hand in the quest.
- `/ab quests here`: quests you can pick up, nearest first, grouped by who gives them and coloured by difficulty, with their XP. Completed quests, missing prerequisites, quests for other classes and grey quests are all left out. With Questie installed AskBot uses Questie's own checks, including its list of quests that aren't really available; without it, AskBot makes the same checks itself but doesn't have that list.
- `/ab dungeons` (or `/ab dungeons for level 25`): dungeons that suit your level, with entrance pins and a link to their loot *(with AtlasLoot)*.
- `/ab what do I need before Deadmines` (or `/ab SFK quests`, `/ab prep for Gnomeregan`): the dungeon's entrance and the quests to pick up before you go, grouped by quest giver. Quests for later levels, quests that aren't available yet (with links explaining why) and the dungeon's quests your group already has are listed too. Class quests with an objective inside count. Short names such as VC, SFK, BFD, RFK and ZF work.
- `/ab rogue lockpicking quests`: your faction's rogue quests with a lockbox to open (Alther's Mill, Tools of the Trade, Plundering the Plunderers, Klaven's Tower, Mission: Possible But Not Probable), each marked done or in your log, or with the first quest still to do in its chain and a pin on its giver.
- `/ab rares`: the nearest rare and rare-elite mobs, with their levels.
- `/ab what skills can I learn` (or `what can I train`, `spells I can learn`, `skills available`): class spells ready to train at your level with the total cost, a pin on the nearest class trainer, and what comes at your next training level. AskBot reads the list from your class trainer's window, so open it once first; spells you learn are ticked off.

### Where's the nearest...?
Profession and class trainers, weapon masters, pet trainers, flight masters, innkeepers, bankers, auctioneers, stable masters, repair vendors, any vendor and mailboxes. Only NPCs friendly to your faction are shown.

- `/ab where is my nearest skinning trainer`
- `/ab nearest fp`
- `/ab where's my class trainer`
- `/ab closest inn`
- `/ab where is my nearest vendor` (or `merchant`)
- `/ab what weapon master teaches bows` (or `where do I learn daggers`, `weapon master for 2h swords`): only the weapon masters who teach it. `/ab nearest weapon master` lists what each one teaches. AskBot starts from Classic's lists and remembers what a weapon master's training window shows.

### Quests
Shift-click a quest into the command, or type its name.

- **A quest in your log:** the nearest place for each objective you haven't finished, then where to hand it in.
- **A quest you don't have:** who gives it, with its level and XP, and other quests whose objectives are in the same spot.
- **Gaps in Questie's data are filled in:** mobs inside dungeons point to the entrance, quest items you've lost point to whoever hands them out, and class quests get community locations where Questie has none, e.g. the Moonkin Stone for the druid bear form, the warlock summoning circles, and Forever's new shaman Call of Water spots. These are marked *(community info)*.

**Quest chains:** when a quest you expect isn't showing up, it's usually waiting on an earlier one.
- `/ab what do I need before [quest]` (or `how do I unlock`, `why can't I get`, `[quest] prereqs`) lists the earlier quests you haven't done, in order, with where to pick up the first one. It also mentions optional lead-in quests.
- `/ab what comes after [quest]` lists what a quest leads to, and whether you can take it yet.

**Reputation:** `/ab quests for Stormwind rep` (or `Argent Dawn rep quests`, `how do I get rep with Timbermaw`) shows your standing, the faction's quests in your log, the nearest givers of ones you can take now with how much reputation each gives, and ones for later levels. Short names such as SW, IF, Org, UC, TB and AD work.

**Items that start quests:** `/ab quest starters` lists quest-starting items in your bags, then ones that drop near you for quests at your level. Asking about an item that starts a quest says so.

Examples:
- `/ab [The Defias Brotherhood]`
- `/ab who gives Bounty on Murlocs`
- `/ab turn in [Hilary's Necklace]`

### Items
Vendors that sell it, mobs and objects that drop it, quests that reward it, and items that contain it.

- `/ab where can I buy Coarse Thread`
- `/ab where does Linen Cloth drop`
- `/ab where can I get [shift-clicked item]`
- `/ab [shift-clicked item]` on its own does the same, and for gear also says whether it's an upgrade.
- `/ab target`: asks about whatever you have targeted.
- **Crafted items** say which profession makes them, at what skill (and how far you are), where to learn the recipe, and link the mats: *Fine Leather Boots is made with Leatherworking 90 (you have 35, 55 to go), from [Pattern: Fine Leather Boots]. [mats]*

### Item tooltips
Mouse over any item for up to two AskBot lines (switch them off in `/ab options`):
- **Gear:** *upgrade, +12% for Arms*, *not an upgrade (-5%)* or *your class can't use Plate*, scored for your spec against what you're wearing, random suffixes ("of the Bear") included, with *(at 25)* when you can't wear it yet.
- **Where it comes from**, when only a few places have it: *Drops from Foreman Grills (Westfall)*, *Drops from Charlga Razorflank (Razorfen Kraul) 15%*, *Drops from trash mobs in Razorfen Kraul*, *Sold by Thread Seller (Stormwind City)*, or *Made with Leatherworking 90*. Common items (Linen Cloth drops from hundreds of mobs) get no line.

AskBot doesn't add a price line: Auctionator already does.

![An item tooltip with AskBot's lines: upgrade, +45% for Feral; drops from trash mobs in Razorfen Kraul](media/screenshots/tooltip-dungeon-upgrade.png)

### Gear upgrades
AskBot compares what you're wearing with gear you can get soon: rewards from quests in your log or that you can take within two levels, dungeon drops near your level *(with AtlasLoot)*, and gear on the auction house *(with Auctionator)*. It shows the best upgrade for each slot and where to get it.

- `/ab upgrades` (or `what gear should I get`, `better weapon`, `upgrades legs`, `upgrade daggers`: a weapon type such as daggers, swords, axes, maces, staves, bows or wands)
- `/ab what boss drops are good for me` (or `upgrades from dungeons`, `upgrades from quests`, `AH upgrades`): one kind of source only. The dungeon version also ranks dungeons by how many upgrades they hold.
- **Your spec** comes from your talents. Before you've spent any (or when two trees are close), AskBot uses a common levelling spec and says so, e.g. *for Warrior (no talents yet, scored as Arms)*. Name a spec to override it: `/ab upgrades as tank`, `I'm a feral druid, what gear should I go for`.
- **Not usable yet?** Items you'll be able to use within two levels are still listed, marked e.g. *(at 26)*, *(Plate Mail at 40)* or *(train Two-Handed Axes)* with a link to the nearest weapon master.
- `/ab is [item] an upgrade?` (or `is Militia Leggings better`, `should I use [item]`, `[item] upgrade as tank`): one item against what you're wearing, e.g. *+35% over [Worn Leggings]*, or why your class can't use it.
- `/ab anything in my bags an upgrade?` (or `any upgrades in my bags`, `bag upgrades as tank`): every piece of gear in your bags that beats what you're wearing, biggest gain first.
- **Junk selling** *(off until you switch it on in `/ab options`)*: when you open a merchant, AskBot sells the kinds of junk you tick: grey items and food and drink 10+ levels below you (both ticked when you switch it on), and weapons and armour your class can't use or has outgrown (5+ levels below you and not an upgrade for any of your specs; tick it separately), bound or not. Gear with a "Use:" effect, an "Equip:" effect for fishing, gathering, riding, speed or breathing, or no stats at all (fishing hats, Carrot on a Stick, gadgets) is never sold, nor is outgrown gear with fire, frost, nature, shadow, arcane or holy resistance on it, and the merchant line lists any it kept. It keeps anything the AH pays clearly more for (1.5x the vendor price and 1s more, after the 5% cut) and lists it, keeps greens and blues with no AH price yet, and never sells profession tools, fishing poles, potions, quest items or epics. Hunters keep their meat (pet food), whatever its level or quality. The first 12 sell straight away (all buyable back), named in one chat line; a [sell] link sells the next 12.
- **Rare alerts:** when you enter a zone, AskBot says if a rare mob near your level there can drop an upgrade for you, with a pin. Turn it off in `/ab options`.
- Items are scored with simple stat weights per spec, so treat the list as a guide. Bonuses that only appear as "Equip:" lines (spell damage, attack power, hit, crit, mana regen) are read from the item's tooltip. `/ab debug item [item]` shows an item's stats and score.

### Mining, herbs and fishing schools
The nearest node, the zones with the most nodes, and whether your skill is high enough (coloured like the game's skill-up colours).

- `/ab where can I mine copper` (or `/ab copper ore`, `/ab tin nodes`); add a zone to stay in it: `/ab tin loch modan`, `/ab copper in elwynn`
- `/ab Peacebloom` (or `/ab where can I pick Kingsblood`)
- `/ab where should I mine` / `/ab where should I level herbalism`: the best node for your current skill, and what opens up next.
- `/ab where should I level lockpicking` (or `/ab lockpicking`, `footlockers`; `/ab lockpicking 45` tells AskBot your skill): for rogues, the nearest footlockers that give you skill-ups (coloured like skill-ups), the zones with the most of them and what opens up next, then the mob level to pick pockets at for the best lockbox for your skill and where those mobs are. Lock skills start as vanilla's numbers (shown with "~"); mouse over a footlocker or a lockbox and AskBot saves the real number from its tooltip. Forever doesn't list Lockpicking with your skills, so AskBot reads your skill from the "Your skill in Lockpicking has increased to N" message.
- `/ab pet upgrades` (or `what can my pet learn`, `what should I tame`): for hunters, what your pet can learn next. Ranks you already know say "teach it in Beast Training". Others name the best beast to tame for the highest rank your pet's level allows, within your level: verified tames first, then not elite, then nearest, with a pin. Each line shows the training points (red if your pet hasn't enough free) and the next rank's pet level, plus the pet trainer's skills (Growl, Great Stamina, Natural Armor, resistances). With your pet stabled, it uses the last pet it saw. `/ab pet upgrades for cat` (or `what can a cat learn`) plans for a new pet of any family at your level.
- `/ab sales` (or `my sales`): your auction house results for the last 7 days across all your characters: units sold, income after the cut, expiries, what you posted and bought, and your top items. AskBot records what you post, and sales, expiries and purchases as you take their mail. The full history is on the planner's My sales page (`planner/sales.html`). That page isn't in the CurseForge, WowUp or GitHub release zip: it needs a copy of the repository from GitHub, Windows, LuaJIT, and ForeverRecipes plus AHDB installed (see `planner/README.md`).
- `/ab vendored linen bags`: AskBot records what you sell to vendors, if you crafted it or bought it on the AH. This takes off ones it missed: all but what's in this character's bags and bank. `/ab sold 20 linen bags to a vendor` takes off a set number.
- `/ab what should I sell` (also at login when something stands out, if you tick "Sales tips at login" in `/ab options` or type `/ab sales tips on`): items you've sold before that are priced well above usual on the AH today (25%+), and crafts whose product sells for well over today's mats (25%+ after the cut): crafts any of your characters has made before, and recipes they know that turn mats into mats (bars, bolts, leather). Another character's craft says which one ("Make [Bronze Bar] on Protect"); each character's recipes are remembered from its last login. `/ab sales tips off` stops the login message. Recording can be switched off in `/ab options` ("Record auction history").

- `/ab where should I grind`, `/ab best farm`, `/ab best vendor farm`, `/ab farm Linen Cloth`: the best places near your level for XP, for gold, or for one item, with a pin. They use your own kill times once 5 are recorded. Drops count at your auction house's prices from AHDB (Auction House DataBase), or at vendor prices without it (`/ab best vendor farm` and `/ab where should I grind for vendor gold` always count vendor prices only), and your own loot is blended in as you farm. The mobs, spots and drop chances are built in, from forever-db, as of AskBot's release.
- `/ab farm`: how this session's killing has gone: seconds a fight, seconds from kill to kill (looting, running and resting included), and kills and gold an hour. AskBot times kills while you're solo in the open world; `/ab farm reset` starts again. The planner's Grind and Farm pages use the same times. Each stretch of 10 or more kills in one zone is also saved, with its loot and XP, for the planner's My Farms page. Kills with an extra buff on (5 minutes or longer and not your own spell, such as food, elixirs or world buffs) are kept apart from your usual pace.

![Worth selling today: items priced well above usual, and a craft with a margin](media/screenshots/sales-tips.png)

### Professions
AskBot knows the recipes ForeverRecipes lists for Forever (camping recipes aside), including Forever's new ones: what it makes, its reagents, the skill it's orange, yellow, green and grey at on Forever, what trainers charge for it, the pattern, plan or formula that teaches it, and any specialisation it needs. This data comes built in, taken from **ForeverRecipes** 2.15.8 (you don't need it installed; if you have a newer ForeverRecipes, `/ab status` says so). About 45 recipes have no known trainer or recipe item; AskBot only suggests those once you know them. Open each profession window once so AskBot knows your skill and which recipes you've already learned.

- `/ab recipe for Linen Bag` (or `how do I learn …`, `pattern for …`, `where do I get the plans for …`): where to get the pattern, plan, formula or recipe: vendors, drops and quests, with pins. If no recipe item teaches it, a trainer does.
- `/ab what can I craft` (or `what can I make with tailoring`, `what can I cook`): what the mats in your bags make and how many times, best for skill-ups first. Click one for its mats.
- `/ab what's low on the AH` (or `what should I craft to sell`, `low supply tailoring`): recipes you know with at most half as many listed as usual, that sell for at least 10% more than their mats cost to buy, after the AH cut. Each shows how many are listed, how many usually are, and the profit now and at its usual price; best first by the lower of the two, as a price that has jumped soon comes down. *Needs AHDB with at least four scans.*
- `/ab mats for 5 Linen Bag` (or `what do I need to make …`, `shopping list for …`): each reagent with how many you have and how many to buy, vendor or AH prices *(with Auctionator)*, the total, and whether crafting beats buying the item.
- `/ab how do I level tailoring` (or `plan [Tailoring]`, `tailoring skill ups`, `cheapest leveling [Tailoring]`, `what should I craft`): the orange and yellow recipes at your skill, cheapest per skill point first (mats at full price, even ones in your bags; yellow recipes by their chance of a skill-up, shown as a %; trainer recipes you haven't learned, with the training cost; patterns to find last), then a plan to your skill cap (recipes by skill range, what to buy, and which mats you hold are worth selling instead, after the AH's 5% cut), when the trainer has new recipes, and a nudge at your skill cap. Mining and herbalism suggest the best nodes for your skill.
- `/ab [Tailoring] for profit` (or `most profitable tailoring`, `tailoring profit`): the crafts you know, or a trainer teaches at your skill, whose output sells for more than its mats cost to buy: AH price less the 5% cut (or a vendor's price if higher), with the profit each, whether it's still a skill-up, and a [list] of mats. Needs Auctionator prices. `/ab cost to craft [Linen Bag]` (or `how much to craft X`, `X crafting cost`) is the mats list with prices; add `from scratch` (or `ignoring bags`, `buying everything`) to price every mat as bought, ignoring what you hold. `/ab when can I learn [Iron Shield Spike]` (or `what skill for X`) says the skill a recipe needs, how far you are, what the trainer charges, and where to learn it. `/ab level [Tailoring] with profit` (or `... profitably`, `... AH`, `... and sell on the AH`) is the skill-up list and plan with each craft's sale price taken off its cost, so crafts that sell well rank first and the plan says what selling everything you make brings back. `/ab level blacksmithing vendor` (or `... and vendor everything`, `... vendoring`) is the safe version when the AH is swinging: only what vendors pay for what you make counts (that never changes), AH mats are priced at their usual price from AHDB rather than today's listing, and the plan shows the cost, what vendors pay back and the net. Mats whose AH price is swinging are marked "price unstable" in the Buy list. Shift-clicking a recipe from your profession window (`/ab [Blacksmithing: Bronze Shortsword]`) gives its mats, cost and profit; add `x3`, `from scratch`, or ask `where do I learn [recipe]`.
- **Skinning:** the highest level you can skin, and the zones with the most beasts in your skill-up range, each pinned on a spot where they're thick on the ground (*~11 around*). `/ab where can I level skinning near me` (or `nearby`, `closest`) lists those zones quickest to reach first. `/ab skinning here` (or `skinning in Darkshore`) lists every beast in your range in that zone, highest level first, each with its own pin; beasts only reaching your range at their top level are greyed. Beasts are recognised by name and corrected by what the game tells AskBot about mobs you target or mouse over; crabs (which can't be skinned) are left out.

![Skinning here: Darkshore's beasts in range, highest first, each with a pin](media/screenshots/skinning-here.png)

### Dungeon loot and drop rates *(with AtlasLoot)*
What a boss drops, with drop rates, plus a pin on the dungeon entrance.

- `/ab what does VanCleef drop`
- `/ab what does Defias Pillager drop` (or `Defias Pillager drops`): any ordinary mob's drops with their chance and price, its best rare drops, what skinning it gives and where most of them are. Elites and rares list what Questie knows they drop. This part doesn't need AtlasLoot.
- `/ab Deadmines loot`

### Prices *(with Auctionator)*
The auction house price, how old that price is, what vendors charge and what they pay.

- `/ab price of Linen Cloth`
- `/ab how much is [item] worth`

Ask at the auction house and AskBot checks the live price for you. Away from it, you get the price from Auctionator's last scan. AskBot also keeps a list of the items you've asked about: `/ab refresh prices` re-checks them all, straight away at the auction house or automatically the next time you open it, and tells you what changed. What vendors charge is recorded each time you open a merchant; until you've visited one that sells the item, it's an estimate (`~`).

With **AHDB** (Auction House DataBase, the `AuctionDB` addon folder) installed too, AskBot uses its price history so one overpriced listing can't fool you: anything you'd sell (profit lists, "sells for", junk to the AH) is valued at the lower of the latest price and the usual one (the 30-day median of each day's lowest price, once AHDB has seen it on 3 days; until then, the median of its last scans' lowest prices), prices show `usually X`, mats you'd buy during a spike are flagged `usually X`, `only N listed` warns when one or two listings set the price, and `price unstable` when the lowest price has swung a lot between scans in the last 2 days (a profit worked out now may be undercut before yours sells). AskBot takes whichever is newer of Auctionator's price and AHDB's last full scan, so you can turn off Auctionator's autoscan (its scan and AHDB's get in each other's way).

### NPCs by name
- `/ab where is Gryan Stoutmantle`

### Your group
- `/ab where is my party` (or `where is everyone`): where each group member is, nearest first, with travel time and a pin.
- `/ab where is Buddy`: one group member. For a guild member outside your group, the zone they're in (the game only gives addons exact positions for group members).
- Friends can ask too: `!ask where is my party member` answers from where *they* are.
- `/ab who has Red Linen Goods` (or `who needs …`): your progress and each group member's on a quest. Quest answers also add a "Group:" line when someone in your group has the quest. This uses Questie's party sync, so it needs Questie installed and only covers members who run it.

### Hints *(off until you switch them on)*
`/ab hints on` (or tick them one by one in `/ab options`) for one chat line, with links, when something changes:
- **Level up:** *Level 24: best zone now Redridge Mountains. [where should I level] [what should I do]*
- **Grey quests:** on entering a zone, when quests in your log have gone grey: *3 quests in your log are grey (little XP): [which quests should I abandon]*. Said again only when more go grey.
- **Skinning:** when you can skin a higher level: *Skinning 105: you can skin level 21 beasts now. [skinning here] [how do I level skinning]*

You don't have to type names exactly. Lower case, missing apostrophes and partial names all work. When AskBot isn't sure what you meant, it offers clickable "Did you mean" suggestions.

---

## Nearest means quickest

Answers are ranked by estimated travel time, not straight-line distance. AskBot compares walking (mounted from level 40) with flight paths, boats and zeppelins, and spells out the route when it isn't just a walk:

```
Jannok Breezesong - Teldrassil 56.0, 60.0 (~10 min, fly Westfall > Stormwind City,
  boat Stormwind Harbor > Auberdine, boat Auberdine > Rut'theran Village) [pin]
```

Open any flight master's map once and AskBot learns which flight paths your character knows, so it only plans routes you can actually take.

**Your hearthstone counts too.** Use it once (or set it at an inn) and AskBot learns where it goes. While it's off cooldown, any answer where hearthing saves a minute or more says so: *(~1 min, hearth to Auberdine)*. `/ab hearth` shows where it's set and when it's ready.

## Waypoints

Every answer has a **[pin]** link. The best answer is pinned automatically (you can turn that off), and you can click any other one. With **TomTom** installed you get its arrow; without it, AskBot uses the game's own map pin. `/ab clear` removes the pin.

**Everything at once:** put `show all` in front of a question (`/ab show all skinning trainers`, `/ab show all Copper Vein`, `/ab show all rares`) to put an icon on your world map and minimap for every place it finds, up to 200. Hover an icon for its name, click it to pin it; `/ab clear` removes them all.

## Let friends ask too

Friends don't need AskBot themselves. Switch sharing on (`/ab share guild on`, or `party` / `whisper`) and anyone can type in guild or party chat:

```
!ask where's the nearest flight master
[AskBot] Nearest Flight master:
Thor <Gryphon Master> - Westfall 56.6, 52.6 (71 yds, <1 min)
```

- **Where they are:** answers are worked out from the asker's position (exact for group members, their zone for guild members) and their class, so "my class trainer" means *their* class.
- **Pins for them too:** each answer carries the game's own `[Map Pin Location]` link, which anyone can click to put the spot on their map, no addon needed.
- **No spam:** it's off by default, answers are at most four lines, and there's a cooldown per person.
- **Several AskBots:** when more than one guild member runs AskBot, only one of them answers.
- **Questions about your own character:** "what should I do", "my quests", "hand in route", "tidy quest log", "quests here", "best quests", "quests near …", "quests that take me to …", gear upgrades, bag upgrades, skills to train, mats lists, profession skill-up plans and your hearthstone need the asker's own quest log, gear, bags or trainer list, so they only work with `/ab`. Your auction sales and sales tips (`my sales`, `what should I sell`, `sales tips on/off`) are yours alone: AskBot never answers them for anyone else.

## Settings

`/ab options` opens AskBot's page in the game's Settings, under AddOns (right-click the minimap spyglass also opens it):
- whether to pin the best answer automatically, and how many results to list (1-5)
- the minimap button, and AskBot's lines on item tooltips (both on)
- rare alerts when you enter a zone, and sales tips at login (off at first)
- hints on level up, for grey quests and for your skinning range (each off at first)
- selling junk at merchants (off at first) and what counts: greys, low food and drink, gear you can't use or have outgrown (off at first), and whether gear for your other specs is kept
- recording your auction history (on)
- timing your kills (on), for `/ab farm`
- which chats friends can `!ask` in

Without the Settings panel, `/ab options` lists them all in chat.

---

## Requirements

| Addon | Required? | What it adds |
|---|---|---|
| **QuestieDB** | **Required** | All NPC, quest and item locations |
| **HereBeDragons** | **Required** | Map coordinates and distances |
| Questie | Optional | Hides quests Questie knows are unavailable; group quest progress |
| TomTom | Optional | Waypoint arrow |
| AtlasLoot (Forever) | Optional | Boss loot tables, drop rates, dungeon gear |
| Auctionator | Optional | Auction house prices |
| AHDB (Auction House DataBase) | Optional | Price history: usual prices, spike and low-supply warnings, and what farmed drops sell for |

## The planner for Windows (optional)

A free program that works from your own game data, on your own PC: a profession planner, your sales history, where to grind and farm, and which gear to upgrade. AskBot doesn't need it.

**[Download the planner](https://github.com/pannellmatt/AskBot/releases/tag/planner-v0.4.0)**: get `AskBotPlanner.exe` and run it. It isn't signed, so Windows may warn you: choose *More info*, then *Run anyway*. To remove it, use Windows' Apps list.

- It needs the addons **ForeverRecipes** and **AHDB** (Auction House DataBase) with one full auction house scan saved, and **forever-db** by Fatedfr for the grind and farm pages.
- My Farms shows the farming sessions AskBot 1.14.0 or newer has saved.
- The Upgrade Finder knows what you wear only with AskBot 1.13.0 or newer; until then it compares with nothing.
- More about it: [planner/README.md](planner/README.md).

## Commands

| Command | Does |
|---|---|
| `/askbot <question>` (also `/ab`, `/ask`) | Ask a question |
| `/ab` | Open the Ask window (also the minimap spyglass) |
| `/ab help` | Topics to click, each with example questions (`/ab help gear` types one) |
| `/ab version` | AskBot's version |
| `/ab clear` | Remove the waypoint and any "show all" map icons |
| `/ab again` | Ask your last question again |
| `/ab history` | Your recent questions, as links |
| `/ab missed` | Your questions AskBot couldn't answer, as links (`/ab missed clear` forgets them). Kept in AskBot's saved settings on your PC. |
| `/ab hearth` | Where your hearthstone goes and when it's ready |
| `/ab status` | AskBot's version and what it has loaded (recipe data, AtlasLoot, Auctionator, AHDB) |
| `/ab forget flights` | Forget learned flight paths |
| `/ab refresh prices` | Re-check the prices you've asked about (needs Auctionator) |
| `/ab forget prices` | Clear that price list |
| `/ab options` | Settings |
| `/ab minimap on` / `off` | Show or hide the minimap button |
| `/ab hints` | How the hints stand; `/ab hints on` / `off` switches all three |
| `/ab share` | Who can ask with `!ask` (`/ab share guild on`, `party`, `whisper`; `on`/`off`) |

AskBot answers in whichever chat tab you type in, so you can give it a tab of its own.

---

## How it works, and its limits

- **No internet, no AI.** WoW addons can't go online, so AskBot reads the data your other addons already have: Questie's database for locations and quests, AtlasLoot for loot, Auctionator for prices. When those addons update, AskBot's answers improve with them.
- **Questions are matched by keywords.** AskBot understands the kinds of questions listed above, not anything you can type.
- **Travel times are estimates.** AskBot doesn't know about mountains or water in the way, and uses average waiting times for boats and zeppelins.
- **Drop rates** come from AtlasLoot and mostly cover dungeon and raid drops. Prices are only as fresh as your last Auctionator or AHDB scan.
- **Gaps in Questie's data.** A few quest items aren't placed by Questie (for example the Trial of the Sea Lion pendant halves). AskBot fills known gaps from public sources, marked *(community info)*, in `KnownLocations.lua`. If you find another, `/ab debug quest [quest link]` shows what Questie has for it. Open an issue with that output and the right location, and it can be added.

## Credits

AskBot stands on the shoulders of **Questie** and **QuestieDB** (data), **HereBeDragons** (map maths), **TomTom**, **AtlasLoot** and **Auctionator**. Thanks to their authors.

The farm answers' mobs, spots, drop chances, coin and vendor prices (`FarmTables.lua`) are made from **[forever-db](https://github.com/foreverfraddons/forever-db)** by Fatedfr (GPL-3.0), itself built on QuestieDB, VMaNGOS, cMaNGOS, AllTheThings, pfQuest and others. The loot counts in it are by **[Drop Tables contributors](https://github.com/valcheffnet/DropTables)** (CC BY-SA 4.0), changed by AskBot: blended with usual chances and trimmed to ordinary mobs. All notices are in `FarmTables-LICENSES.txt`.

Recipe data (`RecipeData.lua`) is baked from **ForeverRecipes** 2.15.8 by Ismail and contributors (GPL-3.0), which draws on WoW Forever client data and the [CMaNGOS Classic DB](https://github.com/cmangos/classic-db) (GPL-3.0). `tools/frbake.lua` rebuilds it when ForeverRecipes updates, and `tools/checkdata.lua` says when it is behind.

Hunter pet data (`PetData.lua`) is baked from [**TrueshotLodge**](https://github.com/chazlander/TrueshotLodge) by Chazlander (MIT): every pet ability rank and the beasts that teach it on WoW Forever, with player-verified tames. `tools/tslbake.lua` rebuilds it.

The planner's Upgrade Finder uses the item database of **[WoWSims Forever](https://github.com/wowsims/forever)** (MIT), and level 60 stat weights measured with it.

## License

AskBot is free software under the **GNU General Public License v3** (or later); see `LICENSE.md`. The loot counts in `FarmTables.lua` stay under CC BY-SA 4.0 (`FarmTables-LICENSES.txt`).

*AskBot is a fan-made addon and is not affiliated with or endorsed by Blizzard Entertainment.*

## Support

AskBot is free. If it saves you some alt-tabbing and you'd like to say thanks, you can [buy me a coffee on Ko-fi](https://ko-fi.com/mpannell). Bug reports and ideas are just as welcome: [open an issue](https://github.com/pannellmatt/AskBot/issues).
