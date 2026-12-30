# AskBot 1.16.0

**New**
- `/ab what's low on the AH`: what you can make that has at most half as many listed as usual and sells for at least 10% more than its mats cost, after the AH cut. It shows how many are listed, how many usually are, and the profit now and at the usual price. `/ab what should I craft to sell` works too, and `/ab low supply tailoring` looks at one profession. It needs AHDB (Auction House DataBase) and a few scans of the AH, and says when your last scan is over an hour old.
- AskBot records what you sell to vendors, for things you crafted or bought on the AH. Buying it back undoes it. `/ab sales` shows the week's total, and those items no longer count as ones you still have.
- `/ab vendored linen bags` takes off the ones you sold before this version: all but what's in this character's bags and bank. `/ab sold 20 linen bags to a vendor` takes off a set number.

**Fixed**
- A sale whose mail came without the item's name could be recorded as a different item. AskBot now finds it from what you posted, and corrects the ones already recorded where it can.
- A profession this character doesn't have (dropped, or another player's that you looked at) no longer stays in its recorded ones.

Version 1.15.0 was never released: its changes are all here.

A /reload is enough after updating.

Recipe data: ForeverRecipes 2.15.8 (unchanged). Farm data: forever-db 2026.12.23.309 (unchanged).

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).

# AskBot 1.14.0

**New**
- Ask what any mob drops: `/ab what does Defias Pillager drop` lists its drops with their chance and price, its best rare drops, what skinning it gives, and where most of them are. For elites and rares you get what Questie knows.
- Typos are fine. If AskBot can't find a name, it answers for the closest one and says so: `/ab where can I mine coper` shows copper.
- `/ab nearest mailbox`, with a pin.
- `/ab how much xp to level`: what's left, your rested XP, and about how many kills and minutes that is, going by your own recent kills.
- `/ab what level is Deadmines`: the levels of a dungeon, zone, mob, item or quest.
- `/ab what can I craft`: what the mats in your bags make and how many times, best for skill-ups first.
- `/ab how long to Stormwind` and `/ab how far is Darkshore` give the travel time and the quickest way.
- When AskBot has no answer, it suggests up to three questions to try instead.
- `/ab missed` lists your questions it couldn't answer. The list stays on your PC, and `/ab missed clear` empties it.
- AskBot saves each farming session of 10 or more solo kills: where, how long, and the loot and XP. The planner (in the GitHub repository) can show them. They stay in AskBot's saved settings on your PC.

**Fixed**
- "How to get to" a person looked for the wrong name and found nothing.

Restart the game after updating: a /reload doesn't pick up the new files.

Recipe data: ForeverRecipes 2.15.8 (no recipes changed). Farm data: forever-db 2026.12.23.309 (unchanged).

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).

# AskBot 1.13.0

**New**
- Farms for vendor gold: `/ab best vendor farm` and `/ab where should I grind for vendor gold` count only coin and what vendors pay, whatever the auction house says.
- AskBot notes what each of your characters wears, and their skills and finished quests, when you log out or /reload. The planner's Upgrade Finder (in the GitHub repository) uses it to work out the best set each could wear. It stays in AskBot's saved settings on your PC.

**Fixed**
- Gear upgrades: hit and crit were overrated by 10 to 14 times, so gear with either looked far better than it is. Forever gives them as ratings, and AskBot read each point as 1%. Some of your suggestions will change.
- Gear upgrades: hit and crit now count for caster specs too.
- Gear upgrades: attack power that only works against beasts or undead no longer counts as ordinary attack power.
- `/ab prep stockades` works, as well as `/ab prep for stockades`.

Recipe data: ForeverRecipes 2.15.5 (unchanged). Farm data: forever-db 2026.12.23.309 (unchanged).

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).

# AskBot 1.12.0

**New**
- Ask where to farm. `/ab best farm` lists the best gold farms near your level, `/ab where should I grind` the best spots for XP and for gold, and `/ab farm Wool Cloth` the best places for one item. Each comes with a pin and the travel time.
- The answers use your own speed. AskBot times your kills while you're solo in the open world, and once it has 5 it works out gold and XP an hour from your pace instead of a guess. What you loot counts towards the drop chances too.
- Drops are valued at your auction house's prices with AHDB (Auction House DataBase) installed, and at vendor prices without it.
- `/ab farm` shows how your session is going: seconds a fight, seconds from kill to kill, and kills and gold an hour. `/ab farm reset` starts again.
- Kills with food, elixirs, world buffs or other players' buffs on are kept apart, so a buffed run doesn't change your usual pace.
- Don't want your kills timed? Switch off "Time my kills" in the options.

