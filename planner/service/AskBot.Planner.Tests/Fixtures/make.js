// Writes sellstats.json: made-up AH histories and what engine.js's sellStats says of them, for the C# port's parity test.
// Run after changing sellStats:  node make.js
global.window = globalThis;
require("../../../engine.js");
const P = window.Planner, scan = 1800000000;
let seed = 7;
const rnd = () => (seed = (seed * 48271) % 2147483647) / 2147483647;
const cases = [];
for (let c = 0; c < 60; c++) {
  // From one lone point to a month of scans, evenly spaced or bunched into the last day.
  const n = 1 + Math.floor(rnd() * 25), gap = [1800, 7200, 30000, 90000][c % 4], points = [];
  let t = scan - (c % 5 === 0 ? 50000 : 0);
  for (let i = 0; i < n; i++) {
    const min = 1 + Math.floor(rnd() * 5000);
    points.unshift([t, min, min + Math.floor(rnd() * 900), 1 + Math.floor(rnd() * 400)]);
    t -= Math.floor(gap * (0.5 + rnd()));
  }
  const house = { items: { 1: points } }, s = P.sellStats({ house, scan, o: P.DEFAULTS, point: (id) => P.pricePoint(house, id, scan) }, 1);
  cases.push({ points, expected: s && { quote: s.quote, soldPerDay: s.soldPerDay, thin: s.thin } });
}
require("fs").writeFileSync(__dirname + "/sellstats.json", JSON.stringify({ scan, cases }) + "\n");
console.log(cases.length + " cases: " + cases.filter((x) => !x.expected).length + " no price, " + cases.filter((x) => x.expected && x.expected.thin).length + " thin");
