# Profession planner (local)

A local, offline version of a crafting-levelling route planner, for WoW Forever. It plans from the
data already on your PC: no website, and the optional service answers only this PC.

## The download

`AskBotPlanner.exe` (Windows 10 or later, 64-bit) has everything in it: no .NET, LuaJIT or copy of this repository needed. It's on the
[releases page](https://github.com/pannellmatt/AskBot/releases) as "AskBot Planner", marked as a pre-release so that addon managers don't take it for the addon.
- **Install:** run it. It finds the game (or asks for its `_forever_` folder), copies itself to `%LOCALAPPDATA%\AskBotPlanner\app`, starts, and starts
  again at each Windows login. No admin rights. It isn't signed, so Windows may warn: *More info*, then *Run anyway*. `SHA256.txt` beside it has its checksum.
- **Update:** run the newer one; settings and data stay. It never looks for updates itself: the icon's menu opens the releases page.
- **Remove:** Windows' Apps list, "AskBot Planner". It asks whether to delete its data and settings too.
- **Addons:** ForeverRecipes and AHDB with one full AH scan saved; forever-db as well for the Grind and Farm pages.
- Without questions: `AskBotPlanner.exe setup ["<...>\_forever_"] --quiet` and `uninstall --quiet` (keeps the data).
- **Making one:** update the version in the main README's download link, then push a tag like `planner-v0.2.0`; `.github/workflows/planner.yml` builds LuaJIT from source, tests, builds and publishes.
  Not on the same commit as an addon tag. Licences of what's inside: `LICENSES.txt`.

## From this repository

**Needs:** Windows, a copy of this repository (the planner isn't in AskBot's release zip),
[LuaJIT](https://luajit.org) (`update.cmd` looks in `%LOCALAPPDATA%\Programs\LuaJIT\bin`, then on the PATH), and
the **ForeverRecipes** and **AHDB** (Auction House DataBase, folder `AuctionDB`) addons installed, with at least one full
AH scan saved. `update.cmd` reads the game from `C:\Program Files (x86)\World of Warcraft\_forever_`; if yours is
elsewhere, run `update.cmd "D:\Games\World of Warcraft\_forever_"`. With several accounts, it uses the one whose AuctionDB
saved file is largest.

**Run:** double-click `update.cmd`. It rebuilds `data.js` from your saved data and opens `index.html`
in your browser. Run it again after a new AH scan (scan with AuctionDB, then `/reload` or log out so the
game writes the scan to disk). Just reopening `index.html` works too: it uses the last `data.js`.
If the service below is running (on its usual port), the page says so and links to the live one, with your settings.

**Or run it as a service** (Windows, needs the [.NET 10 SDK](https://dotnet.microsoft.com/download) as well): `service.cmd install`
builds it, starts it, and starts it again whenever you log in to Windows (no admin rights). Pass your `_forever_` folder after
`install` if WoW is elsewhere. Then open <http://127.0.0.1:5187>. It rebuilds the data itself about 5 seconds after the game writes
your saved files (on `/reload` or logout), and each page says how old the data is, and why if a rebuild failed. An icon by the clock says the same: right-click it for the
pages, a rebuild, the logs or to stop the service; double-click for the Farm Planner. It gets a red dot and a notification when something fails. After a failed
rebuild the pages keep the last good data. `service.cmd stop` stops it until the next login; `service.cmd uninstall` stops it for
good and leaves its data. Run `service.cmd install` again after changing the code in `service/`. `update.cmd` works as before,
with or without it.
- **Your settings don't carry over** from the page opened as a file, because the browser keeps them per address. Open the old page,
  copy everything after the `?` in its address, and add it to `http://127.0.0.1:5187/?`. Bags must be pasted again.
- Data, settings (`config.json`) and logs are in `%LOCALAPPDATA%\AskBotPlanner`. Under `"Planner"` in `config.json` you can set
  `WowFolder`, `PlannerFolder`, `Account` (a folder name in `WTF\Account`; otherwise the one with the largest AuctionDB file) and
  `LuaJit`; run `service.cmd install` again to apply them. If it won't start, look in `startup-error.txt` there.
- It answers only this PC, on 127.0.0.1, unless `Listen` and `Hosts` in `config.json` say otherwise (see the Pi below). Tests: `dotnet test` in `service/` (they need LuaJIT).

**On a Raspberry Pi** (32-bit Raspbian 11 or newer, needs no root): `pi/` has the scripts. The game files stay on the PC and are copied over.
1. Copy `pi/run.sh`, `pi/setup.sh` and `pi/askbot-planner.service` to `~/askbot` on the Pi and run `sh setup.sh` there.
2. In `service/AskBot.Planner.Service`: `dotnet publish -c Release -p:Linux=true -r linux-musl-arm --self-contained -o <folder>`. Copy the
   result to `~/askbot/app` and make `AskBotPlanner` executable.
3. Write `~/askbot/data/AskBotPlanner/config.json`: `WowFolder` `/srv/game`, `PlannerFolder` `/srv/planner`, `Listen` `0.0.0.0`, and
   `Hosts` with the Pi's address and names. There is no login: anyone on your network can open it, so don't forward its port.
4. On the PC, `sh pi/send.sh --all`, then `systemctl --user start askbot-planner` on the Pi. After that, `sh pi/send.sh` sends new saved files.
5. To have the PC's service send them by itself: make a key with `ssh-keygen -t ed25519 -N "" -f %LOCALAPPDATA%\AskBotPlanner\send_key`, copy
   `pi/receive.sh` to `~/askbot` (executable), and add the public key to the Pi's `~/.ssh/authorized_keys` behind
   `restrict,command="/home/<user>/askbot/receive.sh"`, so it can do nothing else. Set `SendTo` (`user@address`) in the PC's `config.json`
   and run `service.cmd install`. After updating an addon the planner reads, or the pages, run `sh pi/send.sh --all`.

**Hourly auction prices from Blizzard** (optional, for a PC or Pi that is always on): make an API client at
<https://develop.battle.net>, put `{"client_id":"...","client_secret":"..."}` in `blizzard.json` beside `config.json`, readable only by you, and list
the houses in `config.json`: `"ApiHouses": { "111": "Alliance" }` (`ApiRegion` is `eu` unless set). The houses have only numbers: compare their prices
with a scan of yours. Each new snapshot goes into `auctions.db`, with sales estimated from what left since the one before, and is deleted after
28 days (`ApiKeepDays`, at most 29: Blizzard's terms). `/api/status` shows how it's going.
**Auction Prices** (`market.html`) searches them: lowest and median price, how many are listed and sold a day, and each item's history, with your own
scans from before the first snapshot if the house is named as in AuctionDB (`Alliance` for `eu-forever-pve Alliance`). **Watch** on an item puts it on the watchlist at the
top, with how many you have, what you paid and a target price if you like; it is kept in `watchlist.json`, so every browser shows the same one. What you have and paid
come from AskBot (what you bought or crafted, less what you sold or crafted with) unless you type your own.
**Show** lists what is well below or well above its usual price: the middle over time of its lowest price in the last month, once there is a day and a
half of prices. AuctionDB's daily prices count too. The limits (`Guesses.cs`) are guesses, tried on scans of 24 November to 30 December: of steady items
20% or more under usual, 56% could be resold at a profit 12 to 48 hours later; of those 30% or more over, 8%.
**My crafts in demand** lists what your characters can make (from the profession windows you've opened with AskBot) that has at most half as many
listed as usual, or sells for 30% or more over usual, and pays with all mats bought at the lower of today's and the usual price (the month's, or the week's if lower). A jump with hardly any left is a
*brief gap* (`UsualPrice.IsGap`): sell what you have, make no more. **All my crafts that
pay** drops the first condition; both also show what you have some of. **Now** says whether to make and sell today, make and hold, or wait, from the
price and the mats against their usual (`CraftOffer.Advice`; the figures behind it are at `Guesses.FarOver`). **Make** is
30% of a day's sales, at most 20, less what you have, halved when you'd have to wait for the price and again under 24 h of sales. Where a vendor pays more than the
auction house after its cut, Now says so. **Sell to a vendor** lists what a vendor pays more for than its mats cost (`VendorRun.cs`): how many to make
before the cheap listings run out (100 at most), making bolts and the like when that is cheaper than buying them, and the most to pay for the main mat. Any list can be narrowed to a
profession or grouped by it. On a home server this needs each character's AskBot file, which the PC sends too.
**Best buys** gives each dip (15% or more under usual, 5 or more listed, 2 or more leaving a day) the chance of a profit when resold 12 to 48 hours
later, how many to buy and why. The chance (`Deals.cs`, a logistic regression) is learned from every past dip in your scans and Blizzard's data, again
every 12 hours, and tested on days it had not seen, using only what was known when each began. The page shows that record. The watchlist's **Advice** uses the same: your target, well above usual, in a dip and its chance, or your break-even and
how much of the last week the price was there.

**Grind and Farm Planner** (`grind.html` and `farm.html`, only with the service): where to grind at your level for XP or gold, and every
open-world mob from 10 levels below you to 2 above, ranked by gold an hour: coin plus drops at your AH's prices. Click a farm for its drops, with
where each chance and price comes from. They need the **forever-db** addon by Fatedfr
([CurseForge](https://www.curseforge.com/wow/addons/forever-db), project 1807282; the ForeverDB addon by foreverdb.net is a different one):
only its folders `ForeverDB` and `ForeverDB_Full`. `build_world.lua` reads them into `world.json` in the data folder, again within
about 5 minutes of an addon update. That data is GPL-3.0 and CC BY-SA 4.0: `world.json` stays on this PC. AskBot itself ships a trimmed copy with credits (`FarmTables.lua`, made by `luajit tools/build_farm_tables.lua`; run it before a release when forever-db has updated).
- **Your own times and loot**: AskBot (`Farming.lua`) times your kills while you're solo in the open world and counts what each corpse gives. Saved on
  `/reload` or logout. On a mob you've farmed, your kill-to-kill time and your drops take over as they add up. Other mobs use your average fight and
  the looting and resting between fights, from kills within 3 levels, plus the run to the nearest mob (7 yards a second) or what respawns if that's less.
  Elites don't count towards the average. Until 5 kills are timed: 20 s a fight and 4 s between, both guessed. A gap over 3 minutes is a break, and gaps count from 5 kills in a row.
  Kills with an extra buff on (5 minutes or longer and not your own spell: food, elixirs, other players', world buffs) are kept apart, XP too:
  tick "With extra buffs" to rank by those. In game, the pace that matches your buffs right now is used. With under 5 of a kind, all count.
  The "What if" box replaces your times for every mob.
  Spawns within 60 yards of each other are one spot; a spawn point shared by several kinds of mob counts in part for each.
- Drops: the AH takes 30% of an item's daily sales, at a price falling to 70%, less the 5% cut; a vendor gets the rest. Items with little AH
  history, soulbound and grey items, and white gear go to the vendor. Vendor prices: AskBot's, else Auctionator's, else forever-db's; a 0 never
  beats a real price. Tick "Vendor prices only" to leave the AH out (in game: `/ab best vendor farm`, `/ab where should I grind for vendor gold`).
- **My Farms** (`myfarms.html`): how your own farming went. *Sessions*: each stretch of 10 or more kills in one zone, with when, where, mobs, time, coin,
  loot and XP, and your best spots from them. AskBot 1.14.0 and newer record these (`AskBotDB.farm.sessions`, the last 500); a new one starts after
  10 minutes without a kill, in another zone, or at `/ab farm reset`. *By mob*: every mob AskBot has timed, next to what the Farm page would say had you
  never fought it (under 10 kills in a row or 10 corpses: marked "few kills"). Loot is at today's prices, not what it sold for. On the Farm page,
  "Only mobs this character has farmed" keeps the list to those.
- Drop chances counted on few corpses are pulled towards the item's usual chance, and unbelievable ones are left out.
- **Guessed** (all in `service/AskBot.Planner.Core/Guesses.cs`, and listed on the pages): the numbers above, a 300 s respawn where it isn't known
  (nearly everywhere), and one item per drop until you've looted the item yourself (forever-db has no quantities). XP neither you nor forever-db
  has recorded follows Classic's rule, and so does recorded XP over 1.3 times it: forever-db's has the rested bonus in it now and then.
- **In game**: `/ab where should I grind`, `/ab best farm` and `/ab farm <item>` need no service: AskBot has its own copy of the mobs and drops, and
  works out the same ranking live. An `Interface\AddOns\AskBot_Data` folder from an earlier
  version of the service can be deleted.
- The other side's home zones are left out (for Alliance: Durotar, Mulgore, Tirisfal Glades, Silverpine Forest and the Barrens); the pages have a
  box for including them, and picking such a zone works too. Your side is your auction house's, and in game your character's.
- Left out: rares, bosses, dungeons, spots with fewer than 3 mobs, quest items, and NPCs friendly to either side.

**Upgrade Finder** (`upgrades.html`, only with the service): the best whole set a character could wear at its level, slot by slot, against what it
wears: quest rewards not yet done, dungeon and outdoor drops, vendors, crafted gear and what's on your auction house now, each random suffix at its own price.
- **What you wear**: AskBot (`Worn.lua`) saves it at logout or `/reload`, with the weapon and armour skills you've trained, your professions and the quests you've done.
- **Items**: `gear.json`, from [WoWSims Forever](https://github.com/wowsims/forever)'s item database (MIT), and for the many low-level greens it lacks, from the game's own tables (their equip
  effects, such as spell power on some old items, are missing). It needs no addon, though quest levels come from forever-db if it's installed. Only what is in the game's current phase.
- **Weights**: below 60 AskBot's own levelling weights (`Gear.lua`), so the page agrees with `/ab upgrades`; `tests/smoke.lua` fails if they differ. At 60,
  Enhancement, Elemental, Balance, Shadow and the hunter specs use DPS weights measured with WoWSims Forever (which only simulates level 60, in a raid
  with full buffs), and hit counts along a measured curve that flattens at the cap. Tanks and healers go by weights only.
- **The set**: from 20 starting sets, one slot and then every pair of slots is improved until nothing changes; a test checks it against trying every set.
  Two-handers, unique items and "only so many of these" are respected.
- **Guessed or left out** (also on the page): set bonuses, procs and use effects aren't counted, only marked; a quest's reward counts from 3 levels below the quest's level
  (from forever-db, if installed), other items without a required level from 5 below their item level; damage of one school counts half; an off-hand weapon does half damage; unknown random suffixes on drops count for nothing.
- **Rebuilding `gear.json`**: `node tools/build_gear.js <db.json> <version> <tables>` (after changing `Gear.lua`'s weights too). Level 60 weights first, for a newer simulator:
  `node tools/sim_weights.js` (3 to 5 minutes); both say in their headers what they need.

Data used (`build.lua`):
- **AuctionFlip** addon (optional; MIT, by Joe Brenan): what disenchanting gives on Forever, for the Disenchant mode. Read from your copy, never shipped here.
- **ForeverRecipes** addon: recipes, skill-up colours, trainers and costs, recipe vendors, vendor reagent prices, names.
- **AHDB** (AuctionDB) saved variables: every full AH scan (lowest price, median, quantity listed) per realm and faction.
- **Auctionator** saved variables: what vendors pay for items (vendor value of products, where known).
- **AskBot** saved variables: merchant prices AskBot recorded, to fill gaps, and your own kills and loot.

**Three modes.** *Disenchant* is *Skill-up* with each product worth what it disenchants into on average, if that beats the vendor: the mats at what
they'd sell for, or, kept for Enchanting, at what buying them would cost. It also ranks everything you can make at your skill. *Skill-up* (the default) finds the cheapest way to the target skill: what you make is valued at
what a vendor pays for it, and the "Products left" card counts only what later steps didn't use up. *Profit* values
what you make at what it should fetch on the AH (below), so recipes whose products sell well win.

How the route is planned (`engine.js`): point by point, the recipe with the lowest expected cost per
skill point (reagents − product value + a small time cost per craft). The skill-up chance is 1 up to
yellow, then falls evenly to 0 at grey (Overtime adds 4% per rank). Reagents are priced up the AH
ladder as the route buys more (from the lowest price, through the median, to the listed quantity),
or at the vendor. Products made earlier are used by later steps. Recipe items and trainer recipes
are learned only when the points they serve save more than they cost. Transmutes and Mooncloth are
used only if nothing else gives a point.

Settings are kept in the URL and in the browser. The URL holds only the settings you changed from their defaults
(and not your bags), and the browser opening it fills in the rest from its own saved settings: a link opens the same
plan where that browser's other settings are at their defaults, with the same `data.js`.

**Options** (left panel; more under "More options"): realm and faction, which AH scan, profession and skill range, your
level (caps the route at the rank you can train), specialisation, a second profession that makes reagents when cheaper,
vendor discounts (Honored, Bartering), the Overtime talent, the most you'd pay for one recipe, buying on the AH or not,
mats in your bags, recipes you know or want excluded, your time per craft and per relist, listing length, selling days,
and the guesses below.

**Guessed numbers** (change them under "More options" where there's a box): 60% of disappearing listings counted as sold
(AHDB can't tell a sale from an expiry); your share of an item's daily turnover 20%; a product's price slides to 70% of
the quote as you sell more of it; the chance to sell never goes below 10%; buying past the listed stock costs 4x the
median for up to 25% more units, then nothing more is available.
`node test.js Alchemy 150-275 [profit]` prints a route in the terminal.

Routes stop at the skill cap your level can train (Journeyman 150 at 10, Expert 225 at 20, Artisan
300 at 35: vanilla's numbers, not yet confirmed for Forever; `RANKS` in `engine.js`). In Profit
mode, products are valued at the lower of today's lowest price and the typical price (the lower of the 3-day and 2-week
medians), and the shopping list flags reagents whose price is spiking.

Where two or three recipes come out about even, the point-by-point plan has them take turns (each one's
cheap reagents run out, so the other is cheaper for the next point); the Route shows such a stretch as one
step, "make these in any order", with each recipe's crafts. The shopping list is **by step** (what to buy
for each step, with its own Auctionator list to copy) or **all at once**.

**My sales** (`sales.html`, linked from the planner's header): your own auction history across all your
characters, recorded by AskBot (`Sales.lua`) into its account-wide saved variables: what you post, and
sales, expiries, cancellations and AH purchases as you take their mail. `update.cmd` writes it to
`sales.js`. Shows income, profit and cash profit per day (click a day to see only it), and per item: units sold, average price,
income (price less the AH cut), cost each, profit, cash profit, sold vs expired, deposits lost. Each unit sold is costed
from what you crafted or bought before it, oldest first (a craft at its mats' recorded cost: what you paid for AH-bought
mats, the vendor price for vendor mats, the typical AH price for your own); units beyond that at the cheapest recipe's
mats at the AH prices when it sold, else nothing (gathered or looted), and the Profit card says how much of the profit
that is. Cash profit counts only the gold you paid: your own gathered mats are free. **By profession** adds both up per
profession, with the item that made the most of each (click a profession for all its items). Each unit counts for where it
came from: your craft, your gathering, or "Resold" if you bought it on the AH. The "Listed at last update" panel
shows each character's auctions as of the last Auctions tab visit and postings since. Filter by period, character or
item name; click a column to sort.
In game, `/ab sales` gives the last 7 days.
