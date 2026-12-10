"""Builds docs/readme/demo.webp (animated) and screenshots from build/readme_frames.

Run after:  flutter test tool/readme/capture_frames_test.dart
Usage:      python tool/readme/build_demo.py
Requires:   Pillow
"""
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
FRAMES = ROOT / "build" / "readme_frames"
OUT = ROOT / "docs" / "readme"
WIDTH = 880           # GitHub renders READMEs ~880px wide
HOLD_MS = 1700        # time on each screen
FADE_STEPS = 4        # crossfade frames between screens
FADE_MS = 60

# Frames that differ only slightly get a shorter hold.
SHORT = {"appearance_dark_violet", "general_dark_end"}


def load(path: Path) -> Image.Image:
    img = Image.open(path).convert("RGB")
    h = round(img.height * WIDTH / img.width)
    return img.resize((WIDTH, h), Image.LANCZOS)


def main() -> None:
    paths = sorted(FRAMES.glob("*.png"))
    if not paths:
        raise SystemExit("No frames: run the capture test first.")
    shots = [(p.stem.split("_", 1)[1], load(p)) for p in paths]

    frames, durations = [], []
    for i, (name, img) in enumerate(shots):
        frames.append(img)
        durations.append(900 if name in SHORT else HOLD_MS)
        nxt = shots[(i + 1) % len(shots)][1]
        for s in range(1, FADE_STEPS + 1):
            frames.append(Image.blend(img, nxt, s / (FADE_STEPS + 1)))
            durations.append(FADE_MS)

    # Animated WebP: full colour (a GIF's 256-colour palette bands the glass
    # gradients and drops rare colours like the logo) and much smaller.
    OUT.mkdir(parents=True, exist_ok=True)
    demo = OUT / "demo.webp"
    frames[0].save(
        demo,
        save_all=True,
        append_images=frames[1:],
        duration=durations,
        loop=0,
        quality=82,
        method=6,
    )
    print(f"{demo.relative_to(ROOT)}: {len(frames)} frames, {demo.stat().st_size / 1e6:.1f} MB")

    # Full-resolution stills for the screenshots section.
    for name, out in [("general_dark", "screenshot-dark.png"),
                      ("appearance_light_violet", "screenshot-light.png")]:
        src = next(p for p in paths if p.stem.endswith(name))
        Image.open(src).convert("RGB").save(OUT / out, optimize=True)
        print(f"docs/readme/{out}: {(OUT / out).stat().st_size / 1e3:.0f} KB")


if __name__ == "__main__":
    main()
