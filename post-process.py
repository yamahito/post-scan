#!/usr/bin/env python3
"""Turn a folder of scanned TIFF pages into one compact PDF.

For each page-*.tif in the folder (in order):
  * drop it if it is blank (almost nothing darker than the paper itself)
  * decide whether it needs colour or can be greyscale
  * save it as a JPEG
Then combine the kept JPEGs into a single PDF with img2pdf.

Usage: post-process.py DIR [--delete-tiffs]
"""
import sys
from pathlib import Path

import numpy as np
import img2pdf
from PIL import Image

# --- Tunable thresholds -----------------------------------------------------
DPI = 200                # must match the scanimage --resolution
BORDER_MM = 5            # ignore this much at each edge (feed marks, shadows)
DARK_MARGIN = 50         # a pixel is "ink" if this much darker than the paper
BLANK_LIMIT = 0.1        # % of ink pixels below which a page counts as blank
CHROMA_MARGIN = 40       # a pixel is "coloured" if this much more saturated than the paper
COLOUR_LIMIT = 0.2       # % of coloured pixels above which a page is kept in colour
JPEG_QUALITY = 75
ANALYSIS_REDUCE = 2      # analyse at half size: faster on a Pi 1, and smooths out specks
# ----------------------------------------------------------------------------


def analyse(img):
    """Return (ink %, colour %, paper brightness) for one page."""
    small = img.reduce(ANALYSIS_REDUCE)
    rgb = np.asarray(small, dtype=np.int16)
    border = round(BORDER_MM / 25.4 * DPI / ANALYSIS_REDUCE)
    rgb = rgb[border:-border, border:-border]

    grey = np.asarray(small.convert("L"), dtype=np.int16)[border:-border, border:-border]
    paper = int(np.median(grey))
    ink_pct = float((grey < paper - DARK_MARGIN).mean() * 100)

    chroma = rgb.max(axis=2) - rgb.min(axis=2)
    paper_chroma = int(np.median(chroma))
    colour_pct = float((chroma > paper_chroma + CHROMA_MARGIN).mean() * 100)
    return ink_pct, colour_pct, paper


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    folder = Path(sys.argv[1])
    delete_tiffs = "--delete-tiffs" in sys.argv[2:]

    tiffs = sorted(folder.glob("page-*.tif"))
    if not tiffs:
        print(f"no pages found in {folder}")
        return 1

    jpegs = []
    for tif in tiffs:
        with Image.open(tif) as im:
            img = im.convert("RGB")
        ink, colour, paper = analyse(img)
        if ink < BLANK_LIMIT:
            verdict = "blank, dropped"
        else:
            mode = "colour" if colour > COLOUR_LIMIT else "grey"
            out = tif.with_suffix(".jpg")
            page = img if mode == "colour" else img.convert("L")
            page.save(out, "JPEG", quality=JPEG_QUALITY, dpi=(DPI, DPI), optimize=True)
            jpegs.append(out)
            verdict = f"{mode}, {out.stat().st_size // 1024} KB"
        print(f"{tif.name}: paper={paper} ink={ink:.3f}% colour={colour:.3f}% -> {verdict}")

    if not jpegs:
        print("every page was blank; no PDF made")
        return 2

    pdf = folder / f"post-{folder.name}.pdf"
    pdf.write_bytes(img2pdf.convert([str(j) for j in jpegs]))
    print(f"wrote {pdf} ({len(jpegs)} page(s), {pdf.stat().st_size // 1024} KB)")

    for j in jpegs:
        j.unlink()
    if delete_tiffs:
        for t in tiffs:
            t.unlink()
    return 0


if __name__ == "__main__":
    sys.exit(main())
