"""Draw the app icons: the dot-matrix mn of the flacmn mark, paper on charcoal, like desktop flacmn's icon.

Writes every iOS AppIcon size and the Android launcher icons (the legacy square PNGs, round PNGs and the adaptive
icon's foreground, with a charcoal background colour). Run from the repo root: python3 tools/make_icons.py
Needs Pillow. The mark is drawn at 4x and scaled down, so small sizes stay round.
"""

import json
import os
import sys

from PIL import Image, ImageDraw

CHARCOAL = "#2E2E33"
PAPER = "#F6F4EE"

# The mn as dots: 6 rows, strokes 2 dots wide (spcmn brand/README.md), m and n one column apart.
MN = [
    "#.#####..#.##.",
    "########.#####",
    "##.##.##.##.##",
    "##.##.##.##.##",
    "##.##.##.##.##",
    "##.##.##.##.##",
]
DOT = 0.9  # dot diameter as a share of the pitch (desktop icon's look)


def mark(size, width, bg, ink, ss=4):
    """A size x size square of bg with the mn centred, `width` of the square wide."""
    big = size * ss
    im = Image.new("RGBA", (big, big), bg)
    d = ImageDraw.Draw(im)
    cols, rows = len(MN[0]), len(MN)
    pitch = width * big / (cols - 1 + DOT)
    r = pitch * DOT / 2
    x0 = (big - pitch * (cols - 1)) / 2
    y0 = (big - pitch * (rows - 1)) / 2
    for j, row in enumerate(MN):
        for i, c in enumerate(row):
            if c == "#":
                x, y = x0 + i * pitch, y0 + j * pitch
                d.ellipse((x - r, y - r, x + r, y + r), fill=ink)
    return im.resize((size, size), Image.LANCZOS)


def circle(im):
    """The square icon cut to a circle (Android's round launcher icon)."""
    s = im.size[0]
    m = Image.new("L", (s * 4, s * 4), 0)
    ImageDraw.Draw(m).ellipse((0, 0, s * 4 - 1, s * 4 - 1), fill=255)
    out = Image.new("RGBA", im.size, (0, 0, 0, 0))
    out.paste(im, (0, 0), m.resize(im.size, Image.LANCZOS))
    return out


def ios(root):
    folder = os.path.join(root, "ios/Runner/Assets.xcassets/AppIcon.appiconset")
    with open(os.path.join(folder, "Contents.json")) as f:
        images = json.load(f)["images"]
    for e in images:
        pt = float(e["size"].split("x")[0])
        px = round(pt * int(e["scale"][0]))
        # iOS icons must be opaque: no alpha channel.
        mark(px, 0.62, CHARCOAL, PAPER).convert("RGB").save(os.path.join(folder, e["filename"]))


ANDROID = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}


def android(root):
    res = os.path.join(root, "android/app/src/main/res")
    for name, k in ANDROID.items():
        folder = os.path.join(res, "mipmap-" + name)
        os.makedirs(folder, exist_ok=True)
        sq = mark(round(48 * k), 0.62, CHARCOAL, PAPER)
        sq.save(os.path.join(folder, "ic_launcher.png"))
        circle(mark(round(48 * k), 0.58, CHARCOAL, PAPER)).save(os.path.join(folder, "ic_launcher_round.png"))
        # Adaptive foreground: 108 dp, the mark kept inside the 66 dp circle every launcher mask leaves visible.
        mark(round(108 * k), 0.54, (0, 0, 0, 0), PAPER).save(os.path.join(folder, "ic_launcher_foreground.png"))
    folder = os.path.join(res, "mipmap-anydpi-v26")
    os.makedirs(folder, exist_ok=True)
    xml = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background" />\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
        '    <monochrome android:drawable="@mipmap/ic_launcher_foreground" />\n'
        "</adaptive-icon>\n"
    )
    for name in ("ic_launcher.xml", "ic_launcher_round.xml"):
        with open(os.path.join(folder, name), "w") as f:
            f.write(xml)
    with open(os.path.join(res, "values/ic_launcher_background.xml"), "w") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
            f'    <color name="ic_launcher_background">{CHARCOAL}</color>\n</resources>\n'
        )


if __name__ == "__main__":
    root = sys.argv[1] if len(sys.argv) > 1 else "."
    ios(root)
    android(root)
