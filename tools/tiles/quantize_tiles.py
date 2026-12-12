import argparse
import os
import sys

from PIL import Image


def quantize(src, dst, colors):
    with Image.open(src) as im:
        im = im.convert("RGB").quantize(colors=colors, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        im.save(dst, format="PNG", optimize=True)


def main():
    parser = argparse.ArgumentParser(description="Reduce z/x/y.png tiles to an 8-bit palette (needs Pillow).")
    parser.add_argument("source")
    parser.add_argument("destination")
    parser.add_argument("--colors", type=int, default=256)
    args = parser.parse_args()
    before = after = count = 0
    for root, _, files in os.walk(args.source):
        for name in files:
            if not name.endswith(".png"):
                continue
            src = os.path.join(root, name)
            dst = os.path.join(args.destination, os.path.relpath(src, args.source))
            quantize(src, dst, args.colors)
            before += os.path.getsize(src)
            after += os.path.getsize(dst)
            count += 1
    print(f"{count} tiles, {before / 1048576:.1f} MB -> {after / 1048576:.1f} MB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
