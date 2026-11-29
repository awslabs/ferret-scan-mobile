#!/usr/bin/env python3
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0
"""Derive the macOS app-icon set from the iOS artwork.

iOS takes one full-bleed 1024x1024 square and masks it itself. macOS does not:
a Mac icon is drawn as a rounded rectangle with a drop shadow, inset on a
transparent canvas, in ten explicit sizes (16-512 at 1x and 2x). Without them
the FerretScanMac target had no icon at all (no Assets.car in the built app,
measured on the release artifact), so the Dock and Finder showed the generic
blank-app icon.

Geometry is Apple's macOS icon grid: 1024 canvas, 824 shape, 100 margin,
corner radius 185 (22.5% of the shape), shadow offset 10 and blur 20.
The artwork (the ferret mark) is cropped from the iOS icon and scaled to 74% of
the shape's height, centered.

Re-run after changing icon-1024.png:

    python3 -m venv .venv-icons && .venv-icons/bin/pip install Pillow
    .venv-icons/bin/python scripts/make-mac-icons.py

Writes mac-*.png next to icon-1024.png; Contents.json already lists them.
"""
from __future__ import annotations

import sys
from pathlib import Path

try:
    from PIL import Image, ImageDraw, ImageFilter
except ImportError:  # pragma: no cover
    sys.exit("Pillow is required: pip install Pillow")

ICONSET = Path(__file__).resolve().parent.parent / "ios/FerretScan/Assets.xcassets/AppIcon.appiconset"
SOURCE = ICONSET / "icon-1024.png"

CANVAS = 1024
SHAPE = 824
MARGIN = (CANVAS - SHAPE) // 2
RADIUS = 185
ART_HEIGHT_FRACTION = 0.74
SHADOW_OFFSET = 10
SHADOW_BLUR = 20
SHADOW_ALPHA = 90  # of 255

# (point size, scale) -> Apple's ten mac idiom entries.
SIZES = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]


def rounded_mask(size: int, radius: int) -> Image.Image:
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size - 1, size - 1), radius=radius, fill=255)
    return mask


def artwork(source: Image.Image) -> Image.Image:
    """The non-white part of the iOS icon, cropped to its bounding box."""
    gray = source.convert("L")
    ink = gray.point(lambda v: 255 if v < 245 else 0)
    box = ink.getbbox()
    if box is None:
        sys.exit(f"{SOURCE} is blank")
    return source.crop(box)


def compose(source: Image.Image) -> Image.Image:
    art = artwork(source).convert("RGBA")
    target_h = int(SHAPE * ART_HEIGHT_FRACTION)
    target_w = max(1, round(art.width * target_h / art.height))
    art = art.resize((target_w, target_h), Image.LANCZOS)

    tile = Image.new("RGBA", (SHAPE, SHAPE), (255, 255, 255, 255))
    tile.paste(art, ((SHAPE - target_w) // 2, (SHAPE - target_h) // 2), art)
    tile.putalpha(rounded_mask(SHAPE, RADIUS))

    canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    shadow = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    shadow_shape = Image.new("RGBA", (SHAPE, SHAPE), (0, 0, 0, SHADOW_ALPHA))
    shadow_shape.putalpha(rounded_mask(SHAPE, RADIUS).point(lambda v: v * SHADOW_ALPHA // 255))
    shadow.paste(shadow_shape, (MARGIN, MARGIN + SHADOW_OFFSET), shadow_shape)
    shadow = shadow.filter(ImageFilter.GaussianBlur(SHADOW_BLUR))
    canvas.alpha_composite(shadow)
    canvas.alpha_composite(tile, (MARGIN, MARGIN))
    return canvas


def main() -> None:
    source = Image.open(SOURCE).convert("RGBA")
    if source.size != (CANVAS, CANVAS):
        sys.exit(f"{SOURCE} is {source.size}, expected {CANVAS}x{CANVAS}")
    master = compose(source)
    for points, scale in SIZES:
        px = points * scale
        suffix = "" if scale == 1 else f"@{scale}x"
        out = ICONSET / f"mac-{points}{suffix}.png"
        master.resize((px, px), Image.LANCZOS).save(out, optimize=True)
        print(f"wrote {out.name} ({px}x{px})")


if __name__ == "__main__":
    main()
