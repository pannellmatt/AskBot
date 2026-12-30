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
// Tailoring 1-300 makes bolts and reuses them (it said 200.79g, really about 208.6g) when making
// beats buying them.
for (const [prof, mode] of [["Tailoring", "skillup"], ["Engineering", "skillup"], ["Alchemy", "skillup"], ["Engineering", "profit"]]) {
  const r = P.plan(D, { prof, from: 1, to: 300, mode });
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
  // Whether a route reuses anything depends on today's AH prices (buying a bolt can beat making
  // it), so the check follows what the route did rather than demanding reuse.
  if (r.reused > 0) assert(r.value < stepsValue - 1, prof + ": less is left than was made (" + g(r.value) + " of " + g(stepsValue) + ")");
  else assert(Math.abs(r.value - stepsValue) < 1, prof + ": nothing reused, so all that was made is left (" + g(r.value) + " of " + g(stepsValue) + ")");
  console.log(`${prof} ${mode}: net ${g(r.net)}, value left ${g(r.value)}, used up ${g(r.reused)}`);
}
// Disenchant mode: worth the mats' averages, at what they sell for or what buying them would cost; never worse than the vendor.
{
  const pts = (min) => [1, 2, 3, 4, 5].map((i) => [i * 43200, min, min, 1000 - i * 50]);
  const r = (id, item, reag) => [id, "Tailoring", 1, 40, 50, 60, item, 1, false, 0, 0, false, false, "R" + id, reag];
  const T = { houses: { "x Alliance": { side: "A", scans: [43200, 86400, 129600, 172800, 216000], items: { 90: pts(100), 91: pts(300), 80: pts(120) } } },
    recipes: [r(1, 11, [80, 1]), r(2, 12, [80, 1]), r(3, 13, [80, 1])], recipeItems: {}, vendor: {}, sell: { 11: 20, 12: 500, 13: 60 }, names: { 90: "Dust", 91: "Essence" },
    de: { items: { 11: "2:a:15", 12: "2:a:15" }, kinds: { "2:a:15": [1000, [[90, 1.2], [91, 0.3]]] } } };
  const go = (o) => P.plan(T, Object.assign({ prof: "Tailoring", from: 1, to: 11, known: [1], mode: "disenchant" }, o));
  const keep = go({ deMats: "keep" }).ranked, row = (id, l) => l.find((x) => x.r[0] === id);
  assert(Math.abs(row(1, keep).value - (1.2 * 100 + 0.3 * 300)) < 1e-6, "kept mats count at their price: " + row(1, keep).value);
  assert(row(2, keep).how === "vendor" && row(2, keep).value === 500, "the vendor pays more than the dust");
  assert(row(3, keep).how === "vendor" && row(3, keep).de === null, "nothing known about it: vendor");
  const sold = row(1, go({ deMats: "sell" }).ranked).value;
  assert(sold > 150 && sold < 210 * 0.95 + 1e-6, "sold mats pay the cut: " + sold);
  const only1 = go({ excluded: [2, 3], deMats: "keep" });
  assert(Math.abs(only1.value - 210 * 10) < 1 && Math.abs(only1.deMats.find((m) => m.id === 90).n - 12) < 1e-6, "ten crafts' worth of mats");
  assert(go({ mode: "skillup" }).ranked === null && P.plan(Object.assign({}, T, { de: undefined }), { prof: "Tailoring", from: 1, to: 11, mode: "disenchant" }).ok, "works without the addon's data");
  if (D.de) for (const [id, kind] of Object.entries(D.de.items)) assert(D.de.kinds[kind], "a kind for item " + id);
  console.log("DISENCHANT OK" + (D.de ? ", " + Object.keys(D.de.items).length + " items" : " (no AuctionFlip data here)"));
}
// Recipes taking turns (A B A B A) are one step; a recipe before or after that doesn't come back
// (X, Y) stays its own step. Points, crafts and purchases add up.
{
  const mk = (r, from, to) => ({ from, to, r, crafts: to - from, cost: 1, value: 0, score: 1, alts: [],
    uses: { [r[0]]: { r, crafts: to - from, points: to - from } }, buys: { ah: { 7: to - from }, vendor: {}, bags: {}, stock: {} } });
  const A = [1, "A"], B = [2, "B"], X = [3, "X"], Y = [4, "Y"];
  const out = P.batchSteps([mk(X, 1, 15), mk(A, 15, 20), mk(B, 20, 21), mk(A, 21, 23), mk(B, 23, 24), mk(A, 24, 25), mk(Y, 25, 40)]);
  assert.deepStrictEqual(out.map((s) => s.from + "-" + s.to), ["1-15", "15-25", "25-40"], "batched: " + out.map((s) => s.from + "-" + s.to));
  const b = out[1];
  assert.deepStrictEqual(b.batch.map((u) => u.r[1] + u.points), ["A8", "B2"], "batch recipes and points");
  assert(b.r === A && b.buys.ah[7] === 10, "batch: main recipe and purchases summed");
  // Two recipes one after the other, not taking turns: left alone.
  assert.strictEqual(P.batchSteps([mk(X, 1, 15), mk(A, 15, 20), mk(Y, 20, 30)]).length, 3, "sequential recipes stay apart");
}
// Each step's shopping adds up to the shopping list (quantities and cost), and points served add up.
for (const prof of ["Alchemy", "Tailoring", "Engineering"]) {
  const r = P.plan(D, { prof, from: 1, to: 300, mode: "skillup" });
  const qty = {}, cost = {};
  for (const s of r.steps) if (!s.gap) for (const x of s.shop) {
    const k = x.source + ":" + x.id; qty[k] = (qty[k] || 0) + x.n; cost[k] = (cost[k] || 0) + x.cost;
  }
  for (const x of r.shop) {
    const k = x.source + ":" + x.id;
    assert.strictEqual(qty[k], Math.ceil(x.n - 1e-6), prof + ": steps buy " + qty[k] + " " + x.name + ", list says " + Math.ceil(x.n));
    assert(Math.abs(cost[k] - x.cost) < 1, prof + ": step costs of " + x.name + " add up");
  }
  const pts = r.learn.reduce((t, l) => t + l.points, 0), covered = r.steps.reduce((t, s) => t + (s.gap ? 0 : s.to - s.from), 0);
  assert.strictEqual(pts, covered, prof + ": points served add up");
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
  // A cancelled single loses one unit's deposit (70c), not that of the stack of 3 posted since (210c).
  const dep = { PLANNER_DATA: D, Planner: P, SALES_DATA: { built: now, listed: [], rows: [
    [now - 5000, "posted", "Me-Forever", 260798, "SAF-T Jumbo Dynamite", 1, 6395, 70, 0, 0, 8, 1],
    [now - 4000, "cancelled", "Me-Forever", 260798, "SAF-T Jumbo Dynamite", 1, 0, 0, 0, 0, 0, 1],
    [now - 3000, "posted", "Me-Forever", 260798, "SAF-T Jumbo Dynamite", 3, 19167, 210, 0, 0, 8, 1],
  ] } };
  new Function("window", "document", src)(dep, doc);
  const lost = els.out.innerHTML.match(/Deposits lost \(est\.\)[\s\S]*?<\/div><\/div>/)[0].replace(/<[^>]*>/g, "");
  assert.strictEqual(lost, "Deposits lost (est.)70c", "sales page: deposit lost is per unit");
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
  // By profession: each unit goes to where it came from. Of 3 Light Leather, 1 was bought (resold) and 2 skinned, though a
  // recipe makes it; the elixirs were crafted from bought and gathered mats; a Waylaid crate of ore isn't mining.
  const prof = { PLANNER_DATA: D, Planner: P, SALES_DATA: { built: now, listed: [], rows: [
    [now - 9000, "bought", "Me-Forever", 2318, "Light Leather", 1, 40, 0, 0, 0, 0, 1],
    [now - 8000, "sold", "Me-Forever", 2318, "Light Leather", 3, 300, 0, 0, 300, 0, 1],
    [now - 7000, "crafted", "Me-Forever", 3390, "Elixir of Lesser Agility", 2, 1000, 0, 0, 0, 0, 1, 0],
    [now - 6000, "sold", "Me-Forever", 3390, "Elixir of Lesser Agility", 2, 5000, 0, 0, 5000, 0, 1],
    [now - 5000, "sold", "Me-Forever", 2449, "Earthroot", 2, 60, 0, 0, 60, 0, 1],
    [now - 4000, "sold", "Me-Forever", 248683, "Waylaid Crate: Apprentice Ore", 1, 500, 0, 0, 500, 0, 1],
    [now - 3000, "posted", "Me-Forever", 2449, "Earthroot", 1, 30, 7, 0, 0, 8, 1],
    [now - 2000, "expired", "Me-Forever", 2449, "Earthroot", 1, 0, 0, 0, 0, 0, 1],
  ] } };
  new Function("window", "document", src)(prof, doc);
  const text = (s) => s.replace(/<\/t[dh]>/g, "|").replace(/<[^>]*>/g, "");
  const profRows = () => Object.fromEntries([...els.out.innerHTML.matchAll(/<tr class="prof[^>]*data-prof="([^"]*)">([\s\S]*?)<\/tr>/g)].map((m) => [m[1], text(m[2]).split("|")]));
  const pr = profRows();
  assert.deepStrictEqual(Object.keys(pr).sort(), ["Alchemy", "Herbalism", "Looted and other", "Resold (AH bought)", "Skinning"], "sales page: professions");
  assert.deepStrictEqual(pr["Resold (AH bought)"].slice(1, 5), ["1", "1s 0c", "60c", "60c"], "sales page: resold leather");
  assert.deepStrictEqual(pr.Skinning.slice(1, 5), ["2", "2s 0c", "2s 0c", "2s 0c"], "sales page: skinned leather has no recipe cost");
  assert.deepStrictEqual(pr.Herbalism.slice(1, 6), ["2", "60c", "53c", "53c", "Earthroot 53c"], "sales page: herbs less a lost deposit");
  assert.deepStrictEqual(pr.Alchemy.slice(1, 4), ["2", "50s 0c", "40s 0c"], "sales page: crafts less their mats");
  // The professions add up to the Profit and Cash profit cards.
  const copper = (s) => { const n = (u) => +((s.match(new RegExp("(\\d+)" + u)) || [0, 0])[1]); return (s.includes("−") ? -1 : 1) * (n("g") * 10000 + n("s") * 100 + n("c")); };
  const cards = text(els.out.innerHTML.slice(0, els.out.innerHTML.indexOf("<h2>")).replace(/<div class="card">/g, "\n")).split("\n");
  const cardOf = (k) => copper(cards.find((c) => c.startsWith(k)).slice(k.length));
  const total = (i) => Object.values(pr).reduce((s, x) => s + copper(x[i]), 0);
  assert(Math.abs(total(4) - cardOf("Cash profit (gold you kept)")) <= 3, "sales page: professions add up to cash profit");
  // Click one for its items; click again to close.
  const openP = (p) => onClick({ target: { closest: (s) => s === "[data-prof]" ? { dataset: { prof: p } } : null } });
  openP("Skinning");
  assert(els.out.innerHTML.includes("aria-expanded=\"true\">▾ Skinning") && /class="sub"[\s\S]*?Light Leather/.test(els.out.innerHTML), "sales page: a profession's items");
  openP("Skinning");
  assert(!els.out.innerHTML.includes("class=\"sub\"><td"), "sales page: closed again");
  // The page's gathered items are Gathering.lua's.
  const lua = require("fs").readFileSync(__dirname + "/../Gathering.lua", "utf8");
  for (const [v, letter] of [["MINED", "M"], ["HERBS", "H"], ["FISHED", "F"]]) {
    const have = page.match(new RegExp("const " + v + " = \"([^\"]*)\""))[1].split(",");
    for (const m of lua.matchAll(new RegExp("= \\{ " + letter + ", \\w+, \\{([^}]*)\\}", "g")))
      for (const n of m[1].matchAll(/"([^"]+)"/g)) assert(have.includes(n[1]), "sales page: " + n[1] + " in " + v);
  }
  console.log("SALES PAGE OK");
}
