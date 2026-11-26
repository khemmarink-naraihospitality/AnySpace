#!/usr/bin/env python3
"""AnySpace (Narai Hospitality Group build): draws every icon and logo from the NHG mark.

Run from the repository root on macOS (needs Pillow and iconutil):  python3 res/anyspace/make_assets.py
The outputs are committed; the build does not run this.
"""
import os
import shutil
import subprocess
import tempfile

from PIL import Image, ImageDraw, ImageFont

GREEN = (0x15, 0x2A, 0x00, 255)
CREAM = (0xFF, 0xEF, 0xD2, 255)

# The mark: one polygon and its mirror image (x -> 5137 - x). Bounds 730..4407 x 733..3975.
HALF = [(2490, 733), (2490, 3975), (1752, 3155), (1324, 3973), (730, 3973), (1620, 2340), (2059, 2822), (2059, 1525)]
BOUNDS = (730, 733, 4407, 3975)
SS = 4  # supersampling


def mark(width, colour):
    """The mark alone, `width` pixels wide, on transparency."""
    x0, y0, x1, y1 = BOUNDS
    k = width * SS / (x1 - x0)
    height = round((y1 - y0) * k)
    im = Image.new("RGBA", (round(width * SS), height), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    for flip in (False, True):
        d.polygon([(((5137 - x if flip else x) - x0) * k, (y - y0) * k) for x, y in HALF], fill=colour)
    return im.resize((round(width), max(1, round(height / SS))), Image.LANCZOS)


def tile(size, margin=0.0, radius=0.225, bg=GREEN, fg=CREAM, ratio=0.62):
    """The app icon: the mark on a rounded square. `margin` is the empty border as a share of size."""
    big = size * SS
    im = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    inset = round(big * margin)
    body = big - 2 * inset
    ImageDraw.Draw(im).rounded_rectangle([inset, inset, big - inset - 1, big - inset - 1], radius=body * radius, fill=bg)
    m = mark(round(body * ratio), fg)
    im.alpha_composite(m, ((big - m.width) // 2, (big - m.height) // 2))
    return im.resize((size, size), Image.LANCZOS)


def glyph(size, pad, colour):
    """A one-colour tray glyph centred on a square."""
    im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    m = mark(size - 2 * pad, colour)
    im.alpha_composite(m, (pad, (size - m.height) // 2))
    return im


def logo(text_colour, tile_bg, tile_fg):
    """Mark tile and the name, for the top of the left pane (the app fits it into 300 x 60)."""
    h = 160
    font = ImageFont.truetype("flutter/assets/fonts/IBMPlexSans-SemiBold.ttf", 108)
    w_text = round(font.getlength("AnySpace"))
    im = Image.new("RGBA", (h + 40 + w_text + 4, h), (0, 0, 0, 0))
    im.alpha_composite(tile(h, bg=tile_bg, fg=tile_fg, radius=0.28))
    ImageDraw.Draw(im).text((h + 40, h // 2), "AnySpace", font=font, fill=text_colour, anchor="lm")
    return im


def svg():
    pts = " ".join(f"{x},{y}" for x, y in HALF)
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 5000 5000">'
        '<rect width="5000" height="5000" rx="1125" fill="#152A00"/>'
        '<g transform="translate(2500 2500) scale(0.843) translate(-2568.5 -2354)" fill="#FFEFD2">'
        f'<polygon points="{pts}"/><polygon transform="matrix(-1 0 0 1 5137 0)" points="{pts}"/>'
        "</g></svg>\n"
    )


def save_ico(path, sizes):
    images = [tile(s, radius=0.2, ratio=0.66) for s in sizes]
    images[-1].save(path, format="ICO", sizes=[(s, s) for s in sizes], append_images=images[:-1])


def main():
    for path, size in [("res/icon.png", 1024), ("res/32x32.png", 32), ("res/64x64.png", 64),
                       ("res/128x128.png", 128), ("res/128x128@2x.png", 256), ("flutter/assets/icon.png", 256)]:
        tile(size).save(path)
    tile(1024, margin=0.09).save("res/mac-icon.png")
    save_ico("res/icon.ico", [16, 24, 32, 48, 64, 128, 256])
    save_ico("flutter/windows/runner/resources/app_icon.ico", [16, 24, 32, 48, 64, 128, 256])
    save_ico("res/tray-icon.ico", [16, 32])
    glyph(60, 6, (26, 26, 26, 255)).save("res/mac-tray-dark-x2.png")
    glyph(48, 1, (255, 255, 255, 255)).save("res/mac-tray-light-x2.png")
    with open("flutter/assets/icon.svg", "w") as f:
        f.write(svg())
    # The left pane is always green, so "dark" is the cream one it normally shows.
    logo(CREAM, CREAM, GREEN).save("flutter/assets/logo.png")
    logo(CREAM, CREAM, GREEN).save("flutter/assets/logo_dark.png")
    logo(GREEN, GREEN, CREAM).save("flutter/assets/logo_light.png")

    work = tempfile.mkdtemp()
    iconset = os.path.join(work, "AppIcon.iconset")
    os.makedirs(iconset)
    for base in (16, 32, 128, 256, 512):
        tile(base, margin=0.09).save(f"{iconset}/icon_{base}x{base}.png")
        tile(base * 2, margin=0.09).save(f"{iconset}/icon_{base}x{base}@2x.png")
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", "flutter/macos/Runner/AppIcon.icns"], check=True)
    shutil.rmtree(work)


if __name__ == "__main__":
    main()
