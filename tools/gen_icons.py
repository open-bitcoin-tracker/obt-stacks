#!/usr/bin/env python3
"""Generate the OBT Stacks production launcher icons (Stacked Rings).

Creates clean SVG vector geometry and rasterizes crisp 1024x1024 PNGs via
`rsvg-convert`:
  - assets/icon/app_icon.svg               (reusable vector master)
  - assets/icon/app_icon.png               (full icon on #FFFFFF, ~676x653 mark)
  - assets/icon/app_icon_foreground.png    (Android adaptive foreground, inside 66/108 safe zone)
  - assets/icon/app_icon_monochrome.png    (Android 13+ monochrome silhouette, wider cutout gaps)
  - fastlane/metadata/android/en-US/images/icon.png (store listing icon, identical to app_icon.png)

After running this script, run `dart run flutter_launcher_icons` to regenerate
all Android mipmap and adaptive drawable densities.
"""

from __future__ import annotations

import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ICON_DIR = ROOT / "assets" / "icon"
FASTLANE_ICON = ROOT / "fastlane" / "metadata" / "android" / "en-US" / "images" / "icon.png"

CANVAS = 1024
CENTER = CANVAS / 2  # 512.0


def linear_gradient(gid: str, stops: tuple[tuple[str, str], ...], x1: float, y1: float, x2: float, y2: float) -> str:
    stop_lines = "\n".join(f'      <stop offset="{off}" stop-color="{col}"/>' for off, col in stops)
    return (
        f'    <linearGradient id="{gid}" gradientUnits="userSpaceOnUse" '
        f'x1="{x1:.1f}" y1="{y1:.1f}" x2="{x2:.1f}" y2="{y2:.1f}">\n'
        f"{stop_lines}\n"
        "    </linearGradient>"
    )


def build_svg(
    *,
    rx: float,
    ry: float,
    hrx: float,
    hry: float,
    extrude: float,
    step: float,
    gap_stroke: float,
    scale: float,
    background: str | None,
    monochrome: bool,
) -> str:
    cx = CENTER
    cy_mid = CENTER - extrude / 2.0
    cys = (cy_mid + step, cy_mid, cy_mid - step)  # bottom -> mid -> top

    def slab_path(cy: float) -> str:
        return (
            f"M {cx - rx:.2f},{cy:.2f} "
            f"A {rx:.2f},{ry:.2f} 0 1,1 {cx + rx:.2f},{cy:.2f} "
            f"L {cx + rx:.2f},{cy + extrude:.2f} "
            f"A {rx:.2f},{ry:.2f} 0 1,1 {cx - rx:.2f},{cy + extrude:.2f} Z"
        )

    def ring_top_path(cy: float) -> str:
        return (
            f"M {cx - rx:.2f},{cy:.2f} "
            f"A {rx:.2f},{ry:.2f} 0 1,0 {cx + rx:.2f},{cy:.2f} "
            f"A {rx:.2f},{ry:.2f} 0 1,0 {cx - rx:.2f},{cy:.2f} Z "
            f"M {cx - hrx:.2f},{cy:.2f} "
            f"A {hrx:.2f},{hry:.2f} 0 1,1 {cx + hrx:.2f},{cy:.2f} "
            f"A {hrx:.2f},{hry:.2f} 0 1,1 {cx - hrx:.2f},{cy:.2f} Z"
        )

    def front_wall_path(cy: float) -> str:
        return (
            f"M {cx - rx:.2f},{cy:.2f} "
            f"L {cx - rx:.2f},{cy + extrude:.2f} "
            f"A {rx:.2f},{ry:.2f} 0 0,0 {cx + rx:.2f},{cy + extrude:.2f} "
            f"L {cx + rx:.2f},{cy:.2f} "
            f"A {rx:.2f},{ry:.2f} 0 0,1 {cx - rx:.2f},{cy:.2f} Z"
        )

    masks = (
        '    <mask id="cutMid" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024">\n'
        '      <rect width="1024" height="1024" fill="#FFFFFF"/>\n'
        f'      <path d="{slab_path(cys[2])}" fill="#000000" stroke="#000000" '
        f'stroke-width="{gap_stroke:.2f}" stroke-linejoin="round"/>\n'
        "    </mask>\n"
        '    <mask id="cutBot" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024">\n'
        '      <rect width="1024" height="1024" fill="#FFFFFF"/>\n'
        f'      <path d="{slab_path(cys[1])}" fill="#000000" stroke="#000000" '
        f'stroke-width="{gap_stroke:.2f}" stroke-linejoin="round"/>\n'
        f'      <path d="{slab_path(cys[2])}" fill="#000000" stroke="#000000" '
        f'stroke-width="{gap_stroke:.2f}" stroke-linejoin="round"/>\n'
        "    </mask>"
    )

    bg_elem = f'  <rect width="{CANVAS}" height="{CANVAS}" fill="{background}"/>\n' if background else ""
    group_open = (
        f'  <g transform="translate({CENTER:.0f} {CENTER:.0f}) scale({scale:.4f}) translate(-{CENTER:.0f} -{CENTER:.0f})">'
        if scale != 1.0
        else "  <g>"
    )

    if monochrome:
        top_slab_with_hole = (
            f"{slab_path(cys[2])} "
            f"M {cx - hrx:.2f},{cys[2]:.2f} "
            f"A {hrx:.2f},{hry:.2f} 0 1,0 {cx + hrx:.2f},{cys[2]:.2f} "
            f"A {hrx:.2f},{hry:.2f} 0 1,0 {cx - hrx:.2f},{cys[2]:.2f} Z"
        )
        defs = f"  <defs>\n{masks}\n  </defs>\n"
        body = (
            f"{group_open}\n"
            f'    <path d="{slab_path(cys[0])}" fill="#000000" mask="url(#cutBot)"/>\n'
            f'    <path d="{slab_path(cys[1])}" fill="#000000" mask="url(#cutMid)"/>\n'
            f'    <path d="{top_slab_with_hole}" fill="#000000" fill-rule="evenodd"/>\n'
            "  </g>\n"
        )
    else:
        grads = "\n".join(
            [
                linear_gradient(
                    "gTopFace",
                    (("0%", "#FEC972"), ("32%", "#FCB34C"), ("68%", "#F8961E"), ("100%", "#EF8612")),
                    240, 250, 780, 500,
                ),
                linear_gradient(
                    "gTopSide",
                    (("0%", "#F79B2A"), ("35%", "#F18A15"), ("70%", "#E77C0E"), ("100%", "#DC7009")),
                    248, 360, 776, 520,
                ),
                linear_gradient(
                    "gMid",
                    (("0%", "#F9A132"), ("35%", "#F48D18"), ("70%", "#EC8110"), ("100%", "#E0740B")),
                    248, 450, 776, 660,
                ),
                linear_gradient(
                    "gBot",
                    (("0%", "#F38F1D"), ("35%", "#EB8011"), ("70%", "#E0740B"), ("100%", "#D16807")),
                    248, 570, 776, 780,
                ),
            ]
        )
        hole_clip = (
            '    <clipPath id="holeClip">\n'
            f'      <ellipse cx="{cx:.2f}" cy="{cys[2]:.2f}" rx="{hrx:.2f}" ry="{hry:.2f}"/>\n'
            "    </clipPath>"
        )
        defs = f"  <defs>\n{grads}\n{masks}\n{hole_clip}\n  </defs>\n"
        body = (
            f"{group_open}\n"
            f'    <path d="{slab_path(cys[0])}" fill="url(#gBot)" mask="url(#cutBot)"/>\n'
            f'    <path d="{slab_path(cys[1])}" fill="url(#gMid)" mask="url(#cutMid)"/>\n'
            f'    <path d="{front_wall_path(cys[2])}" fill="url(#gTopSide)"/>\n'
            f'    <ellipse cx="{cx:.2f}" cy="{cys[2] + 20:.2f}" rx="{hrx:.2f}" ry="{hry:.2f}" '
            f'fill="url(#gTopSide)" clip-path="url(#holeClip)"/>\n'
            f'    <path d="{ring_top_path(cys[2])}" fill="url(#gTopFace)" fill-rule="evenodd"/>\n'
            "  </g>\n"
        )

    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {CANVAS} {CANVAS}" '
        f'width="{CANVAS}" height="{CANVAS}">\n'
        f"{defs}"
        f"{bg_elem}"
        f"{body}"
        "</svg>\n"
    )


