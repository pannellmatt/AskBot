// tools/build_gear.js: bakes planner/gear.json, the Upgrade Finder's items and weights, from:
//   WoWSims Forever's item database (https://github.com/wowsims/forever, MIT): assets/database/db.json of a release
//   the game's own tables, for the gear that lacks, and what profession gear needs (tools/game_items.js)
//   Gear.lua's levelling weights and class rules (tools/gear_weights.lua), so page and addon agree
//   planner/simweights.json: level 60 weights (tools/sim_weights.js)
//   node tools/build_gear.js <db.json> <version> <folder of the game's tables> [luajit]
// Rerun after changing the weights in Gear.lua (tests/smoke.lua checks) or for a newer WoWSims.
"use strict";
const fs = require("fs"), path = require("path"), { execFileSync } = require("child_process");
const [dbFile, version, tables, luajit = "luajit"] = process.argv.slice(2);
if (!tables) { console.error("usage: node tools/build_gear.js <db.json> <version> <tables> [luajit]"); process.exit(2); }
const { gameItems } = require("./game_items.js");
const root = path.join(__dirname, ".."), db = JSON.parse(fs.readFileSync(dbFile));
const PHASE = 1; // what is out in the game: CURRENT_PHASE in WoWSims' ui/sim/constants/other.ts

