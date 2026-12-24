// tools/game_items.js: gear from the game's own tables, for tools/build_gear.js: WoWSims leaves out most low-level greens.
// The game stores a share of the item's points for each stat, and armour and damage by item level, so they're worked out here.
// Needs, in one folder, <table>.csv from https://wago.tools/db2/<table>/csv?build=<build>&useHotfixes=true for: TABLES
"use strict";
const fs = require("fs"), path = require("path");
const TABLES = ["ItemSparse", "Item", "RandPropPoints", "ItemArmorTotal", "ItemArmorQuality", "ItemArmorShield", "ArmorLocation",
  "ItemDamageOneHand", "ItemDamageTwoHand", "ItemDamageRanged", "ItemDamageWand", "ItemDamageThrown"];
const UNIQUE_EQUIPPED = 0x80000, CASTER_WEAPON = 0x100; // in Flags_0 and Flags_4
const CASTER_ONE_HAND = 2 / 3, CASTER_TWO_HAND = 0.743; // how much of the damage such a weapon does

function csv(file) {
  const text = fs.readFileSync(file, "utf8"), rows = [];
  let row = [], cell = "", quoted = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (quoted) { if (c !== '"') cell += c; else if (text[i + 1] === '"') { cell += '"'; i++; } else quoted = false; }
    else if (c === '"') quoted = true;
    else if (c === ",") { row.push(cell); cell = ""; }
    else if (c === "\n") { row.push(cell); rows.push(row); row = []; cell = ""; }
    else if (c !== "\r") cell += c;
  }
  if (cell || row.length) { row.push(cell); rows.push(row); }
  const head = rows.shift();
  if (!head || !head.includes("ID")) throw new Error(file + " isn't one of the game's tables");
  return new Map(rows.filter((r) => r.length === head.length).map((r) => [+r[0], Object.fromEntries(head.map((h, i) => [h, r[i]]))]));
}

// The game's slot -> WoWSims' type, and for weapons its hand.
const TYPE = { 1: 1, 2: 2, 3: 3, 16: 4, 5: 5, 20: 5, 9: 6, 10: 7, 6: 8, 7: 9, 8: 10, 11: 11, 12: 12, 13: 13, 21: 13, 22: 13, 17: 13, 14: 13, 23: 13, 15: 14, 25: 14, 26: 14 };
const HAND = { 13: 2, 21: 1, 22: 3, 17: 4, 14: 3, 23: 3 };
const WEAPON = { 0: 1, 1: 1, 4: 4, 5: 4, 6: 6, 7: 9, 8: 9, 10: 8, 13: 3, 15: 2 }, RANGED = { 2: 1, 3: 3, 16: 4, 18: 2, 19: 5 };
// The game's stat -> AskBot's key and what a rating is divided by.
const STAT = { 3: ["AGI", 1], 4: ["STR", 1], 5: ["INT", 1], 6: ["SPI", 1], 7: ["STA", 1], 12: ["DEF", 1], 13: ["DODGE", 12], 14: ["PARRY", 15], 31: ["HIT", 10],
  32: ["CRIT", 14], 36: ["HASTE", 10], 37: ["EXP", 10], 38: ["AP", 1], 39: ["RAP", 1], 41: ["HEAL", 1], 43: ["MP5", 1], 44: ["ARP", 1], 45: ["SP", 1], 48: ["BLOCK", 1] };
const PROF = { 171: "Alchemy", 164: "Blacksmithing", 333: "Enchanting", 202: "Engineering", 165: "Leatherworking", 197: "Tailoring" };

/** Green and better gear by id, as rows of gear.json without sources. */
exports.gameItems = function (folder) {
  const t = Object.fromEntries(TABLES.map((n) => [n, csv(path.join(folder, n + ".csv"))])), items = new Map();
  const levels = (table) => new Map([...t[table].values()].map((r) => [+(r.ItemLevel || r.ID), r]));
  const total = levels("ItemArmorTotal"), quality = levels("ItemArmorQuality"), shield = levels("ItemArmorShield");
  const damage = Object.fromEntries(TABLES.filter((n) => n.startsWith("ItemDamage")).map((n) => [n, levels(n)]));
  for (const [id, i] of t.ItemSparse) {
    const kind = t.Item.get(id), q = +i.OverallQualityID, slot = +i.InventoryType, il = +i.ItemLevel, type = TYPE[slot];
    if (!kind || !type || q < 2 || q > 4 || (kind.ClassID !== "2" && kind.ClassID !== "4") || !total.has(il)) continue;
    const weapon = kind.ClassID === "2", sub = +kind.SubclassID, hand = HAND[slot] || 0, isShield = slot === 14;
    const group = [1, 5, 9].includes(type) || hand === 4 ? 0 : [3, 7, 8, 10, 12].includes(type) ? 1 : [2, 4, 6, 11].includes(type) || slot === 14 || slot === 23 ? 2 : type === 13 ? 3 : 4;
    const points = +(t.RandPropPoints.get(il)?.[{ 2: "Good", 3: "Superior", 4: "Epic" }[q] + "_" + group] || 0);
    const s = {};
    for (let n = 0; n < 10; n++) {
      const [key, per] = STAT[i["StatModifier_bonusStat_" + n]] || [], v = Math.floor(points * i["StatPercentEditor_" + n] / 10000 + 0.5);
      if (key && v) s[key] = +((s[key] || 0) + v / per).toFixed(2);
    }
    const fixed = Object.keys(s).length > 0;
    let armour = 0;
    if (isShield) armour = +shield.get(il)["Quality_" + q];
    else if (!weapon && sub >= 1 && sub <= 4) {
      const name = ["", "Cloth", "Leather", "Mail", "Plate"][sub], part = ["", "Clothmodifier", "Leathermodifier", "Chainmodifier", "Platemodifier"][sub];
      armour = total.get(il)[name] * quality.get(il)["Qualitymod_" + q] * (t.ArmorLocation.get(slot === 20 ? 5 : slot)?.[part] || 0);
    }
    if (armour) s.ARMOR = Math.floor(armour + 0.5);
    const table = !weapon ? null : sub === 19 ? "ItemDamageWand" : sub === 16 ? "ItemDamageThrown" : RANGED[sub] ? "ItemDamageRanged" : hand === 4 ? "ItemDamageTwoHand" : "ItemDamageOneHand";
    const softer = i.Flags_4 & CASTER_WEAPON ? (hand === 4 ? CASTER_TWO_HAND : CASTER_ONE_HAND) : 1;
    const row = { id, n: i.Display_lang, q, t: type, s }, add = (k, v) => { if (v) row[k] = v; };
    if (!weapon && !isShield && type !== 13) add("a", sub <= 4 ? sub : 0);
    if (type === 13) add("w", isShield ? 7 : slot === 23 ? 5 : WEAPON[sub]);
    add("h", hand); add("r", type === 14 ? RANGED[sub] : 0);
    add("d", table ? +(damage[table].get(il)["Quality_" + q] * softer).toFixed(1) : 0); add("sp", weapon ? i.ItemDelay / 1000 : 0);
    add("l", +i.RequiredLevel); add("il", il); add("u", +i.MaxCount === 1 || i.Flags_0 & UNIQUE_EQUIPPED ? 1 : 0); add("b", +i.Bonding);
    add("lc", +i.LimitCategory); if (PROF[i.RequiredSkill]) { add("pr", PROF[i.RequiredSkill]); add("pk", +i.RequiredSkillRank); }
    if (!fixed && points) { row.rs = 1; row.p = points; }
    if ((type === 13 && !row.w) || (type === 14 && !row.r)) continue;
    items.set(id, row);
  }
  return items;
};