**Changed**
- Hunter pets: 62 more beasts that teach abilities, and updated details for many others, from TrueshotLodge 1.60.1.55.
- `/ab status` shows which version of the farm data AskBot has.

**Fixed**
- Routes between the Wetlands and Loch Modan or Dun Morogh go through Dun Algaz. Before, they went straight over the mountains, so they looked much quicker than they are.
- A route with a long run to a boat or zeppelin now says so ("run to ...").

The farm data comes from forever-db by Fatedfr, with loot counts by the Drop Tables contributors. Thank you both. It's built in, so you don't need that addon.

Recipe data: ForeverRecipes 2.15.5 (unchanged). Farm data: forever-db 2026.12.23.309.

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).

# AskBot 1.11.1

**Fixed**
- Dungeon levels match Forever. They now come from each dungeon's quests, the way Questie's Journey shows them: Scarlet Monastery is 33-38, not 20-36. Before, they came from AtlasLoot, which has the original game's levels and showed the minimum level to enter as the bottom of the range. This affects "dungeons", "next dungeon", "what do I need before <dungeon>", "<dungeon> loot" and gear upgrades from dungeons. Dungeons with no quests use AtlasLoot's recommended range.

Recipe data: ForeverRecipes 2.15.5 (unchanged).

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).

# AskBot 1.11.0

**New**
- Ask the way to a dungeon: "get to Wailing Caverns", "how do I get to WC", "getting to Ruins of Lordaeron" (or "RoL"). You get the quickest route to the entrance, with a pin. It takes the dungeon's full name or its usual short name.
- "What is my next dungeon" (or "next dungeon") lists the dungeons for your level, the same as "dungeons".
- More ways to ask for a route: "get to", "getting to", "get me to", "going to", "how can I get to", "how do I reach", "path to", "directions for".

**Fixed**
- Routes take a boat or zeppelin on your own continent when it's quicker, such as Menethil Harbor to Southshore or Grom'gol to Undercity. Before, a place on the same continent was always a straight ride or flight.

Recipe data: ForeverRecipes 2.15.5 (no recipe changes from 2.15.4).

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).

# AskBot 1.10.4

**Changed**
- Recipe data updated from ForeverRecipes 2.12.0 to 2.15.4: one new recipe (Centaur Hoofwarmers, Leatherworking) and 42 changed, mostly high-level Alchemy elixirs, potions and flasks, plus some Blacksmithing, Engineering, First Aid and Cooking.

Recipe data: ForeverRecipes 2.15.4.

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).

# AskBot 1.10.3

**Fixed**
- Craft costs on the My sales page no longer count mats you bought and then sold again. Herbs bought cheaply and resold stayed on AskBot's list of what you'd paid for, so later crafts were charged for them at old prices (Elixir of Ogre Strength showed 2s 14c each instead of about 1s 35c). A sale now takes those mats off the list, oldest first. Costs AskBot has already recorded aren't changed.

**Changed**
- A price check in Auctionator (putting an item in its Sell tab, or a search) now counts as the newest price when it's later than your last AuctionDB scan. Before, a scan earlier the same day won, because Auctionator only keeps the day of a price. This affects tips, price answers, the junk check and tooltips; the My sales page still uses AuctionDB's scans.

Recipe data: ForeverRecipes 2.12.0 (unchanged).

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).

# AskBot 1.10.2

**Fixed**
- Quest rewards that Questie's data doesn't list (many of Forever's new ones, such as Replica Crescent Necklace) now get an answer. AskBot notes each quest's rewards as you see them, in a quest giver's window or your quest log, and remembers them for all your characters. Linking such an item then says which quest rewards it. A quest you've already handed in is only learned once you see it again, for example on an alt.

Recipe data: ForeverRecipes 2.12.0 (unchanged).

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).

# AskBot 1.10.1

**Changed**
- Junk selling keeps outgrown gear with fire, frost, nature, shadow, arcane or holy resistance on it (a set you keep for a fight), and the merchant line lists it as kept. Gear your class can't wear still sells.

