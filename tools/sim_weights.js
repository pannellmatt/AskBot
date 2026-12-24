// tools/sim_weights.js: level 60 stat weights and hit curves for the planner's Upgrade Finder, measured with WoWSims Forever
// (https://github.com/wowsims/forever, MIT). It only simulates level 60, and only specs with a ready-made setup are here.
//   node tools/sim_weights.js <wowsimcli.exe> <db.json> <folder with the repository's ui/specs> <version> > planner/simweights.json
// Each stat is added on its own and simmed again with the same random numbers; the weight is the DPS gained per point.
// Hit is swept instead, since it is worth nothing past the cap: the curve is DPS over a set without hit, by hit rating on gear.
"use strict";
const fs = require("fs"), os = require("os"), path = require("path"), { execFile, execFileSync } = require("child_process");
const [cli, dbFile, src, version] = process.argv.slice(2);
if (!version) { console.error("usage: node tools/sim_weights.js <wowsimcli.exe> <db.json> <ui/specs' parent> <version>"); process.exit(2); }
const env = { ...process.env, DO_NOT_TRACK: "1" }; // no usage or crash reports to its authors
const SPECS = [ // class, AskBot's spec name, setup, main hand counts (melee), ranged counts
  ["SHAMAN", "Enhancement", "shaman/enhancement/defaults.siml", "melee"],
  ["SHAMAN", "Elemental", "shaman/elemental/defaults.siml", "caster"],
  ["DRUID", "Balance", "druid/balance/defaults.siml", "caster"],
  ["PRIEST", "Shadow", "priest/dps/defaults.siml", "caster"],
  // Not Retribution: its setups have no rotation outside the website, and sim at 0.
  ["HUNTER", "Beast Mastery", "hunter/dps/builds/bm.siml", "ranged"],
  ["HUNTER", "Marksmanship", "hunter/dps/builds/mm.siml", "ranged"],
  ["HUNTER", "Survival", "hunter/dps/builds/sv.siml", "ranged"],
];
const STAT = { STR: [0], AGI: [1], INT: [3], SPI: [13], SP: [4, 5], AP: [14, 15], RAP: [15], CRIT: [18], HASTE: [19], ARP: [20], EXP: [21], MP5: [31] };
const PSEUDO = { DPS: 0, RDPS: 2 };
const STEP = { STR: 60, AGI: 60, INT: 60, SPI: 60, SP: 60, AP: 120, RAP: 120, CRIT: 56, HASTE: 40, ARP: 100, EXP: 20, MP5: 30, DPS: 10, RDPS: 10 };
const WEIGH = { melee: ["STR", "AGI", "INT", "SPI", "SP", "AP", "CRIT", "HASTE", "ARP", "EXP", "MP5", "DPS"],
  caster: ["INT", "SPI", "SP", "CRIT", "HASTE", "MP5"], ranged: ["AGI", "INT", "SPI", "AP", "RAP", "CRIT", "HASTE", "ARP", "MP5", "RDPS"] };
const HIT = 17, ITERATIONS = +process.env.ITERATIONS || 20000, tmp = fs.mkdtempSync(path.join(os.tmpdir(), "simweights-"));
const items = new Map(JSON.parse(fs.readFileSync(dbFile)).items.map((i) => [i.id, i]));
const plain = (x) => x && typeof x === "object" && !Array.isArray(x);
function over(under, top) {
  const o = { ...under };
  for (const k in top) o[k] = plain(top[k]) && plain(under[k]) && !["consumables", "rotation", "equipment"].includes(k) ? over(under[k], top[k]) : top[k];
  return o;
}
let n = 0;
function sim(base, bonus, label) {
  const r = structuredClone(base), p = r.raid.parties[0].players[0], file = path.join(tmp, ++n + ".json");
  const b = p.bonusStats = p.bonusStats || {};
  b.stats = Array.from({ length: 40 }, (_, i) => (b.stats?.[i] || 0) + (bonus.stats?.[i] || 0));
  b.pseudoStats = Array.from({ length: 46 }, (_, i) => (b.pseudoStats?.[i] || 0) + (bonus.pseudo?.[i] || 0));
  r.simOptions = { ...r.simOptions, iterations: ITERATIONS, randomSeed: "12345" };
  fs.writeFileSync(file, JSON.stringify(r));
  return new Promise((ok, no) => execFile(cli, ["sim", "--infile", file], { env, maxBuffer: 1 << 28 }, (e, out, err) => {
    if (e) return no(new Error(err || e.message));
    const o = JSON.parse(out);
    if (!o.raidMetrics) return no(new Error(label + ": " + JSON.stringify(o.error || o).slice(0, 600)));
    ok(o.raidMetrics.dps.avg);
  }));
}
async function pool(jobs, size) { const out = []; let at = 0;
  await Promise.all(Array.from({ length: size }, async () => { while (at < jobs.length) { const i = at++; out[i] = await jobs[i](); } })); return out; }

