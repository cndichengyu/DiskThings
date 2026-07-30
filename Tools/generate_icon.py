#!/usr/bin/env python3
"""Generate the DiskThings macOS app icon.

Requires Pillow and macOS iconutil. All drawing is deterministic and local.
"""

from __future__ import annotations

import shutil
import subprocess
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter


ROOT = Path(__file__).resolve().parents[1]
PNG_PATH = ROOT / "Assets" / "AppIcon.png"
ICNS_PATH = ROOT / "Resources" / "AppIcon.icns"
ICONSET_PATH = ROOT / "build" / "AppIcon.iconset"
SIZE = 1024
SCALE = 3


def scaled_box(box: tuple[int, int, int, int]) -> tuple[int, int, int, int]:
    return tuple(value * SCALE for value in box)


def rounded_mask(
    size: tuple[int, int], box: tuple[int, int, int, int], radius: int
) -> Image.Image:
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle(scaled_box(box), radius * SCALE, fill=255)
    return mask


def vertical_gradient(
    size: tuple[int, int], top: tuple[int, int, int], bottom: tuple[int, int, int]
) -> Image.Image:
    width, height = size
    strip = Image.new("RGB", (1, height))
    pixels = strip.load()
    for y in range(height):
        t = y / max(height - 1, 1)
        pixels[0, y] = tuple(round(a + (b - a) * t) for a, b in zip(top, bottom))
    return strip.resize((width, height))


def add_masked_gradient(
    canvas: Image.Image,
    box: tuple[int, int, int, int],
    radius: int,
    top: tuple[int, int, int],
    bottom: tuple[int, int, int],
) -> None:
    layer = vertical_gradient(canvas.size, top, bottom).convert("RGBA")
    layer.putalpha(rounded_mask(canvas.size, box, radius))
    canvas.alpha_composite(layer)


def add_shadow(
    canvas: Image.Image,
    box: tuple[int, int, int, int],
    radius: int,
    blur: int,
    offset_y: int,
    opacity: int,
) -> None:
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    shifted = (box[0], box[1] + offset_y, box[2], box[3] + offset_y)
    ImageDraw.Draw(shadow).rounded_rectangle(
        scaled_box(shifted), radius * SCALE, fill=(7, 13, 20, opacity)
    )
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(blur * SCALE)))


