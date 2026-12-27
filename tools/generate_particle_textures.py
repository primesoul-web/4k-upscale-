#!/usr/bin/env python3
"""Procedural soft alpha-blended particle textures for Step 9 Rain & Spray.
Outputs straight-alpha RGBA PNGs into assets/textures/ using pure numpy + stdlib.
"""
import os
import struct
import zlib
import numpy as np

OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "textures")


def write_png_rgba(path: str, rgba: np.ndarray) -> None:
    h, w, c = rgba.shape
    assert c == 4 and rgba.dtype == np.uint8
    raw = b"".join(b"\x00" + rgba[y].tobytes() for y in range(h))

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def value_noise_2d(h: int, w: int, gy: int, gx: int, rng: np.random.Generator) -> np.ndarray:
    grid = rng.random((gy + 1, gx + 1), dtype=np.float32)
    yy = np.linspace(0, gy, h, endpoint=False, dtype=np.float32)
    xx = np.linspace(0, gx, w, endpoint=False, dtype=np.float32)
    yi = np.floor(yy).astype(np.int32)
    xi = np.floor(xx).astype(np.int32)
    fy = yy - yi
    fx = xx - xi
    uy = fy * fy * (3.0 - 2.0 * fy)
    ux = fx * fx * (3.0 - 2.0 * fx)

    g00 = grid[yi[:, None], xi[None, :]]
    g10 = grid[yi[:, None], xi[None, :] + 1]
    g01 = grid[yi[:, None] + 1, xi[None, :]]
    g11 = grid[yi[:, None] + 1, xi[None, :] + 1]
    top = g00 * (1.0 - ux[None, :]) + g10 * ux[None, :]
    bot = g01 * (1.0 - ux[None, :]) + g11 * ux[None, :]
    return top * (1.0 - uy[:, None]) + bot * uy[:, None]


def fbm_2d(h: int, w: int, seed: int, octaves: int = 5, base_freq: int = 3) -> np.ndarray:
    rng = np.random.default_rng(seed)
    acc = np.zeros((h, w), dtype=np.float32)
    amp = 0.52
    norm = 0.0
    for i in range(octaves):
        f = base_freq * (2 ** i)
        acc += value_noise_2d(h, w, f, f, rng) * amp
        norm += amp
        amp *= 0.52
    return acc / norm


def make_spray_mist_soft() -> np.ndarray:
    size = 256
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    nx = (xx / (size - 1)) * 2.0 - 1.0
    ny = (yy / (size - 1)) * 2.0 - 1.0
    r = np.sqrt(nx * nx + ny * ny)

    # Multi-octave wispy cloud puffs fading cleanly to 0 alpha strictly before border.
    n1 = fbm_2d(size, size, seed=901, octaves=5, base_freq=3)
    n2 = fbm_2d(size, size, seed=902, octaves=4, base_freq=6)
    radial = np.clip(1.0 - np.clip((r - 0.12) / 0.80, 0.0, 1.0), 0.0, 1.0)
    radial = radial * radial * (3.0 - 2.0 * radial)

    # Carve soft wispy holes near the perimeter while keeping a dense soft center.
    edge_soft = np.clip((n1 * 0.68 + n2 * 0.32 - 0.24) / 0.58, 0.0, 1.0)
    alpha = radial * (0.45 + 0.55 * edge_soft)
    alpha = np.clip(alpha * 1.15, 0.0, 1.0)
    border_fade = np.clip(1.0 - np.clip((r - 0.78) / 0.18, 0.0, 1.0), 0.0, 1.0)
    alpha *= border_fade * border_fade

    # Slight vertical tonal shading inside puff so lit particles feel volumetric.
    luma = 0.84 + 0.14 * (1.0 - (ny * 0.5 + 0.5)) * 0.7 + 0.08 * n2
    rgb = np.clip(luma, 0.76, 1.0)
    rgba = np.zeros((size, size, 4), dtype=np.uint8)
    rgba[..., 0] = (rgb * 250).astype(np.uint8)
    rgba[..., 1] = (rgb * 252).astype(np.uint8)
    rgba[..., 2] = (rgb * 255).astype(np.uint8)
    rgba[..., 3] = (alpha * 255).astype(np.uint8)
    return rgba


