#!/usr/bin/env python3
"""Generates every Near Share brand mark, icon, illustration and animation.

The visual idea: this device is always "ion" (cool) and other devices are always
"ember" (warm). Looking for devices is a radar with this device in the middle,
and a transfer is that radar locked on to one device. In the logo, the two are
wave sources whose waves meet.

Icons and illustrations are drawn with the palette keys below. The app swaps
those keys for the active theme's colours (see `ThemedSvg`), so one file works
in both light and dark mode.

Usage: python3 scripts/generate_ui_assets.py [--png]
  --png  also rasterise PNGs. Needs Google Chrome; set CHROME to override.
"""

import json
import math
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "app" / "assets"
ANDROID_RES = ROOT / "app" / "android" / "app" / "src" / "main" / "res"
IOS_LAUNCH = ROOT / "app/ios/Runner/Assets.xcassets/LaunchImage.imageset"

# Palette keys. Keep in sync with `_ThemeColorMapper` in app_icons.dart.
ION, EMBER, INK = "#4FB3FF", "#FF9A62", "#DCE9F2"
SHELL, TRUST = "#16293A", "#6FE3A5"
FIELD = "#07131F"

CHROME = os.environ.get(
    "CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
)


def svg(w, h, body, defs=""):
    d = f"<defs>{defs}</defs>" if defs else ""
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" '
        f'width="{w}" height="{h}">{d}{body}</svg>\n'
    )


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")


def arc(cx, cy, r, a0, a1, color, width, opacity=1.0):
    """Stroked arc from angle a0 to a1 (degrees, clockwise from east)."""
    p = [
        (cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a)))
        for a in (a0, a1)
    ]
    large = 1 if (a1 - a0) % 360 > 180 else 0
    return (
        f'<path d="M{p[0][0]:.2f} {p[0][1]:.2f}A{r:.2f} {r:.2f} 0 {large} 1 '
        f'{p[1][0]:.2f} {p[1][1]:.2f}" fill="none" stroke="{color}" '
        f'stroke-width="{width}" stroke-linecap="round" stroke-opacity="{opacity:.2f}"/>'
    )


def ring(cx, cy, r, color, width, opacity=1.0):
    return (
        f'<circle cx="{cx}" cy="{cy}" r="{r:.2f}" fill="none" stroke="{color}" '
        f'stroke-width="{width}" stroke-opacity="{opacity:.2f}"/>'
    )


def dot(cx, cy, r, color, opacity=1.0):
    return f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="{color}" fill-opacity="{opacity:.2f}"/>'


# --- Brand -------------------------------------------------------------------


def mark():
    """Two sources on a diagonal. Their wavefronts cross to form a lens."""
    c, k, r, half = 512, 226, 384, 33
    ax, ay, bx, by = c - k, c + k, c + k, c - k
    # The tips of both arcs meet on the other diagonal, closing the lens.
    dist = math.hypot(bx - ax, by - ay) / 2
    half = math.degrees(math.acos(dist / r))
    tip = r * math.sin(math.radians(half)) / math.sqrt(2)
    lens = (
        f'<path d="M{c - tip:.1f} {c - tip:.1f}A{r} {r} 0 0 1 {c + tip:.1f} {c + tip:.1f}'
        f'A{r} {r} 0 0 1 {c - tip:.1f} {c - tip:.1f}z" fill="#FFFFFF"/>'
    )
    return (
        lens
        + arc(ax, ay, r, -45 - half, -45 + half, ION, 60)
        + arc(bx, by, r, 135 - half, 135 + half, EMBER, 60)
        + dot(ax, ay, 104, ION)
        + dot(bx, by, 104, EMBER)
    )


def logo(background=True):
    defs = (
        '<radialGradient id="g" cx="50%" cy="50%" r="75%">'
        '<stop offset="0%" stop-color="#17364F"/>'
        f'<stop offset="100%" stop-color="{FIELD}"/></radialGradient>'
    )
    bg = '<rect width="1024" height="1024" fill="url(#g)"/>' if background else ""
    return svg(1024, 1024, bg + mark(), defs if background else "")


# --- Icons (48x48) -----------------------------------------------------------

S = f'fill="none" stroke="{INK}" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"'
A = S.replace(INK, ION)


