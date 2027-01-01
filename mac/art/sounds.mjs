// Hoopoe's sounds (0.44.82): glazed tiles in a courtyard, built from single contacts; writes Resources/Sounds/*.wav.
//
//     node mac/art/sounds.mjs
//
//   opens    three tiles, each higher; the opener's crest rises on them at 0, 0.3 and 0.6 s (Hoopoe.swift has the same
//            times: change them together)
//   answer   a tile slid into its place, and seated
//   index    a row of tiles laid, the last one fits
//   needs    one cracks, its chips fall, and a last one drops: something failed
//
// Each twice: name.wav, and name-evening.wav for dark mode (softer blows, quieter). All but the first in three takes
// (name-2, name-3), as nothing real lands twice the same. EDGE goes from smooth to rough, ECHO from close walls to an
// open yard.
import { mkdirSync, writeFileSync } from "node:fs";

const EDGE = .5, ECHO = .4, EVENING = { edge: .62, gain: .6 };
const LEVEL = { opens: .17, answer: .2, index: .15, needs: .22 };     // of the loudest 50 ms, before the echo

const SR=44100,mix=(a,b,t)=>a+(b-a)*t,rng=s=>()=>{s|=0;s=s+0x6D2B79F5|0;let t=Math.imul(s^s>>>15,1|s);t=t+Math.imul(t^t>>>7,61|t)^t;return((t^t>>>14)>>>0)/4294967296};
// every part is made alone, brought to its level, then added at its time
function add(b,t,x,amp){let m=1e-9;for(const v of x)m=Math.max(m,Math.abs(v));const o=Math.max(0,t*SR|0),g=amp/m;for(let i=0;i<x.length&&o+i<b.length;i++)b[o+i]+=x[i]*g}
// a body: tones that ring when something excites them. modes: [Hz, level, seconds]
function body(exc,modes,tail){const n=exc.length+tail*SR|0,y=new Float32Array(n);for(const[f,a,d]of modes){if(f>18000)continue;const R=Math.exp(-1/(d*SR)),w=2*Math.PI*f/SR,c=2*R*Math.cos(w),q=R*R,g=a*Math.sin(w);let y1=0,y2=0;for(let i=0;i<n;i++){const v=(i<exc.length?exc[i]:0)*g+c*y1-q*y2;y2=y1;y1=v;y[i]+=v}}return y}
function jit(m,r,k=.04){return m.map(([f,a,d])=>[f*(1+(r()-.5)*k),a*mix(.7,1.2,r()),d*mix(.85,1.15,r())])}
// one contact: the harder (E), the shorter and noisier
function strike(b,t,amp,modes,E,r,hard=1){const n=Math.max(8,mix(.0028,.0006,E)/hard*SR|0),e=new Float32Array(n);for(let i=0;i<n;i++)e[i]=Math.sin(Math.PI*i/n)*(1-.6*E+(r()*2-1)*(.4+1.2*E));const m=jit(modes,r),y=body(e,m,Math.min(1.2,Math.max(...modes.map(x=>x[2]))*6));for(let i=0;i<n;i++)y[i]+=e[i]*mix(.01,.05,E);add(b,t,y,amp*mix(.85,1.1,r()))}
// dragging: many tiny contacts, uneven; rate(u) a second, env(u) their force
function drag(b,t,len,amp,modes,rate,env,E,r){const n=len*SR|0,e=new Float32Array(n);let p=0;while(p<n){const u=p/n;e[p|0]+=(r()<.5?-1:1)*env(u)*mix(.4,1.3,r());p+=SR/rate(u)*mix(1,.3+1.4*r(),.35+.65*E)}add(b,t,body(e,jit(modes,r,.02),.08),amp)}
const J=(r,k=.15)=>1+(r()-.5)*k;

const clay = [[690,1,.042],[1510,.7,.03],[2620,.45,.02],[4100,.25,.012]], tile = [[2850,1,.03],[4920,.6,.022],[7600,.3,.014]],
  plank = [[180,1,.04],[365,.85,.03],[820,.4,.015],[1650,.2,.008]], chip = [[3450,1,.008],[5600,.7,.006],[8300,.4,.004]];
const four=(n,f)=>{for(let i=0;i<n;i++)f(i*.3,mix(.6,1,i/(n-1)),i)};
const EVENTS={answer(b,E,r){drag(b,0,.075,.3,chip,()=>520,u=>.3+u*.7,E,r);strike(b,.08,1,tile,E,r);strike(b,.081,.7,clay,E,r);strike(b,.083,.5,plank,E,r)},
 needs(b,E,r){strike(b,0,1,tile,Math.min(1,E+.25),r,1.4);strike(b,.012,.6,chip,1,r);let t=.05;for(let i=0;i<5;i++){strike(b,t,.5*Math.pow(.75,i),chip,E,r);t+=.05*J(r,.8)}strike(b,.5,.75,tile,E,r)},
 index(b,E,r){let t=0;for(let i=0;i<7;i++){strike(b,t,mix(.45,.7,i/6),tile.map(([f,a,d])=>[f*mix(1.12,.94,i/6),a,d*.7]),E,r);t+=mix(.075,.11,i/6)*J(r,.12)}strike(b,t+.03,1,clay,E,r);strike(b,t+.031,.6,plank,E,r)},
 opens(b,E,r){four(3,(t,a,i)=>{strike(b,t,a,tile.map(([f,x,d])=>[f*[.8,.9,1.06][i],x,d*1.3]),E,r);strike(b,t,a*.4,clay,E,r)})}};

