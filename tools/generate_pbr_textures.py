#!/usr/bin/env python3
"""
Generate seamless procedural PBR texture maps (sRGB Albedo, linear Roughness)
with zero baked lighting into assets/textures/.

Uses /usr/bin/python3 + numpy + stdlib zlib/struct (no Pillow dependency).
"""

import os
import struct
import zlib
import numpy as np


OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "textures")


def write_png_rgb(path, arr_u8):
    """Write (H, W, 3) uint8 array as a standard PNG."""
    h, w, c = arr_u8.shape
    assert c == 3 and arr_u8.dtype == np.uint8
    raw = b"".join(b"\x00" + arr_u8[y].tobytes() for y in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def write_png_gray(path, arr_u8):
    """Write (H, W) uint8 array as a linear single-channel PNG (grayscale)."""
    h, w = arr_u8.shape
    assert arr_u8.dtype == np.uint8
    raw = b"".join(b"\x00" + arr_u8[y].tobytes() for y in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 0, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def linear_to_srgb(x):
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(np.maximum(x, 1e-8), 1.0 / 2.4) - 0.055)


def to_u8_srgb(rgb_lin):
    return np.clip(np.round(linear_to_srgb(rgb_lin) * 255.0), 0, 255).astype(np.uint8)


def to_u8_linear(gray_lin):
    return np.clip(np.round(np.clip(gray_lin, 0.0, 1.0) * 255.0), 0, 255).astype(np.uint8)


def tileable_fbm(res, octaves=4, base_freq=2, seed=1):
    """Smooth periodic 2D FBM noise in [0, 1] using FFT-filtered white noise (zero seams)."""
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
        # Band-pass Gaussian smoothing keeping periodic wrap intact
        mask = np.exp(-k2 / max(1.0, (f_hi * 1.4) ** 2))
        layer = np.fft.irfft2(spec * mask, s=(res, res)).astype(np.float32)
        std = float(np.std(layer)) + 1e-6
        acc += (layer / std) * amp
        amp *= 0.52
        amp_sum += amp
    acc = (acc / (amp_sum * 1.8)) * 0.25 + 0.5
    return np.clip(acc, 0.0, 1.0)


def generate_carbon_fiber(res=512):
    # 2x2 diagonal twill weave (16x16 repeats across the tile for crisp close-up texture).
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)
    cells = 16.0
    u = (x / res) * cells
    v = (y / res) * cells
    iu = np.floor(u).astype(np.int32)
    iv = np.floor(v).astype(np.int32)
    fu = u - iu
    fv = v - iv

    # 2x2 twill rule: (iu + iv) % 4 < 2 => warp over weft
    is_warp = ((iu + iv) % 4) < 2

    # Rounded strand crown profile + subtle directional micro-fibers
    strand_u = np.sin(np.pi * fu) ** 0.55
    strand_v = np.sin(np.pi * fv) ** 0.55
    micro_u = 0.5 + 0.5 * np.sin(fv * np.pi * 10.0)
    micro_v = 0.5 + 0.5 * np.sin(fu * np.pi * 10.0)

    warp_val = strand_u * (0.85 + 0.15 * micro_u)
    weft_val = strand_v * (0.85 + 0.15 * micro_v)
    height = np.where(is_warp, warp_val, weft_val)

    # Dark graphite linear albedo (zero harsh contrast, subtle warp/weft anisotropy tint)
    warp_lin = 0.015 + 0.032 * height
    weft_lin = 0.009 + 0.020 * height
    lum = np.where(is_warp, warp_lin, weft_lin)
    rgb_lin = np.stack([lum * 0.96, lum * 0.99, lum * 1.05], axis=-1)

    # Roughness: 0.22-0.34 across warp vs weft crowns and interstitial seams
    rough = np.where(is_warp, 0.22 + 0.06 * (1.0 - strand_u), 0.27 + 0.07 * (1.0 - strand_v))
    rough = np.clip(rough, 0.22, 0.34)

    write_png_rgb(os.path.join(OUT_DIR, "carbon_fiber_albedo.png"), to_u8_srgb(rgb_lin))
    write_png_gray(os.path.join(OUT_DIR, "carbon_fiber_roughness.png"), to_u8_linear(rough))
    print("carbon_fiber: albedo_lin=[%.4f,%.4f] rough=[%.2f,%.2f]" % (lum.min(), lum.max(), rough.min(), rough.max()))