def rect(x, y, w, h, r, style=S):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" {style}/>'


def path(d, style=S):
    return f'<path d="{d}" {style}/>'


def fill(color, opacity=1):
    return f'fill="{color}" fill-opacity="{opacity}"'


LAPTOP = rect(9, 10, 30, 21, 3.5) + path("M5 37.5h38")
MONITOR = rect(7, 9, 34, 23, 3.5) + path("M24 32v6.5M16.5 39h15")
PAGE = path("M13 8h14.5L36 16.5V37a3 3 0 0 1-3 3H15a3 3 0 0 1-3-3V11a3 3 0 0 1 3-3z")
FOLD = path("M27 8.5V17h8.5")

ICONS = {
    "device_iphone": rect(14, 5, 20, 38, 5.5) + path("M21 10.8h6", A),
    "device_android": rect(14, 5, 20, 38, 4) + dot(24, 11, 1.9, ION) + path("M20.5 38h7"),
    "device_ipad": rect(9, 6, 30, 36, 4.5) + path("M20 37.2h8", A),
    "device_mac": LAPTOP + path("M21 10.5v2h6v-2", A),
    "device_windows": MONITOR
    + "".join(
        rect(x, y, 5.6, 5.6, 1, fill(ION)) for x in (17.6, 24.8) for y in (13.9, 21.1)
    ),
    "device_linux": MONITOR + path("M15.5 17l4.5 4-4.5 4M23.5 25.5h7", A),
    "device_generic": rect(7, 11, 25, 19, 3) + path("M7 36h15") + rect(29, 19, 13, 22, 3, A),
    "file_image": rect(7, 9, 34, 30, 5)
    + dot(31, 18, 3.2, ION)
    + path("M8 33l9.5-10 7.5 8 4.5-4.5L40 36"),
    "file_video": rect(7, 10, 34, 28, 5)
    + f'<path d="M20.5 18.2v11.6L30 24z" {fill(ION)} stroke="{ION}" stroke-width="2.4" stroke-linejoin="round"/>',
    "file_audio": path("M9 20v8M39 20v8") + path("M16.5 14v20M31.5 14v20") + path("M24 8v32", A),
    "file_archive": path("M8 18l3-9h26l3 9v18a4 4 0 0 1-4 4H12a4 4 0 0 1-4-4z")
    + path("M8 18h32")
    + path("M20 26h8", A),
    "file_code": path("M16 13L6 24l10 11M32 13l10 11-10 11") + path("M27 10l-6 28", A),
    "file_pdf": PAGE + FOLD + path("M18 33.5c4-3 6-7 5.500-10.500 1.500 5 4 7.500 7 7.500-4.500 0-8.500 1-12.500 3z", A),
    "file_doc": PAGE + FOLD + path("M18 25h12M18 32h8", A),
    "file_folder": path(
        "M6 14a4 4 0 0 1 4-4h8.500l4.500 5H38a4 4 0 0 1 4 4v15a4 4 0 0 1-4 4H10a4 4 0 0 1-4-4z"
    )
    + path("M14 31h9", A),
    "shield_blake3": path("M24 5.500l15 5.500v12c0 9.500-6.200 16-15 19.500C15.200 39 9 32.500 9 23V11z")
    + path("M17.500 24l4.800 4.800 8.700-9.300", S.replace(INK, TRUST)),
    "bolt_quic": path("M27 5.500L11 27h11l-2 15.500L37 21H25.500z", A),
    "mesh_direct": path("M15.500 15.500l5 5M27.500 27.500l5 5", S)
    + dot(11, 11, 5, ION)
    + dot(37, 37, 5, EMBER)
    + dot(24, 24, 3.200, INK),
}

# --- Illustrations (320x200) -------------------------------------------------


def waves(cx, cy, color, start, step, count, peak=0.9, width=1.6):
    return "".join(
        ring(cx, cy, start + i * step, color, width, peak * (1 - i / count) ** 1.4)
        for i in range(count)
    )


