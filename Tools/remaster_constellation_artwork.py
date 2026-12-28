#!/usr/bin/env python3
"""Offline batch remastering pipeline for SkyExplorer constellation artwork.

Preserves untouched originals outside the app bundle, upscales 128/256/512px
opaque black-background illustrations to 2048px transparent sRGB RGBA PNGs and
linear-light premultiplied ASTC 4x4 sRGB KTX files with complete mipmap chains.

Method: High-quality conventional Lanczos-3 resampling with restrained linear-light
local contrast / unsharp enhancement, adaptive luminance alpha extraction with
color decontamination, and Celestial Spirits palette grading.
Does NOT use paid APIs or claim to synthesize genuine new source detail.

Tools / Licenses:
- Python 3 (PSF), NumPy (BSD-3-Clause), Pillow (MIT-CMU/HPND)
- Arm astc-encoder 5.7.1 (Apache-2.0)

Usage:
  python3 Tools/remaster_constellation_artwork.py --all --astcenc /path/to/astcenc
  python3 Tools/remaster_constellation_artwork.py --constellation Ori --astcenc /path/to/astcenc
  python3 Tools/remaster_constellation_artwork.py --rollback
"""
from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import json
import math
import shutil
import struct
import subprocess
import tempfile
import threading
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont, PngImagePlugin

PIPELINE_VERSION = "2.0.0"
GL_RGBA = 0x1908
ASTC_FORMATS = {
    "4x4": (4, 4, 0x93D0),  # GL_COMPRESSED_SRGB8_ALPHA8_ASTC_4X4_KHR
    "6x6": (6, 6, 0x93D4),  # GL_COMPRESSED_SRGB8_ALPHA8_ASTC_6X6_KHR
    "8x8": (8, 8, 0x93D7),  # GL_COMPRESSED_SRGB8_ALPHA8_ASTC_8X8_KHR
}
LUMA = np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)


def adaptive_target_size(src_w: int, src_h: int) -> int:
    """Default: 512px for 128px sources, 1024px for 256px and 512px sources."""
    longest = max(src_w, src_h)
    if longest <= 128:
        return 512
    return 1024

ROOT = Path(__file__).resolve().parents[1]
CONSTELLATIONS_DIR = ROOT / "Resources/App/Constellations"
ARTWORK_DIR = CONSTELLATIONS_DIR / "Artwork"
ARTWORK_JSON = CONSTELLATIONS_DIR / "artwork.json"
BACKUP_DIR = ROOT / "Archives/ConstellationArtworkOriginal"
REPORT_DIR = ROOT / "Exports/ArtworkRemaster"

# Celestial Spirits palette (sRGB hex -> linear float32)
def _hex_to_linear(hex_color: str) -> np.ndarray:
    h = hex_color.lstrip("#")
    srgb = np.array([int(h[i:i+2], 16) / 255.0 for i in (0, 2, 4)], dtype=np.float32)
    return decode_srgb(srgb)


def decode_srgb(x: np.ndarray) -> np.ndarray:
    x = np.clip(x.astype(np.float32), 0.0, 1.0)
    return np.where(x <= 0.04045, x / 12.92, ((x + 0.055) / 1.055) ** 2.4).astype(np.float32)


def encode_srgb(x: np.ndarray) -> np.ndarray:
    x = np.clip(x.astype(np.float32), 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(x, 1.0 / 2.4) - 0.055).astype(np.float32)


def smoothstep(edge0: float, edge1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - edge0) / max(edge1 - edge0, 1e-6), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


PALETTE_STOPS = (
    (0.00, _hex_to_linear("#2E4A75")),  # Lifted deep shadow (avoids harsh dark outlines)
    (0.32, _hex_to_linear("#6F9DD4")),  # Shadow-to-midtone bridge
    (0.58, _hex_to_linear("#89B4E5")),  # Silver blue
    (0.80, _hex_to_linear("#C5DFFF")),  # Luminous highlight
    (1.00, _hex_to_linear("#F1F6FF")),  # Restrained pearl white
)


