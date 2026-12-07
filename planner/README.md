# Profession planner (local)

A local, offline version of a crafting-levelling route planner, for WoW Forever. It plans from the
data already on your PC: no website and no server.

**Run:** double-click `update.cmd`. It rebuilds `data.js` from your saved data and opens `index.html`
in your browser. Run it again after a new AH scan (scan with AuctionDB, then `/reload` or log out so the
game writes the scan to disk). Just reopening `index.html` works too: it uses the last `data.js`.

Data used (`build.lua`):
- **ForeverRecipes** addon: recipes, skill-up colours, trainers and costs, recipe vendors, vendor reagent prices, names.
- **AuctionDB** saved variables: every full AH scan (lowest price, median, quantity listed) per realm and faction.
- **Auctionator** saved variables: what vendors pay for items (vendor value of products, where known).
- **AskBot** saved variables: merchant prices AskBot recorded, to fill gaps.

How the route is planned (`engine.js`): point by point, the recipe with the lowest expected cost per
skill point (reagents − product value + a small time cost per craft). The skill-up chance is 1 up to
yellow, then falls evenly to 0 at grey (Overtime adds 4% per rank). Reagents are priced up the AH
ladder as the route buys more (from the lowest price, through the median, to the listed quantity),
or at the vendor. Products made earlier are used by later steps. Recipe items and trainer recipes
are learned only when the points they serve save more than they cost. Transmutes and Mooncloth are
used only if nothing else gives a point.

Settings are kept in the URL and in the browser, so a link opens the same plan.
`node test.js Alchemy 150-275 [profit]` prints a route in the terminal.

Routes stop at the skill cap your level can train (Journeyman 150 at 10, Expert 225 at 20, Artisan
300 at 35: vanilla's numbers, not yet confirmed for Forever; `RANKS` in `engine.js`). Products are
valued at the lower of today's lowest price and the typical price (the lower of the 3-day and 2-week medians), and the shopping list flags
reagents whose price is spiking.

**My sales** (`sales.html`, linked from the planner's header): your own auction history across all your
characters, recorded by AskBot (`Sales.lua`) into its account-wide saved variables: what you post, and
sales, expiries, cancellations and AH purchases as you take their mail. `update.cmd` writes it to
`sales.js`. Shows income per day, and per item: units sold, average price, income (price less the AH cut), cost each, profit, sold vs expired, deposits lost. Cost each comes from your own crafts (AskBot records each craft's mats at their typical AH or vendor price), else what you paid on the AH, else the cheapest recipe's mats at the AH prices when it sold, else nothing (gathered or looted).
In game, `/ab sales` gives the last 7 days.