// Stats in WoWSims' order -> AskBot's keys. Ratings become percent: in Forever 10 rating is 1% hit or haste and 14 is 1%
// crit, at every level (the game's CombatRatings table).
const SCHOOLS = [6, 7, 8, 9, 10, 11];
function keys(s) {
  const v = (i) => s[i] || 0, o = {}, put = (k, x) => { if (x) o[k] = +x.toFixed(2); };
  put("STR", v(0)); put("AGI", v(1)); put("STA", v(2)); put("INT", v(3)); put("SPI", v(13));
  const both = Math.min(v(4), v(5));
  put("SP", both); put("HEAL", v(4) - both);
  put("SPX", v(5) - both + Math.max(...SCHOOLS.map(v))); // damage only, or one school's
  put("AP", v(14)); put("RAP", Math.max(0, v(15) - v(14))); // ranged includes the general attack power
  put("FAP", v(16)); put("HIT", v(17) / 10); put("CRIT", v(18) / 14); put("HASTE", v(19) / 10);
  put("ARP", v(20)); put("EXP", v(21) / 10); put("DEF", v(22)); put("BLOCK", v(24)); put("DODGE", v(25) / 12); put("PARRY", v(26) / 15);
  put("ARMOR", v(27) + v(28)); put("MP5", v(31)); put("RES", [32, 33, 34, 35, 36].reduce((a, i) => a + v(i), 0));
  return o;
}
const zone = new Map(db.zones.map((z) => [z.id, z.name])), npc = new Map(db.npcs.map((n) => [n.id, n.name])), faction = new Map(db.factions.map((f) => [f.id, f.name]));
const PROF = { 1: "Alchemy", 2: "Blacksmithing", 3: "Enchanting", 4: "Engineering", 5: "Herbalism", 6: "Inscription", 7: "Jewelcrafting", 8: "Leatherworking", 9: "Mining", 10: "Skinning", 11: "Tailoring" };
const REP = { 4: "Neutral", 5: "Friendly", 6: "Honored", 7: "Revered", 8: "Exalted" };
// [kind, text, side (1 Alliance, 2 Horde, 0 both), quest id]
function source(s) {
  if (s.quest) return ["quest", s.quest.name + (zone.get(s.quest.zoneId) ? " (" + zone.get(s.quest.zoneId) + ")" : ""), s.quest.faction || 0, s.quest.id];
  if (s.soldBy) return ["vendor", s.soldBy.npcName + (zone.get(s.soldBy.zoneId) ? ", " + zone.get(s.soldBy.zoneId) : ""), s.soldBy.faction || 0];
  if (s.crafted) return ["crafted", PROF[s.crafted.profession] || "a profession", 0];
  if (s.rep) return ["rep", (faction.get(s.rep.repFactionId) || "a faction") + " " + (REP[s.rep.repLevel] || ""), s.rep.factionId || 0];
  if (s.pvp) return ["pvp", s.pvp.rankGear ? "PvP rank gear" : "PvP", s.pvp.faction || 0];
  if (s.drop) {
    const d = s.drop, who = npc.get(d.npcId) || d.otherName, where = zone.get(d.zoneId);
    if (!where) return ["world", who || "World drop", 0];
    return [d.difficulty === 2 ? "raid" : d.difficulty === 1 ? "dungeon" : "mob", (who ? who + ", " : "") + where, 0];
  }
  return null;
}
const suffixes = {}, items = [], game = gameItems(tables), listed = new Set(db.items.map((i) => i.id));
for (const i of db.items) {
  if (i.phase > PHASE || !i.type || !(i.quality >= 1)) continue;
  const o = i.scalingOptions["0"], stats = keys(o.stats || {});
  const dps = o.unroundedDps ? +o.unroundedDps.toFixed(1) : 0;
  const sources = [], seen = new Set();
  for (const s of i.sources || []) { const x = source(s); if (x && !seen.has(x[0] + x[1])) { seen.add(x[0] + x[1]); sources.push(x); } }
  const row = { id: i.id, n: i.name, q: i.quality, t: i.type, s: stats };
  const add = (k, v) => { if (v) row[k] = v; };
  add("a", i.armorType); add("w", i.weaponType); add("h", i.handType); add("r", i.rangedWeaponType); add("d", dps); add("sp", i.weaponSpeed);
  add("l", i.reqLvl); add("il", o.ilvl); add("u", i.unique ? 1 : 0); add("b", i.bindType); add("c", i.classAllowlist);
  add("f", i.factionRestriction); add("lc", i.limitCategory); add("lq", i.limitQuantity); add("set", i.setName);
  add("x", (i.itemEffects || []).length || (i.pseudoStats || []).some((v) => v) ? 1 : 0);
  add("pr", game.get(i.id)?.pr || PROF[i.requiredProfession]); add("pk", game.get(i.id)?.pk);
  add("src", sources.length ? sources : 0);
  if (i.randomSuffixOptions) { row.rs = 1; row.p = o.randPropPoints; for (const id of i.randomSuffixOptions) suffixes[id] = 0; }
  items.push(row);
}
// No sources: they count when worn or on the auction house.
for (const [id, row] of game) if (!listed.has(id)) items.push(row);
for (const s of db.randomSuffixes) if (s.id in suffixes) suffixes[s.id] = { n: s.name, s: s.unitStats?.stats || [] };
// A suffix gives each stat its share (in 10,000ths) of the item's points, rounded: worked out raw, then turned into keys.
const wanted = new Set(items.filter((i) => i.rs).map((i) => i.p));
for (const id in suffixes) {
  const { n, s } = suffixes[id], by = {};
  for (const p of wanted) by[p] = keys(s.map((x) => Math.floor(p * x / 10000 + 0.5)));
  suffixes[id] = { n, by };
}
const classes = JSON.parse(execFileSync(luajit, [path.join(__dirname, "gear_weights.lua")], { encoding: "utf8" }));
const sim = JSON.parse(fs.readFileSync(path.join(root, "planner", "simweights.json")));
const lines = (list) => "[\n" + list.map((x) => JSON.stringify(x)).join(",\n") + "\n]";
fs.writeFileSync(path.join(root, "planner", "gear.json"), `{"about":"Made by tools/build_gear.js; don't edit. Items: WoWSims Forever ${version} (https://github.com/wowsims/forever), MIT License, Copyright (c) 2022 wowsims team.",
"version":${JSON.stringify(version)},"phase":${PHASE},
"classes":${JSON.stringify(classes)},
"sim":${JSON.stringify(sim)},
"suffixes":{\n${Object.entries(suffixes).map(([k, v]) => JSON.stringify(k) + ":" + JSON.stringify(v)).join(",\n")}\n},
"items":${lines(items)}}\n`);
console.log(`gear.json: ${items.length} items, ${Object.keys(suffixes).length} suffixes, ${sim.specs.length} simulated specs (WoWSims Forever ${version})`);
