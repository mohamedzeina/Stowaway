#!/usr/bin/env python3
"""Generate Stowaway's icon.

The mark is a ship's porthole with a pair of eyes peering out of the dark
behind the glass: a stowaway, hidden aboard, about to be found. That's what
the app does with the background items on a Mac (SW-34).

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

# Geometry, on Apple's 1024 px canvas. The porthole sits a little above
# centre, as round icons do, so it looks centred under the system's shadow.
CX, CY = 512, 500
RING_OUTER = 300            # brass ring
RING_INNER = 222            # the glass inside it
BOLT_RADIUS = 261           # bolts sit on the middle of the ring
BOLT_SIZE = 17
BOLTS = 8
EYE_Y = 528                 # a little low: peering up over the sill
EYE_GAP = 140               # centre to centre
EYE_RX, EYE_RY = 54, 63
PUPIL_R = 29
LOOK = (-19, -10)           # pupils glance up and to the left

# Colours: sea-blue background, brass ring, dark glass, white eyes.
SEA = ("#2E86AB", "#123E57")
BRASS = ("#FFD98A", "#C98A2E")
BOLT = "#97611F"
GLASS = ("#16293A", "#08121B")
EYE, PUPIL = "#FFFFFF", "#0E1B26"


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
ring = (f'<path fill-rule="evenodd" fill="url(#brass)" d="'
        f'M{CX - RING_OUTER} {CY} a{RING_OUTER} {RING_OUTER} 0 1 0 {2 * RING_OUTER} 0 a{RING_OUTER} {RING_OUTER} 0 1 0 {-2 * RING_OUTER} 0 Z '
        f'M{CX - RING_INNER} {CY} a{RING_INNER} {RING_INNER} 0 1 0 {2 * RING_INNER} 0 a{RING_INNER} {RING_INNER} 0 1 0 {-2 * RING_INNER} 0 Z"/>')
bolts = "".join(
    f'<circle cx="{CX + BOLT_RADIUS * math.cos(a):.1f}" cy="{CY + BOLT_RADIUS * math.sin(a):.1f}" r="{BOLT_SIZE}" fill="{BOLT}"/>'
    for a in (2 * math.pi * (i + 0.5) / BOLTS for i in range(BOLTS))
)
glass = f'<circle cx="{CX}" cy="{CY}" r="{RING_INNER}" fill="url(#glass)"/>'
eyes = "".join(
    f'<ellipse cx="{x}" cy="{EYE_Y}" rx="{EYE_RX}" ry="{EYE_RY}" fill="{EYE}"/>'
    f'<circle cx="{x + LOOK[0]}" cy="{EYE_Y + LOOK[1]}" r="{PUPIL_R}" fill="{PUPIL}"/>'
    for x in (CX - EYE_GAP / 2, CX + EYE_GAP / 2)
)
BRASS_GRADIENT = linear("brass", BRASS)
GLASS_GRADIENT = linear("glass", GLASS)

# The flat icon bakes in what the system would otherwise add: a sheen, the
# ring's shadow, the glass's inner shadow and a reflection across it.
flat_defs = (
    linear("bg", SEA, 0, 0, 0.3, 1) + BRASS_GRADIENT + GLASS_GRADIENT
    + '<linearGradient id="sheen" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.16"/>'
      '<stop offset="0.5" stop-color="#FFFFFF" stop-opacity="0"/></linearGradient>'
    + '<linearGradient id="reflect" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.16"/>'
      '<stop offset="0.45" stop-color="#FFFFFF" stop-opacity="0"/></linearGradient>'
    + '<filter id="shadow" x="-30%" y="-30%" width="160%" height="170%"><feGaussianBlur in="SourceAlpha" stdDeviation="24"/>'
      '<feOffset dy="24"/><feComponentTransfer><feFuncA type="linear" slope="0.45"/></feComponentTransfer>'
      '<feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge></filter>'
    + '<radialGradient id="inner" cx="0.5" cy="0.5" r="0.5"><stop offset="0.8" stop-color="#000000" stop-opacity="0"/>'
      '<stop offset="1" stop-color="#000000" stop-opacity="0.45"/></radialGradient>'
    + f'<clipPath id="shape"><path d="{squircle()}"/></clipPath>'
)
flat = svg(
    '<g clip-path="url(#shape)">'
    '<rect width="1024" height="1024" fill="url(#bg)"/><rect width="1024" height="1024" fill="url(#sheen)"/>'
    f'{glass}{eyes}'
    f'<circle cx="{CX}" cy="{CY}" r="{RING_INNER}" fill="url(#inner)"/>'
    f'<circle cx="{CX}" cy="{CY}" r="{RING_INNER}" fill="url(#reflect)"/>'
    f'<g filter="url(#shadow)">{ring}</g>{bolts}</g>',
    flat_defs,
)
(HERE / "icon.svg").write_text(flat)

# Layered icon. Icon Composer stacks groups front to back as listed; the
# background is the document's fill, not a layer.
layers = {
    "bolts.svg": svg(bolts),
    "ring.svg": svg(ring, BRASS_GRADIENT),
    "eyes.svg": svg(eyes),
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
        group("bolts", "bolts.svg", shadow={"kind": "neutral", "opacity": 0.3}),
        group("ring", "ring.svg", shadow={"kind": "neutral", "opacity": 0.6}),
        group("eyes", "eyes.svg", shadow={"kind": "neutral", "opacity": 0.4}),
        # The porthole's glass: translucent, so Liquid Glass reads as glass.
        group("glass", "glass.svg", translucency={"enabled": True, "value": 0.3}),
    ],
    "supported-platforms": {"squares": ["macOS"]},
}
(bundle / "icon.json").write_text(json.dumps(document, indent=2) + "\n")

print("wrote icon.svg and Stowaway.icon")
