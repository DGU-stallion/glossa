#!/usr/bin/env python3
"""Generate Glossa's native macOS .icns app icon (Paper Card Editorial Light)."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Iterable

from PIL import Image, ImageDraw, ImageFilter, ImageFont

SCALE = 4
CANVAS_SIZE = 1024 * SCALE
TILE_PADDING = 100 * SCALE
TILE_SIZE = CANVAS_SIZE - TILE_PADDING * 2
CORNER_RADIUS = 185 * SCALE

PAPER_TOP = (0xFA, 0xF9, 0xF5, 255)
PAPER_BOTTOM = (0xF1, 0xEF, 0xE8, 255)
BORDER_COLOR = (0xD5, 0xD9, 0xD0, 255)
BORDER_WIDTH = 3 * SCALE
SHADOW_COLOR = (0x1D, 0x26, 0x22, 42)
SHADOW_OFFSET_Y = 12 * SCALE
SHADOW_BLUR = 20 * SCALE

ACCENT_GREEN = (0x2D, 0x5A, 0x4A, 255)

FONT_CANDIDATES = (
    "/System/Library/Fonts/Supplemental/Georgia Bold.ttf",
    "/System/Library/Fonts/Supplemental/Georgia.ttf",
    "/System/Library/Fonts/NewYork.ttf",
    "/System/Library/Fonts/Supplemental/Times New Roman Bold.ttf",
)

ICONSET_SPECS: tuple[tuple[str, int], ...] = (
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
)


def load_serif_font(size: int, candidates: Iterable[str] = FONT_CANDIDATES) -> ImageFont.FreeTypeFont:
    for path in candidates:
        if Path(path).is_file():
            return ImageFont.truetype(path, size=size)
    raise FileNotFoundError(f"No suitable serif font found in: {list(candidates)}")


def make_vertical_gradient(size: int, top: tuple[int, ...], bottom: tuple[int, ...]) -> Image.Image:
    strip = Image.new("RGBA", (1, size))
    pixels = []
    denom = max(1, size - 1)
    for y in range(size):
        t = y / denom
        pixels.append(
            tuple(int(round(top[c] + (bottom[c] - top[c]) * t)) for c in range(4))
        )
    strip.putdata(pixels)
    return strip.resize((size, size), Image.Resampling.NEAREST)


def make_rounded_mask(box: tuple[int, int, int, int], radius: int) -> Image.Image:
    mask = Image.new("L", (CANVAS_SIZE, CANVAS_SIZE), 0)
    draw = ImageDraw.Draw(mask)
    draw.rounded_rectangle(box, radius=radius, fill=255)
    return mask


def render_master() -> Image.Image:
    canvas = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    tile_box = (
        TILE_PADDING,
        TILE_PADDING,
        TILE_PADDING + TILE_SIZE - 1,
        TILE_PADDING + TILE_SIZE - 1,
    )

    shadow_layer = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    shadow_draw = ImageDraw.Draw(shadow_layer)
    shadow_box = (
        tile_box[0],
        tile_box[1] + SHADOW_OFFSET_Y,
        tile_box[2],
        tile_box[3] + SHADOW_OFFSET_Y,
    )
    shadow_draw.rounded_rectangle(shadow_box, radius=CORNER_RADIUS, fill=SHADOW_COLOR)
    shadow_layer = shadow_layer.filter(ImageFilter.GaussianBlur(radius=SHADOW_BLUR))
    canvas.alpha_composite(shadow_layer)

    # Build the hairline border via nested masks so rounded corners stay uniform without moire.
    outer_mask = make_rounded_mask(tile_box, CORNER_RADIUS)
    border_fill = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), BORDER_COLOR)
    outer_layer = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    outer_layer.paste(border_fill, (0, 0), mask=outer_mask)
    canvas.alpha_composite(outer_layer)

    inner_box = (
        tile_box[0] + BORDER_WIDTH,
        tile_box[1] + BORDER_WIDTH,
        tile_box[2] - BORDER_WIDTH,
        tile_box[3] - BORDER_WIDTH,
    )
    inner_size = inner_box[2] - inner_box[0] + 1
    inner_radius = max(1, CORNER_RADIUS - BORDER_WIDTH)
    inner_mask = make_rounded_mask(inner_box, inner_radius)
    gradient = make_vertical_gradient(inner_size, PAPER_TOP, PAPER_BOTTOM)
    bg_layer = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    bg_layer.paste(gradient, (inner_box[0], inner_box[1]))
    tile_surface = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    tile_surface.paste(bg_layer, (0, 0), mask=inner_mask)
    canvas.alpha_composite(tile_surface)

    # Render editorial serif "G" and main-clause underline bar as one optically centered mark.
    glyph_layer = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    glyph_draw = ImageDraw.Draw(glyph_layer)

    font = load_serif_font(size=540 * SCALE)
    letter = "G"
    bbox = glyph_draw.textbbox((0, 0), letter, font=font)
    letter_w = bbox[2] - bbox[0]
    letter_h = bbox[3] - bbox[1]

    bar_width = int(round(letter_w * 0.96))
    bar_height = 38 * SCALE
    bar_gap = 46 * SCALE
    bar_radius = 9 * SCALE

    total_h = letter_h + bar_gap + bar_height
    center_x = CANVAS_SIZE / 2
    # Slight upward optical nudge so the mark sits balanced above the subtle bottom shadow.
    center_y = CANVAS_SIZE / 2 - 4 * SCALE

    letter_top = int(round(center_y - total_h / 2))
    letter_left = int(round(center_x - letter_w / 2))
    glyph_draw.text(
        (letter_left - bbox[0], letter_top - bbox[1]),
        letter,
        font=font,
        fill=ACCENT_GREEN,
    )

    bar_top = letter_top + letter_h + bar_gap
    bar_left = int(round(center_x - bar_width / 2))
    bar_box = (
        bar_left,
        bar_top,
        bar_left + bar_width - 1,
        bar_top + bar_height - 1,
    )
    glyph_draw.rounded_rectangle(bar_box, radius=bar_radius, fill=ACCENT_GREEN)

    canvas.alpha_composite(glyph_layer)
    return canvas


def build_icns(output_icns: Path, preview_path: Path | None = None) -> None:
    master = render_master()
    output_icns.parent.mkdir(parents=True, exist_ok=True)

    if preview_path is not None:
        preview_path.parent.mkdir(parents=True, exist_ok=True)
        master.resize((1024, 1024), Image.Resampling.LANCZOS).save(preview_path, "PNG")

    with tempfile.TemporaryDirectory(prefix="glossa-icon-") as tmp_dir:
        iconset_dir = Path(tmp_dir) / "Glossa.iconset"
        iconset_dir.mkdir(parents=True, exist_ok=True)

        for filename, size in ICONSET_SPECS:
            resized = master.resize((size, size), Image.Resampling.LANCZOS)
            resized.save(iconset_dir / filename, "PNG")

        subprocess.run(
            ["iconutil", "-c", "icns", str(iconset_dir), "-o", str(output_icns)],
            check=True,
        )


def parse_args() -> argparse.Namespace:
    default_output = Path(__file__).resolve().parent.parent / "assets" / "Glossa.icns"
    parser = argparse.ArgumentParser(description="Generate Glossa macOS .icns icon.")
    parser.add_argument(
        "-o",
        "--output",
        type=Path,
        default=default_output,
        help=f"Output .icns path (default: {default_output})",
    )
    parser.add_argument(
        "--preview",
        type=Path,
        default=None,
        help="Optional path to save a 1024x1024 PNG preview.",
    )
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    if shutil.which("iconutil") is None:
        raise RuntimeError("iconutil is required (macOS built-in tool) but was not found in PATH.")
    build_icns(args.output.resolve(), args.preview.resolve() if args.preview else None)
    print(f"Generated {args.output.resolve()}")


if __name__ == "__main__":
    main()
