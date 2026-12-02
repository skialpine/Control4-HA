"""Render the Media Player's skip back and skip forward transport icons.

Navigators pick an icon on a 10 px boundary, so each icon is drawn at every
size from 20 to 140 px as a white mark on a transparent background, like the
built-in transport icons. The PNGs are committed; run this again only to
change how they look (needs Pillow and Arial or Liberation Sans).
"""

from pathlib import Path

from media_apps import icon_font

ROOT = Path(__file__).resolve().parents[1]
ICONS = ROOT / "drivers/media-player/www/icons"
SIZES = range(20, 150, 10)
# Icon group, the seconds it shows, and whether its arrow turns back.
SKIPS = {"skip_back": (15, True), "skip_forward": (30, False)}
# Drawn this many times larger, then reduced, for smooth edges.
SCALE = 8


def render(seconds, back, size, font_path):
    from PIL import Image, ImageDraw, ImageFont

    big = size * SCALE
    white = (255, 255, 255, 255)
    # The skip back arrow: a circle open at its upper left, with an arrowhead
    # at the top pointing left. Skip forward is its mirror image.
    image = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    width = big // 12
    inset = big // 8
    draw.arc(
        (inset, inset, big - inset, big - inset),
        start=270,
        end=215,
        fill=white,
        width=width,
    )
    centre = big / 2
    y = inset + width / 2
    head = big / 8
    draw.polygon(
        [
            (centre - head, y),
            (centre + head * 0.2, y - head),
            (centre + head * 0.2, y + head),
        ],
        fill=white,
    )
    if not back:
        image = image.transpose(Image.FLIP_LEFT_RIGHT)
        draw = ImageDraw.Draw(image)
    font = ImageFont.truetype(font_path, int(big * 0.34))
    text = str(seconds)
    left, upper, right, lower = draw.textbbox((0, 0), text, font=font)
    draw.text(
        (
            centre - (right - left) / 2 - left,
            centre - (lower - upper) / 2 - upper + big * 0.03,
        ),
        text,
        font=font,
        fill=white,
    )
    return image.resize((size, size), Image.LANCZOS)


def save(image, path):
    """Save a white icon as 32 levels of transparency: the Coordinator carries
    this package, so every byte counts against its size limit."""
    from PIL import Image

    levels = 32
    alpha = image.getchannel("A").point(lambda a: round(a * (levels - 1) / 255))
    icon = Image.frombytes("P", image.size, alpha.tobytes())
    icon.putpalette([255, 255, 255] * levels)
    transparency = bytes(round(i * 255 / (levels - 1)) for i in range(levels))
    icon.save(path, optimize=True, transparency=transparency)


def main():
    font_path = icon_font()
    for group, (seconds, back) in SKIPS.items():
        folder = ICONS / group
        folder.mkdir(parents=True, exist_ok=True)
        for size in SIZES:
            save(render(seconds, back, size, font_path), folder / f"{group}_{size}.png")
    print(f"Wrote {len(SKIPS) * len(SIZES)} icons under {ICONS.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
