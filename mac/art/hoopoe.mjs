// Hoopoe's hoopoe, drawn in code (0.44.49, icons3.html): one continuous line, as a broad-nib pen draws it (thick
// across the stroke, thin along it): up the neck, five crest feathers (each a narrow loop), the round head, out
// along the bill and back, down the breast. The app icons (five treatments of the same line) and the opener's
// layers (the body, and each feather and its orange tip apart, so the crest can move).
// Run `node mac/art/hoopoe.mjs` to write the SVGs into mac/art/out/, then mac/art/render.py for the PNGs.
// Change the drawing here, never the PNGs.
import { mkdirSync, writeFileSync } from "node:fs";

/* One continuous line for the hoopoe, drawn as a broad-nib pen would: through points by a Catmull-Rom spline,
   the width set by the stroke's direction against the nib's angle (thick across, thin along). */
const W = 1024;
function spline(pts, per = 24) {   // centripetal-ish Catmull-Rom; a point given as [x, y, 1] is a sharp corner
  const out = [];
  for (let i = 0; i < pts.length - 1; i++) {
    const p0 = pts[i - 1] && !pts[i][2] ? pts[i - 1] : pts[i], p1 = pts[i], p2 = pts[i + 1], p3 = pts[i + 2] && !pts[i + 1][2] ? pts[i + 2] : pts[i + 1];
    for (let k = 0; k < per; k++) {
      const t = k / per, t2 = t * t, t3 = t2 * t;
      out.push([0, 1].map(j => .5 * ((2 * p1[j]) + (-p0[j] + p2[j]) * t + (2 * p0[j] - 5 * p1[j] + 4 * p2[j] - p3[j]) * t2 + (-p0[j] + 3 * p1[j] - 3 * p2[j] + p3[j]) * t3)));
    }
  }
  out.push(pts[pts.length - 1].slice(0, 2));
  out.corners = pts.map((p, i) => p[2] ? i * per : -1).filter(i => i >= 0);   // where the sharp points fell
  return out;
}
/* The stroke as a filled outline: each sample offset along the normal by half the nib's width there. The ends taper. */
function nib(pts, o = {}) {
  const ang = (o.angle ?? 38) * Math.PI / 180, wMin = o.min ?? 5, wMax = o.max ?? 30, endTaper = o.taper ?? .06;
  const n = pts.length, L = [], R = [];
  const len = [0]; for (let i = 1; i < n; i++) len.push(len[i - 1] + Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]));
  const total = len[n - 1];
  for (let i = 0; i < n; i++) {
    const a = pts[Math.max(0, i - 1)], b = pts[Math.min(n - 1, i + 1)];
    const dx = b[0] - a[0], dy = b[1] - a[1], m = Math.hypot(dx, dy) || 1, th = Math.atan2(dy, dx);
    let w = wMin + (wMax - wMin) * Math.abs(Math.sin(th - ang));
    const s = len[i] / total, e = Math.min(s, 1 - s) / endTaper;
    if (e < 1) w *= Math.max(.15, Math.sin(e * Math.PI / 2));
    for (const c of pts.corners || []) {   // the pen lifts toward a sharp point: thin there, so the point stays clean
      const d = Math.abs(len[i] - len[c]) / (o.cornerLen ?? 60);
      if (d < 1) w *= .12 + .88 * Math.sin(d * Math.PI / 2);
    }
    L.push([pts[i][0] - dy / m * w / 2, pts[i][1] + dx / m * w / 2]); R.push([pts[i][0] + dy / m * w / 2, pts[i][1] - dx / m * w / 2]);
  }
  const q = L.concat(R.reverse());
  return "M" + q.map(p => p[0].toFixed(1) + " " + p[1].toFixed(1)).join(" L") + "Z";
}
/* The bird, facing right: up the back of the neck, the crest as five tall narrow loops fanning from the crown (each a
   feather, up one side and down the other, curving back), over the forehead, out along the bill and back under it,
   down the throat and breast. */
