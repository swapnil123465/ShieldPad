#!/usr/bin/env python3
"""Generates clean PNG icons for AppIcon (1024x1024) and Safari Web Extension (48/96/128) using pure stdlib."""
from __future__ import annotations

import pathlib
import struct
import zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent


def write_png(path: pathlib.Path, width: int, height: int, rgba_rows: list[bytes]) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    raw = b"".join(b"\x00" + row for row in rgba_rows)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def render_shield_icon(size: int, opaque_bg: bool) -> list[bytes]:
    rows: list[bytes] = []
    for y in range(size):
        ny = (y + 0.5) / size
        row = bytearray(size * 4)
        for x in range(size):
            nx = (x + 0.5) / size

            # Shield boundary in normalized coordinates [0, 1]
            dx = abs(nx - 0.5)
            in_shield = False
            if 0.10 <= ny <= 0.88:
                if ny < 0.24:
                    # Top sloped crown from (0.5, 0.10) to (0.84, 0.24)
                    max_dx = ((ny - 0.10) / 0.14) * 0.34
                    in_shield = dx <= max_dx
                elif ny <= 0.52:
                    in_shield = dx <= 0.34
                else:
                    # Smooth curved bottom taper from y=0.52 to y=0.88
                    t = (ny - 0.52) / 0.36
                    max_dx = 0.34 * (1.0 - t * t)
                    in_shield = dx <= max_dx

            # Crisp checkmark inside shield: two line segments
            # Segment 1: (0.34, 0.52) -> (0.46, 0.64)
            # Segment 2: (0.46, 0.64) -> (0.68, 0.38)
            def dist_seg(px: float, py: float, x1: float, y1: float, x2: float, y2: float) -> float:
                vx, vy = x2 - x1, y2 - y1
                wx, wy = px - x1, py - y1
                denom = vx * vx + vy * vy
                u = max(0.0, min(1.0, (wx * vx + wy * vy) / denom))
                cx, cy = x1 + u * vx, y1 + u * vy
                return ((px - cx) ** 2 + (py - cy) ** 2) ** 0.5

            in_check = (
                dist_seg(nx, ny, 0.34, 0.52, 0.46, 0.64) <= 0.045
                or dist_seg(nx, ny, 0.46, 0.64, 0.67, 0.39) <= 0.045
            )

            idx = x * 4
            if in_check and in_shield:
                row[idx : idx + 4] = bytes((255, 255, 255, 255))
            elif in_shield:
                # Blue gradient (#257DF5 -> #1D4ED8)
                t = (nx + ny) * 0.5
                r = int(37 + (29 - 37) * t)
                g = int(125 + (78 - 125) * t)
                b = int(245 + (216 - 245) * t)
                row[idx : idx + 4] = bytes((r, g, b, 255))
            elif opaque_bg:
                # Deep slate background for iOS AppIcon (Apple requires opaque 1024x1024 AppIcon)
                row[idx : idx + 4] = bytes((15, 23, 42, 255))
            else:
                row[idx : idx + 4] = bytes((0, 0, 0, 0))
        rows.append(bytes(row))
    return rows


def main() -> None:
    ext_res = ROOT / "ShieldPadWebExtension" / "Resources"
    for sz in (48, 96, 128):
        write_png(ext_res / f"icon-{sz}.png", sz, sz, render_shield_icon(sz, opaque_bg=False))
        print(f"Generated {ext_res / f'icon-{sz}.png'}")

    app_icon = ROOT / "ShieldPadApp" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"
    write_png(app_icon, 1024, 1024, render_shield_icon(1024, opaque_bg=True))
    print(f"Generated {app_icon}")


if __name__ == "__main__":
    main()
