#!/usr/bin/env python3
"""Generate a clean, crisp 1024x1024 minimalist open-book AppIcon PNG using pure Python (stdlib only)."""
import os
import struct
import zlib

WIDTH = 1024
HEIGHT = 1024

def write_png(path: str, width: int, height: int, rgb_bytes: bytes) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack("!I", len(data)) + tag + data + struct.pack("!I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = bytearray()
    stride = width * 3
    for y in range(height):
        raw.append(0)
        raw.extend(rgb_bytes[y * stride : (y + 1) * stride])

    ihdr = struct.pack("!IIBBBBB", width, height, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(png)

def main() -> None:
    out_path = os.path.join("ios", "Reader", "Resources", "Assets.xcassets", "AppIcon.appiconset", "AppIcon.png")
    buf = bytearray(WIDTH * HEIGHT * 3)

    # Warm parchment / terracotta book theme
    for y in range(HEIGHT):
        t = y / (HEIGHT - 1)
        # Background warm amber-terracotta gradient
        bg_r = int(204 * (1 - t) + 150 * t)
        bg_g = int(112 * (1 - t) + 66 * t)
        bg_b = int(68 * (1 - t) + 46 * t)

        row_off = y * WIDTH * 3
        for x in range(WIDTH):
            r, g, b = bg_r, bg_g, bg_b

            # Minimalist open book silhouette in center
            in_left_page = (200 <= x <= 496) and (270 <= y <= 754)
            in_right_page = (528 <= x <= 824) and (270 <= y <= 754)
            in_spine = (496 < x < 528) and (286 <= y <= 754)

            if in_left_page or in_right_page:
                # Cream paper color
                r, g, b = 250, 245, 236
                # Subtle page text lines
                if (350 <= y <= 670) and ((y - 350) % 52 < 14):
                    if (248 <= x <= 448) or (576 <= x <= 776):
                        r, g, b = 212, 198, 182
                # Bookmark ribbon on right page
                if (680 <= x <= 736) and (270 <= y <= 470):
                    if y <= 425 or abs(x - 708) > (y - 425) * 0.62:
                        r, g, b = 194, 72, 54
            elif in_spine:
                r, g, b = 222, 212, 198

            idx = row_off + x * 3
            buf[idx] = r
            buf[idx + 1] = g
            buf[idx + 2] = b

    write_png(out_path, WIDTH, HEIGHT, bytes(buf))
    print(f"Generated {out_path}")

if __name__ == "__main__":
    main()