function loop(rx, ry, ang, len, wid, bend) {   // a feather: root (rx, ry), angle from upright (deg), curving back by bend
  const r = ang * Math.PI / 180, ux = Math.sin(r), uy = -Math.cos(r), nx = -uy, ny = ux;   // n points forward
  const at = (t, side) => { const b = -bend * len * Math.sin(Math.PI * t * .9) ;
    const w = wid * Math.sin(Math.PI * Math.min(1, t * 1.05)) * (1 - .3 * t);
    return [rx + ux * len * t + nx * (b + side * w), ry + uy * len * t + ny * (b + side * w)]; };
  return [at(.08, -1), at(.35, -1), at(.65, -1), at(.88, -1), [...at(1, 0), 1], at(.88, 1), at(.65, 1), at(.35, 1), at(.08, 1)];
}
function hoopoePts(s = 1, dx = 0, dy = 0, o = {}) {
  // the head a round crown (centre hx, hy, radius hr); the feathers rooted along it, each leaning back a little
  const hx = 445, hy = 610, hr = 112, n = o.n || 5, lens = o.lens || [290, 340, 360, 340, 285];
  const th = i => (-150 + 82 * i / (n - 1)) * Math.PI / 180;
  let P = [[350, 915], [318, 830], [300, 745], [302, 680], [322, 630]];
  for (let i = 0; i < n; i++) {
    const t = th(i), x = hx + hr * Math.cos(t), y = hy + hr * Math.sin(t);
    P = P.concat(loop(x, y, -48 + 72 * i / (n - 1), lens[i], lens[i] * .075, .1));
  }
  P = P.concat([[538, 548], [562, 580], [600, 598], [720, 650], [830, 725], [915, 830, 1], [818, 752], [705, 690], [598, 638],
                [566, 655], [552, 700], [560, 770], [575, 840], [560, 915]]);
  return P.map(p => [dx + p[0] * s, dy + p[1] * s, p[2]]);
}


export const COL = { ink: "#221d1a", orange: "#e8893a", cream: "#f3e8d6", cream2: "#faf4ea", dark: "#2a2420" };

// The bird in parts (as the opener moves it): the body as one line (neck, crown, bill, breast) and each feather its
// own loop, drawn open, turning about its root on the crown.
export const HEAD = { hx: 445, hy: 610, hr: 112 };
export const LENS = [290, 340, 360, 340, 285];
export const OPEN = LENS.map((_, i) => -48 + 72 * i / (LENS.length - 1));   // each feather's angle open (0 = up)
export const FOLD = LENS.map((_, i) => -100 + 6 * i);                        // folded, lying back along the head
const th = i => (-150 + 82 * i / (LENS.length - 1)) * Math.PI / 180;
export const ROOTS = LENS.map((_, i) => [HEAD.hx + (HEAD.hr - 6) * Math.cos(th(i)), HEAD.hy + (HEAD.hr - 6) * Math.sin(th(i))]);
const crownPts = Array.from({ length: 7 }, (_, k) => { const a = (-165 + 135 * k / 6) * Math.PI / 180; return [HEAD.hx + HEAD.hr * Math.cos(a), HEAD.hy + HEAD.hr * Math.sin(a)]; });
const bodyPts = [[350, 915], [318, 830], [300, 745], [302, 680], [322, 630], ...crownPts,
  [562, 580], [600, 598], [720, 650], [830, 725], [915, 830, 1], [818, 752], [705, 690], [598, 638], [566, 655], [552, 700], [560, 770], [575, 840], [560, 915]];
const EYE = c => `<ellipse cx="530" cy="600" rx="14" ry="12" fill="${c}"/>`;
const BODY = nib(spline(bodyPts));
const FEATHERS = ROOTS.map(([x, y], i) => { const raw = loop(x, y, OPEN[i], LENS[i], LENS[i] * .075, .1); return { d: nib(spline(raw), { taper: .02 }), tip: raw[4] }; });

// The icon's line: the one continuous stroke (icons3.html), its tips for the orange.
const RAW = hoopoePts(), LINE = nib(spline(RAW)), TIPS = RAW.filter(p => p[2]).slice(0, 5);
const tipClip = id => `<clipPath id="${id}">${TIPS.map(([x, y]) => `<circle cx="${x}" cy="${y}" r="78"/>`).join("")}</clipPath>`;

