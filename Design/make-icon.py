#!/usr/bin/env python3
"""Generate Stowaway's icon.

The mark is a ship's porthole, and through its glass the list of what's
hidden aboard: three rows, one lit and marked with an amber dot. Stowaway
shows the background items on a Mac and picks out the ones that matter
(SW-38; SW-34's porthole with cartoon eyes looked unprofessional).

Writes, next to this script:
  icon.svg       the flat app icon (1024 x 1024, masked, with baked depth).
                 Used for Stowaway.icns (macOS 14 and 15) and the README.
  Stowaway.icon/ the layered Icon Composer document for macOS 26 and later.
                 Square, unmasked layers with no baked shadows or glows, so
                 the system can add Liquid Glass (Apple HIG, App icons).

Edit the geometry and colours below, then run render-icons.sh.
"""
import json
import math
from pathlib import Path

HERE = Path(__file__).resolve().parent

# Geometry, on Apple's 1024 px canvas.
CX, CY = 512, 512
RING_OUTER = 300            # the steel ring
RING_INNER = 226            # the glass inside it
ROW_H = 60                  # the rows seen through the glass
ROW_GAP = 24
ROW_W, LIT_W = 364, 412     # dim rows, and the lit one, a little wider
DOT_R = 16                  # the amber dot on the lit row
DOT_X = CX - LIT_W / 2 + 44

# Colours: deep sea background, steel ring, dark glass, white rows, amber dot.
SEA = ("#1F6F8B", "#0D3446")
STEEL = ("#F4F6F8", "#B7C2CC")
GLASS = ("#14263A", "#0A1420")
ROW, DIM_ROW_OPACITY = "#FFFFFF", 0.22
AMBER = "#F2A93B"


def squircle(half=412, n=5.0, steps=720):
    """macOS's continuous-corner icon shape, as a superellipse."""
    points = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        x = 512 + half * math.copysign(abs(c) ** (2 / n), c)
        y = 512 + half * math.copysign(abs(s) ** (2 / n), s)
        points.append(f"{x:.2f} {y:.2f}")
    return "M" + " L".join(points) + " Z"


def svg(body, defs=""):
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n'
        f"<defs>{defs}</defs>\n{body}\n</svg>\n"
    )


def linear(id, colors, x1=0, y1=0, x2=0, y2=1):
    stops = "".join(f'<stop offset="{i / (len(colors) - 1):g}" stop-color="{c}"/>' for i, c in enumerate(colors))
    return f'<linearGradient id="{id}" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}">{stops}</linearGradient>'


# Each piece once, so the flat icon and the layers can't drift apart.
def ring_path(fill):
    return (f'<path fill-rule="evenodd" fill="{fill}" d="'
            f'M{CX - RING_OUTER} {CY} a{RING_OUTER} {RING_OUTER} 0 1 0 {2 * RING_OUTER} 0 a{RING_OUTER} {RING_OUTER} 0 1 0 {-2 * RING_OUTER} 0 Z '
            f'M{CX - RING_INNER} {CY} a{RING_INNER} {RING_INNER} 0 1 0 {2 * RING_INNER} 0 a{RING_INNER} {RING_INNER} 0 1 0 {-2 * RING_INNER} 0 Z"/>')


def row(y, width, fill, opacity=1.0):
    return (f'<rect x="{CX - width / 2:g}" y="{y - ROW_H / 2:g}" width="{width}" height="{ROW_H}" rx="{ROW_H / 2:g}" '
            f'fill="{fill}" fill-opacity="{opacity:g}"/>')


ring = ring_path("url(#steel)")
glass = f'<circle cx="{CX}" cy="{CY}" r="{RING_INNER}" fill="url(#glass)"/>'
dim_rows = (row(CY - ROW_H - ROW_GAP, ROW_W, ROW, DIM_ROW_OPACITY)
            + row(CY + ROW_H + ROW_GAP, ROW_W, ROW, DIM_ROW_OPACITY))
