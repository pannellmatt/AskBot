# Profession planner (local)

A local, offline version of a crafting-levelling route planner, for WoW Forever. It plans from the
data already on your PC: no website, and the optional service answers only this PC.

**Needs:** Windows, a copy of this repository (the planner isn't in AskBot's release zip),
[LuaJIT](https://luajit.org) (`update.cmd` looks in `%LOCALAPPDATA%\Programs\LuaJIT\bin`, then on the PATH), and
the **ForeverRecipes** and **AHDB** (Auction House DataBase, folder `AuctionDB`) addons installed, with at least one full
AH scan saved. `update.cmd` reads the game from `C:\Program Files (x86)\World of Warcraft\_forever_`; if yours is
elsewhere, run `update.cmd "D:\Games\World of Warcraft\_forever_"`. With several accounts, it uses the one whose AuctionDB
saved file is largest.

**Run:** double-click `update.cmd`. It rebuilds `data.js` from your saved data and opens `index.html`
in your browser. Run it again after a new AH scan (scan with AuctionDB, then `/reload` or log out so the
game writes the scan to disk). Just reopening `index.html` works too: it uses the last `data.js`.

**Or run it as a service** (Windows, needs the [.NET 10 SDK](https://dotnet.microsoft.com/download) as well): `service.cmd install`
builds it, starts it, and starts it again whenever you log in to Windows (no admin rights). Pass your `_forever_` folder after
`install` if WoW is elsewhere. Then open <http://127.0.0.1:5187>. It rebuilds the data itself about 5 seconds after the game writes
your saved files (on `/reload` or logout), and each page says how old the data is, and why if a rebuild failed. After a failed
rebuild the pages keep the last good data. `service.cmd stop` stops it until the next login; `service.cmd uninstall` stops it for
good and leaves its data. Run `service.cmd install` again after changing the code in `service/`. `update.cmd` works as before,
with or without it.
- **Your settings don't carry over** from the page opened as a file, because the browser keeps them per address. Open the old page,
  copy everything after the `?` in its address, and add it to `http://127.0.0.1:5187/?`. Bags must be pasted again.
- Data, settings (`config.json`) and logs are in `%LOCALAPPDATA%\AskBotPlanner`. Under `"Planner"` in `config.json` you can set
  `WowFolder`, `PlannerFolder`, `Account` (a folder name in `WTF\Account`; otherwise the one with the largest AuctionDB file) and
  `LuaJit`; run `service.cmd install` again to apply them. If it won't start, look in `startup-error.txt` there.
- It answers only this PC, on 127.0.0.1. Tests: `dotnet test` in `service/` (they need LuaJIT).

Data used (`build.lua`):
- **ForeverRecipes** addon: recipes, skill-up colours, trainers and costs, recipe vendors, vendor reagent prices, names.
- **AHDB** (AuctionDB) saved variables: every full AH scan (lowest price, median, quantity listed) per realm and faction.
- **Auctionator** saved variables: what vendors pay for items (vendor value of products, where known).
- **AskBot** saved variables: merchant prices AskBot recorded, to fill gaps.

**Two modes.** *Skill-up* (the default) finds the cheapest way to the target skill: what you make is valued at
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
that is. Cash profit counts only the gold you paid: your own gathered mats are free. The "Listed at last update" panel
shows each character's auctions as of the last Auctions tab visit and postings since. Filter by period, character or
item name; click a column to sort.
In game, `/ab sales` gives the last 7 days.