def radar(cx, cy, r, beam, locked=False):
    """The app's radar (see radar_scope.dart). `beam` is its angle in degrees.

    The beam leaves a trail, or if `locked` is a cone (see radar_link.dart).
    """

    def at(a, radius):
        a = math.radians(a)
        return f"{cx + radius * math.cos(a):.2f} {cy + radius * math.sin(a):.2f}"

    face = r * 0.92
    out = dot(cx, cy, r, ION, 0.16)
    out += "".join(dot(cx, cy, round(face * n / 4, 2), ION, 0.09) for n in (4, 3, 2, 1))
    # SVG has no sweep gradient, so thin wedges make up the fading trail. Without
    # crisp edges, a seam would show between them.
    trail, wedges = (40, 40) if locked else (122, 122)
    step = trail / wedges
    first = beam - (trail / 2 if locked else trail)
    out += '<g shape-rendering="crispEdges">'
    for i in range(wedges):
        a = first + i * step
        glow = 1 - abs(2 * i + 1 - wedges) / wedges if locked else ((i + 1) / wedges) ** 2.2
        out += (
            f'<path d="M{cx} {cy}L{at(a, face)}A{face:.2f} {face:.2f} 0 0 1 {at(a + step, face)}z" '
            f'fill="{ION}" fill-opacity="{0.6 * glow:.3f}"/>'
        )
    out += "</g>"
    out += (
        f'<path d="M{cx} {cy}L{at(beam, face)}" stroke="{ION}" '
        f'stroke-width="{r * 0.017:.2f}" stroke-linecap="round"/>'
    )
    for a in range(0, 360, 6):
        major = a % 30 == 0
        out += (
            f'<path d="M{at(a, r * 0.978)}L{at(a, r * (0.94 if major else 0.957))}" '
            f'stroke="{INK}" stroke-opacity="0.6" stroke-linecap="round" '
            f'stroke-width="{r * (0.012 if major else 0.006):.2f}"/>'
        )
    return out


def blip(x, y, r, glow):
    """Another device on the radar. `glow` is how recently the beam passed."""
    name = f"glow-{x}-{y}"
    halo = (
        f'<radialGradient id="{name}"><stop offset="0.35" stop-color="{EMBER}" '
        f'stop-opacity="{0.6 * glow:.2f}"/><stop offset="1" stop-color="{EMBER}" '
        f'stop-opacity="0"/></radialGradient>'
        f'<circle cx="{x}" cy="{y}" r="{r * 2.7:.1f}" fill="url(#{name})"/>'
    )
    return halo + dot(x, y, r, EMBER)


def illustrations():
    alone = radar(160, 100, 88, -52) + dot(160, 100, 11, ION)
    alone += blip(194, 47, 6, 1) + blip(104, 74, 6, 0.5) + blip(182, 154, 6, 0.3)

    transfer = radar(160, 100, 88, -30, locked=True) + blip(221.5, 64.5, 9, 0.9)
    for t, size in ((0.32, 7), (0.49, 9), (0.67, 11)):
        x, y = 160 + 61.5 * t, 100 - 35.5 * t
        transfer += rect(
            round(x - size / 2, 2), round(y - size / 2, 2), size, size, round(size * 0.28, 2), fill(INK)
        )
    transfer += dot(160, 100, 11, ION)

    # Past transfers settle into strata, newest on top.
    history = ""
    for i in range(9):
        y = 58 + i * 13
        pts = [
            f"{x} {y + math.sin(x / 34 + i * 0.7) * (9 - i * 0.7):.1f}"
            for x in range(36, 285, 8)
        ]
        color = EMBER if i in (2, 5) else ION
        history += (
            f'<polyline points="{" ".join(pts)}" fill="none" stroke="{color}" '
            f'stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" '
            f'stroke-opacity="{1 - i * 0.095:.2f}"/>'
        )
    history += dot(92, 62.5, 6, ION) + dot(206, 87, 6, EMBER)

    # Two rings linked for good.
    vault = waves(130, 100, ION, 62, 10, 6, 0.4) + waves(190, 100, EMBER, 62, 10, 6, 0.4)
    vault += ring(130, 100, 44, ION, 11) + ring(190, 100, 44, EMBER, 11)
    vault += arc(130, 100, 44, -75, -10, ION, 11)
    vault += dot(160, 100, 5.5, INK)

    return {
        "illust_radar_discovery": alone,
        "illust_transfer_stream": transfer,
        "illust_history_ledger": history,
        "illust_trusted_vault": vault,
    }


