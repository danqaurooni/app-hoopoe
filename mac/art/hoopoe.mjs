// Hoopoe's hoopoe, drawn in code: the app icons (the head, and the crest alone), and the layers the app moves
// (the opener's bird). Run `node mac/art/hoopoe.mjs` to write the SVGs into mac/art/out/;
// mac/art/render.py turns them into the PNGs the app uses. Change the drawing here, never the PNGs.
//
// The crest is islimi: long cinnamon feathers with a thin darker edge, a white band, and a black tip that curls
// outward; with split tips on (the default, Settings → Appearance), each tip forks into a second, smaller curl.
import { mkdirSync, writeFileSync } from "node:fs";

const COL = { body: "#d9824a", band: "#fffdf8", tip: "#1b1b1f", tile: "#f3ead9", edge: "#b5642f" };
const EDGE = 2;   // the darker edge around each feather, in 1024ths

// A feather from (x0,y0), heading `ang` degrees from straight up, `len` long: straight, then its tip curls
// (`side` +1 clockwise). Its body, white band and black tip are each one outline. Also returns where the tip is,
// for the split tip.
function feather({ x0, y0, ang, len, side, w0 }) {
  const N = 120, pts = []; let x = x0, y = y0, th = (ang - 90) * Math.PI / 180; const ds = len / N;
  for (let i = 0; i <= N; i++) {
    const s = i / N; pts.push({ x, y, th, s });
    th += side * (s < .7 ? 0 : Math.pow((s - .7) / .3, 1.6) * .1 * 300 / len) * ds; x += Math.cos(th) * ds; y += Math.sin(th) * ds;
  }
  const W = s => w0 * Math.pow(1 - s, .75) * (s < .06 ? .5 + s / .12 : 1) + w0 * .04, n = p => [-Math.sin(p.th), Math.cos(p.th)];
  const outline = (seg, extra) => {
    const L = seg.map(p => { const v = n(p), w = W(p.s) + extra; return (p.x + v[0] * w).toFixed(1) + "," + (p.y + v[1] * w).toFixed(1); });
    const R = seg.map(p => { const v = n(p), w = W(p.s) + extra; return (p.x - v[0] * w).toFixed(1) + "," + (p.y - v[1] * w).toFixed(1); }).reverse();
    return `M${L.join(" L")} L${R.join(" L")}Z`;
  };
  let svg = `<path d="${outline(pts, EDGE)}" fill="${COL.edge}"/>`;
  for (const [a, b, c] of [[0, .77, COL.body], [.77, .84, COL.band], [.84, 1.01, COL.tip]])
    svg += `<path d="${outline(pts.filter(p => p.s >= a - 1 / N && p.s <= b), 0)}" fill="${c}"/>`;
  const tp = pts[Math.round(N * .88)];
  return { svg, tip: { x: tp.x, y: tp.y, ang: tp.th * 180 / Math.PI + 90 } };
}

// A tapering ribbon along a curve (the split tip's second curl).
function ribbon(x, y, ang, len, dir, curl, w0, w1, col) {
  const N = 90, ds = len / N, pts = []; let th = (ang - 90) * Math.PI / 180;
  for (let i = 0; i <= N; i++) { const s = i / N; pts.push({ x, y, th, s }); th += dir * curl(s) * ds; x += Math.cos(th) * ds; y += Math.sin(th) * ds; }
  const W = s => w0 + (w1 - w0) * s, n = p => [-Math.sin(p.th), Math.cos(p.th)];
  const L = pts.map(p => { const v = n(p), w = W(p.s); return (p.x + v[0] * w).toFixed(1) + "," + (p.y + v[1] * w).toFixed(1); });
  const R = pts.map(p => { const v = n(p), w = W(p.s); return (p.x - v[0] * w).toFixed(1) + "," + (p.y - v[1] * w).toFixed(1); }).reverse();
  return `<path d="M${L.join(" L")} L${R.join(" L")}Z" fill="${col}"/>`;
}

