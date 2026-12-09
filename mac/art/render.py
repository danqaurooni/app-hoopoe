"""Turn the hoopoe's SVGs (node mac/art/hoopoe.mjs) into the files Hodhod uses. Needs Playwright and Chrome.

    node mac/art/hoopoe.mjs && python3 mac/art/render.py

Writes:
  hodhod/static/icons/hodhod-{head,crest}[-plain].svg   the web pages' icons (-plain: without split tips)
  mac/Resources/Icons/{Head,Crest}[Plain].png             the app icon, 1024 px, applied at launch
  mac/Resources/Icons/{Head,Crest}Small{16,32}.png        the small sizes, always without split tips (they'd blur)
  mac/Resources/Hodhod.iconset/                           the bundle's own icon (the head, split tips); build-app.sh
                                                          makes Hodhod.icns from it with iconutil
  mac/Resources/Layers/{opener,corner}-*.png              the layers the app moves (opener: 512 px; corner: 768 px)
"""
import shutil
from pathlib import Path
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "mac/art/out"
ICONS, LAYERS, ISET = ROOT / "mac/Resources/Icons", ROOT / "mac/Resources/Layers", ROOT / "mac/Resources/Hodhod.iconset"
for d in (ICONS, LAYERS, ISET):
    d.mkdir(parents=True, exist_ok=True)

for name in ("head", "crest", "head-plain", "crest-plain"):
    shutil.copy(OUT / f"{name}.svg", ROOT / f"hodhod/static/icons/hodhod-{name}.svg")
shutil.copy(OUT / "head.svg", ROOT / "hodhod/static/icon.svg")

with sync_playwright() as p:
    browser = p.chromium.launch(executable_path="/usr/bin/google-chrome")
    page = browser.new_page()

    def render(svg: str, px: int, dest: Path):
        page.set_viewport_size({"width": px, "height": px})
        page.goto(f"file://{OUT / svg}")   # an SVG without a size fills the window
        page.screenshot(path=str(dest), omit_background=True)

    for style, Style in (("head", "Head"), ("crest", "Crest")):
        render(f"{style}.svg", 1024, ICONS / f"{Style}.png")
        render(f"{style}-plain.svg", 1024, ICONS / f"{Style}Plain.png")
        for px in (16, 32):
            render(f"{style}-plain.svg", px, ICONS / f"{Style}Small{px}.png")
    # The bundle icon: below 64 px without the split tips.
    for px, scale in ((16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)):
        real = px * scale
        render("head-plain.svg" if real < 64 else "head.svg", real,
               ISET / (f"icon_{px}x{px}" + ("@2x" if scale == 2 else "") + ".png"))
    for svg in sorted(OUT.glob("opener-*.svg")):
        render(svg.name, 512, LAYERS / svg.with_suffix(".png").name)
    for svg in sorted(OUT.glob("corner-*.svg")):
        render(svg.name, 768, LAYERS / svg.with_suffix(".png").name)
    browser.close()
print("Done.")