function loud(b){const k=.05*SR|0;let m=0;for(let o=0;o<b.length;o+=k>>1){let s=0;for(let i=o;i<o+k&&i<b.length;i++)s+=b[i]*b[i];m=Math.max(m,s/k)}return Math.sqrt(m)}
// the edge, last: less filtered and more driven the rougher, then to its level
function finish(b,E,target){let n=b.length;while(n>3000&&Math.abs(b[n-1])<3e-4)n--;b=b.slice(0,n);const k=1-Math.exp(-2*Math.PI*mix(2100,16000,E*E)/SR),g=1+6*E*E,r=rng(5);let l=0,l2=0,e=0,h=0,hx=0;
 for(let i=0;i<n;i++){l+=(b[i]-l)*k;l2+=(l-l2)*(E<.5?mix(k,1,E*2):1);e=Math.max(Math.abs(l2),e*.9985);const x=l2+e*(r()*2-1)*E*E*.14;let y=Math.tanh(x*g+.12*E)-Math.tanh(.12*E);y=mix(x,y/Math.tanh(g),E);h=.995*(h+y-hx);hx=y;b[i]=h}
 const s=target/(loud(b)||1);let m=0;for(let i=0;i<n;i++)m=Math.max(m,Math.abs(b[i]*=s));if(m>.9)for(let i=0;i<n;i++)b[i]*=.9/m;for(let i=0;i<400;i++)b[n-1-i]*=i/400;return b}

// the yard: a few hard reflections from its walls, then a tail
function yard() {
  const len = mix(.18, 1.5, ECHO), n = len * SR | 0, r = rng(3), out = [];
  for (let k = 0; k < 2; k++) {
    const d = new Float32Array(n); let l = 0, s = 0;
    for (let i = 0; i < n; i++) { l += ((r() * 2 - 1) - l) * .62; d[i] = i < .008 * SR ? 0 : l * Math.exp(-i / SR / (len / 6)); }
    for (const m of [9, 14, 22, 31, 47, 68]) { const o = m * mix(.6, 1.7, ECHO) + k * 1.9; if (o / 1000 < len) d[o * SR / 1000 | 0] += 1.6 * (1 - m / 90); }
    for (const v of d) s += v * v;
    out.push(d.map(v => v / Math.sqrt(s)));
  }
  return out;
}
const YARD = yard(), WET = mix(.05, .55, ECHO);
function place(dry) {      // in the yard: two channels
  return YARD.map(ir => {
    const y = new Float32Array(dry.length + ir.length);
    for (let i = 0; i < dry.length; i++) { const x = dry[i]; if (!x) continue; y[i] += x; for (let j = 0; j < ir.length; j++) y[i + j] += x * WET * ir[j]; }
    return y;
  });
}
function wav(path, [a, b]) {
  let n = a.length; while (n > 4000 && Math.max(Math.abs(a[n - 1]), Math.abs(b[n - 1])) < 4e-4) n--;
  let m = 0; for (let i = 0; i < n; i++) m = Math.max(m, Math.abs(a[i]), Math.abs(b[i]));
  const g = m > .95 ? .95 / m : 1, o = Buffer.alloc(44 + n * 4);
  o.write("RIFF", 0); o.writeUInt32LE(36 + n * 4, 4); o.write("WAVEfmt ", 8); o.writeUInt32LE(16, 16); o.writeUInt16LE(1, 20); o.writeUInt16LE(2, 22);
  o.writeUInt32LE(SR, 24); o.writeUInt32LE(SR * 4, 28); o.writeUInt16LE(4, 32); o.writeUInt16LE(16, 34); o.write("data", 36); o.writeUInt32LE(n * 4, 40);
  for (let i = 0; i < n; i++) { const f = g * Math.min(1, (n - i) / 800); o.writeInt16LE(Math.round(a[i] * f * 32767), 44 + i * 4); o.writeInt16LE(Math.round(b[i] * f * 32767), 46 + i * 4); }
  writeFileSync(path, o);
  return `${(n / SR).toFixed(2)} s, peak ${(m * g).toFixed(2)}`;
}

const out = new URL("../Resources/Sounds/", import.meta.url).pathname;
mkdirSync(out, { recursive: true });
for (const [name, make] of Object.entries(EVENTS))
  for (const evening of [false, true])
    for (let take = 1; take <= (name === "opens" ? 1 : 3); take++) {
      const edge = EDGE * (evening ? EVENING.edge : 1), b = new Float32Array(2.4 * SR | 0);
      make(b, edge, rng(take * 101 + name.length));
      const file = name + (take > 1 ? "-" + take : "") + (evening ? "-evening" : "") + ".wav";
      console.log(file, wav(out + file, place(finish(b, edge, LEVEL[name] * (evening ? EVENING.gain : 1)))));
    }
