"""Turn the hoopoe's SVGs (node mac/art/hoopoe.mjs) into the files Hoopoe uses. Needs Playwright and Chrome.

    node mac/art/hoopoe.mjs && python3 mac/art/render.py

Writes:
  hoopoe/static/icons/hoopoe-<style>.svg     the web pages' icons (Settings → Appearance → App icon)
  hoopoe/static/icon.svg                     the pages' own icon: Tips, the default
  mac/Resources/Icons/<Style>.png            each app icon, 1024 px, applied at launch
  mac/Resources/Icons/<Style>Small{16,32}.png  the small sizes, each drawn for itself
  mac/Resources/Hoopoe.iconset/              the bundle's own icon (Tips); build-app.sh makes Hoopoe.icns with iconutil
  mac/Resources/Layers/opener-*.png          the layers the opener moves (512 px)
"""
import shutil
from pathlib import Path
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "mac/art/out"
ICONS, LAYERS, ISET = ROOT / "mac/Resources/Icons", ROOT / "mac/Resources/Layers", ROOT / "mac/Resources/Hoopoe.iconset"
STYLES = ["ink", "tips", "wash", "seal", "dark"]
for d in (ICONS, LAYERS, ISET):
    shutil.rmtree(d, ignore_errors=True)   # nothing left from an earlier drawing
    d.mkdir(parents=True)
for old in (ROOT / "hoopoe/static/icons").glob("hoopoe-*.svg"):
    old.unlink()
for s in STYLES:
    shutil.copy(OUT / f"icon-{s}.svg", ROOT / f"hoopoe/static/icons/hoopoe-{s}.svg")
shutil.copy(OUT / "icon-tips.svg", ROOT / "hoopoe/static/icon.svg")

with sync_playwright() as p:
    browser = p.chromium.launch(executable_path="/usr/bin/google-chrome")
    page = browser.new_page()

    def render(svg: str, px: int, dest: Path):
        page.set_viewport_size({"width": px, "height": px})
        page.goto(f"file://{OUT / svg}")   # an SVG without a size fills the window
        page.screenshot(path=str(dest), omit_background=True)

    for s in STYLES:
        render(f"icon-{s}.svg", 1024, ICONS / f"{s.capitalize()}.png")
        for px in (16, 32):
            render(f"icon-{s}.svg", px, ICONS / f"{s.capitalize()}Small{px}.png")
    for px, scale in ((16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)):
        render("icon-tips.svg", px * scale, ISET / (f"icon_{px}x{px}" + ("@2x" if scale == 2 else "") + ".png"))
    for svg in sorted(OUT.glob("opener-*.svg")):
        render(svg.name, 512, LAYERS / svg.with_suffix(".png").name)
    browser.close()
print("Done.")
