"""Hoopoe's sounds (0.44.64): felt keys, synthesised in Chrome's Web Audio; writes Resources/Sounds/*.wav.

    python3 mac/art/sounds.py        needs playwright and numpy

Each moment twice: name.wav, and name-evening.wav for dark mode (lower, softer, darker). The opener's crest rises on the
notes of "opens" (0, 0.3, 0.6 s) and "updated" (and 0.91 s): Hoopoe.swift has the same times, so change them together.
"""
import pathlib, wave
import numpy as np
from playwright.sync_api import sync_playwright

OUT = pathlib.Path(__file__).parent.parent / "Resources" / "Sounds"
SR = 22050   # nothing in them is above 5 kHz
# name: (loudness of its loudest 50 ms, seconds, [(start, Hz, strength, decay)])
MOMENTS = {
    "opens":   (.21, 3.0, [(0, 196, 1, .6), (.3, 294, .9, .6), (.6, 392, .8, .6)]),
    "sent":    (.09, 1.4, [(0, 294, 1, .25)]),
    "answer":  (.21, 2.6, [(0, 330, 1, .3), (.24, 294, .9, .3), (.48, 262, .8, .65), (.48, 131, .45, .7)]),
    "calm":    (.075, 1.8, [(0, 196, 1, .35)]),
    "index":   (.12, 2.6, [(0, 196, .8, .4), (.2, 220, .8, .4), (.4, 262, .8, .4)]),
    "needs":   (.24, 2.4, [(0, 330, 1, .35), (.3, 247, 1, .55)]),
    "updated": (.21, 3.4, [(0, 196, .85, .6), (.3, 262, .9, .6), (.6, 294, .95, .6), (.91, 392, 1, .6)]),
}
EVENING = dict(pitch=.92, lowpass=1100, gain=.6)

JS = r"""async ([notes, len, pitch, lowpass]) => {
  const SR = 44100, c = new OfflineAudioContext(2, SR * len, SR);
  const rand = s => () => (s = (s * 16807) % 2147483647) / 1073741824 - 1;
  const nb = new AudioBuffer({length: SR, sampleRate: SR}); { const d = nb.getChannelData(0), r = rand(7); for (let i = 0; i < d.length; i++) d[i] = r(); }
  // the room: 1.6 s of noise that dies away, dull
  const n = Math.floor(1.6 * SR), rb = new AudioBuffer({numberOfChannels: 2, length: n, sampleRate: SR});
  for (let ch = 0; ch < 2; ch++) { const d = rb.getChannelData(ch), r = rand(11 + ch * 97), a = 1 - Math.exp(-2 * Math.PI * 1800 / SR); let y = 0;
    for (let i = 0; i < n; i++) { y += a * (r() - y); d[i] = i < .012 * SR ? 0 : y * Math.exp(-5.5 * i / n); } }
  const end = c.createBiquadFilter(), room = c.createConvolver(), dry = c.createGain(), wet = c.createGain(), o = c.createGain();
  end.type = "lowpass"; end.frequency.value = lowpass; end.connect(c.destination);
  room.buffer = rb; dry.gain.value = .76; wet.gain.value = .4; o.connect(dry).connect(end); o.connect(room).connect(wet).connect(end);
  for (const [t, hz, v, d] of notes) {
    const f = hz * pitch, l = c.createBiquadFilter(); l.type = "lowpass"; l.frequency.value = 1500; l.connect(o);
    for (const [m, a, k] of [[1, 1, d], [1.003, .4, d * 1.2], [2, .2, d * .35], [3.01, .07, d * .14]]) {
      const s = c.createOscillator(), g = c.createGain(); s.frequency.value = f * m;
      g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(v * a, t + .009); g.gain.setTargetAtTime(0, t + .01, k);
      s.connect(g).connect(l); s.start(t); s.stop(t + k * 7 + .1); }
    const s = c.createBufferSource(), g = c.createGain(), b = c.createBiquadFilter(); s.buffer = nb; b.type = "lowpass"; b.frequency.value = 420;   // the hammer
    g.gain.setValueAtTime(v * .5, t); g.gain.setTargetAtTime(0, t, .012); s.connect(b).connect(g).connect(o); s.start(t); s.stop(t + .12);
  }
  const r = await c.startRendering(); return [0, 1].map(i => Array.from(r.getChannelData(i), x => Math.round(x * 1e7) / 1e7));
}"""


def main():
    with sync_playwright() as p:
        page = p.chromium.launch(executable_path="/usr/bin/google-chrome").new_page()
        for name, (loud, secs, notes) in MOMENTS.items():
            for evening in (False, True):
                e = EVENING if evening else dict(pitch=1, lowpass=20000, gain=1)
                x = np.array(page.evaluate(JS, [notes, secs, e["pitch"], e["lowpass"]])).T
                x = x[:len(x) // 2 * 2]; x = (x[::2] + x[1::2]) / 2
                x -= x.mean(0)
                w = int(SR * .05)
                power = np.convolve((x ** 2).mean(1), np.ones(w) / w, "valid")
                x *= loud * e["gain"] / np.sqrt(power.max())
                fade = int(SR * .15)
                x[-fade:] *= np.linspace(1, 0, fade)[:, None]
                x[0] = 0
                assert abs(x).max() < .95, name
                with wave.open(str(OUT / f"{name}{'-evening' if evening else ''}.wav"), "wb") as f:
                    f.setnchannels(2); f.setsampwidth(2); f.setframerate(SR)
                    f.writeframes((x * 32767).round().astype("<i2").tobytes())


main()