Recipe data: ForeverRecipes 2.12.0 (unchanged).

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).

# AskBot 1.10.0

AskBot is easier to find your way round: a window to ask from, and answers on item tooltips. The new hints start off; the tooltip lines can be switched off in `/ab options`.

**New**
- **The Ask window:** click the spyglass by the minimap (or type `/ab` on its own, or use the addons button where your client has one). Type a question, or pick one of the example questions by topic; your recent questions are there too. Examples with a part to fill in ("who gives [quest]") go in the box with that part selected, so you can type or shift-click a link over it. Right-click the spyglass for options, drag it round the minimap, or hide it with `/ab minimap off`.
- **Item tooltips:** gear says whether it's an upgrade for your spec (*upgrade, +12% for Arms*, *not an upgrade (-5%)*), scored with its random suffix. Items from only a few places say where: *Drops from Charlga Razorflank (Razorfen Kraul) 15%*, *Drops from trash mobs in Razorfen Kraul*, *Sold by Thread Seller (Stormwind City)*, *Made with Leatherworking 90*.
- **Crafted items:** asking about an item a profession makes (a link, or "where can I get X") says which profession, at what skill and how far you are, where to learn the recipe, and links the mats, instead of "Questie doesn't know where to get it".
- **Skinning here:** `/ab skinning here` (or `skinning in Darkshore`) lists every beast in your skill-up range in that zone, highest level first, each with a pin on its thickest spot and how many are around it. `/ab where can I level skinning near me` lists zones quickest to reach first.
- **Hints** (`/ab hints on`, or one by one in `/ab options`): the best zone to quest in when you level up, grey quests in your log when you enter a zone, and when your Skinning reaches a higher beast level. One line each, with links.

**Fixed**
- Skinning pins go to a spot thick with beasts in your range, not to the nearest stray one among lower mobs; beasts that only reach your range at their top level count for less and are listed last.
- Skinning no longer sends you to crabs (crawlers can't be skinned), or to "Cat 7-30", a placeholder in Questie's data.

Recipe data: ForeverRecipes 2.12.0 (unchanged).

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).

# AskBot 1.9.0

Your settings don't change: if junk selling or the login sales tips are on for you now, they stay on.

**New**
- `/ab help` lists topics you can click (levelling, quests, items, gear, professions, auction house and more), each with example questions; `/ab help gear` types one. `/ab version` says which AskBot you have, and `/ab status` shows it too, with AHDB.
- Junk selling names what it sold: "Sold 5 junk items for 1g 2s: [Linen Cloth] x12, ..."
- Junk selling is split into kinds you tick in `/ab options`: grey items, outgrown food and drink, and gear you can't use or have outgrown. Gear with a use (a Use: line, fishing, riding or speed effects, no stats at all) is never sold, and the merchant line lists what was kept.
- New settings: login sales tips, and recording your auction history. The Settings panel has sections.
- For new installs, junk selling and the login sales tips start off, and AskBot says hello once with where to start.
- Recipe data updated to ForeverRecipes 2.12.0: 27 recipes Forever removed are gone, and 281 have new reagents, skill levels, costs or specialisations. `/ab status` says if you have a newer ForeverRecipes than AskBot was built with.

**Fixed**
- Typed names with an apostrophe are found: `/ab who gives Gryan's Medal`, `/ab price of Corsair's Overshirt`.
- `!ask` no longer answers your sales, your sales tips or your quest log for someone else, and they can't turn your tips off.
- Two alike "Auction won" mails (10 + 10 Kingsblood) are both recorded, so crafts from them are costed right.
- Make tips can't be fooled by a price spike.
- Answers to someone outside your group (a whisper) no longer say "nearest you"; "where can I get X" says "anything called" when nothing matches.

**Planner (in the GitHub repository)**
- Profession Planner: the cost counts only the products left at the end; products a later step used up were counted as if sold.
- My sales: each sale is costed from what you bought or made before it, oldest first; the Profit card says how much of it is from items with no recorded cost; income, profit and cash profit per day, click a day to see only it; "All time" starts at your first entry.

---

[![Support AskBot on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20AskBot-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/mpannell) Enjoying AskBot? You can [support it on Ko-fi](https://ko-fi.com/mpannell).
