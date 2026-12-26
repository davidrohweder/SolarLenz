#!/usr/bin/env python3
"""Draws Resources/Media/sky/band.jpg: the soft glow of the Milky Way, in the scene's own axes.

An original drawing from published shape only (plane, centre, bulge, Great Rift), so it carries no third-party licence.
The stars themselves are real and are placed by the app from stars.json. Run: python3 tools/make_sky.py
"""
import numpy as np
from PIL import Image

W, H = 2048, 1024
rng = np.random.default_rng(7)
u = (np.arange(W, dtype=np.float32) + 0.5) / W
v = (np.arange(H, dtype=np.float32) + 0.5) / H
lon = ((u - 0.5) * 2 * np.pi)[None, :]
lat = ((0.5 - v) * np.pi)[:, None]
# The globe mesh: x = cos lat cos lon, y = sin lat, z = -cos lat sin lon. Ecliptic: (x, -z, y).
P = np.stack([np.cos(lat) * np.cos(lon), np.cos(lat) * np.sin(lon), np.sin(lat) * np.ones_like(lon)], -1)
eps = np.radians(23.4393)


def ecliptic(ra, dec):
    ra, dec = np.radians(ra), np.radians(dec)
    q = np.array([np.cos(dec) * np.cos(ra), np.cos(dec) * np.sin(ra), np.sin(dec)])
    return np.array([q[0], np.cos(eps) * q[1] + np.sin(eps) * q[2], -np.sin(eps) * q[1] + np.cos(eps) * q[2]], np.float32)


pole, centre = ecliptic(192.859, 27.128), ecliptic(266.405, -28.936)
side = np.cross(pole, centre)
b = np.degrees(np.arcsin(np.clip(P @ pole, -1, 1)))
l = np.degrees(np.arctan2(P @ side, P @ centre))


def noise(p, base, octaves, seed):
    r = np.random.default_rng(seed)
    out, amp, total = 0, 1.0, 0
    for o in range(octaves):
        n = base * 2 ** o + 2
        grid = r.random((n, n, n), dtype=np.float32)
        q = (p + 1) / 2 * (n - 2)
        i = np.minimum(q.astype(np.int32), n - 2)
        f = q - i
        f = f * f * (3 - 2 * f)
        val = 0
        for dx in (0, 1):
            for dy in (0, 1):
                for dz in (0, 1):
                    w = (f[..., 0] if dx else 1 - f[..., 0]) * (f[..., 1] if dy else 1 - f[..., 1]) * (f[..., 2] if dz else 1 - f[..., 2])
                    val = val + w * grid[i[..., 0] + dx, i[..., 1] + dy, i[..., 2] + dz]
        out, total, amp = out + val * amp, total + amp, amp * 0.55
    return out / total


cloud, dust, warp = noise(P, 7, 6, 1), noise(P, 9, 6, 2), noise(P, 3, 3, 3) - 0.5
b2 = b + warp * 9
near = np.exp(-(l / 75) ** 2)
width = 7 + 6 * near
band = np.exp(-np.abs(b2 / width) ** 1.5) * (0.30 + 0.70 * near)
bulge = np.exp(-((l / 14) ** 2 + (b / 9) ** 2))
rift = np.exp(-((b2 - 1.5) / (2.2 + 2.5 * near)) ** 2) * np.clip((dust - 0.40) * 5, 0, 1) * np.exp(-((l - 15) / 70) ** 2)
light = band * np.clip(0.35 + (cloud - 0.35) * 2.2, 0, 1.6) + bulge * 0.75
light *= 1 - 0.88 * rift
warm = np.clip(near * 0.8 + bulge, 0, 1)[..., None]
colour = np.array([0.72, 0.80, 1.0]) * (1 - warm) + np.array([1.0, 0.86, 0.68]) * warm
rgb = np.clip(light[..., None] * colour * 0.30, 0, 1) ** 0.9
rgb += (rng.random((H, W, 1), dtype=np.float32) - 0.5) / 160  # hides banding
Image.fromarray((np.clip(rgb, 0, 1) * 255).astype(np.uint8)).save("Resources/Media/sky/band.jpg", quality=88)
