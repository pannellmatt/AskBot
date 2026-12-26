// planner/farm.js: what farm.html and grind.html (and, for its helpers, myfarms.html) share: the settings, the calls to the service, and how a farm is shown.
(function () {
  "use strict";
  const $ = (id) => document.getElementById(id);
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;" }[c]));
  function money(c) {
    c = Math.round(c);
    const g = Math.floor(c / 10000), s = Math.floor(c % 10000 / 100), k = c % 100, p = [];
    if (g) p.push('<span class="g">' + g + "g</span>");
    if (g || s) p.push('<span class="s">' + s + "s</span>");
    if (!g) p.push('<span class="c">' + k + "c</span>");
    return p.join(" ");
  }
  const pct = (x) => (x >= 0.1 ? (x * 100).toFixed(0) : x >= 0.001 ? (x * 100).toFixed(1) : (x * 100).toFixed(2)) + "%";
  const when = (ts) => new Date(ts * 1000).toLocaleString(undefined, { weekday: "short", day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });

  const FIELDS = ["character", "level", "killSeconds", "hoursPerDay", "skinning", "elites", "zone", "house", "enemyZones", "buffed", "vendorOnly", "onlyMine"];
  let saved = {};
  try { saved = JSON.parse(localStorage.getItem("farmState2") || "{}"); } catch (e) {}
  const value = (el) => el.type === "checkbox" ? el.checked : el.value;

  function options(sel, list, first) {
    const now = sel.value || saved[sel.id] || "";
    sel.innerHTML = (first ? '<option value="">' + esc(first) + "</option>" : "")
      + list.map((o) => '<option value="' + esc(o.id) + '">' + esc(o.name) + "</option>").join("");
    if ([...sel.options].some((o) => o.value === String(now))) sel.value = now;
  }

  /** Reads the settings, asks the service, and hands the answer to show(result). Again at each change. */
  function start(path, show, extra) {
    for (const id of FIELDS) {
      const el = $(id);
      if (!el) continue;
      if (id in saved && el.tagName !== "SELECT") { if (el.type === "checkbox") el.checked = saved[id]; else el.value = saved[id]; }
      el.addEventListener("change", load);
    }
    let turn = 0;
    async function load() {
      const q = new URLSearchParams(extra ? extra() : {});
      for (const id of FIELDS) {
        const el = $(id);
        if (!el) continue;
        const v = el.tagName === "SELECT" && !el.options.length ? saved[id] || "" : value(el);
        saved[id] = v;
        if (v !== "") q.set(id, v);
      }
      try { localStorage.setItem("farmState2", JSON.stringify(saved)); } catch (e) {}
      const mine = ++turn;
      let r, body;
      try { r = await fetch(path + "?" + q); body = await r.json().catch(() => ({})); } catch (e) { r = null; }
      if (mine !== turn) return; // A newer request is on its way.
      if (!r || !r.ok) {
        $("out").innerHTML = '<div class="warn">' + esc(!r ? "The planner service isn't answering." : body.error || "Check the settings on the left.") + "</div>";
        if (r && r.status === 503) setTimeout(load, 5000);
        return;
      }
      if ($("zone")) options($("zone"), body.zones, "Anywhere");
      const secs = (x) => x.toFixed(1) + " s", p = body.pace;
      options($("character"), body.characters.map((c) => ({ id: c.name, name: c.name + " (" + c.level + ")" })), body.characters.length ? "" : "none yet");
      if (body.character) $("character").value = body.character;
      $("level").placeholder = body.level;
      $("killSeconds").placeholder = p.fights ? "yours: " + p.fightSeconds.toFixed(1) : "guess: " + p.fightSeconds;
      $("pace").innerHTML = $("killSeconds").value ? "Using your typed time for every mob. Clear it to use your own kills."
        : p.fights ? "<b>Timed in game:</b> " + secs(p.fightSeconds) + " a fight over " + p.fights + " normal mobs near level " + body.level
          + (p.buffed ? " with extra buffs on" : "") + (p.gaps ? ", and " + secs(p.otherSeconds) + " looting and resting between them" + (p.otherFromAll ? " (from all your kills)." : ".") : ". Not yet enough kills in a row to time what's between them.")
          + ($("buffed").checked && !p.buffed ? " <b>Too few kills with extra buffs on yet</b>, so this is all of them." : !p.buffed && p.buffedFights ? " (" + p.buffedFights + " more with extra buffs on: tick the box to use those.)" : "")
        : "<b>No timed kills near level " + body.level + " yet, so these are guesses.</b> Farm solo with AskBot on (5 normal mobs or more; elites don't count), then /reload.";
      options($("house"), body.houses.map((h) => ({ id: h, name: h })));
      $("house").value = body.house;
      $("enemyLabel").textContent = "Include " + (body.side === "H" ? "Alliance" : "Horde") + " home zones";
      $("enemyZones").parentElement.hidden = !body.side;
      $("dataline").textContent = body.house + " · AH scan " + when(body.scan) + " · forever-db " + body.worldBuild
        + (body.worldError ? " · couldn't read the newer forever-db: " + body.worldError : "");
      show(body.result);
    }
    load();
    return load;
  }

  const where = (f) => esc(f.zone) + ' <span class="muted">' + f.mapX + ", " + f.mapY + "</span>";
  const levels = (f) => (f.minLevel === f.maxLevel ? f.minLevel : f.minLevel + "–" + f.maxLevel) + (f.elite ? " elite" : "");
  const timed = (f) => f.timedKills ? ' <span class="tag mine" title="Your own pace here: ' + f.yourSeconds.toFixed(1) + " s from kill to kill, over " + f.timedKills + ' kills">your pace</span>' : "";
  const flags = (f) => timed(f) + (f.crowded ? ' <span class="tag" title="It makes more of a main drop than the AH takes">crowded</span>' : "");

  function drops(f, item) {
    return '<table><tr><th>Drop</th><th class="n">Chance</th><th>From</th><th class="n">An hour</th><th class="n">Worth an hour</th><th>Priced at</th></tr>'
      + '<tr><td>Coin</td><td></td><td></td><td></td><td class="n">' + money(f.coinPerHour) + "</td><td></td></tr>"
      + f.drops.map((d) => "<tr" + (d.itemId === item ? ' class="hit"' : "") + '><td class="q' + d.quality + '">' + esc(d.name) + (d.skinned ? ' <span class="muted">skinned</span>' : "")
        + (d.crowded ? ' <span class="tag">crowded</span>' : "") + '</td><td class="n">' + pct(d.chance) + '</td><td class="muted">' + esc(d.chanceSource)
        + '</td><td class="n">' + (d.unitsPerHour >= 10 ? d.unitsPerHour.toFixed(0) : d.unitsPerHour.toFixed(2)) + '</td><td class="n">' + money(d.copperPerHour)
        + '</td><td class="muted">' + esc(d.priceSource) + "</td></tr>").join("") + "</table>"
      + (f.warnings.length ? '<div class="small muted notes">' + f.warnings.map(esc).join(" · ") + "</div>" : "");
  }

  window.FarmPage = { $, esc, money, start, where, levels, flags, drops, when };
})();
