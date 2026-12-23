#!/usr/bin/env python3
"""Builds the Connect IQ Store images from the mock-up screens.

Input:  store/assets/src/*.svg   screens exported from mockup/index.html (260 x 260)
Output: store/assets/
          icon-500.png             store app icon, 500 x 500 sRGB, no transparency, no text
          icon-128-mip.png         optional on-device store icon, 128 x 128, 64-colour MIP palette
        watch/resources/drawables/launcher_icon.png   40 x 40, 64-colour MIP palette
        ios/Companion/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png   iPhone app icon
          hero-1440x720.png        hero (cover) image, no text outside the watch screens
          screenshots/NN-*.png     260 x 260 (device pixels) and @2x 520 x 520

Needs: pip install resvg-py pillow (the zonepack virtualenv has them).
Run from the project root: tools/zonepack/.venv/bin/python store/make_assets.py
"""
from __future__ import annotations

import io
import re
from pathlib import Path

import resvg_py
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "store" / "assets" / "src"
OUT = ROOT / "store" / "assets"
FONTS = [str(ROOT / "mockup" / "fonts")]

FAMILIES = {"RCB": ("Roboto Condensed", "700"), "RCR": ("Roboto Condensed", "400"), "RBK": ("Roboto", "900")}

PLANE = ("M50 5 C54 5 56 12 56 20 L56 40 L92 60 L92 68 L56 58 L56 80 L66 88 L66 94 L50 90 "
         "L34 94 L34 88 L44 80 L44 58 L8 68 L8 60 L44 40 L44 20 C44 12 46 5 50 5 Z")


def render(svg: str, width: int, height: int) -> Image.Image:
    png = resvg_py.svg_to_bytes(svg_string=svg, width=width, height=height, font_dirs=FONTS,
                                skip_system_fonts=True, text_rendering="optimize_legibility")
    return Image.open(io.BytesIO(bytes(png))).convert("RGBA")


def clean_screen(svg: str) -> str:
    """Mock-up screen → plain SVG: font shorthand → attributes, transparent outside the round display."""
    def font(m: re.Match) -> str:
        weight, size, fam = m.group(1), m.group(2), m.group(3)
        family, w = FAMILIES.get(fam, ("Roboto Condensed", weight))
        return f'font-family="{family}" font-weight="{w}" font-size="{size}"'
    svg = re.sub(r'style="font:\s*(\d+)\s+([\d.]+)px\s+(\w+)"', font, svg)
    svg = svg.replace('<rect width="260" height="260" fill="#2a2a2a"></rect>', "")
    svg = re.sub(r'<circle cx="130" cy="130" r="129.5"[^>]*></circle>', "", svg)
    if "xmlns=" not in svg[:200]:
        svg = svg.replace("<svg", '<svg xmlns="http://www.w3.org/2000/svg"', 1)
    return svg


def screens() -> dict[str, str]:
    return {p.stem: clean_screen(p.read_text()) for p in sorted(SRC.glob("*.svg"))}


def inner(svg: str) -> str:
    """Contents of a screen SVG, for nesting into a larger image."""
    return svg[svg.index(">") + 1: svg.rindex("</svg>")]


# ---------------------------------------------------------------- icon
# Option B "Dawn globe" from mockup/icon.html: the Earth's curve at sunrise from cruising
# height, the route arcing over it and the aircraft in the app's yellow.
def icon_svg(size: int = 1024, flat: bool = False) -> str:
    """flat: palette colours only and no glow (for the 64-colour MIP watch and store icons)."""
    plane = f'<g transform="translate(830 330) rotate(88) scale(3.9) translate(-50 -50)"><path d="{PLANE}" fill="{"#FFFF55" if flat else "#FFD60A"}"/></g>'
    route = ('<path d="M 150 640 Q 420 300 820 330" fill="none" stroke="#FFFFFF" stroke-width="28" '
             'stroke-linecap="round" stroke-dasharray="2 60" opacity=".95"/><circle cx="150" cy="640" r="34" fill="#FFFFFF"/>')
    if flat:
        return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 1024 1024">
  <rect width="1024" height="1024" fill="#000055"/>
  <circle cx="380" cy="1560" r="1080" fill="#0055AA"/>
  <circle cx="380" cy="1560" r="1080" fill="none" stroke="#55AAFF" stroke-width="30"/>
  <path d="M 1000 760 A 1080 1080 0 0 0 760 560" fill="none" stroke="#FFAA00" stroke-width="30"/>
  <path d="M 150 640 Q 420 300 820 330" fill="none" stroke="#FFFFFF" stroke-width="40" stroke-linecap="round" stroke-dasharray="2 80"/>
  <circle cx="150" cy="640" r="44" fill="#FFFFFF"/>
  {plane.replace("translate(830 330)", "translate(790 340)").replace("scale(3.9)", "scale(4.2)")}