def generate_asphalt(res=1024):
    # U in [0, 1] maps across the 12 m road width; V repeats cleanly every 12 m along length.
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)
    u = x / res

    macro = tileable_fbm(res, octaves=4, base_freq=4, seed=11)
    med = tileable_fbm(res, octaves=4, base_freq=22, seed=23)
    rng = np.random.default_rng(42)
    grain = rng.uniform(0.0, 1.0, (res, res)).astype(np.float32)

    # Subtle weathered aggregate mix
    agg = 0.42 * macro + 0.33 * med + 0.25 * grain

    # Twin rubberized racing-line wheel tracks (centered subtly around u=0.38 and u=0.62)
    track_l = np.exp(-((u - 0.37) / 0.105) ** 2)
    track_r = np.exp(-((u - 0.63) / 0.105) ** 2)
    center_rubber = np.exp(-((u - 0.50) / 0.24) ** 2) * 0.35
    racing_line = np.clip(track_l + track_r + center_rubber, 0.0, 1.0)
    # Break up racing line slightly along V with macro noise
    racing_line = np.clip(racing_line * (0.78 + 0.32 * macro), 0.0, 1.0)

    # Target weathered dark gray linear albedo: ~0.045-0.09 (slightly darker on rubberized line)
    base_lin = 0.056 + 0.032 * (agg - 0.5) * 1.4
    base_lin = base_lin * (1.0 - 0.22 * racing_line)
    # Subtle cool/neutral aggregate mineral variation
    rgb_lin = np.stack([
        base_lin * (0.98 + 0.03 * grain),
        base_lin * 1.00,
        base_lin * (1.04 - 0.03 * grain),
    ], axis=-1)
    rgb_lin = np.clip(rgb_lin, 0.042, 0.092)

    # Target roughness: weathered asphalt 0.72-0.90, smoother rubberized racing line 0.48-0.62
    rough_base = 0.74 + 0.16 * (0.55 * med + 0.45 * grain)
    rough_line = 0.50 + 0.11 * (0.50 * med + 0.50 * grain)
    rough = rough_base * (1.0 - racing_line) + rough_line * racing_line
    rough = np.clip(rough, 0.48, 0.90)

    write_png_rgb(os.path.join(OUT_DIR, "asphalt_albedo.png"), to_u8_srgb(rgb_lin))
    write_png_gray(os.path.join(OUT_DIR, "asphalt_roughness.png"), to_u8_linear(rough))
    print("asphalt: albedo_lin=[%.4f,%.4f] rough=[%.2f,%.2f]" % (rgb_lin.min(), rgb_lin.max(), rough.min(), rough.max()))


def generate_rubber(res=512):
    # Dark charcoal tire rubber (never pure black: ~0.025-0.045 linear) with subtle circumferential wear sheen.
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)
    n1 = tileable_fbm(res, octaves=4, base_freq=8, seed=71)
    rng = np.random.default_rng(77)
    fine = rng.uniform(0.0, 1.0, (res, res)).astype(np.float32)
    band = 0.5 + 0.5 * np.sin((x / res) * np.pi * 24.0) * 0.5

    lum = 0.027 + 0.014 * (0.6 * n1 + 0.4 * fine) + 0.004 * band
    lum = np.clip(lum, 0.025, 0.045)
    rgb_lin = np.stack([lum * 1.00, lum * 1.00, lum * 1.04], axis=-1)

    rough = 0.70 + 0.14 * (0.55 * n1 + 0.45 * fine) - 0.04 * band
    rough = np.clip(rough, 0.68, 0.85)

    write_png_rgb(os.path.join(OUT_DIR, "rubber_albedo.png"), to_u8_srgb(rgb_lin))
    write_png_gray(os.path.join(OUT_DIR, "rubber_roughness.png"), to_u8_linear(rough))
    print("rubber: albedo_lin=[%.4f,%.4f] rough=[%.2f,%.2f]" % (lum.min(), lum.max(), rough.min(), rough.max()))


