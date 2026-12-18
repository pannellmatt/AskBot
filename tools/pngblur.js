// Blur rectangles of a PNG screenshot (for store images: hide other addons' tooltip lines).
//   node tools/pngblur.js in.png out.png x0,y0,x1,y1 [x0,y0,x1,y1 ...]
// Corners are pixels, x1/y1 exclusive. 8-bit, non-interlaced RGB/RGBA only (what the game and
// Windows' Snipping Tool save). No dependencies: zlib does the (de)compression.
const fs = require("fs"), zlib = require("zlib");

const CRC = new Int32Array(256).map((_, n) => {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    return c;
});
function crc32(buf) {
    let c = -1;
    for (const b of buf) c = CRC[(c ^ b) & 255] ^ (c >>> 8);
    return (c ^ -1) >>> 0;
}

function decode(file) {
    const buf = fs.readFileSync(file);
    let pos = 8, ihdr, idat = [];
    while (pos < buf.length) {
        const len = buf.readUInt32BE(pos), type = buf.toString("ascii", pos + 4, pos + 8);
        const data = buf.subarray(pos + 8, pos + 8 + len);
        if (type === "IHDR") ihdr = data;
        else if (type === "IDAT") idat.push(data);
        pos += 12 + len;
    }
    const w = ihdr.readUInt32BE(0), h = ihdr.readUInt32BE(4), depth = ihdr[8], color = ihdr[9], interlace = ihdr[12];
    if (depth !== 8 || interlace !== 0 || (color !== 2 && color !== 6)) throw new Error("unsupported PNG: depth " + depth + ", colour " + color + ", interlace " + interlace);
    const bpp = color === 6 ? 4 : 3, stride = w * bpp;
    const raw = zlib.inflateSync(Buffer.concat(idat));
    const px = Buffer.alloc(h * stride);
    for (let y = 0; y < h; y++) {
        const f = raw[y * (stride + 1)], line = raw.subarray(y * (stride + 1) + 1, (y + 1) * (stride + 1));
        for (let i = 0; i < stride; i++) {
            const a = i >= bpp ? px[y * stride + i - bpp] : 0, b = y > 0 ? px[(y - 1) * stride + i] : 0;
            const c = i >= bpp && y > 0 ? px[(y - 1) * stride + i - bpp] : 0;
            let v = line[i];
            if (f === 1) v += a;
            else if (f === 2) v += b;
            else if (f === 3) v += (a + b) >> 1;
            else if (f === 4) { const p = a + b - c, pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c); v += pa <= pb && pa <= pc ? a : pb <= pc ? b : c; }
            px[y * stride + i] = v & 255;
        }
    }
    return { w, h, bpp, color, px };
}

function encode(img, file) {
    const { w, h, bpp, color, px } = img, stride = w * bpp;
    const raw = Buffer.alloc(h * (stride + 1));
    for (let y = 0; y < h; y++) px.copy(raw, y * (stride + 1) + 1, y * stride, (y + 1) * stride);
    const chunk = (type, data) => {
        const out = Buffer.alloc(12 + data.length);
        out.writeUInt32BE(data.length, 0);
        out.write(type, 4, "ascii");
        data.copy(out, 8);
        out.writeUInt32BE(crc32(out.subarray(4, 8 + data.length)), 8 + data.length);
        return out;
    };
    const ihdr = Buffer.alloc(13);
    ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = color;
    fs.writeFileSync(file, Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", ihdr),
        chunk("IDAT", zlib.deflateSync(raw, { level: 9 })), chunk("IEND", Buffer.alloc(0))]));
}

// Box blur inside the rectangle only, several passes, so text can't be read.
function blur(img, x0, y0, x1, y1, radius = 7, passes = 3) {
    const { w, bpp, px } = img;
    x0 = Math.max(0, x0); y0 = Math.max(0, y0); x1 = Math.min(img.w, x1); y1 = Math.min(img.h, y1);
    const rw = x1 - x0, rh = y1 - y0, tmp = new Float32Array(rw * rh * bpp);
    for (let y = 0; y < rh; y++) for (let x = 0; x < rw; x++) for (let c = 0; c < bpp; c++) tmp[(y * rw + x) * bpp + c] = px[((y0 + y) * w + x0 + x) * bpp + c];
    const pass = (horizontal) => {
        const src = tmp.slice();
        const len = horizontal ? rw : rh, other = horizontal ? rh : rw;
        for (let o = 0; o < other; o++) for (let i = 0; i < len; i++) for (let c = 0; c < bpp; c++) {
            let sum = 0, n = 0;
            for (let k = Math.max(0, i - radius); k <= Math.min(len - 1, i + radius); k++) {
                sum += src[((horizontal ? o * rw + k : k * rw + o)) * bpp + c]; n++;
            }
            tmp[((horizontal ? o * rw + i : i * rw + o)) * bpp + c] = sum / n;
        }
    };
    for (let p = 0; p < passes; p++) { pass(true); pass(false); }
    for (let y = 0; y < rh; y++) for (let x = 0; x < rw; x++) for (let c = 0; c < bpp; c++) px[((y0 + y) * w + x0 + x) * bpp + c] = Math.round(tmp[(y * rw + x) * bpp + c]);
}

const [input, output, ...rects] = process.argv.slice(2);
if (!input || !output) { console.log("usage: node tools/pngblur.js in.png out.png x0,y0,x1,y1 ..."); process.exit(2); }
const img = decode(input);
console.log(`${input}: ${img.w}x${img.h}, ${img.bpp === 4 ? "RGBA" : "RGB"}`);
for (const r of rects) blur(img, ...r.split(",").map(Number));
encode(img, output);
