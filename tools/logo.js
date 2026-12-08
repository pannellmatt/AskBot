// Draws AskBot's logo: a gold chat bubble holding a map pin, on a dark rounded square. Usage: node logo.js out.png [size]
const fs = require("fs"), zlib = require("zlib");
const out = process.argv[2], N = +(process.argv[3] || 512), SS = 4;
// Signed distances (negative inside), in a 0..1 square.
const roundRect = (x, y, cx, cy, hw, hh, r) => {
  const qx = Math.abs(x - cx) - hw + r, qy = Math.abs(y - cy) - hh + r;
  return Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - r;
};
const circle = (x, y, cx, cy, r) => Math.hypot(x - cx, y - cy) - r;
// Triangle by edge functions (convex, points a, b, c).
const tri = (x, y, a, b, c) => {
  const e = (p, q) => { const dx = q[0] - p[0], dy = q[1] - p[1], l = Math.hypot(dx, dy); return ((x - p[0]) * dy - (y - p[1]) * dx) / l; };
  const s = Math.sign(e(a, b) + e(b, c) + e(c, a)) || 1;
  return Math.max(-s * e(a, b), -s * e(b, c), -s * e(c, a));
};
const union = (a, b) => Math.min(a, b), sub = (a, b) => Math.max(a, -b);
const BG1 = [24, 31, 44], BG2 = [12, 16, 24], GOLD1 = [255, 214, 64], GOLD2 = [222, 160, 20], INK = [20, 26, 38];
const mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t);
function shade(x, y) {
  // layers: [distance, colour]
  const bg = roundRect(x, y, 0.5, 0.5, 0.5, 0.5, 0.16);
  const bubbleBody = roundRect(x, y, 0.5, 0.44, 0.34, 0.27, 0.12);
  const tail = tri(x, y, [0.26, 0.62], [0.42, 0.66], [0.2, 0.86]);
  const bubble = union(bubbleBody, tail);
  // map pin: head circle + point, with a hole
  const head = circle(x, y, 0.5, 0.38, 0.13);
  const point = tri(x, y, [0.385, 0.44], [0.615, 0.44], [0.5, 0.64]);
  const pin = sub(union(head, point), circle(x, y, 0.5, 0.38, 0.055));
  const bgCol = mix(BG1, BG2, Math.min(1, Math.hypot(x - 0.5, y - 0.35) / 0.75));
  const goldCol = mix(GOLD1, GOLD2, Math.min(1, Math.max(0, (y - 0.17) / 0.7)));
  return [[bg, bgCol], [bubble, goldCol], [pin, INK]];
}
const px = Buffer.alloc(N * (N * 4 + 1));
for (let j = 0; j < N; j++) {
  px[j * (N * 4 + 1)] = 0;
  for (let i = 0; i < N; i++) {
    let r = 0, g = 0, b = 0, a = 0;
    for (let sy = 0; sy < SS; sy++) for (let sx = 0; sx < SS; sx++) {
      const x = (i + (sx + 0.5) / SS) / N, y = (j + (sy + 0.5) / SS) / N;
      let col = null, al = 0;
      for (const [d, c] of shade(x, y)) if (d < 0) { col = c; al = 1; }
      if (col) { r += col[0]; g += col[1]; b += col[2]; a += al; }
    }
    const n = SS * SS, o = j * (N * 4 + 1) + 1 + i * 4;
    px[o] = a ? Math.round(r / a) : 0; px[o + 1] = a ? Math.round(g / a) : 0; px[o + 2] = a ? Math.round(b / a) : 0;
    px[o + 3] = Math.round(255 * a / n);
  }
}
const crcT = []; for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; crcT[n] = c >>> 0; }
const crc = (buf) => { let c = 0xffffffff; for (const v of buf) c = crcT[(c ^ v) & 255] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
const chunk = (type, data) => { const l = Buffer.alloc(4); l.writeUInt32BE(data.length); const td = Buffer.concat([Buffer.from(type), data]); const c = Buffer.alloc(4); c.writeUInt32BE(crc(td)); return Buffer.concat([l, td, c]); };
const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(N, 0); ihdr.writeUInt32BE(N, 4); ihdr[8] = 8; ihdr[9] = 6;
fs.writeFileSync(out, Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", ihdr), chunk("IDAT", zlib.deflateSync(px)), chunk("IEND", Buffer.alloc(0))]));
console.log("wrote", out, N + "x" + N);
