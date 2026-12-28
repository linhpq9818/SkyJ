"""Export offline tracing guides. Run with Python 3 and Pillow, outside the app.
Usage: python3 Tools/export_artwork_references.py [output_directory]
"""
import argparse
import json
import math
import shutil
import sqlite3
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "Resources/App"
FIGURES = RESOURCES / "Constellations"
TARGETS = ("Cyg", "Ori", "Leo", "Gem", "Sco")
SIZE = 2048
SCALE = 3


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    x, y, z = a
    i, j, k = b
    return y*k - z*j, z*i - x*k, x*j - y*i


def projection(anchors, stars):
    """Invert SkyArtworkGeometry's normalized barycentric direction.

    The three columns are the renderer's unit HIP vectors. Solving for
    their weights and dividing by the sum cancels the normalization.
    """
    a, b, c = (stars[p["starID"]]["vector"] for p in anchors)
    rows = cross(b, c), cross(c, a), cross(a, b)
    det = dot(a, rows[0])
    if abs(det) <= 1e-8:
        raise ValueError("Degenerate HIP directions")

    def project(direction):
        weights = [dot(row, direction) for row in rows]
        total = sum(weights)
        if total / det <= 0:
            raise ValueError("Direction behind the artwork plane")
        return tuple(sum(w * p[axis] for w, p in zip(weights, anchors)) / total
                     for axis in ("u", "v"))

    return project


def arc(a, b):
    """ConstellationRenderer.arc: great-circle chords with trimmed tips."""
    angle = math.acos(max(-1, min(1, dot(a, b))))
    gap = min(angle * 0.1, math.radians(0.10))
    count = math.ceil(angle / math.radians(2))
    for i in range(count + 1):
        t = gap + (angle - 2 * gap) * i / count
        yield tuple((x * math.sin(angle - t) + y * math.sin(t)) / math.sin(angle)
                    for x, y in zip(a, b))


def catalog(ids):
    db = (RESOURCES / "Catalog/stars.sqlite").as_uri() + "?mode=ro"
    with sqlite3.connect(db, uri=True) as conn:
        conn.row_factory = sqlite3.Row
        hip = [int(key[4:]) for key in ids]
        sql = "SELECT hip,name,bayer,magnitude,x,y,z FROM stars WHERE hip IN (" + ",".join("?" * len(hip)) + ") ORDER BY magnitude,hyg"
        result = {}
        for row in conn.execute(sql, hip):
            key = f"HIP {row['hip']}"
            result.setdefault(key, dict(row, vector=(row["x"], row["y"], row["z"])))
    if ids - result.keys():
        raise ValueError(f"Missing catalog entries: {ids - result.keys()}")
    return result


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")


def pixels(uv):
    return tuple(x * SIZE for x in uv)


def draw_guides(folder, points, paths, anchors, stars):
    image = Image.new("RGBA", (SIZE * SCALE,) * 2)
    draw = ImageDraw.Draw(image)
    for path in paths:
        line = [(x*SCALE, y*SCALE) for x, y in path]
        draw.line(line, fill="#10203c", width=7*SCALE)
        draw.line(line, fill="#72cdff", width=3*SCALE)
    for key, (x, y) in points.items():
        x, y = x*SCALE, y*SCALE
        radius = max(5, min(13, 10 - stars[key]["magnitude"])) * SCALE
        draw.ellipse((x-radius, y-radius, x+radius, y+radius), fill="white",
                     outline="#10203c", width=2*SCALE)
    for anchor in anchors:
        x, y = (v*SCALE for v in points[anchor["starID"]])
        for radius, color, width in [(25, "#142138", 7), (25, "#ffbd47", 3)]:
            r = radius * SCALE
            draw.ellipse((x-r, y-r, x+r, y+r), outline=color, width=width*SCALE)
        for dx, dy in [(0, 1), (0, -1), (1, 0), (-1, 0)]:
            draw.line((x+dx*21*SCALE, y+dy*21*SCALE, x+dx*34*SCALE, y+dy*34*SCALE),
                      fill="#ffbd47", width=3*SCALE)

    def save(name):
        guide = image.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
        assert guide.getchannel("A").getextrema() == (0, 255)
        guide.save(folder / name)

    save("alignment-clean.png")
    font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 30*SCALE)
    for anchor in anchors:
        key = anchor["starID"]
        x, y = (v*SCALE for v in points[key])
        name = stars[key]["name"] or stars[key]["bayer"]
        label = key + ("  ·  " + name if name else "")
        width = draw.textlength(label, font=font) + 24*SCALE
        left = x + 42*SCALE if x + 52*SCALE + width <= SIZE*SCALE else x - 42*SCALE - width
        top = max(8*SCALE, min(y - 22*SCALE, (SIZE-52)*SCALE))
        draw.rounded_rectangle((left, top, left+width, top+44*SCALE), radius=8*SCALE,
                               fill="#0a162bf2", outline="#ffbd47", width=2*SCALE)
        draw.text((left + 12*SCALE, top + 22*SCALE), label, font=font, fill="white", anchor="lm")
    save("alignment.png")