def rasterize(svg_text: str, out_png: Path) -> None:
    with tempfile.NamedTemporaryFile("w", suffix=".svg", delete=False) as tmp:
        tmp.write(svg_text)
        tmp_path = Path(tmp.name)
    try:
        subprocess.run(
            ["rsvg-convert", "-w", str(CANVAS), "-h", str(CANVAS), str(tmp_path), "-o", str(out_png)],
            check=True,
        )
    finally:
        tmp_path.unlink(missing_ok=True)


def main() -> None:
    ICON_DIR.mkdir(parents=True, exist_ok=True)

    # 1. Master SVG + Full icon on solid white (~676x653 mark optically matching the platform ring)
    full_svg = build_svg(
        rx=264, ry=110, hrx=114, hry=47, extrude=34, step=128, gap_stroke=46,
        scale=1.28, background="#FFFFFF", monochrome=False,
    )
    svg_master_path = ICON_DIR / "app_icon.svg"
    svg_master_path.write_text(full_svg)

    app_icon_png = ICON_DIR / "app_icon.png"
    rasterize(full_svg, app_icon_png)

    # 2. Android adaptive foreground (528x510 mark strictly inside Android's 66/108 = 626px safe zone)
    fg_svg = build_svg(
        rx=264, ry=110, hrx=114, hry=47, extrude=34, step=128, gap_stroke=46,
        scale=1.0, background=None, monochrome=False,
    )
    fg_png = ICON_DIR / "app_icon_foreground.png"
    rasterize(fg_svg, fg_png)

    # 3. Android 13+ monochrome silhouette (slightly wider hole + 54px knockout cuts for small-size clarity)
    mono_svg = build_svg(
        rx=264, ry=110, hrx=122, hry=51, extrude=32, step=134, gap_stroke=54,
        scale=1.0, background=None, monochrome=True,
    )
    mono_png = ICON_DIR / "app_icon_monochrome.png"
    rasterize(mono_svg, mono_png)

    # 4. Keep Fastlane / F-Droid store icon in sync with app_icon.png
    if FASTLANE_ICON.parent.exists():
        shutil.copyfile(app_icon_png, FASTLANE_ICON)

    print(
        f"wrote {svg_master_path}\n"
        f"wrote {app_icon_png}\n"
        f"wrote {fg_png}\n"
        f"wrote {mono_png}\n"
        f"wrote {FASTLANE_ICON}"
    )


if __name__ == "__main__":
    main()