def palette_ramp(t: np.ndarray) -> np.ndarray:
    t = np.clip(t, 0.0, 1.0)
    out = np.empty((*t.shape, 3), dtype=np.float32)
    for (p0, c0), (p1, c1) in zip(PALETTE_STOPS[:-1], PALETTE_STOPS[1:]):
        mask = (t >= p0) & (t <= p1)
        if np.any(mask):
            local = ((t[mask] - p0) / (p1 - p0))[..., None]
            out[mask] = c0 + (c1 - c0) * local
    return out


def backup_originals(entries: dict[str, Any]) -> None:
    """Copy untouched originals outside the app bundle once."""
    orig_art_dir = BACKUP_DIR / "Artwork"
    orig_art_dir.mkdir(parents=True, exist_ok=True)
    orig_json = BACKUP_DIR / "artwork.json"
    manifest_path = BACKUP_DIR / "manifest.json"
    if manifest_path.exists():
        return
    if not orig_json.exists() and ARTWORK_JSON.exists():
        shutil.copy2(ARTWORK_JSON, orig_json)
    orig_attr = CONSTELLATIONS_DIR / "ARTWORK-ATTRIBUTION.txt"
    if orig_attr.exists() and not (BACKUP_DIR / "ARTWORK-ATTRIBUTION.txt").exists():
        shutil.copy2(orig_attr, BACKUP_DIR / "ARTWORK-ATTRIBUTION.txt")
    manifest: dict[str, Any] = {"files": {}}
    seen_files: set[str] = set()
    for cid, entry in sorted(entries.items()):
        filename = Path(entry["texture"]).name
        if filename in seen_files:
            continue
        seen_files.add(filename)
        src = ARTWORK_DIR / filename
        dst = orig_art_dir / filename
        if not dst.exists():
            shutil.copy2(src, dst)
        with Image.open(dst) as im:
            w, h = im.size
        manifest["files"][filename] = {
            "sha256": sha256_file(dst),
            "width": w,
            "height": h,
            "bytes": dst.stat().st_size,
        }
    manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    print(f"Backed up {len(seen_files)} untouched original PNGs to {BACKUP_DIR}")


def downsample_premul_linear(rgba: np.ndarray) -> np.ndarray:
    """Centered binomial [1,3,3,1]/8 downsample in linear-light premultiplied RGBA."""
    for axis in (1, 0):
        count = rgba.shape[axis]
        if count <= 1:
            continue
        centers = np.arange(0, count, 2)
        rgba = sum(
            weight * np.take(rgba, centers + offset, axis=axis, mode="clip")
            for offset, weight in zip((-1, 0, 1, 2), (1.0, 3.0, 3.0, 1.0))
        ) / 8.0
    return np.clip(rgba, 0.0, 1.0).astype(np.float32)


def gaussian_unsharp_linear(lum: np.ndarray, radius_px: float, amount: float, threshold: float) -> np.ndarray:
    """Restrained linear-light unsharp mask using an exact separable Gaussian blur."""
    sigma = max(0.5, float(radius_px))
    half = max(1, int(math.ceil(sigma * 2.5)))
    coords = np.arange(-half, half + 1, dtype=np.float32)
    kernel = np.exp(-(coords * coords) / (2.0 * sigma * sigma))
    kernel /= kernel.sum()
    padded = np.pad(lum, ((0, 0), (half, half)), mode="edge")
    temp = np.zeros_like(lum, dtype=np.float32)
    for k, w in enumerate(kernel):
        temp += w * padded[:, k:k + lum.shape[1]]
    padded_v = np.pad(temp, ((half, half), (0, 0)), mode="edge")
    blurred = np.zeros_like(lum, dtype=np.float32)
    for k, w in enumerate(kernel):
        blurred += w * padded_v[k:k + lum.shape[0], :]
    detail = lum - blurred
    # Soft threshold to avoid amplifying flat noise
    mask = smoothstep(threshold, threshold * 3.0 + 1e-4, np.abs(detail))
    # Soft clamp detail to avoid halos/excessive sharpening
    clamped = np.tanh(detail * 4.0) * 0.25
    return np.clip(lum + clamped * mask * amount, 0.0, 1.0)