const svg = inner => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">${inner}</svg>`;
// macOS's icon grid: the tile 824 square at 100, the drawing scaled into it.
const tile = (bg, inner, defs = "") => `<defs><clipPath id="tile"><rect x="100" y="100" width="824" height="824" rx="186"/></clipPath>${defs}</defs>`
  + `<rect x="100" y="100" width="824" height="824" rx="186" fill="${bg}"/>`
  + `<g clip-path="url(#tile)"><g transform="translate(100 100) scale(${824 / 1024})">${inner}</g></g>`
  + `<rect x="100.5" y="100.5" width="823" height="823" rx="186" fill="none" stroke="#000" stroke-opacity=".08"/>`;
const WASH = `<filter id="wash" x="-20%" y="-20%" width="140%" height="140%"><feTurbulence baseFrequency=".02" numOctaves="2" seed="4"/><feDisplacementMap in="SourceGraphic" scale="34"/><feGaussianBlur stdDeviation="5"/></filter>`;

// The five icons (Settings → Appearance → App icon); Tips is the default.
export const STYLES = {
  ink:  { name: "Ink",       svg: () => svg(tile(COL.cream, `<path d="${LINE}" fill="${COL.ink}"/>${EYE(COL.ink)}`)) },
  tips: { name: "Tips",      svg: () => svg(tile(COL.cream, `<path d="${LINE}" fill="${COL.ink}"/><path d="${LINE}" fill="${COL.orange}" clip-path="url(#tc)"/>${EYE(COL.ink)}`, tipClip("tc"))) },
  wash: { name: "Wash",      svg: () => svg(tile(COL.cream2, `<path d="M 318 900 C 300 780 290 690 330 620 C 360 560 440 520 510 545 C 560 565 575 620 560 660 C 545 720 565 820 580 900Z" fill="${COL.orange}" opacity=".5" filter="url(#wash)"/><path d="${LINE}" fill="${COL.ink}"/>${EYE(COL.ink)}`, WASH)) },
  seal: { name: "Seal",      svg: () => svg(tile(COL.orange, `<path d="${LINE}" fill="${COL.cream2}"/>${EYE(COL.cream2)}`)) },
  dark: { name: "Dark",      svg: () => svg(tile(COL.dark, `<path d="${LINE}" fill="${COL.cream2}"/><path d="${LINE}" fill="${COL.orange}" clip-path="url(#tc)"/>${EYE(COL.cream2)}`, tipClip("tc"))) },
};

// The opener's layers, each on the whole 1024 square so they line up: the body, each feather, each feather's tip.
export function layers() {
  const out = { "opener-body": svg(`<path d="${BODY}" fill="${COL.ink}"/>${EYE(COL.ink)}`) };
  FEATHERS.forEach((f, i) => {
    out[`opener-feather-${i}`] = svg(`<path d="${f.d}" fill="${COL.ink}"/>`);
    out[`opener-tip-${i}`] = svg(`<defs><clipPath id="t"><circle cx="${f.tip[0]}" cy="${f.tip[1]}" r="80"/></clipPath></defs><path d="${f.d}" fill="${COL.orange}" clip-path="url(#t)"/>`);
  });
  return out;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const dir = new URL("./out/", import.meta.url).pathname; mkdirSync(dir, { recursive: true });
  const all = { ...Object.fromEntries(Object.entries(STYLES).map(([k, s]) => ["icon-" + k, s.svg()])), ...layers() };
  for (const [k, v] of Object.entries(all)) writeFileSync(dir + k + ".svg", v);
  // the geometry the app's opener needs (Hoopoe.swift's HoopoeArt), in 1024ths
  console.log(JSON.stringify({ roots: ROOTS.map(p => p.map(v => +v.toFixed(1))), open: OPEN, fold: FOLD, bob: [HEAD.hx, HEAD.hy + 40] }));
  console.log("Wrote", Object.keys(all).length, "SVGs to", dir);
}
