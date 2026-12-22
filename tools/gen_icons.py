#!/usr/bin/env python3
"""Generate the OBT Stacks production launcher icons (Banded Ring).

Creates clean, mask-free analytical SVG geometry and rasterizes crisp 1024x1024
PNGs via `rsvg-convert`:
  - assets/icon/app_icon.svg               (reusable vector master)
  - assets/icon/app_icon.png               (full icon on #FFFFFF, 728x728 mark)
  - assets/icon/app_icon_foreground.png    (Android adaptive foreground, 612x612 inside 66/108 safe zone)
  - assets/icon/app_icon_monochrome.png    (Android 13+ monochrome silhouette, 614x614 inside 66/108 safe zone)
  - fastlane/metadata/android/en-US/images/icon.png (store listing icon, identical to app_icon.png)

After running this script, run `dart run flutter_launcher_icons` to regenerate
all Android mipmap and adaptive drawable densities.
"""

from __future__ import annotations

import math
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ICON_DIR = ROOT / "assets" / "icon"
FASTLANE_ICON = ROOT / "fastlane" / "metadata" / "android" / "en-US" / "images" / "icon.png"

CANVAS = 1024
CENTER = CANVAS / 2  # 512.0

# Warm Bitcoin-orange gradient sampled from the Open Bitcoin Tracker platform ring.
GRADIENT_STOPS = (
    ("0%", "#FEC468"),
    ("32%", "#FBAE43"),
    ("68%", "#F7931A"),
    ("100%", "#EE8612"),
)


def banded_ring_paths(R: float, r: float, gap: float) -> list[str]:
    """Return 4 exact SVG paths (top cap, left pillar, right pillar, bottom cap)."""
    h = (2.0 * R - 2.0 * gap) / 3.0
    y_cap_dy = h / 2.0 + gap
    y_mid_dy = h / 2.0
    if not (y_mid_dy < r < y_cap_dy < R):
        raise ValueError(
            f"Invalid band geometry: require h/2 ({y_mid_dy:.2f}) < r ({r}) < h/2+gap ({y_cap_dy:.2f}) < R ({R})"
        )

    cx = CENTER
    cy = CENTER

    # Top and bottom dome caps (outer circle chord at dy = h/2 + gap).
    x_cap = math.sqrt(R * R - y_cap_dy * y_cap_dy)
    y_top = cy - y_cap_dy
    y_bot = cy + y_cap_dy

    top_cap = (
        f"M {cx - x_cap:.3f},{y_top:.3f} "
        f"A {R:.3f},{R:.3f} 0 0,1 {cx + x_cap:.3f},{y_top:.3f} Z"
    )
    bottom_cap = (
        f"M {cx + x_cap:.3f},{y_bot:.3f} "
        f"A {R:.3f},{R:.3f} 0 0,1 {cx - x_cap:.3f},{y_bot:.3f} Z"
    )

    # Middle left and right pillars bounded by outer circle R and inner hole r at dy = ±h/2.
    x_mo = math.sqrt(R * R - y_mid_dy * y_mid_dy)
    x_mi = math.sqrt(r * r - y_mid_dy * y_mid_dy)
    y_m0 = cy - y_mid_dy
    y_m1 = cy + y_mid_dy

    left_pillar = (
        f"M {cx - x_mo:.3f},{y_m0:.3f} "
        f"A {R:.3f},{R:.3f} 0 0,0 {cx - x_mo:.3f},{y_m1:.3f} "
        f"L {cx - x_mi:.3f},{y_m1:.3f} "
        f"A {r:.3f},{r:.3f} 0 0,1 {cx - x_mi:.3f},{y_m0:.3f} Z"
    )
    right_pillar = (
        f"M {cx + x_mi:.3f},{y_m0:.3f} "
        f"A {r:.3f},{r:.3f} 0 0,1 {cx + x_mi:.3f},{y_m1:.3f} "
        f"L {cx + x_mo:.3f},{y_m1:.3f} "
        f"A {R:.3f},{R:.3f} 0 0,0 {cx + x_mo:.3f},{y_m0:.3f} Z"
    )

    return [top_cap, left_pillar, right_pillar, bottom_cap]


def build_svg(R: float, r: float, gap: float, *, background: str | None, monochrome: bool) -> str:
    paths = banded_ring_paths(R, r, gap)
    bg_elem = f'  <rect width="{CANVAS}" height="{CANVAS}" fill="{background}"/>\n' if background else ""

    if monochrome:
        defs = ""
        fill = "#000000"
    else:
        # Align gradient diagonally across the mark bounding box so full and foreground share identical tone.
        x1 = CENTER - R * 0.92
        y1 = CENTER - R * 0.98
        x2 = CENTER + R * 0.94
        y2 = CENTER + R * 0.98
        stops = "\n".join(f'      <stop offset="{off}" stop-color="{col}"/>' for off, col in GRADIENT_STOPS)
        defs = (
            "  <defs>\n"
            f'    <linearGradient id="obtOrange" gradientUnits="userSpaceOnUse" '
            f'x1="{x1:.1f}" y1="{y1:.1f}" x2="{x2:.1f}" y2="{y2:.1f}">\n'
            f"{stops}\n"
            "    </linearGradient>\n"
            "  </defs>\n"
        )
        fill = "url(#obtOrange)"

    path_elems = "\n".join(f'    <path d="{d}"/>' for d in paths)
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {CANVAS} {CANVAS}" '
        f'width="{CANVAS}" height="{CANVAS}">\n'
        f"{defs}"
        f"{bg_elem}"
        f'  <g fill="{fill}">\n'
        f"{path_elems}\n"
        "  </g>\n"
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

    # 1. Master SVG + Full icon on solid white (728x728 mark: 3x200px bands + 2x64px cuts)
    full_svg = build_svg(R=364, r=156, gap=64, background="#FFFFFF", monochrome=False)
    svg_master_path = ICON_DIR / "app_icon.svg"
    svg_master_path.write_text(full_svg)

    app_icon_png = ICON_DIR / "app_icon.png"
    rasterize(full_svg, app_icon_png)

    # 2. Android adaptive foreground (612x612 mark: 3x168px bands + 2x54px cuts, inside 66/108 = 626px safe zone)
    fg_svg = build_svg(R=306, r=130, gap=54, background=None, monochrome=False)
    fg_png = ICON_DIR / "app_icon_foreground.png"
    rasterize(fg_svg, fg_png)

    # 3. Android 13+ monochrome silhouette (614x614 mark: 3x166px bands + 2x58px cuts, slightly wider hole/gaps)
    mono_svg = build_svg(R=307, r=138, gap=58, background=None, monochrome=True)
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
