#!/usr/bin/env python3
"""
Generate seamless procedural bark albedo/normal and RGBA alpha-cutout foliage
card albedo/normal maps into assets/textures/ for realistic European circuit trees.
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


def write_png_rgba(path, arr_u8):
    h, w, c = arr_u8.shape
    assert c == 4 and arr_u8.dtype == np.uint8
    raw = b"".join(b"\x00" + arr_u8[y].tobytes() for y in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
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
    ny = dy_down  # OpenGL +Y green channel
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

    lum = 0.042 + 0.068 * h
    rgb_lin = np.stack([lum * 1.08, lum * 0.84, lum * 0.64], axis=-1)
    write_png_rgb(os.path.join(OUT_DIR, "tree_bark_albedo.png"), to_u8_srgb(rgb_lin))
    write_png_rgb(os.path.join(OUT_DIR, "tree_bark_normal.png"), height_to_normal_gl(h, strength=3.2))
    print("tree_bark: albedo_lin=[%.3f,%.3f]" % (lum.min(), lum.max()))


def gen_foliage_cards(res=512):
    """
    Generate an RGBA leaf/needle sprig card texture with crisp irregular edges
    for alpha-scissor rendering (zero blobby sphere silhouettes).
    """
    rng = np.random.default_rng(955)
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)
    u = (x / (res - 1.0)) * 2.0 - 1.0
    v = (y / (res - 1.0)) * 2.0 - 1.0

    alpha = np.zeros((res, res), dtype=np.float32)
    height = np.zeros((res, res), dtype=np.float32)
    shade = np.zeros((res, res), dtype=np.float32)

    # Stamp ~190 overlapping organic leaf/needle sub-clusters concentrated inside a ragged circle.
    for _ in range(190):
        ang = rng.uniform(0.0, np.pi * 2.0)
        rad = np.sqrt(rng.uniform(0.0, 1.0)) * 0.68
        cx = np.cos(ang) * rad
        cy = np.sin(ang) * rad
        # Slightly elongated leaflet/sprig orientation radiating outward
        orient = ang + rng.uniform(-0.7, 0.7)
        rx = rng.uniform(0.08, 0.17)
        ry = rng.uniform(0.045, 0.095)

        dx = u - cx
        dy = v - cy
        co, so = np.cos(orient), np.sin(orient)
        lx = (dx * co + dy * so) / rx
        ly = (-dx * so + dy * co) / ry
        d2 = lx * lx + ly * ly
        mask = d2 < 1.0
        leaf_h = np.clip(1.0 - d2, 0.0, 1.0)
        leaf_tone = rng.uniform(0.65, 1.18)

        # Blend into coverage buffer
        alpha = np.where(mask, np.maximum(alpha, np.clip(leaf_h * 2.8, 0.0, 1.0)), alpha)
        update = mask & (leaf_h >= height * 0.65)
        height = np.where(update, leaf_h * 0.65 + 0.35, height)
        shade = np.where(update, leaf_tone, shade)

    # Break up edges further with crisp high-frequency leaf-serration noise.
    serr = tileable_fbm(res, octaves=3, base_freq=28, seed=971)
    edge_soft = alpha * (0.65 + 0.60 * serr)
    # Soft vignette so edges stay strictly inside card UV [0..1] (no straight quad clipping!)
    r_dist = np.sqrt(u * u + v * v)
    edge_mask = np.clip((0.94 - r_dist) / 0.16, 0.0, 1.0)
    alpha_final = np.clip(edge_soft * edge_mask, 0.0, 1.0)

    # Leaf albedo (neutral forest green so per-instance COLOR.rgb cleanly shifts pines/olives/warm tones).
    n_micro = tileable_fbm(res, octaves=3, base_freq=40, seed=983)
    s_norm = np.where(shade > 0.01, shade, 0.85)
    h_mod = (0.45 + 0.55 * height) * (0.82 + 0.34 * n_micro) * s_norm
    rgb_lin = np.stack([
        np.clip(0.052 * h_mod, 0.018, 0.14),
        np.clip(0.118 * h_mod, 0.045, 0.28),
        np.clip(0.040 * h_mod, 0.015, 0.11),
    ], axis=-1)

    rgba_u8 = np.dstack([to_u8_srgb(rgb_lin), np.clip(np.round(alpha_final * 255.0), 0, 255).astype(np.uint8)])
    write_png_rgba(os.path.join(OUT_DIR, "tree_foliage_albedo.png"), rgba_u8)

    # Normal map from leaf cluster height + micro breakup
    nm_h = np.clip(height * 0.72 + n_micro * 0.28, 0.0, 1.0)
    write_png_rgb(os.path.join(OUT_DIR, "tree_foliage_normal.png"), height_to_normal_gl(nm_h, strength=3.4))
    coverage = float((alpha_final >= 0.45).mean()) * 100.0
    print("tree_foliage_cards: res=%d cutout_coverage=%.1f%%" % (res, coverage))


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    gen_bark(256)
    gen_foliage_cards(512)
    print("TREE_TEXTURES_DONE")


if __name__ == "__main__":
    main()
