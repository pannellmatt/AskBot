// planner/engine.js: the levelling route planner. Pure functions over window.PLANNER_DATA (no DOM),
// so it can be tested with node (planner/test.js).
(function (root) {
  "use strict";

  const SPECS = {
    9787: "Weaponsmith", 9788: "Armorsmith", 17039: "Master Swordsmith", 17040: "Master Hammersmith",
    17041: "Master Axesmith", 10656: "Dragonscale", 10658: "Elemental", 10660: "Tribal",
    20219: "Gnomish", 20222: "Goblin",
  };
  // Enchanting essences: lesser <-> greater (3 lesser = 1 greater).
  const ESSENCES = [[10938, 10939], [10998, 11082], [11134, 11135], [11174, 11175], [16202, 16203]];
  const COOLDOWN = (name) => /^Transmute:/.test(name) || name === "Mooncloth";
  const AH_CUT = 0.05;
  // AH deposit: 2.5% of the vendor price per hour listed (Dark Leather Tunic, vendor 6s 89c: 4s 13c
  // for 24 h on Forever, 2026-12-02; vanilla's rule). Kept if the item expires, refunded if it sells.
  const DEPOSIT_PER_HOUR = 0.025;
  // Profession ranks: skill cap and the character level to train it (vanilla's numbers; Forever's
  // not confirmed). First Aid, Cooking and Poisons are left uncapped by level.
  const RANKS = [[75, 5, "Apprentice"], [150, 10, "Journeyman"], [225, 20, "Expert"], [300, 35, "Artisan"]];
  const UNRANKED = new Set(["First Aid", "Cooking", "Poisons"]);
  function skillCap(prof, level) {
    if (UNRANKED.has(prof)) return { cap: 300 };
    let cap = 0, next = null;
    for (const [c, l, name] of RANKS) { if (level >= l) cap = c; else if (!next) next = { cap: c, level: l, name }; }
    return { cap, next };
  }
  const SCARCITY = 4, SCARCITY_DEPTH = 0.25; // past the listed supply: 400% of median for 25% more units

  const R = { // recipe tuple fields (planner/build.lua)
    id: 0, prof: 1, orange: 2, yellow: 3, green: 4, grey: 5, item: 6, made: 7, ri: 8, trainA: 9, trainH: 10,
    spec: 11, lvl: 12, name: 13, reag: 14,
  };

  const DEFAULTS = {
    house: "", scan: 0, prof: "Alchemy", mode: "skillup", from: 1, to: 300, also: "", level: 60, spec: 0,
    honored: false, bartering: 0, overtime: 0, maxRecipe: 50, craftWeight: 20, sellChance: 80, sellDays: 3, sellShare: 20, priceBasis: "typical",
    listHours: 8, relistCost: 10, soldShare: 60, deMats: "sell",
    useAH: true, known: [], excluded: [], bags: "",
  };

  function professions(D) {
    const s = new Set(D.recipes.map((r) => r[R.prof]));
    return [...s].sort();
  }
  function specsFor(D, prof) {
    const s = new Set();
    for (const r of D.recipes) if (r[R.prof] === prof && r[R.spec]) s.add(r[R.spec]);
    return [...s].sort((a, b) => a - b).map((id) => ({ id, name: SPECS[id] || "Spec " + id }));
  }

  /** Price point of an item at the chosen scan: the latest point at or before it. */
  function pricePoint(house, id, scan) {
    const pts = house.items[id];
    if (!pts) return null;
    let best = null;
    for (const p of pts) if (p[0] <= scan && (!best || p[0] > best[0])) best = p;
    return best && { ts: best[0], min: best[1], med: Math.max(best[1], best[2]), qty: best[3], current: best[0] === scan };
  }

  /** Median lowest price per scan over `days` days up to the scan (null with fewer than 3 points). */
  function medianLow(house, id, scan, days) {
    const pts = (house.items[id] || []).filter((p) => p[0] <= scan && p[0] > scan - days * 86400);
    if (pts.length < 3) return null;
    const mins = pts.map((x) => x[1]).sort((a, b) => a - b);
    return mins[Math.floor(mins.length / 2)];
  }
  /**
   * Typical price: the lower of the 3-day and 2-week medians of the lowest price, so a spike lasting a few
   * days doesn't count as normal (Fire Protection Potion 2026-11-29: ~31s for a day against ~9-11s usually).
   */
  function typicalPrice(house, id, scan) {
    const short = medianLow(house, id, scan, 3), long = medianLow(house, id, scan, 14);
    return short == null ? long : long == null ? short : Math.min(short, long);
  }

  // AH price ladder from (min, median, qty): unit x costs min + (med-min)*2x/qty up to the listed
  // quantity, then SCARCITY*med for SCARCITY_DEPTH*qty more, then nothing is left.
  function ladderCost(pp, from, n) {
    if (n <= 0) return 0;
    const q = Math.max(1, pp.qty), slope = q > 1 ? (pp.med - pp.min) * 2 / q : 0;
    const lim = q * (1 + SCARCITY_DEPTH);
    if (from + n > lim + 1e-9) return Infinity;
    let cost = 0;
    const a = from, b = Math.min(from + n, q);
    if (b > a) cost += pp.min * (b - a) + slope * (b * b - a * a) / 2;
    const c = Math.max(from, q), e = from + n;
    if (e > c) cost += SCARCITY * pp.med * (e - c);
    return cost;
  }
  function ladderUnit(pp, at) {
    const q = Math.max(1, pp.qty);
    if (at >= q * (1 + SCARCITY_DEPTH)) return Infinity;
    if (at >= q) return SCARCITY * pp.med;
    return pp.min + (q > 1 ? (pp.med - pp.min) * 2 * at / q : 0);
  }

  function parseBags(D, text) {
    const byName = {};
    for (const [id, n] of Object.entries(D.names)) byName[n.toLowerCase()] = +id;
    const bags = {}, unknown = [];
    for (const raw of (text || "").split(/\n|;/)) {
      const line = raw.trim();
      if (!line) continue;
      const m = line.match(/^(.*?)[\s:x×]*(\d+)$/i);
      const name = (m ? m[1] : line).trim().replace(/[\s:x×]+$/i, ""), qty = m ? +m[2] : 1;
      const id = /^\d+$/.test(name) ? +name : byName[name.toLowerCase()];
      if (id) bags[id] = (bags[id] || 0) + qty; else unknown.push(name);
    }
    return { bags, unknown };
  }

  /**
   * Builds the market and recipe context for one set of options. Everything the route search needs
   * and that does not change while it runs.
   */
  function context(D, o) {
    const house = D.houses[o.house] || Object.values(D.houses)[0];
    const side = house.side;
    const scan = o.scan && house.scans.includes(o.scan) ? o.scan : house.scans[house.scans.length - 1];
    const discount = (o.honored ? 0.10 : 0);
    const barter = [0, 0.05, 0.10][o.bartering] || 0;
    const vendorUnit = (id) => {
      const v = D.vendor[id] && D.vendor[id][side === "A" ? 0 : 1];
      if (!v) return null;
      const rep = v[1] ? discount : 0;
      return Math.round(Math.round(v[0] * (1 - rep)) * (1 - barter) * 1000) / 1000;
    };
    const pp = {};
    const point = (id) => (id in pp ? pp[id] : (pp[id] = o.useAH ? pricePoint(house, id, scan) : null));
    const excluded = new Set(o.excluded), known = new Set(o.known);
    const trainKey = side === "A" ? R.trainA : R.trainH;
    const recipeItemPrice = (ri) => {
      const e = D.recipeItems[ri];
      const v = e && e[side === "A" ? 0 : 1];
      const p = point(ri);
      const ah = p ? p.min : null;
      if (v && (ah == null || v <= ah)) return { price: Math.round(v * (1 - barter)), source: "vendor", at: e[side === "A" ? 4 : 5] || "" };
      if (ah != null) return { price: ah, source: "ah" };
      return null;
    };
    const usable = (r) => r[R.lvl] <= o.level && (!r[R.spec] || r[R.spec] === o.spec) && !excluded.has(r[R.id]);
    const profRecipes = D.recipes.filter((r) => r[R.prof] === o.prof && r[R.grey] > o.from && r[R.orange] < o.to && usable(r));
    // How each recipe is learned: known (free), trainer, or a recipe item (bought when it pays off).
    const learn = {}, levelBlocked = [];
    for (const r of profRecipes) {
      const id = r[R.id];
      if (known.has(id)) learn[id] = { how: "known", cost: 0 };
      else if (r[trainKey] !== false) learn[id] = { how: "trainer", cost: r[trainKey] };
      else if (r[R.ri]) {
        const p = recipeItemPrice(r[R.ri]);
        const e = D.recipeItems[r[R.ri]] || [];
        if (p && (e[6] || 0) > o.level) levelBlocked.push({ r, level: e[6], est: e[7] });
        else if (p && p.price <= o.maxRecipe * 10000) learn[id] = { how: "item", cost: p.price, source: p.source, at: p.at, ri: r[R.ri] };
      }
    }
    // Recipes that can make a reagent: this profession (as it levels) and the "also have" one.
    const makers = {};
    for (const r of D.recipes) {
      if (!r[R.item] || !usable(r) || COOLDOWN(r[R.name])) continue;
      const same = r[R.prof] === o.prof, other = o.also && r[R.prof] === o.also;
      if (!same && !other) continue;
      if (same && !learn[r[R.id]] && !known.has(r[R.id])) continue;
      if (same && learn[r[R.id]] && learn[r[R.id]].how === "item") continue; // only once bought; keep it simple
      if (other && r[trainKey] === false && !known.has(r[R.id])) continue;
      (makers[r[R.item]] = makers[r[R.item]] || []).push({ r, same });
    }
    const ess = {};
    for (const [l, g] of ESSENCES) { ess[l] = { other: g, ratio: 1 / 3 }; ess[g] = { other: l, ratio: 3 }; }
    const { bags, unknown } = parseBags(D, o.bags);
    const sellValue = (id) => D.sell[id] || 0; // Auctionator's cache: what a vendor pays
    return { D, o, house, side, scan, vendorUnit, point, learn, levelBlocked, profRecipes, makers, ess, bags, unknownBags: unknown, sellValue, recipeItemPrice };
  }

  /** The cheapest way to get n more units of an item, given what the route already took. */
  function acquire(ctx, st, id, n, skill, depth) {
    // Products an earlier step made come first, at the value that step was credited with.
    const stk = st.stock[id];
    if (stk && stk.n > 1e-9) {
      const k = Math.min(stk.n, n), use = { kind: "stock", id, n: k, cost: k * stk.each };
      if (k >= n - 1e-9) return { cost: use.cost, plan: [use] };
      const more = acquire(ctx, Object.assign({}, st, { stock: Object.assign({}, st.stock, { [id]: null }) }), id, n - k, skill, depth);
      return { cost: use.cost + more.cost, plan: [use].concat(more.plan) };
    }
    let free = 0;
    const have = (ctx.bags[id] || 0) - (st.fromBags[id] || 0);
    if (have > 0) free = Math.min(have, n);
    const rest = n - free;
    const opts = [];
    if (rest <= 0) return { cost: 0, plan: [{ kind: "bags", id, n: free }] };
    const v = ctx.vendorUnit(id);
    if (v != null) opts.push({ kind: "vendor", id, n: rest, cost: v * rest });
    const p = ctx.point(id);
    if (p) opts.push({ kind: "ah", id, n: rest, cost: ladderCost(p, st.bought[id] || 0, rest) });
    const e = ctx.ess[id];
    if (e && depth < 1) {
      const sub = acquire(ctx, st, e.other, rest * (e.ratio >= 1 ? 3 : 1 / 3), skill, depth + 1);
      if (isFinite(sub.cost)) opts.push({ kind: "convert", id, n: rest, cost: sub.cost, sub: sub.plan });
    }
    if (depth < 2) {
      for (const m of ctx.makers[id] || []) {
        const r = m.r;
        if (m.same && r[R.orange] > skill) continue;
        const crafts = rest / r[R.made];
        let cost = crafts * ctx.o.craftWeight * 0.5, plan = [];
        const reag = r[R.reag];
        for (let i = 0; i < reag.length && isFinite(cost); i += 2) {
          const sub = acquire(ctx, st, reag[i], reag[i + 1] * crafts, skill, depth + 1);
          cost += sub.cost; plan = plan.concat(sub.plan);
        }
        if (isFinite(cost)) opts.push({ kind: "craft", id, n: rest, cost, recipe: r, crafts, sub: plan });
      }
    }
    let best = null;
    for (const x of opts) if (!best || x.cost < best.cost) best = x;
    if (!best) return { cost: Infinity, plan: [] };
    const plan = free > 0 ? [{ kind: "bags", id, n: free }, best] : [best];
    return { cost: best.cost, plan };
  }

  function commit(st, plan) {
    for (const x of plan) {
      if (x.kind === "bags") st.fromBags[x.id] = (st.fromBags[x.id] || 0) + x.n;
      else if (x.kind === "stock") st.stock[x.id].n -= x.n;
      else if (x.kind === "ah") st.bought[x.id] = (st.bought[x.id] || 0) + x.n;
      else if (x.kind === "vendor") st.vendor[x.id] = (st.vendor[x.id] || 0) + x.n;
      if (x.sub) commit(st, x.sub);
      if (x.kind === "craft") {
        const k = x.recipe[R.id];
        st.inter[k] = (st.inter[k] || 0) + x.crafts;
      }
      if (x.kind === "convert") st.converted[x.id] = (st.converted[x.id] || 0) + x.n;
      if (x.kind !== "bags") st.spentBy[x.kind] = (st.spentBy[x.kind] || 0) + (x.kind === "craft" || x.kind === "convert" ? 0 : x.cost);
    }
  }

  function chance(ctx, r, s) {
    const y = r[R.yellow], g = r[R.grey];
    const base = g <= y ? (s < g ? 1 : 0) : Math.max(0, Math.min(1, (g - s) / (g - y)));
    return Math.min(1, base * (1 + 0.04 * ctx.o.overtime));
  }

  /**
   * How a product sells, from AuctionDB's scan history up to the chosen scan (last 7 days):
   * - typical: the lower of the 3-day and 2-week medians of the lowest price per scan; quote = the lower of that and the
   *   current lowest (or the current lowest if priceBasis is "now"), so spikes don't drive the route;
   * - gone/added per day: units that left / appeared between scans (sales plus expiries);
   * - chance: gone x sold share / added (an item piling up sells worse), 10%..97%; the fallback option when history is thin;
   * - absorb: how many you can sell: your share of what goes per day, over the selling days.
   */
  function sellStats(ctx, id) {
    const cache = ctx.sellCache || (ctx.sellCache = {});
    if (id in cache) return cache[id];
    const pts = (ctx.house.items[id] || []).filter((p) => p[0] <= ctx.scan && p[0] > ctx.scan - 7 * 86400);
    const p = ctx.point(id);
    if (!p || !pts.length) return (cache[id] = null);
    let typical = typicalPrice(ctx.house, id, ctx.scan);
    if (typical == null) { const mins = pts.map((x) => x[1]).sort((a, b) => a - b); typical = mins[Math.floor(mins.length / 2)]; }
    // Flow over the last day when it has enough scans, else the week: a flood (Shadow Oil, Troll's Blood
    // on 2026-11-29: ~1,900-4,200 listed a day against ~400-800 gone) shows there long before the
    // week's average notices it.
    const flow = (list) => {
      let gone = 0, added = 0;
      for (let i = 1; i < list.length; i++) { const d = list[i][3] - list[i - 1][3]; if (d < 0) gone -= d; else added += d; }
      return { gone, added, days: list.length > 1 ? (list[list.length - 1][0] - list[0][0]) / 86400 : 0, n: list.length };
    };
    const week = flow(pts), lastDay = flow(pts.filter((x) => x[0] > ctx.scan - 86400));
    const f = lastDay.n >= 3 && lastDay.days >= 0.25 ? lastDay : week;
    const thin = week.n < 4 || week.days < 1;
    // "Gone" is sales plus expiries (a scan can't tell them apart): only soldShare of it counts as sold.
    const sold = (ctx.o.soldShare == null ? 60 : ctx.o.soldShare) / 100;
    const gonePerDay = thin ? 0 : f.gone / f.days, addedPerDay = thin ? 0 : f.added / f.days, soldPerDay = gonePerDay * sold;
    const chance = thin ? ctx.o.sellChance / 100 : Math.max(0.1, Math.min(0.97, f.added > 0 ? f.gone * sold / f.added : 0.97));
    // More listed than goes in the selling days: you're one seller of many, so you sell fewer.
    const saturation = soldPerDay > 0 ? Math.min(1, soldPerDay * ctx.o.sellDays / Math.max(1, p.qty)) : 1;
    const absorb = thin ? Math.max(1, p.qty * 0.2) : Math.max(1, soldPerDay * ctx.o.sellDays * ctx.o.sellShare / 100 * saturation);
    const quote = ctx.o.priceBasis === "now" ? p.min : Math.min(p.min, typical);
    return (cache[id] = { quote, now: p.min, typical, chance, absorb, gonePerDay, soldPerDay, addedPerDay, thin, qty: p.qty });
  }
  // Selling k units on top of k0 already sold: the price slides from the quote to 70% of it over
  // the units the market absorbs; past that a product goes to the vendor.
  function sellSlide(absorb, k0, k) {
    const a = Math.min(k0 + k, absorb), b = Math.min(k0, absorb);
    if (a <= b) return { ah: 0, factor: 0 };
    const f = (x) => x - 0.3 * x * x / (2 * absorb);
    return { ah: a - b, factor: f(a) - f(b) };
  }

  /**
   * Best way to sell one unit worth `each` on the AH (after the cut) and `vend` at a vendor: list it up to N
   * times (N from 0, straight to the vendor, to as many listings as fit in the selling days), where
   * each listing sells with the item's daily chance scaled to the listing length, an expired one loses
   * its deposit, each relist costs your time, and what never sells goes to the vendor.
   */
  function bestListing(ctx, ss, each, vend) {
    const o = ctx.o, h = o.listHours || 24;
    const c = Math.max(0, Math.min(1, 1 - Math.pow(1 - ss.chance, h / 24)));
    const dep = Math.floor(vend * DEPOSIT_PER_HOUR * h);
    const max = Math.max(1, Math.floor((o.sellDays * 24) / h + 1e-9));
    let best = { n: 0, value: vend, sells: 0, lost: 0, listings: 0, dep, c };
    for (let n = 1; n <= max; n++) {
      const q = Math.pow(1 - c, n), sells = 1 - q, listings = c > 0 ? sells / c : n;
      const lost = (listings - sells) * dep, effort = (listings - 1) * (o.relistCost || 0);
      const value = sells * each + q * vend - lost - effort;
      if (value > best.value + 1e-9) best = { n, value, sells, lost, listings, dep, c };
    }
    return best;
  }

  /** What units of an item bring on the AH, after `sold` of them, and at a vendor past what the market takes. */
  function sellUnits(ctx, id, sold, units) {
    const vend = ctx.sellValue(id);
    const ss = sellStats(ctx, id);
    if (!ss) return { value: vend * units, ah: 0 };
    const sl = sellSlide(ss.absorb, sold, units);
    const net = ss.quote * (1 - AH_CUT);
    // Each unit put up: listed (and relisted) at its slid price while that pays, else vendored.
    const ahValue = sl.ah > 0 ? sl.ah * bestListing(ctx, ss, sl.factor * net / sl.ah, vend).value : 0;
    return { value: ahValue + vend * (units - sl.ah), ah: sl.ah };
  }

  /**
   * What disenchanting units of an item gives on average (D.de: results recorded on Forever), and what that is worth:
   * sold on the AH like anything else, or, kept for Enchanting, what buying the same would cost.
   * Null: it can't be disenchanted, or what it gives isn't known.
   */
  function disenchant(ctx, id, units, sold) {
    const de = ctx.D.de, kind = de && de.items[id];
    if (!kind) return null;
    // Dust sells in stacks, so a relist's cost in time is nothing for each one.
    const c = ctx.stacks || (ctx.stacks = Object.assign({}, ctx, { o: Object.assign({}, ctx.o, { relistCost: 0 }) }));
    let value = 0;
    const mats = de.kinds[kind][1].map(([mat, each]) => {
      const n = each * units, ss = sellStats(ctx, mat);
      const got = ctx.o.deMats === "keep" ? { value: ss ? ss.quote * n : 0, ah: 0 } : sellUnits(c, mat, (sold && sold[mat]) || 0, n);
      value += got.value;
      return { id: mat, n, ah: got.ah, value: got.value };
    });
    return { value, mats, seen: de.kinds[kind][0] };
  }

  function productValue(ctx, st, r, units) {
    const id = r[R.item];
    if (!id || units <= 0) return { value: 0, ah: 0 };
    if (ctx.o.mode === "profit") return sellUnits(ctx, id, st.sold[id] || 0, units);
    const vend = ctx.sellValue(id) * units;
    const de = ctx.o.mode === "disenchant" ? disenchant(ctx, id, units, st.sold) : null;
    return de && de.value > vend ? { value: de.value, ah: 0, mats: de.mats } : { value: vend, ah: 0 };
  }

  /** Every recipe that can give a point at the first skill, by what a point costs: the Disenchant mode's comparison. */
  function rank(ctx) {
    const s = ctx.o.from, list = [];
    for (const r of ctx.profRecipes) {
      if (r[R.orange] > s || r[R.grey] <= s || !ctx.learn[r[R.id]] || COOLDOWN(r[R.name])) continue;
      const st = { bought: {}, vendor: {}, fromBags: {}, sold: {}, inter: {}, converted: {}, spentBy: {}, stock: {} };
      const ev = evaluate(ctx, st, r, s);
      if (!ev) continue;
      const id = r[R.item], de = id ? disenchant(ctx, id, r[R.made]) : null, ss = id ? sellStats(ctx, id) : null;
      list.push({ r, learn: ctx.learn[r[R.id]], chance: ev.p, cost: ev.cost / ev.crafts, value: ev.value / ev.crafts, point: ev.cost - ev.value, score: ev.score,
        vend: id ? ctx.sellValue(id) * r[R.made] : 0, de, how: ev.mats ? "disenchant" : "vendor", whole: ss ? ss.quote * (1 - AH_CUT) * r[R.made] : null });
    }
    return list.sort((a, b) => a.score - b.score);
  }

  /** Evaluates one recipe at skill s against the current state: cost of one point. */
  function evaluate(ctx, st, r, s) {
    const p = chance(ctx, r, s);
    if (p <= 0) return null;
    const crafts = 1 / p;
    let cost = 0, plan = [];
    const reag = r[R.reag];
    for (let i = 0; i < reag.length; i += 2) {
      const a = acquire(ctx, st, reag[i], reag[i + 1] * crafts, s, 0);
      if (!isFinite(a.cost)) return null;
      cost += a.cost; plan = plan.concat(a.plan);
    }
    const pv = productValue(ctx, st, r, crafts * r[R.made]);
    return { r, crafts, cost, value: pv.value, ahUnits: pv.ah, mats: pv.mats, plan, // A disenchant is another cast: it costs your time like a craft.
      score: cost - pv.value + crafts * ctx.o.craftWeight * (pv.mats ? 1 + r[R.made] : 1), p };
  }

  /** Point-by-point greedy route over the recipes in `have` (spell ids that are learned or bought). */
  function route(ctx, have, shadow) {
    const gain = {}; // shadow recipes (not learned): what they'd have saved at each point, roughly
    const st = { bought: {}, vendor: {}, fromBags: {}, sold: {}, inter: {}, converted: {}, spentBy: {}, stock: {} };
    const points = [];
    let total = 0, gaps = 0;
    const o = ctx.o;
    let shadowEv;
    for (let s = o.from; s < o.to; s++) {
      const cands = [];
      shadowEv = null;
      for (const r of ctx.profRecipes) {
        if (r[R.orange] > s || r[R.grey] <= s) continue;
        const own = have.has(r[R.id]);
        if (!own && !(shadow && shadow.has(r[R.id]))) continue;
        const ev = evaluate(ctx, st, r, s);
        if (ev) (own ? cands : (shadowEv = shadowEv || [])).push(ev);
      }
      let pool = cands.filter((c) => !COOLDOWN(c.r[R.name]));
      if (!pool.length) pool = cands;
      pool.sort((a, b) => a.score - b.score);
      const best = pool[0];
      if (shadowEv) for (const ev of shadowEv) {
        if (COOLDOWN(ev.r[R.name]) && best) continue;
        const d = best ? best.score - ev.score : 1e9;
        if (d > 0) gain[ev.r[R.id]] = (gain[ev.r[R.id]] || 0) + d;
      }
      if (!best) { gaps++; points.push({ s, gap: true }); continue; }
      commit(st, best.plan);
      const item = best.r[R.item];
      if (item) {
        st.sold[item] = (st.sold[item] || 0) + best.ahUnits;
        for (const m of best.mats || []) st.sold[m.id] = (st.sold[m.id] || 0) + m.ah;
        const units = best.crafts * best.r[R.made], k = st.stock[item] || { n: 0, each: 0 };
        const n = k.n + units;
        st.stock[item] = { n, each: n > 0 ? (k.n * k.each + best.value) / n : 0 };
      }
      total += best.score;
      points.push({ s, best, alts: pool.slice(1, 3).map((c) => ({ r: c.r, score: c.score })) });
    }
    return { points, total, gaps, st, gain };
  }

  const better = (a, b) => a.gaps < b.gaps || (a.gaps === b.gaps && a.total < b.total - 1e-6);

  /** Full plan: decides which recipe items to buy (greedy: the purchase that saves most, repeatedly). */
  function plan(D, opts) {
    const o = Object.assign({}, DEFAULTS, opts);
    o.from = Math.max(1, Math.min(299, +o.from)); o.to = Math.max(o.from + 1, Math.min(300, +o.to));
    // Stop at the skill cap your level can train; say so.
    const sc = skillCap(o.prof, o.level);
    let capped = null;
    if (o.to > sc.cap) { capped = { wanted: o.to, cap: sc.cap, next: sc.next }; o.to = Math.max(o.from, sc.cap); }
    const ctx = context(D, o);
    const have = new Set();
    const buyable = [];
    for (const [id, l] of Object.entries(ctx.learn)) {
      if (l.how === "known" || l.cost === 0) have.add(+id); else buyable.push(+id);
    }
    const runWith = (set) => {
      const run = route(ctx, new Set([...have, ...set]));
      for (const id of set) run.total += ctx.learn[id].cost;
      return run;
    };
    // Start from the recipes a route would use if they were all free, then improve: drop the purchase
    // that saves most, or add the most promising one. A shadow pass estimates what each recipe not
    // learned would save, so only the promising ones get a full re-plan.
    const free = route(ctx, new Set([...have, ...buyable]));
    const usedIds = new Set(free.points.filter((p) => !p.gap).map((p) => p.best.r[R.id]));
    let bought = new Set(buyable.filter((id) => usedIds.has(id)));
    let cur = runWith(bought);
    const exact = {}; // id -> net saving of adding it to the current set (exact re-plan)
    const promising = (k) => {
      const rest = new Set(buyable.filter((id) => !bought.has(id)));
      const g = route(ctx, new Set([...have, ...bought]), rest).gain;
      return [...rest].map((id) => ({ id, est: (g[id] || 0) - ctx.learn[id].cost }))
        .filter((x) => x.est > -ctx.learn[x.id].cost * 0.5 && g[x.id] > 0).sort((a, b) => b.est - a.est).slice(0, k);
    };
    for (let n = 0; n < 30; n++) {
      let best = null, bestSet = null;
      for (const id of bought) {
        const s = new Set(bought); s.delete(id);
        const run = runWith(s);
        if (better(run, best || cur)) { best = run; bestSet = s; }
      }
      for (const x of promising(cur.gaps ? 12 : 6)) {
        const s = new Set(bought); s.add(x.id);
        const run = runWith(s);
        exact[x.id] = cur.total - run.total;
        if (better(run, best || cur)) { best = run; bestSet = s; }
      }
      if (!best) break;
      cur = best; bought = bestSet;
    }
    // What each learned recipe saves (route without it, minus the route with it; prices included),
    // and the closest calls among the recipe items left out.
    const savings = {};
    for (const id of bought) {
      const s = new Set(bought); s.delete(id);
      const run = runWith(s);
      savings[id] = run.gaps > cur.gaps ? { needed: true } : { net: run.total - cur.total };
    }
    const skipped = [];
    for (const x of promising(10)) {
      if (ctx.learn[x.id].how !== "item") continue;
      const s = new Set(bought); s.add(x.id);
      skipped.push({ id: x.id, net: cur.total - runWith(s).total });
    }
    skipped.sort((a, b) => b.net - a.net);
    const res = summarize(ctx, cur, bought);
    res.capped = capped;
    for (const l of res.learn) Object.assign(l, savings[l.r[R.id]] || {});
    res.skipped = skipped.map((x) => ({ r: D.recipes.find((r) => r[R.id] === x.id), net: x.net, cost: ctx.learn[x.id].cost, source: ctx.learn[x.id].source }));
    return res;
  }

  // What a point's plan gets from each source, sub-plans (crafted or converted reagents) included:
  // { ah: { id: n }, vendor, bags, stock (products made earlier) }.
  function flatten(plan, out) {
    for (const x of plan) {
      if (x.kind === "ah" || x.kind === "vendor" || x.kind === "bags" || x.kind === "stock") out[x.kind][x.id] = (out[x.kind][x.id] || 0) + x.n;
      if (x.sub) flatten(x.sub, out);
    }
    return out;
  }
  const addBuys = (a, b) => { for (const k of Object.keys(b)) for (const [id, n] of Object.entries(b[k])) a[k][id] = (a[k][id] || 0) + n; };
  function mergeStep(a, b) {
    a.to = b.to; a.crafts += b.crafts; a.cost += b.cost; a.value += b.value; a.score += b.score;
    for (const [id, x] of Object.entries(b.uses)) {
      const u = a.uses[id] || (a.uses[id] = { r: x.r, crafts: 0, points: 0 });
      u.crafts += x.crafts; u.points += x.points;
    }
    addBuys(a.buys, b.buys);
  }

  // Point by point, two recipes that cost about the same take turns: each buys up the cheap
  // listings of its own reagent, so the other is cheaper for the next point (Elixir of Minor Agility
  // with Silverleaf, Swiftness Potion with Briarthorn: 80-81, 81-82, 82-85, ...). A stretch where
  // up to 3 recipes keep coming back is one step to make in any order. Steps on either end of a
  // stretch whose recipe doesn't come back stay their own steps.
  function batchSteps(steps) {
    const out = [];
    let i = 0;
    while (i < steps.length) {
      if (steps[i].gap) { out.push(steps[i++]); continue; }
      const set = new Set([steps[i].r]);
      let j = i + 1;
      while (j < steps.length && !steps[j].gap && (set.has(steps[j].r) || set.size < 3)) set.add(steps[j++].r);
      // [i, j): trim ends whose recipe appears only once in it; a batch needs a recipe to come back.
      const count = (a, b, r) => { let n = 0; for (let k = a; k < b; k++) if (steps[k].r === r) n++; return n; };
      let a = i, b = j;
      while (a < b && count(a, b, steps[a].r) === 1) a++;
      while (b > a && count(a, b, steps[b - 1].r) === 1) b--;
      if (b - a < 3 || a > i) { out.push(steps[i++]); continue; }
      const s = steps[a];
      for (let k = a + 1; k < b; k++) mergeStep(s, steps[k]);
      out.push(s);
      i = b;
    }
    for (const s of out) if (!s.gap) {
      s.batch = Object.values(s.uses).sort((x, y) => y.crafts - x.crafts);
      s.r = s.batch[0].r; // the recipe doing most of it
    }
    return out;
  }

  function summarize(ctx, run, bought) {
    const D = ctx.D, o = ctx.o, st = run.st;
    let steps = [];
    for (const pt of run.points) {
      const last = steps[steps.length - 1];
      if (pt.gap) {
        if (last && last.gap) last.to = pt.s + 1; else steps.push({ gap: true, from: pt.s, to: pt.s + 1 });
        continue;
      }
      const b = pt.best;
      const s = { from: pt.s, to: pt.s + 1, r: b.r, crafts: b.crafts, cost: b.cost, value: b.value, score: b.score,
        alts: pt.alts.map((a) => ({ r: a.r, perPoint: a.score })),
        uses: { [b.r[R.id]]: { r: b.r, crafts: b.crafts, points: 1 } },
        buys: flatten(b.plan, { ah: {}, vendor: {}, bags: {}, stock: {} }) };
      if (last && !last.gap && last.r === b.r) mergeStep(last, s); else steps.push(s);
    }
    steps = batchSteps(steps);
    // Each step's shopping: what to buy for it, priced where the route's buying has got to by then
    // (the AH ladder carries on from earlier steps). Quantities round so the steps add up to the list.
    const cum = { ah: {}, vendor: {}, bags: {}, stock: {} };
    for (const s of steps) {
      if (s.gap) continue;
      s.shop = [];
      for (const kind of ["ah", "vendor", "bags", "stock"]) {
        for (const [id, n] of Object.entries(s.buys[kind])) {
          const before = cum[kind][id] || 0, after = before + n;
          cum[kind][id] = after;
          const qty = Math.ceil(after - 1e-6) - Math.ceil(before - 1e-6);
          if (qty <= 0) continue;
          const cost = kind === "ah" ? ladderCost(ctx.point(+id), before, n) : kind === "vendor" ? ctx.vendorUnit(+id) * n : 0;
          s.shop.push({ id: +id, name: D.names[id] || "Item " + id, n: qty, source: kind, cost });
        }
      }
      s.shop.sort((x, y) => y.cost - x.cost || y.n - x.n);
    }
    // Used recipes and how they are learned.
    const used = new Map();
    for (const s of steps) if (!s.gap) for (const u of s.batch) used.set(u.r[R.id], u.r);
    let training = 0;
    const learnList = [];
    for (const [id, r] of used) {
      const l = ctx.learn[id];
      if (l.how === "trainer") training += l.cost;
      learnList.push({ r, how: l.how, cost: l.cost, source: l.source, at: l.at, ri: l.ri,
        points: steps.reduce((n, s) => n + (s.gap || !s.uses[id] ? 0 : s.uses[id].points), 0) });
    }
    // Shopping list: AH, vendor, from bags.
    const shop = [];
    const add = (id, n, source, cost) => n > 1e-6 && shop.push({ id, name: D.names[id] || "Item " + id, n, source, cost });
    for (const [id, n] of Object.entries(st.bought)) {
      const p = ctx.point(+id);
      add(+id, n, "ah", ladderCost(p, 0, n));
    }
    for (const [id, n] of Object.entries(st.vendor)) add(+id, n, "vendor", ctx.vendorUnit(+id) * n);
    for (const [id, n] of Object.entries(st.fromBags)) add(+id, n, "bags", 0);
    shop.sort((a, b) => b.cost - a.cost);
    const inter = Object.entries(st.inter).map(([id, n]) => {
      const r = D.recipes.find((x) => x[R.id] === +id);
      return { r, crafts: n };
    });
    // What the route makes, to sell afterwards.
    const made = {};
    for (const [id, k] of Object.entries(st.stock)) if (k && k.n > 0.05) made[id] = k.n; // what later steps didn't use up
    const sell = Object.entries(made).map(([id, n]) => {
      // AH figures in both modes: skill-up mode shows them as "if you sold on the AH instead".
      const ss = sellStats(ctx, +id), vend = ctx.sellValue(+id);
      const ahEach = ss ? ss.quote * (1 - AH_CUT) : 0;
      const de = o.mode === "disenchant" ? disenchant(ctx, +id, n) : null;
      return { each: st.stock[id].each, de: de && de.value > vend * n ? de : null, id: +id, name: D.names[id] || "Item " + id, n, ahEach, vend, ss, list: ss ? bestListing(ctx, ss, ahEach, vend) : null,
        absorbed: ss ? Math.min(1, ss.absorb / n) : 0, likely: ss ? ss.chance : 0 };
    }).sort((a, b) => b.n * Math.max(b.ahEach, b.vend) - a.n * Math.max(a.ahEach, a.vend));
    // Disenchant mode: all the mats together.
    const mats = {};
    for (const x of sell) for (const m of x.de ? x.de.mats : []) mats[m.id] = (mats[m.id] || 0) + m.n;
    const deMats = Object.entries(mats).map(([id, n]) => ({ id: +id, name: D.names[id] || "Item " + id, n, ss: sellStats(ctx, +id) }))
      .sort((a, b) => b.n * (b.ss ? b.ss.quote : 0) - a.n * (a.ss ? a.ss.quote : 0));
    const spent = shop.reduce((t, x) => t + x.cost, 0);
    const recipeCost = [...bought].reduce((t, id) => t + (ctx.learn[id].how === "item" ? ctx.learn[id].cost : 0), 0);
    // Products count only if they're left at the end: a later step that used one from stock paid
    // its credited value in its own cost (not in the shopping list), so counting it as sold too
    // made the headline cost look cheaper than it is.
    const madeValue = steps.reduce((t, s) => t + (s.value || 0), 0);
    let value = 0;
    for (const id of Object.keys(made)) value += made[id] * st.stock[id].each; // the same products the sell table lists
    const reused = madeValue - value;
    const crafts = steps.reduce((t, s) => t + (s.crafts || 0), 0) +
      Object.values(st.inter).reduce((t, n) => t + n, 0);
    const stale = shop.filter((x) => x.source === "ah" && ctx.point(x.id) && !ctx.point(x.id).current).length;
    return {
      ok: run.gaps === 0, gaps: steps.filter((s) => s.gap), steps, learn: learnList, shop, inter, sell, deMats, ranked: o.mode === "disenchant" ? rank(ctx) : null,
      spent, recipeCost, training, value, reused, net: spent + recipeCost + training - value, crafts,
      scan: ctx.scan, house: ctx.house, levelBlocked: ctx.levelBlocked, side: ctx.side, stale, unknownBags: ctx.unknownBags,
      auctionator: auctionatorList(o, shop.filter((x) => x.source === "ah")),
    };
  }

  /** Auctionator shopping list import text: one exact-name search per item, with the quantity. */
  function auctionatorList(o, items) {
    const name = "AskBot " + o.prof + " " + o.from + "-" + o.to;
    return [name].concat(items.map((x) => '"' + x.name + '";;;;;;;;;;;;;' + Math.ceil(x.n))).join("^");
  }

  root.Planner = { plan, batchSteps, skillCap, typicalPrice, sellStats, professions, specsFor, DEFAULTS, R, SPECS, pricePoint, ladderCost, chance, parseBags, bestListing };
})(typeof window !== "undefined" ? window : globalThis);
