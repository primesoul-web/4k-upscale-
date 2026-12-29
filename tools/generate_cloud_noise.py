#!/usr/bin/env python3
"""Generate a seamless tileable 128x128 RGBA procedural cloud noise texture.

Channels (linear, wrap-periodic across [0, 1]^2):
  R: Billowy multi-octave periodic value FBM (base cumulus shape)
  G: Inverted periodic Worley / cellular puffs (rounded billow modulation)
  B: Higher-frequency periodic detail erosion noise
  A: Low-frequency wispy secondary layer variation (fast parallax clouds)

Uses pure Python stdlib + Pillow (no numpy required).
"""

import math
import os
import random
from PIL import Image

SIZE = 128
SEED = 42107


def _fade(t: float) -> float:
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)


def _make_grid(period: int, rng: random.Random):
    return [[rng.random() for _ in range(period)] for _ in range(period)]


def _periodic_value_noise(x: int, y: int, size: int, period: int, grid) -> float:
    u = (x / size) * period
    v = (y / size) * period
    x0 = int(math.floor(u)) % period
    y0 = int(math.floor(v)) % period
    x1 = (x0 + 1) % period
    y1 = (y0 + 1) % period
    fx = _fade(u - math.floor(u))
    fy = _fade(v - math.floor(v))

    a = grid[y0][x0]
    b = grid[y0][x1]
    c = grid[y1][x0]
    d = grid[y1][x1]
    return (a * (1.0 - fx) + b * fx) * (1.0 - fy) + (c * (1.0 - fx) + d * fx) * fy


def _build_fbm(octaves, rng: random.Random):
    grids = [(p, w, _make_grid(p, rng)) for (p, w) in octaves]
    wsum = sum(w for (_, w, _) in grids)
    out = [0.0] * (SIZE * SIZE)
    for y in range(SIZE):
        row_off = y * SIZE
        for x in range(SIZE):
            val = 0.0
            for p, w, g in grids:
                n = _periodic_value_noise(x, y, SIZE, p, g)
                # Blend soft value noise with slight billow rounding
                billow = 1.0 - abs(n * 2.0 - 1.0)
                val += (0.65 * n + 0.35 * billow) * w
            out[row_off + x] = val / wsum
    return _normalize(out)


def _build_worley_inverted(cells: int, rng: random.Random):
    pts = [[(rng.random(), rng.random()) for _ in range(cells)] for _ in range(cells)]
    out = [0.0] * (SIZE * SIZE)
    for y in range(SIZE):
        fv = (y / SIZE) * cells
        cy = int(math.floor(fv))
        row_off = y * SIZE
        for x in range(SIZE):
            fu = (x / SIZE) * cells
            cx = int(math.floor(fu))
            min_d2 = 9.0
            for dy in (-1, 0, 1):
                ny = (cy + dy) % cells
                for dx in (-1, 0, 1):
                    nx = (cx + dx) % cells
                    px, py = pts[ny][nx]
                    ox = (cx + dx) + px - fu
                    oy = (cy + dy) + py - fv
                    d2 = ox * ox + oy * oy
                    if d2 < min_d2:
                        min_d2 = d2
            # Invert distance so cell centers become bright rounded puffs.
            out[row_off + x] = max(0.0, 1.0 - math.sqrt(min_d2))
    return _normalize(out)


def _normalize(buf):
    lo = min(buf)
    hi = max(buf)
    span = max(hi - lo, 1e-6)
    return [int(max(0, min(255, round((v - lo) / span * 255.0)))) for v in buf]


def main() -> None:
    out_path = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "assets",
        "textures",
        "cloud_noise_rgba.png",
    )
    os.makedirs(os.path.dirname(out_path), exist_ok=True)

    rng = random.Random(SEED)
    r_fbm = _build_fbm([(3, 0.50), (6, 0.28), (12, 0.14), (24, 0.08)], rng)
    w_lo = _build_worley_inverted(6, rng)
    w_hi = _build_worley_inverted(12, rng)
    g_worley = _normalize([0.68 * a + 0.32 * b for a, b in zip(w_lo, w_hi)])
    b_detail = _build_fbm([(8, 0.48), (16, 0.32), (32, 0.20)], rng)
    a_wispy = _build_fbm([(2, 0.45), (5, 0.35), (10, 0.20)], rng)

    img = Image.new("RGBA", (SIZE, SIZE))
    pixels = [(r_fbm[i], g_worley[i], b_detail[i], a_wispy[i]) for i in range(SIZE * SIZE)]
    img.putdata(pixels)
    img.save(out_path, format="PNG")
    print(f"CLOUD_NOISE_SAVED path={out_path} size={SIZE}x{SIZE} bytes={os.path.getsize(out_path)}")


if __name__ == "__main__":
    main()
