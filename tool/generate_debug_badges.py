"""Regenerate the Android development launcher icons with a corner DEBUG badge.

Run: uv run --with pillow==12.3.0 python tool/generate_debug_badges.py

Only `*_test` mipmaps are written; the plain artwork and every non-Android asset
stay as produced by tool/generate_app_icons.py.
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

root = Path(__file__).resolve().parent.parent

DENSITIES = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}

# Badge geometry and colors, relative to the icon edge / height.
CHIP_WIDTH = 0.58
CHIP_HEIGHT = 0.24
MARGIN = 0.05
SUPERSAMPLE = 4
FILL = (20, 29, 39, 242)  # #141D27, the app canvas dark tone
STROKE = (255, 255, 255, 64)
TEXT = (255, 255, 255, 255)

FONT_CANDIDATES = (
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
    "/Library/Fonts/Arial Bold.ttf",
    "C:/Windows/Fonts/arialbd.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
)


def load_font(size: int) -> ImageFont.FreeTypeFont:
    for candidate in FONT_CANDIDATES:
        if Path(candidate).exists():
            return ImageFont.truetype(candidate, size)
    return ImageFont.load_default(size=size)


def draw_badge(size: int) -> Image.Image:
    """A pill label at 4x, then downsampled so small densities stay crisp."""
    width = round(size * CHIP_WIDTH)
    height = round(size * CHIP_HEIGHT)
    scale = SUPERSAMPLE
    canvas = Image.new("RGBA", (width * scale, height * scale), (0, 0, 0, 0))
    draw = ImageDraw.Draw(canvas)
    stroke = max(1, round(size * 0.004 * scale))
    draw.rounded_rectangle(
        (stroke / 2, stroke / 2, width * scale - stroke / 2 - 1, height * scale - stroke / 2 - 1),
        radius=height * scale / 2,
        fill=FILL,
        outline=STROKE,
        width=stroke,
    )

    label = "DEBUG"
    budget_width = width * scale * 0.78
    budget_height = height * scale * 0.62
    font_size = max(6, int(budget_height))
    font = load_font(font_size)
    while font_size > 6:
        box = draw.textbbox((0, 0), label, font=font)
        if box[2] - box[0] <= budget_width and box[3] - box[1] <= budget_height:
            break
        font_size -= 1
        font = load_font(font_size)
    box = draw.textbbox((0, 0), label, font=font)
    draw.text(
        (
            (width * scale - (box[2] - box[0])) / 2 - box[0],
            (height * scale - (box[3] - box[1])) / 2 - box[1],
        ),
        label,
        font=font,
        fill=TEXT,
    )
    return canvas.resize((width, height), Image.Resampling.LANCZOS)


SOURCES = {
    "ic_launcher_test": "assets/branding/app_icon.png",
    "ic_launcher_bilibili_test": "assets/branding/bilibili_pink.png",
}

for name, source in SOURCES.items():
    with Image.open(root / source) as art:
        art = art.convert("RGBA")
        for density, size in DENSITIES.items():
            icon = art.resize((size, size), Image.Resampling.LANCZOS)
            badge = draw_badge(size)
            margin = round(size * MARGIN)
            icon.alpha_composite(
                badge,
                (size - badge.width - margin, size - badge.height - margin),
            )
            icon.save(
                root / f"android/app/src/main/res/mipmap-{density}/{name}.png"
            )
