#!/usr/bin/env python3
"""Build Glossa's macOS squircle .icns icon from the master square artwork."""

from __future__ import annotations

import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

SCALE = 4
CANVAS_SIZE = 1024 * SCALE
TILE_PADDING = 100 * SCALE
TILE_SIZE = CANVAS_SIZE - TILE_PADDING * 2
# Standard macOS Big Sur+ icon corner radius (185px on an 824x824 tile).
CORNER_RADIUS = 185 * SCALE

SHADOW_COLOR = (0x1D, 0x26, 0x22, 48)
SHADOW_OFFSET_Y = 12 * SCALE
SHADOW_BLUR = 18 * SCALE
RING_COLOR = (0x1D, 0x26, 0x22, 26)
RING_WIDTH = 2 * SCALE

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


def make_squircle_mask(center_x: float, center_y: float, half_size: float) -> Image.Image:
    mask = Image.new("L", (CANVAS_SIZE, CANVAS_SIZE), 0)
    draw = ImageDraw.Draw(mask)
    box = (
        center_x - half_size,
        center_y - half_size,
        center_x + half_size,
        center_y + half_size,
    )
    radius = CORNER_RADIUS * (half_size / (TILE_SIZE / 2.0))
    draw.rounded_rectangle(box, radius=radius, fill=255)
    return mask


def render_master(source_path: Path) -> Image.Image:
    if not source_path.is_file():
        raise FileNotFoundError(f"Icon source artwork not found: {source_path}")

    canvas = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    center = CANVAS_SIZE / 2.0
    half_tile = TILE_SIZE / 2.0

    shadow_mask = make_squircle_mask(center, center + SHADOW_OFFSET_Y, half_tile)
    shadow_layer = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), SHADOW_COLOR)
    shadow_canvas = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    shadow_canvas.paste(shadow_layer, (0, 0), mask=shadow_mask)
    shadow_canvas = shadow_canvas.filter(ImageFilter.GaussianBlur(radius=SHADOW_BLUR))
    canvas.alpha_composite(shadow_canvas)

    artwork = Image.open(source_path).convert("RGBA")
    side = min(artwork.size)
    if artwork.size[0] != artwork.size[1]:
        left = (artwork.size[0] - side) // 2
        top = (artwork.size[1] - side) // 2
        artwork = artwork.crop((left, top, left + side, top + side))
    artwork_scaled = artwork.resize((TILE_SIZE, TILE_SIZE), Image.Resampling.LANCZOS)

    tile_mask = make_squircle_mask(center, center, half_tile)
    tile_surface = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    tile_surface.paste(artwork_scaled, (TILE_PADDING, TILE_PADDING))
    masked_tile = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    masked_tile.paste(tile_surface, (0, 0), mask=tile_mask)
    canvas.alpha_composite(masked_tile)

    # Subtle hairline border so the light cotton-paper tile reads cleanly over white backgrounds.
    inner_mask = make_squircle_mask(center, center, half_tile - RING_WIDTH)
    ring_layer = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), (0, 0, 0, 0))
    ring_fill = Image.new("RGBA", (CANVAS_SIZE, CANVAS_SIZE), RING_COLOR)
    ring_draw_outer = Image.new("L", (CANVAS_SIZE, CANVAS_SIZE), 0)
    ring_draw_outer.paste(tile_mask, (0, 0))
    ring_draw_outer.paste(0, (0, 0), mask=inner_mask)
    ring_layer.paste(ring_fill, (0, 0), mask=ring_draw_outer)
    canvas.alpha_composite(ring_layer)

    return canvas


def build_icns(
    source_path: Path,
    output_icns: Path,
    preview_path: Path | None = None,
    preview_size: int = 512,
) -> None:
    master = render_master(source_path)
    output_icns.parent.mkdir(parents=True, exist_ok=True)

    if preview_path is not None:
        preview_path.parent.mkdir(parents=True, exist_ok=True)
        master.resize((preview_size, preview_size), Image.Resampling.LANCZOS).save(
            preview_path, "PNG"
        )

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
    assets_dir = Path(__file__).resolve().parent.parent / "assets"
    parser = argparse.ArgumentParser(description="Generate Glossa macOS .icns icon.")
    parser.add_argument(
        "-s",
        "--source",
        type=Path,
        default=assets_dir / "glossa-icon-source.jpg",
        help="Master 1024x1024 square artwork.",
    )
    parser.add_argument(
        "-o",
        "--output",
        type=Path,
        default=assets_dir / "Glossa.icns",
        help="Output .icns path.",
    )
    parser.add_argument(
        "--preview",
        type=Path,
        default=None,
        help="Optional PNG preview output path.",
    )
    parser.add_argument(
        "--preview-size",
        type=int,
        default=512,
        help="Size of the optional PNG preview (default: 512).",
    )
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    if shutil.which("iconutil") is None:
        raise RuntimeError("iconutil is required (macOS built-in tool) but was not found in PATH.")
    build_icns(
        args.source.resolve(),
        args.output.resolve(),
        args.preview.resolve() if args.preview else None,
        preview_size=args.preview_size,
    )
    print(f"Generated {args.output.resolve()}")


if __name__ == "__main__":
    main()