def generate_brake_disc(res=512):
    # Radial brushed metallic roughness variation (0.25-0.45) + subtle ventilated slot speckles.
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)
    cy = (y - res * 0.5) / (res * 0.5)
    cx = (x - res * 0.5) / (res * 0.5)
    r = np.sqrt(cx * cx + cy * cy)
    ang = np.arctan2(cy, cx)

    grooves = 0.5 + 0.5 * np.sin(r * 160.0)
    swirl = 0.5 + 0.5 * np.sin(r * 45.0 + ang * 8.0)
    n = tileable_fbm(res, octaves=3, base_freq=10, seed=91)
    rough = 0.25 + 0.12 * grooves + 0.05 * swirl + 0.03 * n
    rough = np.clip(rough, 0.25, 0.45)

    write_png_gray(os.path.join(OUT_DIR, "brake_disc_roughness.png"), to_u8_linear(rough))
    print("brake_disc: rough=[%.2f,%.2f]" % (rough.min(), rough.max()))


def generate_concrete_and_curbs(res=512):
    # Weathered concrete barriers (~0.85 roughness, neutral gray with subtle expansion joints).
    n1 = tileable_fbm(res, octaves=4, base_freq=6, seed=101)
    n2 = tileable_fbm(res, octaves=4, base_freq=20, seed=109)
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)

    seam_x = np.exp(-((np.minimum(x % 128, 128 - (x % 128))) / 1.8) ** 2)
    lum = 0.26 + 0.09 * (0.65 * n1 + 0.35 * n2) - 0.05 * seam_x
    rgb_lin = np.stack([lum * 0.99, lum * 1.00, lum * 1.01], axis=-1)
    rough = np.clip(0.80 + 0.11 * (0.6 * n2 + 0.4 * (1.0 - n1)) + 0.03 * seam_x, 0.78, 0.93)

    write_png_rgb(os.path.join(OUT_DIR, "concrete_albedo.png"), to_u8_srgb(rgb_lin))
    write_png_gray(os.path.join(OUT_DIR, "concrete_roughness.png"), to_u8_linear(rough))

    # Matte-satin painted curb roughness variation (0.55-0.70).
    curb_n = tileable_fbm(res, octaves=3, base_freq=10, seed=131)
    curb_rough = np.clip(0.55 + 0.15 * curb_n, 0.55, 0.70)
    write_png_gray(os.path.join(OUT_DIR, "curb_roughness.png"), to_u8_linear(curb_rough))
    print("concrete: albedo_lin=[%.3f,%.3f] rough=[%.2f,%.2f]" % (lum.min(), lum.max(), rough.min(), rough.max()))
    print("curb: rough=[%.2f,%.2f]" % (curb_rough.min(), curb_rough.max()))


def generate_terrain(res=512):
    # Subtle natural muted grass ground tonal breakup (no baked shadows/highlights).
    n1 = tileable_fbm(res, octaves=4, base_freq=4, seed=201)
    n2 = tileable_fbm(res, octaves=4, base_freq=18, seed=211)
    t = 0.65 * n1 + 0.35 * n2
    rgb_lin = np.stack([
        0.045 + 0.035 * t,
        0.105 + 0.055 * t,
        0.032 + 0.022 * t,
    ], axis=-1)
    write_png_rgb(os.path.join(OUT_DIR, "terrain_albedo.png"), to_u8_srgb(rgb_lin))
    print("terrain: albedo_lin=[%.3f,%.3f]" % (rgb_lin.min(), rgb_lin.max()))


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    generate_carbon_fiber(512)
    generate_asphalt(1024)
    generate_rubber(512)
    generate_brake_disc(512)
    generate_concrete_and_curbs(512)
    generate_terrain(512)
    print("TEXTURES_DONE dir=" + OUT_DIR)


if __name__ == "__main__":
    main()
