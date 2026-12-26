// planner/status.js: the service's status line on each page: how old the data is, build errors, Rebuild now.
// Does nothing when the page is opened as a file (update.cmd), where there is no service.
(function () {
  "use strict";
  if (!/^https?:$/.test(location.protocol)) return;
  const nav = document.getElementById("nav"); // Pages that need the service: linked only here.
  if (nav) for (const [href, name] of [["grind.html", "Grind"], ["farm.html", "Farm Planner"], ["myfarms.html", "My Farms"], ["upgrades.html", "Upgrade Finder"]]) {
    const a = document.createElement("a");
    a.href = href; a.textContent = name; a.style.cssText = "font-size:13px;font-weight:400;margin-left:10px;color:var(--accent)";
    nav.append(a);
  }
  const line = document.createElement("div"), warn = document.createElement("div");
  line.className = "sub"; warn.className = "warn"; warn.style.margin = "8px 0 0"; warn.hidden = true;
  document.querySelector("header").append(line, warn);
  const text = document.createElement("span"), fresh = document.createElement("a"), btn = document.createElement("a");
  for (const a of [fresh, btn]) { a.href = "#"; a.style.color = "var(--accent)"; a.style.marginLeft = "8px"; }
  fresh.textContent = "New data: reload the page"; fresh.hidden = true;
  btn.textContent = "Rebuild now";
  line.append(text, fresh, btn);

  const ago = (ts) => {
    const m = Math.max(0, Math.round((Date.now() / 1000 - ts) / 60));
    return m < 1 ? "just now" : m < 60 ? m + " min ago" : m < 48 * 60 ? Math.round(m / 60) + " h ago" : Math.round(m / 1440) + " days ago";
  };
  const shown = window.PLANNER_DATA ? window.PLANNER_DATA.built : 0;
  const live = !document.querySelector("script[src=\"data.js\"]"); // Grind and Farm ask the service each time.

  function show(s) {
    const saved = s.data && s.data.savedAt;
    text.textContent = (s.building ? "Rebuilding… " : "")
      + (s.data ? "Data built " + ago(s.data.builtAt) : "No data built yet")
      + (saved ? ", from files the game saved " + ago(saved) : "")
      + ". The game saves only on /reload or logout.";
    const bad = s.lastBuild && !s.lastBuild.ok;
    warn.hidden = !bad;
    if (bad) warn.textContent = "The last rebuild (" + ago(s.lastBuild.finishedAt) + ") failed"
      + (s.data ? ", so this is the data from before it: " : ": ") + s.lastBuild.error;
    fresh.hidden = live || !(s.data && s.data.builtAt > shown);
  }
  async function refresh() {
    try {
      const r = await fetch("/api/status");
      if (!r.ok) throw new Error(r.status);
      show(await r.json());
    } catch (e) {
      text.textContent = "The planner service isn't answering, so this data may be out of date.";
    }
  }
  fresh.addEventListener("click", (e) => { e.preventDefault(); location.reload(); });
  btn.addEventListener("click", async (e) => {
    e.preventDefault();
    text.textContent = "Rebuilding…";
    try { await fetch("/api/rebuild", { method: "POST", headers: { "X-AskBot-Planner": "1" } }); } catch (x) {}
    refresh();
  });
  refresh();
  setInterval(refresh, 15000);
})();
