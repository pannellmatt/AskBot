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
console.log("ALL PASSED");
const r2 = P.plan(D, { prof: "Alchemy", from: 150, to: 275 });
console.log("savings:", r2.learn.map((l) => `${l.r[13]} ${l.how} ${l.at || ""} ${l.needed ? "needed" : g(l.net || 0)}`).join("; "));
console.log("skipped:", r2.skipped.slice(0, 6).map((x) => `${x.r[13]} ${g(x.cost)} ${g(x.net)}`).join("; "));