lit_row = row(CY, LIT_W, ROW)
dot = f'<circle cx="{DOT_X:g}" cy="{CY}" r="{DOT_R}" fill="{AMBER}"/>'
STEEL_GRADIENT = linear("steel", STEEL)
GLASS_GRADIENT = linear("glass", GLASS)

# The flat icon bakes in what the system would otherwise add: a sheen, the
# ring's shadow, the glass's inner shadow and a reflection across it.
flat_defs = (
    linear("bg", SEA, 0, 0, 0.3, 1) + STEEL_GRADIENT + GLASS_GRADIENT
    + '<linearGradient id="sheen" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.14"/>'
      '<stop offset="0.5" stop-color="#FFFFFF" stop-opacity="0"/></linearGradient>'
    + '<linearGradient id="reflect" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.12"/>'
      '<stop offset="0.45" stop-color="#FFFFFF" stop-opacity="0"/></linearGradient>'
    + '<filter id="shadow" x="-30%" y="-30%" width="160%" height="170%"><feGaussianBlur in="SourceAlpha" stdDeviation="22"/>'
      '<feOffset dy="20"/><feComponentTransfer><feFuncA type="linear" slope="0.4"/></feComponentTransfer>'
      '<feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge></filter>'
    + '<radialGradient id="inner" cx="0.5" cy="0.5" r="0.5"><stop offset="0.82" stop-color="#000000" stop-opacity="0"/>'
      '<stop offset="1" stop-color="#000000" stop-opacity="0.4"/></radialGradient>'
    + f'<clipPath id="shape"><path d="{squircle()}"/></clipPath>'
    + f'<clipPath id="window"><circle cx="{CX}" cy="{CY}" r="{RING_INNER}"/></clipPath>'
)
flat = svg(
    '<g clip-path="url(#shape)">'
    '<rect width="1024" height="1024" fill="url(#bg)"/><rect width="1024" height="1024" fill="url(#sheen)"/>'
    f'{glass}<g clip-path="url(#window)">{dim_rows}{lit_row}{dot}</g>'
    f'<circle cx="{CX}" cy="{CY}" r="{RING_INNER}" fill="url(#inner)"/>'
    f'<circle cx="{CX}" cy="{CY}" r="{RING_INNER}" fill="url(#reflect)"/>'
    f'<g filter="url(#shadow)">{ring}</g></g>',
    flat_defs,
)
(HERE / "icon.svg").write_text(flat)

# Layered icon. Icon Composer stacks groups front to back as listed; the
# background is the document's fill, not a layer.
layers = {
    "ring.svg": svg(ring, STEEL_GRADIENT),
    "item.svg": svg(lit_row + dot),
    "rows.svg": svg(dim_rows),
    "glass.svg": svg(glass, GLASS_GRADIENT),
}
bundle = HERE / "Stowaway.icon"
(bundle / "Assets").mkdir(parents=True, exist_ok=True)
for old in (bundle / "Assets").glob("*.svg"):
    if old.name not in layers:
        old.unlink()
for name, content in layers.items():
    (bundle / "Assets" / name).write_text(content)


def srgb(hex_color):
    r, g, b = (int(hex_color[i:i + 2], 16) / 255 for i in (1, 3, 5))
    return f"srgb:{r:.5f},{g:.5f},{b:.5f},1.00000"


def group(name, image, **settings):
    return {"layers": [{"image-name": image, "name": name}], **settings}


document = {
    "fill": {"linear-gradient": [srgb(SEA[0]), srgb(SEA[1])],
             "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}}},
    "groups": [
        group("ring", "ring.svg", shadow={"kind": "neutral", "opacity": 0.6}),
        group("item", "item.svg", shadow={"kind": "neutral", "opacity": 0.4}),
        group("rows", "rows.svg"),
        # The porthole's glass: translucent, so Liquid Glass reads as glass.
        group("glass", "glass.svg", translucency={"enabled": True, "value": 0.3}),
    ],
    "supported-platforms": {"squares": ["macOS"]},
}
(bundle / "icon.json").write_text(json.dumps(document, indent=2) + "\n")

print("wrote icon.svg and Stowaway.icon")