def export(folder, definition, art):
    folder.mkdir(parents=True, exist_ok=True)
    source = FIGURES / art["texture"]
    shutil.copy2(source, folder / "original.png")
    with Image.open(source) as image:
        image.resize((SIZE, SIZE), Image.Resampling.LANCZOS).save(folder / "artwork.png")
    anchors = art["anchors"]
    segments = definition["segments"]
    ids = {s[k] for s in segments for k in ("first", "second")} | {p["starID"] for p in anchors}
    stars = catalog(ids)
    project = projection(anchors, stars)
    points = {k: pixels(project(s["vector"])) for k, s in stars.items()}
    metadata = []
    for p in anchors:
        key = p["starID"]
        x, y = pixels((p["u"], p["v"]))
        if math.dist(points[key], (x, y)) > 1e-6:
            raise ValueError(f"Anchor mismatch: {key}")
        points[key] = x, y
        metadata.append({**p, "name": stars[key]["name"], "bayer": stars[key]["bayer"],
                         "pixelX": x, "pixelY": y})
    paths = []
    for segment in segments:
        a, b = (stars[segment[k]]["vector"] for k in ("first", "second"))
        paths.append([pixels(project(p)) for p in arc(a, b)])
    draw_guides(folder, points, paths, anchors, stars)
    key = definition["id"]
    write_json(folder / "anchors.json", {"id": key, "canvas": [SIZE, SIZE], "origin": "top-left",
                                        "anchors": metadata})
    write_json(folder / "replacement.json", {key: {
        "texture": "Artwork/" + source.stem + "-custom.png", "anchors": anchors,
        "blendMode": "alpha", "opacity": 1.0, "luminanceReveal": True
    }})
    write_json(folder / "geometry.json", {
        "id": key, "stars": {k: dict(zip(("u", "v"), project(s["vector"]))) for k, s in stars.items()},
        "segments": [{**segment, "uv": [[x / SIZE, y / SIZE] for x, y in path]}
                     for segment, path in zip(segments, paths)]
    })
    outside = [k for k, pos in points.items() if not all(0 <= x <= SIZE for x in pos)]
    print(folder.name, len(segments), "segments;", len(points), "stars; outside canvas:", outside)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path, nargs="?", default=ROOT / "Exports/ArtworkReferences")
    output = parser.parse_args().output.resolve()
    if RESOURCES in output.parents or output == RESOURCES:
        parser.error("Choose an output outside the application resources")
    definitions = {d["id"]: d for d in json.loads((FIGURES / "constellations.json").read_text())["constellations"]}
    artwork = json.loads((FIGURES / "artwork.json").read_text())
    output.mkdir(parents=True, exist_ok=True)
    for key in TARGETS:
        definition = definitions[key]
        export(output / definition["latinName"], definition, artwork[key])
    for name in ("ARTWORK-ATTRIBUTION.txt", "CONSTELLATION-ATTRIBUTION.txt", "CONSTELLATION-GPL-3.0.txt"):
        shutil.copy2(FIGURES / name, output / name)


if __name__ == "__main__":
    main()
