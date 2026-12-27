#!/usr/bin/env python3
"""
Generate seamless OpenGL-convention (+Y green channel) tangent-space normal maps
into assets/textures/.

Uses /usr/bin/python3 + numpy + stdlib zlib/struct (no Pillow dependency).
Coordinate convention:
    In image arrays, row y increases downward, so +Y (OpenGL V up) is -row.
    For height field h(y, x):
        dh/dx = (h[y, x+1] - h[y, x-1]) * 0.5
        dh/dy_up = (h[y-1, x] - h[y+1, x]) * 0.5 = -dy_down
        normal = normalize((-dh/dx * s, -dh/dy_up * s, 1))
               = normalize((-dh/dx * s, +dy_down * s, 1))
    Thus the top slope of a raised bump tilts upward (+Y => green > 128).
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


def tileable_fbm(res, octaves=4, base_freq=4, seed=1):
    """Smooth periodic 2D FBM noise in [0, 1] using FFT-filtered Gaussian spectrum."""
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
        std = float(np.std(layer)) + 1e-6
        acc += (layer / std) * amp
        amp *= 0.52
        amp_sum += amp
    acc = (acc / (amp_sum * 1.8)) * 0.25 + 0.5
    return np.clip(acc, 0.0, 1.0)


def height_to_normal_gl(h, strength=1.0):
    """Convert periodic heightfield h in [0,1] to OpenGL (+Y up) uint8 normal RGB."""
    dx = (np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)) * 0.5 * strength
    dy_down = (np.roll(h, -1, axis=0) - np.roll(h, 1, axis=0)) * 0.5 * strength
    nx = -dx
    ny = dy_down  # OpenGL +Y up: rising toward -row -> top edge tilts +Y (G > 128)
    nz = np.ones_like(h, dtype=np.float32)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    rgb = np.stack([nx * inv_len, ny * inv_len, nz * inv_len], axis=-1) * 0.5 + 0.5
    return np.clip(np.round(rgb * 255.0), 0, 255).astype(np.uint8)


def save_normal(name, h, strength):
    nm = height_to_normal_gl(h.astype(np.float32), strength=strength)
    write_png_rgb(os.path.join(OUT_DIR, name), nm)
    print("%s: mean_rgb=(%.1f,%.1f,%.1f) std_rg=(%.2f,%.2f)" % (
        name, nm[..., 0].mean(), nm[..., 1].mean(), nm[..., 2].mean(),
        nm[..., 0].std(), nm[..., 1].std(),
    ))


def gen_asphalt_fine(res=512):
    # High-frequency sharp crushed-aggregate stone grit (avoids wormy low-frequency contours).
    rng = np.random.default_rng(301)
    fine_a = tileable_fbm(res, octaves=2, base_freq=96, seed=303)
    grit_b = rng.uniform(0.0, 1.0, (res, res)).astype(np.float32)
    pebbles = np.power(np.clip(0.35 * fine_a + 0.65 * grit_b, 0.0, 1.0), 0.85)
    # Sparse brighter aggregate chips
    chips = (rng.uniform(0.0, 1.0, (res, res)) > 0.84).astype(np.float32) * 0.25
    h = np.clip(pebbles + chips, 0.0, 1.0)
    save_normal("asphalt_fine_normal.png", h, strength=2.4)


def gen_asphalt_macro(res=1024):
    # Low-frequency tarmac undulations, subtle faint patch seam, and longitudinal wheel-track grooves.
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)
    u = x / res
    v = y / res

    undul = tileable_fbm(res, octaves=3, base_freq=3, seed=311)
    broad = tileable_fbm(res, octaves=3, base_freq=9, seed=317)

    # Very subtle transverse paving seam (no sharp dark trench down the center of the road!)
    seam_v = np.exp(-((np.minimum(y % 512, 512 - (y % 512))) / 4.0) ** 2) * 0.055

    # Faint longitudinal tire-wear grooves aligned with asphalt_albedo racing line (u=0.37, 0.63)
    groove_l = np.exp(-((u - 0.37) / 0.095) ** 2)
    groove_r = np.exp(-((u - 0.63) / 0.095) ** 2)
    grooves = (groove_l + groove_r) * (0.7 + 0.3 * np.sin(v * np.pi * 4.0))

    h = 0.55 * undul + 0.35 * broad - 0.22 * grooves - seam_v
    save_normal("asphalt_macro_normal.png", h, strength=9.5)


def gen_curb_ribbed(res=512):
    # Crisp angled rumble-strip ridges aligned across the curb profile (U=width, V=along track).
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)
    u = x / res
    v = y / res

    # 8 angled sawtooth/trapezoidal ribs per 2.5 m curb stripe (~31 cm pitch).
    phase = (v * 8.0 + u * 0.5) % 1.0
    # Smooth beveled trapezoidal ridge height
    ridge = np.clip(np.minimum(phase * 5.0, (1.0 - phase) * 5.0), 0.0, 1.0)
    # Taper ridge gently at extreme outer edges
    micro = tileable_fbm(res, octaves=3, base_freq=26, seed=401)
    h = 0.88 * ridge + 0.12 * micro
    save_normal("curb_ribbed_normal.png", h, strength=4.2)


def gen_concrete_barrier(res=512):
    # Rough poured concrete with horizontal formwork grain and vertical expansion-joint bevels matching concrete_albedo.
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)
    n1 = tileable_fbm(res, octaves=4, base_freq=10, seed=501)
    n2 = tileable_fbm(res, octaves=3, base_freq=34, seed=509)
    # Horizontal formwork grain bands
    formwork = 0.5 + 0.5 * np.sin((y / res) * np.pi * 32.0 + n1 * 1.4)
    # Vertical expansion joint bevels at x % 128 == 0
    dist_seam = np.minimum(x % 128, 128 - (x % 128))
    joint = np.exp(-(dist_seam / 2.6) ** 2)
    h = 0.48 * n1 + 0.34 * n2 + 0.10 * formwork - 0.55 * joint
    save_normal("concrete_barrier_normal.png", h, strength=3.1)


def gen_carbon_fiber(res=512):
    # Exact same 2x2 diagonal twill weave (16x16 repeats) as carbon_fiber_albedo.png & roughness.
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)
    cells = 16.0
    u = (x / res) * cells
    v = (y / res) * cells
    iu = np.floor(u).astype(np.int32)
    iv = np.floor(v).astype(np.int32)
    fu = u - iu
    fv = v - iv

    is_warp = ((iu + iv) % 4) < 2
    strand_u = np.sin(np.pi * fu) ** 0.55
    strand_v = np.sin(np.pi * fv) ** 0.55
    micro_u = 0.5 + 0.5 * np.sin(fv * np.pi * 10.0)
    micro_v = 0.5 + 0.5 * np.sin(fu * np.pi * 10.0)

    warp_h = strand_u * (0.86 + 0.14 * micro_u)
    weft_h = strand_v * (0.86 + 0.14 * micro_v)
    h = np.where(is_warp, warp_h, weft_h * 0.90)
    save_normal("carbon_fiber_normal.png", h, strength=3.2)


def gen_rubber_tire(res=512):
    # Fine rubber micro-grain + subtle circumferential slick/wear bands and sidewall ring ridges.
    y, x = np.mgrid[0:res, 0:res].astype(np.float32)
    n1 = tileable_fbm(res, octaves=4, base_freq=18, seed=601)
    rng = np.random.default_rng(607)
    grain = rng.uniform(0.0, 1.0, (res, res)).astype(np.float32)
    # Subtle tread/mold ribbing
    tread = 0.5 + 0.5 * np.sin((x / res) * np.pi * 32.0)
    sipes = 0.5 + 0.5 * np.sin((y / res) * np.pi * 64.0 + (x / res) * np.pi * 8.0)
    h = 0.45 * n1 + 0.30 * grain + 0.15 * tread + 0.10 * sipes
    save_normal("rubber_tire_normal.png", h, strength=1.9)


def gen_car_paint_flake(res=256):
    # Very fine isotropic metallic micro-flake normal variation for beneath clearcoat.
    rng = np.random.default_rng(701)
    # Random micro-tilts directly in tangent XY, tightly bounded so clearcoat glides smoothly over sparkle.
    nx = rng.normal(0.0, 0.22, (res, res)).astype(np.float32)
    ny = rng.normal(0.0, 0.22, (res, res)).astype(np.float32)
    nz = np.ones((res, res), dtype=np.float32)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    rgb = np.stack([nx * inv_len, ny * inv_len, nz * inv_len], axis=-1) * 0.5 + 0.5
    nm = np.clip(np.round(rgb * 255.0), 0, 255).astype(np.uint8)
    write_png_rgb(os.path.join(OUT_DIR, "car_paint_flake_normal.png"), nm)
    print("car_paint_flake_normal.png: mean_rgb=(%.1f,%.1f,%.1f) std_rg=(%.2f,%.2f)" % (
        nm[..., 0].mean(), nm[..., 1].mean(), nm[..., 2].mean(),
        nm[..., 0].std(), nm[..., 1].std(),
    ))


def gen_terrain(res=512):
    # Subtle organic soil/grass surface normal breakup.
    n1 = tileable_fbm(res, octaves=4, base_freq=8, seed=801)
    n2 = tileable_fbm(res, octaves=3, base_freq=28, seed=809)
    h = 0.60 * n1 + 0.40 * n2
    save_normal("terrain_normal.png", h, strength=4.5)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    gen_asphalt_fine(512)
    gen_asphalt_macro(1024)
    gen_curb_ribbed(512)
    gen_concrete_barrier(512)
    gen_carbon_fiber(512)
    gen_rubber_tire(512)
    gen_car_paint_flake(256)
    gen_terrain(512)
    print("NORMAL_MAPS_DONE dir=" + OUT_DIR)


if __name__ == "__main__":
    main()