// A crest's feathers, each with its split tip apart (the app fades the tips in and out on their own).
function crest({ x0, y0, angs, lens, w0 }) {
  const mid = angs.reduce((a, b) => a + b, 0) / angs.length;
  return angs.map((a, i) => {
    const side = a >= mid ? 1 : -1, f = feather({ x0, y0, ang: a, len: lens[i], side, w0 }), t = f.tip;
    const split = ribbon(t.x, t.y, t.ang - side * 55, lens[i] * .13, -side, s => .02 + Math.pow(s, 1.4) * .14 * 300 / lens[i], w0 * .16, .8, COL.tip);
    return { ang: a, feather: f.svg, split };
  });
}

// The head icon: the crest rises from behind the head, which faces left. The beak's base follows the head's curve.
export const HEAD = { x0: 560, y0: 560, angs: [-82, -55, -29, -2, 25, 51, 78], lens: [246, 273, 293, 300, 293, 273, 246].map(l => l * 1.1), w0: 15 };
function headParts() {
  const P = a => [560 + 124 * Math.cos(a * Math.PI / 180), 640 + 124 * Math.sin(a * Math.PI / 180)].map(v => v.toFixed(1)).join(",");
  return `<circle cx="560" cy="640" r="124" fill="${COL.body}"/>`
    + `<path d="M${P(196)} C392,616 306,664 214,760 C210,765 213,768 218,765 C306,684 386,664 ${P(172)} A124,124 0 0 1 ${P(196)}Z" fill="${COL.tip}"/>`
    + `<circle cx="508" cy="606" r="15" fill="${COL.tip}"/>`;
}
// The crest icon: the crest alone, fanned.
export const CREST = { x0: 512, y0: 780, angs: [-56, -42, -28, -14, 0, 14, 28, 42, 56], lens: [330, 370, 400, 425, 440, 425, 400, 370, 330].map(l => l * 1.08), w0: 17 };

const svg = (inner, vb = "0 0 1024 1024") => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${vb}">${inner}</svg>`;
const tile = inner => `<defs><linearGradient id="sh" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".18"/><stop offset=".5" stop-color="#fff" stop-opacity="0"/></linearGradient></defs>`
  + `<rect x="100" y="100" width="824" height="824" rx="186" fill="${COL.tile}"/>${inner}`
  + `<rect x="100" y="100" width="824" height="824" rx="186" fill="url(#sh)"/><rect x="100.5" y="100.5" width="823" height="823" rx="186" fill="none" stroke="#000" stroke-opacity=".08"/>`;
const all = (parts, split) => parts.map(p => p.feather + (split ? p.split : "")).join("");

export function icons() {
  const out = {};
  for (const split of [true, false]) {
    const k = split ? "" : "-plain";
    // The head icon (0.44.1, C of the prototypes): the same bird, 1.75× and cropped by the tile, so the face reads
    // at Dock size; the crest's tips and the beak's point run off the edge.
    out[`head${k}`] = svg(tile(`<defs><clipPath id="tc"><rect x="100" y="100" width="824" height="824" rx="186"/></clipPath></defs>`
      + `<g clip-path="url(#tc)"><g transform="translate(610,720) scale(1.75) translate(-560,-640)">${all(crest(HEAD), split) + headParts()}</g></g>`));
    out[`crest${k}`] = svg(tile(all(crest(CREST), split)));
  }
  return out;
}

// The layers the app moves, each on the same square so they line up: one per feather, one per split tip, the head.
export function layers() {
  const out = {}, OPEN_VB = "160 160 760 760";
  crest(HEAD).forEach((p, i) => { out[`opener-feather-${i}`] = svg(p.feather, OPEN_VB); out[`opener-tip-${i}`] = svg(p.split, OPEN_VB); });
  out["opener-head"] = svg(headParts(), OPEN_VB);
  return out;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const dir = new URL("./out/", import.meta.url).pathname; mkdirSync(dir, { recursive: true });
  for (const [k, v] of Object.entries({ ...icons(), ...layers() })) writeFileSync(dir + k + ".svg", v);
  console.log("Wrote", Object.keys({ ...icons(), ...layers() }).length, "SVGs to", dir);
}
