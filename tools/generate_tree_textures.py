#!/usr/bin/env python3
"""
Generate seamless procedural bark and foliage albedo + OpenGL (+Y green) normal maps
into assets/textures/ for the instanced forest trees.
"""

import os
import struct
import zlib
import numpy as np

OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "textures")


def write_png_rgb(path, arr_u8):
    h, w, c = arr_u8.shape
    assert c == 3 and arr_u8.dtype == np.uint8
    raw = b"".join(b"\x00" + arr_u8[y].tobytes() for y in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def linear_to_srgb(x):
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(np.maximum(x, 1e-8), 1.0 / 2.4) - 0.055)


def to_u8_srgb(rgb_lin):
    return np.clip(np.round(linear_to_srgb(rgb_lin) * 255.0), 0, 255).astype(np.uint8)


def tileable_fbm(res, octaves=4, base_freq=4, seed=1):
    rng = np.random.default_rng(seed)
    acc = np.zeros((res, res), dtype=np.float32)
    amp = 1.0
    amp_sum = 0.0
    for o in range(octaves):
        f_hi = base_freq * (2 ** o)
        grid = rng.standard_normal((res, res)).astype(np.float32)
        spec = np.fft.rfft2(grid)
        ky = np.fft.fftfreq(res) * res
        kx = np.fft.rfftfreq(res) * res
        k2 = ky[:, None] ** 2 + kx[None, :] ** 2
        mask = np.exp(-k2 / max(1.0, (f_hi * 1.4) ** 2))
        layer = np.fft.irfft2(spec * mask, s=(res, res)).astype(np.float32)
        acc += (layer / (float(np.std(layer)) + 1e-6)) * amp
        amp *= 0.52
        amp_sum += amp
    return np.clip((acc / (amp_sum * 1.8)) * 0.25 + 0.5, 0.0, 1.0)


def height_to_normal_gl(h, strength=2.5):
    dx = (np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)) * 0.5 * strength
    dy_down = (np.roll(h, -1, axis=0) - np.roll(h, 1, axis=0)) * 0.5 * strength
    nx = -dx
    ny = dy_down # OpenGL +Y green channel
    nz = np.ones_like(h, dtype=np.float32)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    rgb = np.stack([nx * inv_len, ny * inv_len, nz * inv_len], axis=-1) * 0.5 + 0.5
    return np.clip(np.round(rgb * 255.0), 0, 255).astype(np.uint8)


def gen_bark(res=256):
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)
    n1 = tileable_fbm(res, octaves=4, base_freq=8, seed=901)
    n2 = tileable_fbm(res, octaves=3, base_freq=22, seed=907)
    furrows = 0.5 + 0.5 * np.sin((x / res) * np.pi * 24.0 + n1 * 4.5)
    h = np.clip(0.50 * furrows + 0.30 * n1 + 0.20 * n2, 0.0, 1.0)

    # Muted cool dark pine/oak bark (zero baked lighting)
    lum = 0.040 + 0.068 * h
    rgb_lin = np.stack([lum * 1.08, lum * 0.84, lum * 0.64], axis=-1)
    write_png_rgb(os.path.join(OUT_DIR, "tree_bark_albedo.png"), to_u8_srgb(rgb_lin))
    write_png_rgb(os.path.join(OUT_DIR, "tree_bark_normal.png"), height_to_normal_gl(h, strength=3.2))
    print("tree_bark: albedo_lin=[%.3f,%.3f]" % (lum.min(), lum.max()))


def gen_foliage(res=256):
    # Subtle natural European forest canopy needle/leaf cluster breakup (never neon).
    n1 = tileable_fbm(res, octaves=4, base_freq=10, seed=921)
    n2 = tileable_fbm(res, octaves=3, base_freq=32, seed=929)
    rng = np.random.default_rng(937)
    sprig = rng.uniform(0.0, 1.0, (res, res)).astype(np.float32)
    h = np.clip(0.45 * n1 + 0.35 * n2 + 0.20 * sprig, 0.0, 1.0)

    # Neutral bright-ish forest-green base so per-instance COLOR.rgb cleanly shifts pines/olives/warm tones.
    rgb_lin = np.stack([
        0.050 + 0.055 * h,
        0.105 + 0.095 * h,
        0.040 + 0.038 * h,
    ], axis=-1)
    write_png_rgb(os.path.join(OUT_DIR, "tree_foliage_albedo.png"), to_u8_srgb(rgb_lin))
    write_png_rgb(os.path.join(OUT_DIR, "tree_foliage_normal.png"), height_to_normal_gl(h, strength=2.6))
    print("tree_foliage: albedo_lin=[%.3f,%.3f]" % (rgb_lin.min(), rgb_lin.max()))


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    gen_bark(256)
    gen_foliage(256)
    print("TREE_TEXTURES_DONE")


if __name__ == "__main__":
    main()
