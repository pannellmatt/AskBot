// planner/status.js: the service's status line on each page: how old the data is, build errors, Rebuild now.
// Opened as a file (update.cmd), the page shows data.js as it was last built: if the service is running, link to its page instead.
(function () {
  "use strict";
  if (location.protocol === "file:") {
    const service = "http://127.0.0.1:5187/";
    // The answer can't be read from here, only that there was one.
    fetch(service + "api/here", { mode: "no-cors", cache: "no-store" }).then(() => {
      const box = document.createElement("div"), a = document.createElement("a");
      box.className = "warn"; box.style.margin = "8px 0 0";
      a.textContent = "Open the live planner"; a.style.color = "var(--accent)";
      // The settings are in the address and change as you use the page, so take them when the link is used.
      const aim = () => { a.href = service + location.pathname.split("/").pop() + location.search; };
      for (const e of ["pointerdown", "focus", "click"]) a.addEventListener(e, aim);
      aim();
      box.append("This is the file copy, which only updates when you run update.cmd. The planner service is running and has newer data as the game saves it. ", a);
      document.querySelector("header").append(box);
    }, () => {}); // Not running: the file copy is all there is.
    return;
  }
  if (!/^https?:$/.test(location.protocol)) return;
  const nav = document.getElementById("nav"); // Pages that need the service: linked only here.
  if (nav) for (const [href, name] of [["grind.html", "Grind"], ["farm.html", "Farm Planner"], ["myfarms.html", "My Farms"], ["upgrades.html", "Upgrade Finder"], ["market.html", "Auction Prices"]]) {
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