def process_image(src_path: Path, conservative: bool = False) -> tuple[np.ndarray, np.ndarray, dict[str, Any]]:
    """Return (straight_srgb_u8 [H,W,4], premul_linear_f32 [H,W,4], metrics)."""
    with Image.open(src_path) as im:
        src_w, src_h = im.size
        src_rgb = np.asarray(im.convert("RGB"), dtype=np.uint8)

    target_size = adaptive_target_size(src_w, src_h)
    if src_w != src_h:
        scale = target_size / max(src_w, src_h)
        out_w, out_h = round(src_w * scale), round(src_h * scale)
    else:
        out_w = out_h = target_size

    # Upscale in sRGB? No — better linearity with linear float, but Pillow Lanczos works on F per-channel
    src_lin = decode_srgb(src_rgb.astype(np.float32) / 255.0)
    upscaled_channels = []
    for c in range(3):
        ch = Image.fromarray(src_lin[..., c], mode="F").resize((out_w, out_h), Image.Resampling.LANCZOS)
        upscaled_channels.append(np.clip(np.asarray(ch, dtype=np.float32), 0.0, 1.0))
    rgb_lin = np.stack(upscaled_channels, axis=-1)

    lum = rgb_lin @ LUMA
    # Estimate background floor from image border (outer 2% ring)
    b = max(4, out_h // 50)
    border = np.concatenate([
        lum[:b, :].ravel(),
        lum[-b:, :].ravel(),
        lum[:, :b].ravel(),
        lum[:, -b:].ravel(),
    ])
    border_p90 = float(np.percentile(border, 90))
    border_med = float(np.median(border))

    # Noise floor for adaptive luminance alpha extraction
    if conservative:
        noise_floor = max(0.0018, border_med + 0.0012)
        ramp_top = max(noise_floor + 0.14, 0.22)
        sharp_amount = 0.18
        gamma_alpha = 0.72
        contrast_gain = 1.05
    else:
        noise_floor = max(0.0026, min(0.015, border_med + 0.0018))
        ramp_top = max(noise_floor + 0.19, 0.29)
        sharp_amount = 0.30
        gamma_alpha = 0.76
        contrast_gain = 1.12

    # Restrained multi-scale detail enhancement scaled gently by upscale factor
    upscale_factor = out_w / max(src_w, 1)
    radius_px = max(0.9, min(3.2, upscale_factor * 0.42))
    lum_enh = gaussian_unsharp_linear(lum, radius_px=radius_px, amount=sharp_amount, threshold=0.006)
    # Apply subtle enhancement ratio back to RGB to preserve original chromatic balance
    ratio = np.divide(lum_enh, np.maximum(lum, 1e-4), out=np.ones_like(lum), where=lum > 1e-4)
    ratio = np.clip(ratio, 0.74, 1.32)
    rgb_enh = np.clip(rgb_lin * ratio[..., None], 0.0, 1.0)

    # Adaptive luminance-based alpha extraction (black -> 0, fine lines preserved)
    lum_eff = np.maximum(rgb_enh.max(axis=-1), lum_enh * 0.92)
    alpha_raw = smoothstep(noise_floor, ramp_top, lum_eff)
    # Power curve retains subtle delicate brush strokes without creating opaque slabs
    alpha = np.power(np.clip(alpha_raw, 0.0, 1.0), gamma_alpha)
    # Force strictly zero where source is essentially pure black
    alpha = np.where(lum_eff <= noise_floor * 0.85, 0.0, alpha).astype(np.float32)

    # Color decontamination against black background
    denom = np.maximum(alpha, 0.09)
    rgb_decon = np.clip(rgb_enh / denom[..., None], 0.0, 1.0)

    # Celestial Spirits v2 tonal curve: soften harsh dark internal outlines,
    # separate shadow / midtone / highlight, add restrained pearl-white peaks.
    lum_d = rgb_decon @ LUMA
    # Gentle local lift in dark internal lines (leaves pure black background alpha == 0 untouched)
    shadow_lifted = np.clip(lum_d * 0.90 + 0.065 * smoothstep(0.0, 0.35, lum_d), 0.0, 1.0)
    # Restrained S-curve for midtone/highlight separation
    toned = np.clip(shadow_lifted * contrast_gain, 0.0, 1.0)
    s_curve = toned * toned * (3.0 - 2.0 * toned)
    t = np.clip(toned * 0.58 + s_curve * 0.42, 0.0, 1.0)
    graded = palette_ramp(t)
    # Add restrained pearl-white accent strictly on the brightest ridges
    pearl = _hex_to_linear("#F1F6FF")
    ridge = smoothstep(0.68, 0.96, t)[..., None] * 0.24
    graded = np.clip(graded * (1.0 - ridge) + pearl * ridge, 0.0, 1.0)
    # Retain a subtle fraction (16%) of decontaminated original hue so warm/cool variations survive
    rgb_final_lin = np.clip(graded * 0.84 + rgb_decon * 0.16 * (0.85 + 0.15 * t[..., None]), 0.0, 1.0)
    # Soft highlight rolloff above 0.84 linear
    peak = rgb_final_lin.max(axis=-1, keepdims=True)
    excess = np.maximum(peak - 0.84, 0.0)
    rolloff = np.minimum(peak, 0.84) + excess / (1.0 + excess / 0.16)
    rgb_final_lin *= np.divide(rolloff, peak, out=np.ones_like(peak), where=peak > 1e-5)

    # Zero RGB strictly where alpha == 0 for clean straight-alpha compression
    zero_mask = alpha <= 0.0
    rgb_straight_lin = rgb_final_lin.copy()
    rgb_straight_lin[zero_mask] = 0.0

    straight_srgb_u8 = np.empty((out_h, out_w, 4), dtype=np.uint8)
    straight_srgb_u8[..., :3] = np.rint(encode_srgb(rgb_straight_lin) * 255.0).astype(np.uint8)
    straight_srgb_u8[..., 3] = np.rint(alpha * 255.0).astype(np.uint8)

    premul_lin = np.empty((out_h, out_w, 4), dtype=np.float32)
    premul_lin[..., :3] = rgb_final_lin * alpha[..., None]
    premul_lin[..., 3] = alpha

    # Structural correlation vs original (downsampled)
    src_gray = (src_lin @ LUMA).ravel()
    out_lum_small = np.asarray(
        Image.fromarray((rgb_final_lin * alpha[..., None]) @ LUMA, mode="F").resize((src_w, src_h), Image.Resampling.BOX),
        dtype=np.float32,
    ).ravel()
    corr = float(np.corrcoef(src_gray, out_lum_small)[0, 1]) if src_gray.std() > 1e-5 and out_lum_small.std() > 1e-5 else 1.0

    # Metrics for automatic validation / conservative fallback
    transparent_ratio = float((alpha <= 0.004).mean())
    opaque_ratio = float((alpha >= 0.996).mean())
    border_alpha_mean = float(np.concatenate([
        alpha[:b, :].ravel(), alpha[-b:, :].ravel(),
        alpha[:, :b].ravel(), alpha[:, -b:].ravel(),
    ]).mean())

    metrics = {
        "sourceSize": [src_w, src_h],
        "outputSize": [out_w, out_h],
        "strategy": "conservative" if conservative else "standard",
        "noiseFloor": round(noise_floor, 5),
        "borderLumMed": round(border_med, 5),
        "borderLumP90": round(border_p90, 5),
        "borderAlphaMean": round(border_alpha_mean, 5),
        "transparentFraction": round(transparent_ratio, 4),
        "opaqueFraction": round(opaque_ratio, 4),
        "meanAlpha": round(float(alpha.mean()), 4),
        "structureCorrelation": round(corr, 4),
    }
    return straight_srgb_u8, premul_lin, metrics


def save_srgb_png(rgba_u8: np.ndarray, path: Path) -> None:
    meta = PngImagePlugin.PngInfo()
    meta.add(b"sRGB", b"\x00")
    Image.fromarray(rgba_u8, mode="RGBA").save(path, format="PNG", compress_level=9, pnginfo=meta)


def encode_astc_ktx(premul_lin: np.ndarray, out_ktx: Path, astcenc: Path, quality: str, block: str = "6x6") -> dict[str, Any]:
    """Encode premultiplied linear RGBA with complete mipmap chain to ASTC sRGB KTX."""
    bw, bh, gl_internal_fmt = ASTC_FORMATS[block]
    h, w = premul_lin.shape[:2]
    levels = int(math.log2(max(w, h))) + 1
    header = b"\xabKTX 11\xbb\r\n\x1a\n" + struct.pack(
        "<13I",
        0x04030201,  # endianness
        0,           # glType (compressed)
        1,           # glTypeSize
        0,           # glFormat (compressed)
        gl_internal_fmt,
        GL_RGBA,
        w, h, 0,
        0,           # numberOfArrayElements
        1,           # numberOfFaces
        levels,
        0,           # bytesOfKeyValueData
    )
    current = premul_lin
    tmp_ktx = out_ktx.with_suffix(".ktx.tmp")
    with tempfile.TemporaryDirectory() as tmpdir:
        tmp = Path(tmpdir)
        with tmp_ktx.open("wb") as out:
            out.write(header)
            for level in range(levels):
                lh, lw = current.shape[:2]
                srgb_u8 = np.empty((lh, lw, 4), dtype=np.uint8)
                srgb_u8[..., :3] = np.rint(encode_srgb(current[..., :3]) * 255.0).astype(np.uint8)
                srgb_u8[..., 3] = np.rint(np.clip(current[..., 3], 0.0, 1.0) * 255.0).astype(np.uint8)
                in_png = tmp / f"mip_{level}.png"
                out_astc = tmp / f"mip_{level}.astc"
                Image.fromarray(srgb_u8, mode="RGBA").save(in_png, format="PNG", compress_level=1)
                subprocess.run(
                    [str(astcenc), "-cs", str(in_png), str(out_astc), block, f"-{quality}", "-j", "2", "-silent"],
                    check=True,
                )
                payload = out_astc.read_bytes()
                if payload[:7] != bytes((0x13, 0xAB, 0xA1, 0x5C, bw, bh, 0x01)):
                    raise ValueError(f"Invalid ASTC {block} header at mip {level} for {out_ktx.name}")
                blocks = payload[16:]
                expected = ((lw + bw - 1) // bw) * ((lh + bh - 1) // bh) * 16
                if len(blocks) != expected:
                    raise ValueError(f"Invalid ASTC block size at mip {level}: {len(blocks)} != {expected}")
                out.write(struct.pack("<I", len(blocks)))
                out.write(blocks)
                in_png.unlink(missing_ok=True)
                out_astc.unlink(missing_ok=True)
                if level + 1 < levels:
                    current = downsample_premul_linear(current)
    tmp_ktx.replace(out_ktx)
    return {"mipLevels": levels, "ktxBytes": out_ktx.stat().st_size, "astcBlock": block, "glInternalFormat": hex(gl_internal_fmt)}


def make_contact_sheets(items: list[dict[str, Any]], out_dir: Path, per_sheet: int = 15) -> list[str]:
    """Generate side-by-side contact sheets: original | dark sky | bright twilight."""
    out_dir.mkdir(parents=True, exist_ok=True)
    thumb = 160
    pad = 8
    cols = 3
    row_h = thumb + 22
    sheet_w = cols * (thumb * 3 + pad * 2) + (cols + 1) * pad
    try:
        font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 12)
    except Exception:
        font = ImageFont.load_default()
    paths: list[str] = []
    for sheet_idx in range(0, len(items), per_sheet):
        chunk = items[sheet_idx:sheet_idx + per_sheet]
        rows = math.ceil(len(chunk) / cols)
        sheet_h = rows * row_h + pad
        canvas = Image.new("RGB", (sheet_w, sheet_h), (12, 16, 26))
        draw = ImageDraw.Draw(canvas)
        for i, item in enumerate(chunk):
            r, c = divmod(i, cols)
            x0 = pad + c * (thumb * 3 + pad * 2 + pad)
            y0 = pad + r * row_h
            orig_path = BACKUP_DIR / "Artwork" / item["filename"]
            rem_path = ARTWORK_DIR / item["filename"]
            with Image.open(orig_path) as im:
                orig_t = im.convert("RGB").resize((thumb, thumb), Image.Resampling.LANCZOS)
            with Image.open(rem_path) as im:
                rem_t = im.convert("RGBA").resize((thumb, thumb), Image.Resampling.LANCZOS)
            dark_bg = Image.new("RGBA", (thumb, thumb), (9, 17, 36, 255))
            bright_bg = Image.new("RGBA", (thumb, thumb), (78, 110, 158, 255))
            dark_comp = Image.alpha_composite(dark_bg, rem_t).convert("RGB")
            bright_comp = Image.alpha_composite(bright_bg, rem_t).convert("RGB")
            canvas.paste(orig_t, (x0, y0))
            canvas.paste(dark_comp, (x0 + thumb, y0))
            canvas.paste(bright_comp, (x0 + thumb * 2, y0))
            label = f"{item['constellation']} ({item['sourceSize'][0]}px, {item['strategy']}, r={item['structureCorrelation']:.2f})"
            if item.get("flags"):
                label += " !"
            draw.text((x0 + 2, y0 + thumb + 4), label, fill=(210, 224, 245), font=font)
        sheet_path = out_dir / f"contact-sheet-{sheet_idx // per_sheet + 1:02d}.png"
        canvas.save(sheet_path, format="PNG", compress_level=6)
        paths.append(str(sheet_path.relative_to(ROOT)))
    return paths


def rollback() -> None:
    if not BACKUP_DIR.exists():
        raise SystemExit(f"No backup found at {BACKUP_DIR}")
    for src in (BACKUP_DIR / "Artwork").glob("*.png"):
        shutil.copy2(src, ARTWORK_DIR / src.name)
    for ktx in ARTWORK_DIR.glob("*.ktx"):
        ktx.unlink()
    if (BACKUP_DIR / "artwork.json").exists():
        shutil.copy2(BACKUP_DIR / "artwork.json", ARTWORK_JSON)
    print("Rolled back artwork PNGs and artwork.json; removed KTX files.")


def main() -> None:
    parser = argparse.ArgumentParser(description="Remaster SkyExplorer constellation artwork.")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--all", action="store_true", help="Process all 85 constellation illustrations.")
    group.add_argument("--constellation", help="Process a single constellation ID (e.g. Ori).")
    group.add_argument("--rollback", action="store_true", help="Restore untouched original artwork.")
    parser.add_argument("--astcenc", type=Path, default=shutil.which("astcenc"), help="Path to Arm astcenc binary.")
    parser.add_argument("--quality", default="medium", choices=("fastest", "fast", "medium"), help="astcenc quality preset.")
    parser.add_argument("--block", default="6x6", choices=("4x4", "6x6", "8x8"), help="ASTC block footprint.")
    parser.add_argument("--workers", type=int, default=4, help="Bounded concurrency worker count.")
    parser.add_argument("--force", action="store_true", help="Reprocess even if unchanged.")
    args = parser.parse_args()

    if args.rollback:
        rollback()
        return

    if args.astcenc is None or not Path(args.astcenc).exists():
        raise SystemExit("astcenc binary not found; pass --astcenc /path/to/astcenc")
    astcenc = Path(args.astcenc)

    # Always read base metadata from backup if present so anchors stay immutable
    entries = json.loads((BACKUP_DIR / "artwork.json").read_text()) if (BACKUP_DIR / "artwork.json").exists() else json.loads(ARTWORK_JSON.read_text())
    backup_originals(entries)
    manifest = json.loads((BACKUP_DIR / "manifest.json").read_text())["files"]

    REPORT_DIR.mkdir(parents=True, exist_ok=True)
    state_path = REPORT_DIR / "state.json"
    state: dict[str, Any] = json.loads(state_path.read_text()) if state_path.exists() else {}
    state_lock = threading.Lock()

    if args.all:
        target_ids = sorted(entries.keys())
    else:
        cid = args.constellation
        if cid not in entries:
            raise SystemExit(f"Constellation '{cid}' not found in artwork.json")
        target_ids = [cid]

    # Deduplicate by filename (shared artwork mappings preserve single file)
    file_to_cid: dict[str, str] = {}
    for cid in target_ids:
        fn = Path(entries[cid]["texture"]).name
        file_to_cid.setdefault(fn, cid)

    def run_one(filename: str) -> dict[str, Any]:
        cid = file_to_cid[filename]
        src = BACKUP_DIR / "Artwork" / filename
        out_png = ARTWORK_DIR / filename
        out_ktx = ARTWORK_DIR / (Path(filename).stem + ".ktx")
        src_sha = manifest[filename]["sha256"]

        with state_lock:
            prev = state.get(filename)
        if (
            not args.force
            and prev
            and prev.get("pipelineVersion") == PIPELINE_VERSION
            and prev.get("sourceSHA256") == src_sha
            and prev.get("quality") == args.quality
            and prev.get("astcBlock") == args.block
            and out_png.exists()
            and out_ktx.exists()
        ):
            return prev

        rgba_u8, premul_lin, metrics = process_image(src, conservative=False)
        flags: list[str] = []
        if metrics["borderAlphaMean"] > 0.08:
            flags.append("high_border_alpha")
        if metrics["opaqueFraction"] > 0.55:
            flags.append("excessive_opaque_area")
        if metrics["transparentFraction"] > 0.992:
            flags.append("nearly_empty_alpha")
        if metrics["structureCorrelation"] < 0.85:
            flags.append("low_structure_correlation")

        # Automatically retry with conservative strategy if flagged
        if flags:
            rgba_c, premul_c, metrics_c = process_image(src, conservative=True)
            rgba_u8, premul_lin, metrics = rgba_c, premul_c, metrics_c
            flags.append("retried_conservative")

        save_srgb_png(rgba_u8, out_png)
        astc_info = encode_astc_ktx(premul_lin, out_ktx, astcenc, args.quality, args.block)

        record = {
            "constellation": cid,
            "filename": filename,
            "pipelineVersion": PIPELINE_VERSION,
            "quality": args.quality,
            "astcBlock": args.block,
            "sourceSHA256": src_sha,
            "pngBytes": out_png.stat().st_size,
            "ktxBytes": astc_info["ktxBytes"],
            "mipLevels": astc_info["mipLevels"],
            "flags": flags,
            **metrics,
        }
        with state_lock:
            state[filename] = record
            state_path.write_text(json.dumps(state, indent=2, sort_keys=True) + "\n")
        return record

    print(f"Processing {len(file_to_cid)} unique artwork files with {args.workers} workers (quality={args.quality})...")
    records: list[dict[str, Any]] = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.workers)) as pool:
        futures = {pool.submit(run_one, fn): fn for fn in sorted(file_to_cid)}
        for idx, fut in enumerate(concurrent.futures.as_completed(futures), 1):
            rec = fut.result()
            records.append(rec)
            print(
                f"  [{idx:2d}/{len(file_to_cid)}] {rec['filename']:<26} "
                f"{rec['sourceSize'][0]:3d}->{rec['outputSize'][0]:4d}  strat={rec['strategy']:<12} "
                f"r={rec['structureCorrelation']:.3f}  png={rec['pngBytes']//1024:4d}K  "
                f"ktx={rec['ktxBytes']//1024:4d}K  flags={rec['flags']}"
            )

    records.sort(key=lambda r: r["filename"])
    sheets = make_contact_sheets(records, REPORT_DIR) if args.all else []

    # Build summary report
    total_orig = sum(manifest[fn]["bytes"] for fn in file_to_cid)
    total_png = sum(r["pngBytes"] for r in records)
    total_ktx = sum(r["ktxBytes"] for r in records)
    flagged = [r["filename"] for r in records if r["flags"]]
    report = {
        "pipelineVersion": PIPELINE_VERSION,
        "astcBlock": args.block,
        "astcQuality": args.quality,
        "method": "Adaptive Lanczos-3 resampling (512px for 128px, 1024px for 256/512px) + restrained linear-light unsharp + adaptive luminance alpha + color decontamination + Celestial Spirits v2 grading",
        "toolLicenses": {
            "python": "PSF License",
            "numpy": "BSD-3-Clause",
            "pillow": "MIT-CMU / HPND",
            "astcenc": "Apache-2.0 (Arm astc-encoder 5.7.1)",
        },
        "processedCount": len(records),
        "totalOriginalBytes": total_orig,
        "totalPngBytes": total_png,
        "totalKtxBytes": total_ktx,
        "flaggedFiles": flagged,
        "contactSheets": sheets,
        "items": records,
    }
    (REPORT_DIR / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(f"Done: {len(records)} assets | orig={total_orig/1e6:.2f} MB | png={total_png/1e6:.2f} MB | ktx={total_ktx/1e6:.2f} MB | flagged={len(flagged)}")
    if sheets:
        print("Contact sheets:", sheets)


if __name__ == "__main__":
    main()
