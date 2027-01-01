"""Finds blue in the Mac screens job's pictures, which are taken with a brown accent: nothing may be blue then.

    python bench/blue.py <folder of pictures>

Prints each picture with a patch of saturated blue inside Hoopoe's window, and where. (The desktop behind is skipped.)"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image

bad = 0
for p in sorted(Path(sys.argv[1]).glob("*.jpg")):
    im = np.asarray(Image.open(p).convert("HSV")).astype(int)
    h, w = im.shape[:2]
    box = im[int(h * 0.07):int(h * 0.87), int(w * 0.05):int(w * 0.95)]
    hit = (box[..., 0] > 142) & (box[..., 0] < 178) & (box[..., 1] > 90) & (box[..., 2] > 110)     # hue 200-250 degrees
    cells = [(int(x * 24 + w * 0.05), int(y * 24 + h * 0.07)) for y in range(box.shape[0] // 24) for x in range(box.shape[1] // 24)
             if hit[y * 24:y * 24 + 24, x * 24:x * 24 + 24].sum() > 40]
    if cells:
        bad += 1
        print(f"{p.name}: {len(cells)} patches, from {cells[0]} to {cells[-1]}")
print(f"{bad} picture(s) with blue.")
