// Offline check of the planner engine: node planner/test.js [profession] [from-to] [mode]
global.window = globalThis;
require("./data.js"); require("./engine.js");
const D = window.PLANNER_DATA, P = window.Planner;
const g = (c) => (c / 10000).toFixed(2) + "g";
const [prof = "Alchemy", range = "1-300", mode = "skillup"] = process.argv.slice(2);
const [from, to] = range.split("-").map(Number);
const t = Date.now();
const res = P.plan(D, { prof, from, to, mode });
console.log(`${prof} ${from}-${to} ${mode}: ok=${res.ok} net ${g(res.net)} (spent ${g(res.spent)}, recipes ${g(res.recipeCost)}, training ${g(res.training)}, value ${g(res.value)}), ${res.crafts.toFixed(0)} crafts, ${Date.now() - t} ms`);
for (const s of res.steps) console.log(s.gap ? `  ${s.from}-${s.to} GAP` : `  ${s.from}-${s.to} ${s.r[13]} [${s.r.slice(2, 6)}] x${s.crafts.toFixed(1)} ${g(s.score)}`);
console.log("learn:", res.learn.filter((l) => l.how === "item").map((l) => l.r[13] + " " + g(l.cost) + " " + l.source).join("; "));
console.log("shop:", res.shop.slice(0, 8).map((x) => `${Math.ceil(x.n)} ${x.name} ${x.source} ${g(x.cost)}`).join("; "));
console.log("inter:", res.inter.map((x) => `${x.r[13]} x${x.crafts.toFixed(0)}`).join("; "));
// sanity: ladder and chance
const assert = require("assert");
assert.strictEqual(P.ladderCost({ min: 10, med: 20, qty: 10 }, 0, 10), 10 * 10 + 1 * 100 / 2 * 2);
assert(Math.abs(P.chance({ o: { overtime: 0 } }, [0, "", 90, 90, 110, 130], 110) - 0.5) < 1e-9);
// relisting: deposit is 2.5% of vendor per hour (Dark Leather Tunic 6s 89c -> 4s 13c for 24 h)
const L = (o, ss, each, vend) => P.bestListing({ o: Object.assign({}, P.DEFAULTS, o) }, ss, each, vend);
assert.strictEqual(L({ listHours: 24 }, { chance: 0.5 }, 9000, 689).dep, 413);
// worth a lot more than the vendor: relist as often as the selling days allow (3 days of 8 h = 9)
assert.strictEqual(L({}, { chance: 0.5 }, 1000, 100).n, 9);
// barely above the vendor price, rarely sells, big deposit: vendor it
assert.strictEqual(L({ listHours: 24 }, { chance: 0.1 }, 700, 689).n, 0);
// relisting costs time: with a high cost per relist, list once
assert.strictEqual(L({ relistCost: 5000 }, { chance: 0.5 }, 1000, 100).n, 1);
// Products a later step uses up aren't sold: the cards count only what's left at the end.
// Tailoring 1-300 makes bolts and reuses them (it said 200.79g, really about 208.6g).
for (const [prof, mode] of [["Tailoring", "skillup"], ["Engineering", "skillup"], ["Alchemy", "skillup"], ["Engineering", "profit"]]) {
  const r = P.plan(D, { prof, from: 1, to: 300, mode });
  assert(r.reused > 0, prof + ": the route reuses something it made");
  // Worked out apart from the engine's own sum: what the shopping list, the recipes and the
  // training cost, less the products the sell table says are left. Skill-up values them at the
  // vendor; profit mode at what they're expected to fetch, which the sell table doesn't give
  // per unit, so there only the shopping/recipes/training side is checked against the cards.
  const shopping = r.shop.reduce((t, x) => t + x.cost, 0);
  assert(Math.abs(r.spent - shopping) < 1e-6, prof + ": spent = the shopping list");
  if (mode === "skillup") {
    const left = r.sell.reduce((t, x) => t + x.n * x.vend, 0);
    assert(Math.abs(r.value - left) < 1, prof + ": value = the products left, at the vendor: " + g(r.value) + " vs " + g(left));
    assert(Math.abs(r.net - (shopping + r.recipeCost + r.training - left)) < 1, prof + ": net = shopping + recipes + training - products left");
  }
  const stepsValue = r.steps.reduce((t, s) => t + (s.value || 0), 0);
  assert(r.value < stepsValue - 1, prof + ": less is left than was made (" + g(r.value) + " of " + g(stepsValue) + ")");
  console.log(`${prof} ${mode}: net ${g(r.net)}, value left ${g(r.value)}, used up ${g(r.reused)}`);
}
// the page's own script must parse (an unescaped ' in a '...' string once stopped it loading)
const html = require("fs").readFileSync(__dirname + "/index.html", "utf8");
for (const m of html.matchAll(/<script>([\s\S]*?)<\/script>/g)) new Function(m[1]);
console.log("ALL PASSED");
const r2 = P.plan(D, { prof: "Alchemy", from: 150, to: 275 });
console.log("savings:", r2.learn.map((l) => `${l.r[13]} ${l.how} ${l.at || ""} ${l.needed ? "needed" : g(l.net || 0)}`).join("; "));
console.log("skipped:", r2.skipped.slice(0, 6).map((x) => `${x.r[13]} ${g(x.cost)} ${g(x.net)}`).join("; "));
// The sales page: its script parses and renders fake history (stub DOM).
{
  const page = require("fs").readFileSync(__dirname + "/sales.html", "utf8");
  const src = [...page.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]).join("\n");
  const els = {};
  const el = (id) => els[id] || (els[id] = { id, value: id === "days" ? "7" : "", innerHTML: "", textContent: "", addEventListener() {} });
  let onClick;
  const doc = { getElementById: el, addEventListener(ev, fn) { if (ev === "click") onClick = fn; } };
  const now = 1800000000;
  const win = { PLANNER_DATA: D, Planner: P, SALES_DATA: { built: now, listed: [["Me-Forever", now - 300, [[3490, "Deadly Bronze Poniard", 1, 6000, 6700, 4, 0], [3490, "Deadly Bronze Poniard", 1, 6000, 6700, 4, 0], [3490, "Deadly Bronze Poniard", 1, 6000, 6700, 1, 1]]]], rows: [
    [now - 9000, "crafted", "Me-Forever", 3390, "Elixir of Lesser Agility", 10, 80000, 0, 0, 0, 0, 1, 0],
    [now - 7200, "posted", "Me-Forever", 3390, "Elixir of Lesser Agility", 5, 5000, 120, 0, 0, 8, 2],
    [now - 3600, "sold", "Me-Forever", 3390, "Elixir of Lesser Agility", 5, 5000, 120, 250, 4870, 0, 1],
    [now - 1800, "expired", "Alt-Forever", 3390, "Elixir of Lesser Agility", 5, 0, 0, 0, 0, 0, 1],
    [now - 900, "bought", "Me-Forever", 2452, "Swiftthistle", 20, 13000, 0, 0, 0, 0, 1],
    [now - 600, "sold", "Me-Forever", 3356, "Frilled Lichen", 0, 42750, 60, 2137, 40673, 0, 1],
    [now - 40 * 86400, "sold", "Me-Forever", 6662, "Elixir of Giant Growth", 1, 1200, 0, 60, 1140, 0, 1],
  ] } };
  new Function("window", "document", src)(win, doc);
  const out = els.out.innerHTML;
  for (const s of ["Income after AH cut", "50%", "Elixir of Lesser Agility", "Swiftthistle", "Alt-Forever", "+1 stack ?", "your crafts", "Profit", "excl. 1 ?", "Listed at last update", "2 auctions worth", "sold, gold in the mail", "over 8 h"])
    assert(out.includes(s), "sales page shows " + s);
  assert(!out.includes("Giant Growth"), "sales page: 7 days leaves out a sale 40 days ago");
  assert(els.char.innerHTML.includes("Alt-Forever"), "sales page lists characters");
  assert(out.includes("Income, profit and cash profit per day") && out.includes("b pro") && out.includes("b cash"), "sales page: income, profit and cash bars");
  assert(out.includes("Cash profit"), "sales page: cash profit card");
  // Click a day: only that day's entries (yesterday has none), click again for the whole period.
  const day = Math.floor(now / 86400) - 1;
  const click = (d) => onClick({ target: { closest: () => ({ dataset: { day: String(d) } }) } });
  click(day);
  assert(els.out.innerHTML.includes("only. <a") && els.out.innerHTML.includes("Nothing in this period"), "sales page: a picked day with no sales");
  click(day);
  assert(!els.out.innerHTML.includes("only. <a") && els.out.innerHTML.includes("Swiftthistle"), "sales page: click again for the whole period");
  // A mail taken after the snapshot for 2 poniards: the sold one and a listed one that sold since.
  win.SALES_DATA.rows.push([now - 60, "sold", "Me-Forever", 3490, "Deadly Bronze Poniard", 2, 13400, 0, 670, 12730, 0, 1]);
  els.out.innerHTML = "";
  new Function("window", "document", src)(win, doc);
  const out2 = els.out.innerHTML;
  assert(out2.includes("1 auctions worth") && !out2.includes("gold in the mail"), "collected mail crossed off Listed now");
  // Listed with an unknown time left, 3 days ago: past even the longest duration.
  win.SALES_DATA.rows.pop();
  win.SALES_DATA.listed[0][1] = now - 3 * 86400;
  for (const a of win.SALES_DATA.listed[0][2]) a[5] = null;
  new Function("window", "document", src)(win, doc);
  // The poniards time out; the 2 elixir auctions posted since (one sold) add the one left.
  assert(els.out.innerHTML.includes("1 auctions worth") && els.out.innerHTML.includes(">posted "), "timed-out listings dropped, later posting added");
  // Sorting: a click on the grey hint inside a header still sorts by that column.
  onClick({ target: { closest: (sel) => sel === "[data-sort]" ? { dataset: { sort: "units" } } : null } });
  assert(els.out.innerHTML.includes("data-sort=\"units\">Sold ▾"), "sales page: click inside a header sorts");
  // All time starts the chart at the first entry (40 days ago: 41 days), not a fixed 60.
  els.days.value = "0";
  new Function("window", "document", src)(win, doc);
  const bars = (els.out.innerHTML.match(/class="day[ "]/g) || []).length;
  assert(bars === 41, "sales page: all time from the first entry, got " + bars + " days");
  els.days.value = "7";
  // Each sold unit is costed from what was bought or made before it, oldest first; the rest fall to the next
  // source. 2 bought at 1c, 5 sold for 50c, then 10 bought at 10c: 2c of cost, 48c profit (not 5 x 8.5c of cost),
  // and 3 of the 5 (30c of the income) had no recorded cost.
  const fifo = { PLANNER_DATA: D, Planner: P, SALES_DATA: { built: now, listed: [], rows: [
    [now - 5000, "bought", "Me-Forever", 2589, "Linen Cloth", 2, 2, 0, 0, 0, 0, 1],
    [now - 4000, "sold", "Me-Forever", 2589, "Linen Cloth", 5, 50, 0, 0, 50, 0, 1],
    [now - 3000, "bought", "Me-Forever", 2589, "Linen Cloth", 10, 100, 0, 0, 0, 0, 1],
  ] } };
  new Function("window", "document", src)(fifo, doc);
  const f = els.out.innerHTML;
  assert(f.includes("Profit</div><div class=\"v\"><span class=\"good\"><span class=\"c\">48c</span>"), "sales page: FIFO cost, profit 48c");
  assert(f.includes("<span class=\"c\">30c</span> of this is from items with no recorded cost"), "sales page: profit with no recorded cost");
  console.log("SALES PAGE OK");
}