</svg>"""
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 1024 1024">
  <defs>
    <linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#050B1F"/><stop offset=".55" stop-color="#11285A"/><stop offset="1" stop-color="#2A4F8F"/></linearGradient>
    <radialGradient id="sun"><stop offset="0" stop-color="#FFC56B" stop-opacity=".95"/><stop offset=".35" stop-color="#FF8A3D" stop-opacity=".45"/><stop offset="1" stop-color="#FF8A3D" stop-opacity="0"/></radialGradient>
    <radialGradient id="earth" cx=".7" cy=".1" r=".9"><stop offset="0" stop-color="#2F7BD0"/><stop offset=".35" stop-color="#14458F"/><stop offset="1" stop-color="#071A3D"/></radialGradient>
  </defs>
  <rect width="1024" height="1024" fill="url(#sky)"/>
  <circle cx="830" cy="640" r="420" fill="url(#sun)"/>
  <circle cx="380" cy="1560" r="1080" fill="url(#earth)"/>
  <circle cx="380" cy="1560" r="1080" fill="none" stroke="#7CC4FF" stroke-width="16" opacity=".9"/>
  <circle cx="380" cy="1560" r="1100" fill="none" stroke="#7CC4FF" stroke-width="22" opacity=".25"/>
  {route}
  {plane}
  <circle cx="260" cy="190" r="7" fill="#fff" opacity=".8"/><circle cx="520" cy="140" r="5" fill="#fff" opacity=".6"/><circle cx="110" cy="330" r="5" fill="#fff" opacity=".6"/>
</svg>"""


def mip_quantize(img: Image.Image) -> Image.Image:
    """Snap every channel to 00/55/AA/FF (the fr955's 64-colour palette)."""
    def q(v: int) -> int:
        return min((0, 85, 170, 255), key=lambda c: abs(c - v))
    rgb = img.convert("RGB")
    return rgb.point(q)


# ---------------------------------------------------------------- hero
def watch(cx: float, cy: float, scale: float, screen: str) -> str:
    r = 130 * scale
    ring = r + 26 * scale
    strap_w = 150 * scale
    return f"""
  <rect x="{cx - strap_w / 2}" y="{cy - ring - 260}" width="{strap_w}" height="{ring * 2 + 520}" rx="{40 * scale}" fill="#1B1F24"/>
  <circle cx="{cx}" cy="{cy}" r="{ring + 6}" fill="#0E1114"/>
  <circle cx="{cx}" cy="{cy}" r="{ring}" fill="#2E3238"/>
  <circle cx="{cx}" cy="{cy}" r="{r + 3}" fill="#000000"/>
  <g transform="translate({cx - r} {cy - r}) scale({scale})">{inner(screen)}</g>"""


def hero_svg(scr: dict[str, str]) -> str:
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="1440" height="720" viewBox="0 0 1440 720">
  <defs>
    <linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#06101F"/><stop offset="0.65" stop-color="#103A6B"/><stop offset="1" stop-color="#2D6FB0"/></linearGradient>
    <radialGradient id="glow" cx="0.5" cy="1" r="0.8">
      <stop offset="0" stop-color="#FFB347" stop-opacity="0.55"/><stop offset="1" stop-color="#FFB347" stop-opacity="0"/></radialGradient>
  </defs>
  <rect width="1440" height="720" fill="url(#sky)"/>
  <rect width="1440" height="720" fill="url(#glow)"/>
  <path d="M -100 760 Q 720 520 1540 760 Z" fill="#081525" opacity="0.85"/>
  <path d="M 80 640 Q 560 120 1360 150" fill="none" stroke="#FFFFFF" stroke-width="5" stroke-dasharray="3 22" stroke-linecap="round" opacity="0.7"/>
  <path d="M 700 160 L 790 140 L 815 215 L 755 255 L 690 222 Z" fill="none" stroke="#FFAA00" stroke-width="5" opacity="0.85"/>
  <g transform="translate(1290 152) rotate(84) scale(1.1) translate(-50 -50)"><path d="{PLANE}" fill="#FFFFFF"/></g>
  {watch(430, 380, 1.45, scr['01-main'])}
  {watch(1000, 430, 1.05, scr['06-cities'])}
</svg>"""


def main() -> None:
    scr = screens()
    shots = OUT / "screenshots"
    shots.mkdir(parents=True, exist_ok=True)
    for name, svg in scr.items():
        render(svg, 260, 260).save(shots / f"{name}.png")
        render(svg, 520, 520).save(shots / f"{name}@2x.png")
    icon = render(icon_svg(), 500, 500).convert("RGB")      # no transparency
    icon.save(OUT / "icon-500.png")
    mip_quantize(render(icon_svg(flat=True), 128, 128)).save(OUT / "icon-128-mip.png")
    # The same icon for the watch's app list and the iPhone app (iOS rounds the corners itself).
    mip_quantize(render(icon_svg(flat=True), 40, 40)).save(ROOT / "watch" / "resources" / "drawables" / "launcher_icon.png")
    ios_icon = ROOT / "ios" / "Companion" / "Assets.xcassets" / "AppIcon.appiconset"
    ios_icon.mkdir(parents=True, exist_ok=True)
    render(icon_svg(), 1024, 1024).convert("RGB").save(ios_icon / "AppIcon-1024.png")
    render(hero_svg(scr), 1440, 720).convert("RGB").save(OUT / "hero-1440x720.png")
    print(f"{len(scr)} screenshots, icon-500, icon-128-mip, hero-1440x720 -> {OUT}")


if __name__ == "__main__":
    main()