def make_rain_streak() -> np.ndarray:
    h, w = 256, 64
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    nx = (xx / (w - 1)) * 2.0 - 1.0  # -1..1
    ny = yy / (h - 1)                 # 0 (top tail) -> 1 (bottom head)

    # Slender vertical tapered streak visible across mid-distances without turning noisy.
    width_t = 0.16 + 0.24 * np.power(np.clip(ny, 0.0, 1.0), 0.85)
    horiz = np.exp(-(nx * nx) / (width_t * width_t * 0.62))
    vert_tail = np.clip(ny / 0.72, 0.0, 1.0) ** 1.25
    vert_head = np.clip((1.0 - ny) / 0.14, 0.0, 1.0) ** 0.70
    vert = vert_tail * vert_head

    # Ensure strictly 0 alpha along all 4 image borders.
    bx = np.clip((1.0 - np.abs(nx)) / 0.22, 0.0, 1.0)
    by = np.clip(ny / 0.05, 0.0, 1.0) * np.clip((1.0 - ny) / 0.04, 0.0, 1.0)
    alpha = np.clip(horiz * vert * bx * by * 1.25, 0.0, 1.0)

    rgba = np.zeros((h, w, 4), dtype=np.uint8)
    core = np.clip(0.84 + 0.16 * horiz * vert_tail, 0.0, 1.0)
    rgba[..., 0] = (core * 235).astype(np.uint8)
    rgba[..., 1] = (core * 243).astype(np.uint8)
    rgba[..., 2] = (core * 255).astype(np.uint8)
    rgba[..., 3] = (alpha * 255).astype(np.uint8)
    return rgba


def make_splash_droplet() -> np.ndarray:
    size = 128
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    nx = (xx / (size - 1)) * 2.0 - 1.0
    ny = (yy / (size - 1)) * 2.0 - 1.0
    r_border = np.sqrt(nx * nx + ny * ny)

    rng = np.random.default_rng(923)
    alpha = np.zeros((size, size), dtype=np.float32)

    # Organic fine spray specks (varied radii, non-radial spread) + soft vertical puff core.
    core = np.exp(-((nx * 1.15) ** 2 + ((ny - 0.18) * 1.55) ** 2) / 0.14) * 0.48
    alpha = np.maximum(alpha, core)

    for _ in range(18):
        cx = rng.normal(0.0, 0.30)
        cy = rng.normal(0.02, 0.28)
        rad = rng.uniform(0.030, 0.082)
        strg = rng.uniform(0.32, 0.85)
        d2 = ((nx - cx) * 1.1) ** 2 + ((ny - cy) * 0.9) ** 2
        blob = np.exp(-d2 / (rad * rad * 0.55)) * strg
        alpha = np.maximum(alpha, blob)

    n_edge = fbm_2d(size, size, seed=941, octaves=3, base_freq=5)
    alpha *= (0.70 + 0.30 * n_edge)
    border_fade = np.clip(1.0 - np.clip((r_border - 0.72) / 0.22, 0.0, 1.0), 0.0, 1.0)
    alpha = np.clip(alpha * border_fade * border_fade, 0.0, 1.0)

    rgba = np.zeros((size, size, 4), dtype=np.uint8)
    rgba[..., 0] = 232
    rgba[..., 1] = 238
    rgba[..., 2] = 248
    rgba[..., 3] = (alpha * 255).astype(np.uint8)
    return rgba


def main() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    files = {
        "spray_mist_soft.png": make_spray_mist_soft(),
        "rain_streak.png": make_rain_streak(),
        "splash_droplet.png": make_splash_droplet(),
    }
    for name, img in files.items():
        path = os.path.join(OUT_DIR, name)
        write_png_rgba(path, img)
        a = img[..., 3]
        border_max = int(max(a[0].max(), a[-1].max(), a[:, 0].max(), a[:, -1].max()))
        print(f"Wrote {name} {img.shape[1]}x{img.shape[0]} border_alpha_max={border_max} mean_alpha={a.mean()/255.0:.3f}")


if __name__ == "__main__":
    main()
