#!/usr/bin/env python3
"""Render the Skysuit DMG installer background — the picture behind the
"drag Skysuit into Applications" window.

    python3 skysuit/apps/skysuit-mac/Scripts/make-dmg-background.py [--out-dir assets/brand]

Writes dmg-background.png (600x400 pt) and dmg-background@2x.png (1200x800) —
the window is 600x400 points; the two app icons sit at x 150 / x 450, y 205
(right where package-dmg.sh pins them). The Skysuit lockup is rasterised from
assets/brand/skysuit-lockup-white.svg with rsvg-convert; the text uses the
system SF font.
"""
import argparse
import os
import subprocess
import tempfile

from PIL import Image, ImageDraw, ImageFont

W, H = 600, 400          # window size in points (package-dmg.sh sets the bounds)
SCALE = 2                # draw at 2x, downscale for the 1x copy

BG_TOP = (16, 26, 48)    # #101a30 — the app icon's ground
BG_BOTTOM = (7, 11, 20)  # #070b14
BLUE = (90, 155, 255)    # #5a9bff — the brand blue on dark
INK = (238, 243, 255)    # #eef3ff — white/ink

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", ".."))


def smooth_gradient(w, h, top, bottom):
    img = Image.new("RGB", (1, h))
    px = img.load()
    for y in range(h):
        t = y / max(1, h - 1)
        px[0, y] = tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    return img.resize((w, h))


def font(size, bold=False):
    path = "/System/Library/Fonts/SFNS.ttf"
    f = ImageFont.truetype(path, size)
    if bold:
        try:
            f.set_variation_by_name("Semibold")  # SFNS supports named instances
        except Exception:
            try:
                f.set_variation_by_axes([600])
            except Exception:
                pass
    return f


def render(scale):
    w, h = W * scale, H * scale
    img = smooth_gradient(w, h, BG_TOP, BG_BOTTOM).convert("RGBA")
    d = ImageDraw.Draw(img)

    # the Skysuit lockup — icon + wordmark, white on dark
    lockup_svg = os.path.join(ROOT, "assets", "brand", "skysuit-lockup-white.svg")
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, "lockup.png")
        target_w = 236 * scale
        subprocess.run(
            ["rsvg-convert", "-w", str(target_w), "-o", out, lockup_svg], check=True
        )
        lockup = Image.open(out).convert("RGBA")
    lx = (w - lockup.width) // 2
    ly = 44 * scale
    img.alpha_composite(lockup, (lx, ly))

    # the drag arrow — from the Skysuit.app icon toward the Applications link
    y = 205 * scale
    x0, x1 = 228 * scale, 366 * scale
    width = max(2, round(5 * scale))
    head = 15 * scale
    d.line([(x0, y), (x1 - head + 2 * scale, y)], fill=BLUE + (220,), width=width)
    d.line([(x1 - head, y - head * 0.72), (x1, y), (x1 - head, y + head * 0.72)],
           fill=BLUE + (220,), width=width, joint="curve")
    for p in [(x0, y), (x1 - head, y - head * 0.72), (x1, y), (x1 - head, y + head * 0.72)]:
        r = width / 2
        d.ellipse([p[0] - r, p[1] - r, p[0] + r, p[1] + r], fill=BLUE + (220,))

    # the instruction line, under the icons' labels
    line = "Drag Skysuit into Applications"
    f = font(17 * scale, bold=True)
    tw = d.textlength(line, font=f)
    d.text(((w - tw) / 2, 306 * scale), line, font=f, fill=INK)

    # the two Gatekeeper routes of docs/INSTALL.md §3, screen-named — "right-click → Open"
    # alone is wrong on macOS 15+, where the dialog carries Open Anyway or System Settings does
    sub = "first launch: click Open Anyway on the dialog — or in System Settings → Privacy & Security"
    f2 = font(12 * scale)
    tw2 = d.textlength(sub, font=f2)
    d.text(((w - tw2) / 2, 335 * scale), sub, font=f2, fill=(154, 172, 205, 255))

    sub2 = "ad-hoc signed · step by step: skysuit.artzi.ai/docs/install"
    f3 = font(11 * scale)
    tw3 = d.textlength(sub2, font=f3)
    d.text(((w - tw3) / 2, 356 * scale), sub2, font=f3, fill=(120, 138, 170, 255))

    return img.convert("RGB")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out-dir", default=os.path.join(ROOT, "assets", "brand"))
    args = ap.parse_args()
    os.makedirs(args.out_dir, exist_ok=True)
    hi = render(SCALE)
    hi.save(os.path.join(args.out_dir, "dmg-background@2x.png"))
    lo = hi.resize((W, H), Image.LANCZOS)
    lo.save(os.path.join(args.out_dir, "dmg-background.png"))
    print("wrote", os.path.join(args.out_dir, "dmg-background.png"), "and dmg-background@2x.png")


if __name__ == "__main__":
    main()