# --- Lottie ------------------------------------------------------------------


def rgb(hex_color):
    return [int(hex_color[i : i + 2], 16) / 255 for i in (1, 3, 5)] + [1]


def static(v):
    return {"a": 0, "k": v}


def keys(*frames):
    """Eased keyframes from (time, value) pairs."""
    out = []
    for i, (t, v) in enumerate(frames):
        v = v if isinstance(v, list) else [v]
        k = {"t": t, "s": v}
        if i < len(frames) - 1:
            k["i"] = {"x": [0.3], "y": [1]}
            k["o"] = {"x": [0.3], "y": [0]}
        out.append(k)
    return {"a": 1, "k": out}


def layer(ind, name, shapes, op, pos, scale=None, opacity=None):
    group = shapes + [
        {
            "ty": "tr",
            "p": static([0, 0]),
            "a": static([0, 0]),
            "s": static([100, 100]),
            "r": static(0),
            "o": static(100),
        }
    ]
    return {
        "ddd": 0, "ind": ind, "ty": 4, "nm": name, "sr": 1, "ao": 0,
        "ks": {
            "o": opacity or static(100),
            "r": static(0),
            "p": pos if isinstance(pos, dict) else static(pos + [0]),
            "a": static([0, 0, 0]),
            "s": scale or static([100, 100, 100]),
        },
        "shapes": [{"ty": "gr", "nm": name, "it": group}],
        "ip": 0, "op": op, "st": 0, "bm": 0,
    }  # fmt: skip


def ellipse(d):
    return {"ty": "el", "d": 1, "s": static([d, d]), "p": static([0, 0]), "nm": "e"}


def l_fill(color):
    return {"ty": "fl", "c": static(rgb(color)), "o": static(100), "r": 1, "nm": "f"}


def l_stroke(color, w):
    return {
        "ty": "st", "c": static(rgb(color)), "o": static(100), "w": static(w),
        "lc": 2, "lj": 2, "nm": "s",
    }  # fmt: skip


def l_dot(ind, d, color, op, pos, **kw):
    return layer(ind, f"dot{ind}", [ellipse(d), l_fill(color)], op, pos, **kw)


def l_wave(ind, d, color, op, pos, t0, t1, w=4):
    return layer(
        ind, f"wave{ind}", [ellipse(d), l_stroke(color, w)], op, pos,
        scale=keys((t0, [16, 16, 100]), (t1, [100, 100, 100])),
        opacity=keys((t0, 0), (t0 + 10, 95), (t1, 0)),
    )  # fmt: skip


def lottie(name, w, h, op, layers):
    return {
        "v": "5.7.6", "fr": 60, "ip": 0, "op": op, "w": w, "h": h, "nm": name,
        "ddd": 0, "assets": [], "layers": layers,
    }  # fmt: skip


def animations():
    # Mid-tone versions that stay readable on both themes.
    ion, ember, trust = "#2F97EE", "#F07A3C", "#2FB877"
    beam = [l_dot(1, 24, ion, 90, [24, 40]), l_dot(2, 24, ember, 90, [216, 40])]
    for i in range(4):
        t0 = i * 12
        beam.append(
            l_dot(
                3 + i, 11, ion if i < 2 else ember, 90,
                keys((t0, [40, 40, 0]), (t0 + 44, [200, 40, 0])),
                opacity=keys((t0, 0), (t0 + 10, 100), (t0 + 34, 100), (t0 + 44, 0)),
            )
        )  # fmt: skip
    # Two sources slide together, then a tick confirms they match.
    tick = {
        "ty": "sh", "nm": "tick",
        "ks": static({"c": False, "v": [[-17, 1], [-5, 13], [18, -12]],
                      "i": [[0, 0]] * 3, "o": [[0, 0]] * 3}),
    }  # fmt: skip
    trim = {
        "ty": "tm", "nm": "trim", "s": static(0), "o": static(0), "m": 1,
        "e": keys((44, 0), (66, 100)),
    }  # fmt: skip
    match = [
        layer(1, "tick", [tick, trim, l_stroke("#FFFFFF", 7)], 100, [80, 80],
              opacity=keys((42, 0), (46, 100))),
        l_dot(2, 78, trust, 100, [80, 80],
              scale=keys((34, [0, 0, 100]), (56, [100, 100, 100]))),
        l_dot(3, 34, ion, 100, keys((0, [30, 80, 0]), (38, [80, 80, 0]))),
        l_dot(4, 34, ember, 100, keys((0, [130, 80, 0]), (38, [80, 80, 0]))),
        l_wave(5, 150, trust, 100, [80, 80], 38, 92),
    ]  # fmt: skip
    beacon = [l_dot(1, 28, ion, 110, [80, 80])] + [
        l_wave(2 + i, 146, ember if i else ion, 110, [80, 80], i * 30, i * 30 + 74)
        for i in range(2)
    ]
    return {
        "transfer_beam": lottie("beam", 240, 80, 90, beam),
        "sas_shield_lock": lottie("match", 160, 160, 100, match),
        "hotspot_beacon": lottie("beacon", 160, 160, 110, beacon),
    }


