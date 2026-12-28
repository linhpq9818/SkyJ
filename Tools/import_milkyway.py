#!/usr/bin/env python3
"""Offline NASA SVS 4851 import. Python 3.11, numpy 1.26.4, OpenEXR 3.3.3,
Pillow 11.3.0, Arm astcenc 5.7.1. Run with a work directory outside the bundle.
"""
import argparse
import hashlib
import struct
import subprocess
import urllib.request
from pathlib import Path

import numpy as np
import OpenEXR
from PIL import Image, PngImagePlugin

SOURCE = "https://assets.science.nasa.gov/content/dam/science/cds/svs/a000000/a004800/a004851/milkyway_2020_4k.exr"
SHA256 = "2eb802d6e68d170b410f766c7fec07f7518619f6b6708fdc81e9302d93e74fdb"
SIZE = (4096, 2048)
LUMA = np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)


def encode_srgb(rgb):
    encoded = np.where(rgb <= 0.0031308, rgb * 12.92, 1.055 * rgb ** (1 / 2.4) - 0.055)
    return np.rint(encoded * 255).astype(np.uint8)


def decode_srgb(rgb):
    value = rgb.astype(np.float32) / 255
    return np.where(value <= 0.04045, value / 12.92, ((value + 0.055) / 1.055) ** 2.4)


def downsample(rgb):
    # Centered binomial kernel. The outer taps cross the RA seam, while
    # declination clamps at the poles. Keep all levels in linear light.
    for axis in (1, 0):
        count = rgb.shape[axis]
        if count == 1:
            continue
        centers = np.arange(0, count, 2)
        mode = "wrap" if axis == 1 else "clip"
        rgb = sum(weight * np.take(rgb, centers + offset, axis=axis, mode=mode)
                  for offset, weight in zip((-1, 0, 1, 2), (1, 3, 3, 1))) / 8
    return rgb


def verify_orientation(rgb, preview):
    # The old preview is used only as a coordinate cross-check.
    old = decode_srgb(np.asarray(Image.open(preview).convert("RGB"))) @ LUMA
    reduced = rgb.reshape(512, 4, 1024, 4, 3).mean(axis=(1, 3)) @ LUMA
    variants = [reduced, reduced[:, ::-1], reduced[::-1], np.roll(reduced, 512, axis=1)]
    scores = [np.corrcoef(old.ravel(), candidate.ravel())[0, 1] for candidate in variants]
    print("Orientation correlation, direct / RA reversed / Dec reversed / RA shifted", scores)
    if scores[0] < 0.98 or scores[0] != max(scores):
        raise ValueError("Unexpected celestial orientation")
    for name, ra, dec in [("Galactic Center", 266.4, -29.0), ("Cygnus X", 308.25, 41.32)]:
        x, y = int((0.5 - ra / 360) % 1 * 1024), int((0.5 - dec / 180) * 512)
        region = np.s_[y-10:y+10, x-10:x+10]
        print(name, "4K pixel", x*4, y*4, "source / preview", reduced[region].mean(), old[region].mean())


def compare(level, reference, decoded):
    delta = decoded.astype(np.int16) - reference
    lum = decode_srgb(reference) @ LUMA
    dark = lum < 0.02
    seam = delta[:, 0] - delta[:, -1]
    print(f"mip={level} size={reference.shape[1]}x{reference.shape[0]} "
          f"RGB_MAE={np.abs(delta).mean():.3f} dark_MAE={np.abs(delta[dark]).mean() if dark.any() else 0:.3f} "
          f"seam_MAE={np.abs(seam).mean():.3f}")
    if level == 0:
        restored = decode_srgb(decoded) @ LUMA
        print("Linear luminance correlation", np.corrcoef(lum.ravel(), restored.ravel())[0, 1])
        print("Dark-region distinct encoded green levels", *(len(np.unique(v[...,1][dark])) for v in (reference, decoded)))
        print("Dark-region luminance RMS error", np.sqrt(np.mean((lum[dark]-restored[dark])**2)))
        print("Galactic Center, Cygnus X local contrast, reference / ASTC")
        for x, y in [(3113, 1354), (2636, 553)]:
            area = np.s_[y-80:y+80, x-80:x+80]
            print(*(float(v[area].std()) for v in (lum, restored)))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("work", type=Path)
    parser.add_argument("--encoder", default="astcenc")
    parser.add_argument("--preview", type=Path)
    args = parser.parse_args()
    work = args.work.resolve()
    work.mkdir(parents=True, exist_ok=True)
    source = work / "milkyway_2020_4k.exr"
    if not source.exists():
        urllib.request.urlretrieve(SOURCE, source)
    if hashlib.sha256(source.read_bytes()).hexdigest() != SHA256:
        raise ValueError("Source checksum mismatch")
    exr = OpenEXR.File(str(source), separate_channels=True)
    channels = exr.channels()
    if set(channels) != set("RGB") or any(c.pixels.shape != SIZE[::-1] or c.pixels.dtype != np.float16 for c in channels.values()):
        raise ValueError("Expected 4096×2048 half-float RGB")
    rgb = np.stack([channels[c].pixels for c in "RGB"], axis=-1).astype(np.float32)
    if not np.isfinite(rgb).all() or rgb.min() < 0:
        raise ValueError("Invalid linear source values")
    if args.preview:
        verify_orientation(rgb, args.preview)
    # Match the published preview's exposure. Preserve hue by scaling all
    # channels together above a soft shoulder, with no black-point clipping.
    peak = rgb.max(axis=2, keepdims=True)
    excess = np.maximum(peak - 0.75, 0)
    rolloff = np.minimum(peak, 0.75) + excess / (1 + excess / 0.25)
    rgb *= np.divide(rolloff, peak, out=np.ones_like(peak), where=peak > 0)
    # KTX 1, GL_COMPRESSED_SRGB8_ALPHA8_ASTC_4x4_KHR, top-left origin.
    header = b"\xabKTX 11\xbb\r\n\x1a\n" + struct.pack("<13I", 0x04030201, 0, 1, 0,
        0x93D0, 0x1908, *SIZE, 0, 0, 1, 13, 0)
    with (work / "milkyway.ktx").open("wb") as output:
        output.write(header)
        for level in range(13):
            reference = encode_srgb(rgb)
            image = Image.fromarray(reference)
            if level == 0:
                image.save(work / "reference.tga")
                # The compatible shipping fallback is a lossless sRGB PNG.
                metadata = PngImagePlugin.PngInfo()
                metadata.add(b"sRGB", b"\x00")
                image.save(work / "milkyway.png", compress_level=6, pnginfo=metadata)
            raw, compressed, decoded = (work / f"level.{ext}" for ext in ("tga", "astc", "png"))
            image.save(raw)
            subprocess.run([args.encoder, "-cs", str(raw), str(compressed), "4x4", "-medium", "-j", "4", "-silent"], check=True)
            payload = compressed.read_bytes()
            if payload[:7] != b"\x13\xab\xa1\x5c\x04\x04\x01":
                raise ValueError("Invalid ASTC header")
            blocks = payload[16:]
            if len(blocks) != ((image.width+3)//4) * ((image.height+3)//4) * 16:
                raise ValueError("Invalid ASTC payload")
            output.write(struct.pack("<I", len(blocks)))
            output.write(blocks)
            subprocess.run([args.encoder, "-ds", str(compressed), str(decoded), "-silent"], check=True)
            compare(level, reference, np.asarray(Image.open(decoded).convert("RGB")))
            rgb = downsample(rgb)
    print("KTX bytes", (work / "milkyway.ktx").stat().st_size)


if __name__ == "__main__":
    main()