(async () => {
  const jobs = [], specs = [];
  for (const [cls, name, setup, kind] of SPECS) {
    const read = (file) => JSON.parse(execFileSync(cli, ["siml", "parse", "-json", path.join(src, file)], { env, maxBuffer: 1 << 28 }));
    // A build holds only what differs from its spec's defaults: laid over them, as the simulator does.
    const parsed = setup.includes("/builds/") ? over(read(setup.replace(/builds\/.*/, "defaults.siml")), read(setup)) : read(setup);
    const base = parsed.raid ? parsed : { raid: { parties: [{ players: [parsed.player], buffs: parsed.partyBuffs || {} }], buffs: parsed.raidBuffs || {}, debuffs: parsed.debuffs || {}, tanks: parsed.tanks || [] },
      encounter: parsed.encounter, simOptions: {}, type: "SimTypeIndividual" };
    const gear = base.raid.parties[0].players[0].equipment.items;
    const hit0 = gear.reduce((s, g) => s + (items.get(g.id)?.scalingOptions?.["0"]?.stats?.[HIT] || 0), 0);
    const s = { cls, name, setup, kind, hit0, dps: 0, w: {}, curve: [] };
    specs.push(s);
    jobs.push(async () => { s.dps = await sim(base, {}, name); });
    for (const k of WEIGH[kind]) jobs.push(async () => { s.w[k] = await sim(base, k in STAT ? { stats: Object.fromEntries(STAT[k].map((i) => [i, STEP[k]])) } : { pseudo: { [PSEUDO[k]]: STEP[k] } }, name + " " + k); });
    for (let hit = 0; hit <= 240; hit += 20) jobs.push(async () => { s.curve.push([hit, await sim(base, { stats: { [HIT]: hit - hit0 } }, name + " hit " + hit)]); });
  }
  await pool(jobs, Math.max(1, Math.floor(os.cpus().length / 4))); // the simulator uses several cores itself
  const round = (x, d) => +x.toFixed(d);
  const out = { version, level: 60, iterations: ITERATIONS, specs: specs.map((s) => {
    if (!(s.dps > 100)) throw new Error(s.name + " does " + s.dps + " DPS: its setup has no rotation?");
    s.curve.sort((a, b) => a[0] - b[0]);
    const weights = {};
    for (const k in s.w) { const w = (s.w[k] - s.dps) / STEP[k]; weights[k] = w > 0.004 ? round(w, 3) : 0; }
    let top = 0; // more hit never hurts: what looks like it is noise
    return { class: s.cls, name: s.name, setup: s.setup, dps: round(s.dps, 0), gearHit: s.hit0, weights,
      hit: s.curve.map(([h, d]) => [h, top = Math.max(top, round(d - s.curve[0][1], 1))]) };
  }) };
  console.log("{\n" + Object.entries(out).map(([k, v]) => JSON.stringify(k) + ":" + (k === "specs" ? "[\n" + v.map((x) => JSON.stringify(x)).join(",\n") + "\n]" : JSON.stringify(v))).join(",\n") + "\n}");
  fs.rmSync(tmp, { recursive: true });
})().catch((e) => { console.error(e.message); process.exit(1); });
