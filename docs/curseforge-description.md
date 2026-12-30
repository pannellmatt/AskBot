# AskBot

**Ask it instead of alt-tabbing: where things are, what to do next, what to sell.** Built for **World of Warcraft: Forever**.

AskBot answers the questions you'd normally alt-tab to a database site for. Type a question and get the nearest answer for *your* character, with a pin you can click for a waypoint. Or click the spyglass by the minimap and pick a question.

![The Ask window: a question box and example questions by topic](https://raw.githubusercontent.com/pannellmatt/AskBot/main/media/screenshots/ask-window.png)

```
/ab where is my nearest skinning trainer
AskBot: Nearest Skinning trainer:
  Helene Peltskinner <Skinning Trainer> - Stormwind City 71.6, 62.8 (~2 min, fly Westfall > Stormwind City) [pin]
```

## What you can ask

- **The Ask window:** click the minimap spyglass (or type `/ab`): a question box and clickable example questions by topic, plus your recent ones.
- **Item tooltips:** whether gear is an upgrade for your spec, and where an item drops, who sells it or which profession makes it.
- **Levelling:**
  - `/ab where should I level`: the zones with the most quest XP for you right now. Group quests aren't counted.
  - `/ab levelling plan to 35`: a stop-by-stop route, including dungeon quest chains.
  - `/ab what should I do?`: your next hand-in, objective, new quests and dungeon.
  - `/ab how much xp to level`: what's left, your rested XP, and about how many of your kills that is.
  - `/ab what level is Deadmines`: the levels of any dungeon, zone or mob.
- **Nearest anything:** trainers, flight masters, inns, mailboxes, vendors, rares. "Nearest" means quickest to reach, counting flight paths, boats and your hearthstone.
- **Quests:**
  - who gives a quest, where the objectives are, and hand-in routes;
  - which quests to abandon;
  - dungeon prep: the quests to pick up before you go;
  - the cost to finish reagent quests from the AH.
- **Items and gear:**
  - what any mob drops, with chances and prices (`/ab what does Defias Pillager drop`);
  - where an item drops, or which profession makes it and where to learn the recipe;
  - upgrades for your slots;
  - junk selling at merchants, an option you can switch on: greys, outgrown food, and (if you want) gear you've outgrown, while keeping anything worth more on the AH.
- **Professions:**
  - the cheapest route to level a profession (vendor or AH mats);
  - where to mine, herb and fish;
  - where to skin: the best zones, or `/ab skinning here` for every beast in your range nearby, highest level first, each with a pin;
  - what the mats in your bags make (`/ab what can I craft`);
  - what you can make that's running low on the AH (`/ab what's low on the AH`, needs AHDB);
  - what's profitable to craft.
- **Auction house** *(with Auctionator / AHDB)*:
  - prices with their usual levels;
  - your sales history across all characters, on the AH and to vendors (`/ab sales`);
  - **what's worth selling or making today** (`/ab what should I sell`, or at login if you switch it on).
- **Farming and grinding:**
  - `/ab best farm`: the best gold farms near your level;
  - `/ab best vendor farm`: the same, counting only coin and what vendors pay;
  - `/ab where should I grind`: the best spots for XP and for gold;
  - `/ab farm Wool Cloth`: the best places for one item;
  - `/ab farm`: your session so far, with kills and gold an hour.

  AskBot times your own solo kills, so gold and XP an hour come from how fast *you* kill. Drops count at your auction house's prices with AHDB, or vendor prices without it.
- **Hunter pets:** `/ab pet upgrades`, with which beast to tame for each ability rank.
- **Hints** *(switch on with `/ab hints on`)*: the best zone when you level up, grey quests to drop, and when your skinning range goes up.
- **Let friends ask too:** `!ask where's the nearest flight master` in the chats you allow (`/ab share`), and AskBot answers from where *they* are.

Typos are fine: if AskBot can't find a name, it answers for the closest one and says so. `/ab help` gives example questions.

## Screenshots

![Item tooltip: upgrade, +45% for Feral; drops from trash mobs in Razorfen Kraul](https://raw.githubusercontent.com/pannellmatt/AskBot/main/media/screenshots/tooltip-dungeon-upgrade.png)

![Gear tooltip with AskBot's lines](https://raw.githubusercontent.com/pannellmatt/AskBot/main/media/screenshots/tooltip-lines.png)

![Skinning here: Darkshore's beasts in range, highest first](https://raw.githubusercontent.com/pannellmatt/AskBot/main/media/screenshots/skinning-here.png)

![Worth selling today](https://raw.githubusercontent.com/pannellmatt/AskBot/main/media/screenshots/sales-tips.png)

## Requirements

- **QuestieDB** and **HereBeDragons** (required).
- Optional: **Questie**, **TomTom** (waypoints), **AtlasLootClassic** (loot and drop rates), **Auctionator** and **AHDB** (Auction House DataBase; prices and price history).

## Credits

Farm data: [forever-db](https://github.com/foreverfraddons/forever-db) by Fatedfr (GPL-3.0), with loot counts by the [Drop Tables contributors](https://github.com/valcheffnet/DropTables) (CC BY-SA 4.0). Recipes: ForeverRecipes by Ismail and contributors. Hunter pets: [TrueshotLodge](https://github.com/chazlander/TrueshotLodge) by Chazlander. All built in, so you don't need those addons.

## Support

AskBot is free. If it saves you some alt-tabbing and you'd like to say thanks, you can [buy me a coffee on Ko-fi](https://ko-fi.com/mpannell).
Bugs and ideas: [GitHub issues](https://github.com/pannellmatt/AskBot/issues). Source: [github.com/pannellmatt/AskBot](https://github.com/pannellmatt/AskBot).

There's also an optional free Windows planner that works from your own game data. AskBot doesn't need it. See the [project's GitHub page](https://github.com/pannellmatt/AskBot).