def draw_icon() -> Image.Image:
    full_size = (SIZE * SCALE, SIZE * SCALE)
    canvas = Image.new("RGBA", full_size, (0, 0, 0, 0))

    # macOS-style tile: cool ceramic at the top and blue-gray at the base.
    add_shadow(canvas, (54, 48, 970, 964), 216, 25, 16, 82)
    add_masked_gradient(
        canvas, (54, 48, 970, 964), 216, (231, 245, 246), (92, 135, 158)
    )
    tile_mask = rounded_mask(full_size, (54, 48, 970, 964), 216)

    sheen = Image.new("RGBA", full_size, (0, 0, 0, 0))
    sd = ImageDraw.Draw(sheen)
    sd.ellipse(scaled_box((92, -176, 932, 532)), fill=(255, 255, 255, 68))
    sd.rounded_rectangle(
        scaled_box((77, 71, 947, 940)), 198 * SCALE, outline=(255, 255, 255, 82), width=4 * SCALE
    )
    sheen.putalpha(ImageChops.multiply(sheen.getchannel("A"), tile_mask))
    canvas.alpha_composite(sheen)

    # Ground shadow anchors the device without obscuring the tile.
    ground = Image.new("RGBA", full_size, (0, 0, 0, 0))
    ImageDraw.Draw(ground).ellipse(scaled_box((192, 748, 832, 858)), fill=(9, 21, 30, 105))
    canvas.alpha_composite(ground.filter(ImageFilter.GaussianBlur(35 * SCALE)))

    # External-drive enclosure.
    add_shadow(canvas, (188, 196, 836, 808), 108, 26, 24, 125)
    add_masked_gradient(
        canvas, (188, 196, 836, 808), 108, (68, 77, 88), (22, 27, 34)
    )
    draw = ImageDraw.Draw(canvas)
    draw.rounded_rectangle(
        scaled_box((189, 197, 835, 807)),
        107 * SCALE,
        outline=(117, 130, 143, 185),
        width=4 * SCALE,
    )

    # Recessed face gives the enclosure depth and a recognizable disk motif.
    inset = Image.new("RGBA", full_size, (0, 0, 0, 0))
    idraw = ImageDraw.Draw(inset)
    idraw.rounded_rectangle(
        scaled_box((238, 246, 786, 675)),
        72 * SCALE,
        fill=(12, 18, 24, 92),
        outline=(126, 143, 155, 54),
        width=3 * SCALE,
    )
    canvas.alpha_composite(inset)

    platter = Image.new("RGBA", full_size, (0, 0, 0, 0))
    pdraw = ImageDraw.Draw(platter)
    pdraw.ellipse(scaled_box((331, 274, 693, 636)), fill=(38, 47, 57, 255))
    pdraw.ellipse(
        scaled_box((350, 293, 674, 617)),
        outline=(102, 121, 135, 126),
        width=5 * SCALE,
    )
    pdraw.ellipse(scaled_box((394, 337, 630, 573)), fill=(29, 36, 44, 255))
    pdraw.arc(
        scaled_box((365, 308, 659, 602)),
        205,
        342,
        fill=(112, 187, 205, 150),
        width=9 * SCALE,
    )
    pdraw.ellipse(scaled_box((475, 418, 549, 492)), fill=(17, 22, 28, 255))
    pdraw.ellipse(scaled_box((493, 436, 531, 474)), fill=(127, 151, 164, 255))
    pdraw.ellipse(scaled_box((503, 446, 521, 464)), fill=(224, 239, 241, 220))
    canvas.alpha_composite(platter)

    # A restrained blue sweep suggests data movement.
    accent = Image.new("RGBA", full_size, (0, 0, 0, 0))
    adraw = ImageDraw.Draw(accent)
    adraw.arc(
        scaled_box((302, 245, 722, 665)),
        28,
        109,
        fill=(55, 159, 224, 215),
        width=13 * SCALE,
    )
    adraw.arc(
        scaled_box((320, 263, 704, 647)),
        29,
        83,
        fill=(90, 205, 221, 105),
        width=5 * SCALE,
    )
    canvas.alpha_composite(accent)

    # Front ledge, connector and status light.
    add_masked_gradient(
        canvas, (238, 694, 786, 760), 26, (35, 43, 52), (15, 19, 25)
    )
    draw = ImageDraw.Draw(canvas)
    draw.line(scaled_box((263, 697, 761, 697)), fill=(126, 145, 157, 96), width=3 * SCALE)
    draw.rounded_rectangle(
        scaled_box((436, 713, 588, 744)),
        10 * SCALE,
        fill=(6, 10, 14, 255),
        outline=(102, 119, 132, 130),
        width=3 * SCALE,
    )
    draw.rounded_rectangle(
        scaled_box((467, 721, 557, 736)), 5 * SCALE, fill=(52, 70, 82, 255)
    )

    glow = Image.new("RGBA", full_size, (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(glow)
    gdraw.ellipse(scaled_box((685, 704, 749, 768)), fill=(38, 245, 192, 120))
    canvas.alpha_composite(glow.filter(ImageFilter.GaussianBlur(19 * SCALE)))
    draw = ImageDraw.Draw(canvas)
    draw.ellipse(scaled_box((700, 719, 734, 753)), fill=(40, 223, 179, 255))
    draw.ellipse(scaled_box((706, 724, 726, 744)), fill=(153, 255, 222, 255))
    draw.ellipse(scaled_box((710, 727, 719, 736)), fill=(237, 255, 249, 245))

    # Small hardware fasteners reinforce the device silhouette at tiny sizes.
    for x, y in ((245, 257), (779, 257), (245, 747), (779, 747)):
        draw.ellipse(scaled_box((x - 5, y - 5, x + 5, y + 5)), fill=(142, 156, 166, 100))

    return canvas.resize((SIZE, SIZE), Image.Resampling.LANCZOS)


def build_iconset(source: Image.Image) -> None:
    if ICONSET_PATH.exists():
        shutil.rmtree(ICONSET_PATH)
    ICONSET_PATH.mkdir(parents=True)

    variants = {
        "icon_16x16.png": 16,
        "icon_16x16@2x.png": 32,
        "icon_32x32.png": 32,
        "icon_32x32@2x.png": 64,
        "icon_128x128.png": 128,
        "icon_128x128@2x.png": 256,
        "icon_256x256.png": 256,
        "icon_256x256@2x.png": 512,
        "icon_512x512.png": 512,
        "icon_512x512@2x.png": 1024,
    }
    for filename, side in variants.items():
        source.resize((side, side), Image.Resampling.LANCZOS).save(
            ICONSET_PATH / filename, optimize=True
        )


def main() -> None:
    PNG_PATH.parent.mkdir(parents=True, exist_ok=True)
    ICNS_PATH.parent.mkdir(parents=True, exist_ok=True)
    icon = draw_icon()
    icon.save(PNG_PATH, optimize=True)
    build_iconset(icon)
    try:
        subprocess.run(
            ["iconutil", "-c", "icns", str(ICONSET_PATH), "-o", str(ICNS_PATH)],
            check=True,
        )
    finally:
        shutil.rmtree(ICONSET_PATH, ignore_errors=True)
    print(f"Generated {PNG_PATH}")
    print(f"Generated {ICNS_PATH}")


if __name__ == "__main__":
    main()