# --- Rasterising -------------------------------------------------------------


def feature_graphic():
    body = f'<rect width="1024" height="500" fill="{FIELD}"/>'
    # Bigger than the picture, so the dial fills it from side to side.
    cx, cy = 512, 270
    px, py = 830, 128
    beam = math.degrees(math.atan2(py - cy, px - cx))
    body += radar(cx, cy, 540, beam + 3)
    body += blip(226, 150, 28, 0.5) + blip(664, 428, 24, 0.25) + blip(px, py, 34, 1)
    # Files on their way to the device that the beam has just passed.
    for t, s in ((0.24, 20), (0.38, 28), (0.54, 36), (0.71, 44)):
        x, y = cx + (px - cx) * t, cy + (py - cy) * t
        body += rect(round(x - s / 2, 1), round(y - s / 2, 1), s, s, s * 0.28, fill("#FFFFFF"))
    body += dot(cx, cy, 40, ION)
    return svg(1024, 500, body)


def png(svg_text, w, h, out, transparent=False):
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        page = Path(tmp) / "p.html"
        page.write_text(
            "<style>*{margin:0}svg{display:block;width:%dpx;height:%dpx}</style>%s"
            % (w, h, svg_text)
        )
        subprocess.run(
            [
                CHROME, "--headless", "--disable-gpu", "--hide-scrollbars",
                f"--user-data-dir={tmp}/profile", "--force-device-scale-factor=1",
                f"--default-background-color={'00000000' if transparent else 'ffffffff'}",
                f"--window-size={w},{h}", f"--screenshot={out}", page.as_uri(),
            ],
            check=True, capture_output=True, timeout=60,
        )  # fmt: skip


def main():
    write(ASSETS / "brand/near_share_logo.svg", logo())
    write(ASSETS / "brand/near_share_mark.svg", logo(background=False))
    for name, body in ICONS.items():
        write(ASSETS / f"icons/{name}.svg", svg(48, 48, body))
    drawings = illustrations()
    for name, body in drawings.items():
        write(ASSETS / f"illustrations/{name}.svg", svg(320, 200, body))
    for name, data in animations().items():
        write(ASSETS / f"animations/{name}.json", json.dumps(data))
    write(ROOT / "docs/brand/feature_graphic.svg", feature_graphic())

    if "--png" in sys.argv:
        clear = logo(background=False)
        png(logo(), 1024, 1024, ASSETS / "brand/near_share_logo_1024.png")
        png(clear, 1024, 1024, ASSETS / "brand/near_share_mark_1024.png", True)
        png(feature_graphic(), 1024, 500, ROOT / "docs/brand/feature_graphic.png")
        for name, body in drawings.items():
            panel = f'<rect width="320" height="200" fill="{FIELD}"/>'
            png(svg(320, 200, panel + body), 960, 600, ASSETS / f"illustrations/{name}.png")
        for i, suffix in enumerate(("", "@2x", "@3x"), 1):
            png(clear, 160 * i, 160 * i, IOS_LAUNCH / f"LaunchImage{suffix}.png", True)
        for density, k in {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}.items():
            size = int(160 * k)
            png(clear, size, size, ANDROID_RES / f"drawable-{density}/splash_mark.png", True)
    print("Assets generated.")


if __name__ == "__main__":
    main()
