#!/usr/bin/env python3
"""Resolve the licensed HIP line definitions against a bundled real stellar catalog."""
import argparse
import hashlib
import json
import re
import sqlite3
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RESOURCE = ROOT / "Resources/App/Constellations/constellations.json"


def key(name):
    return "".join(c for c in unicodedata.normalize("NFD", name.lower()) if c.isalnum())


def read_patterns(path, by_name):
    patterns = {}
    current = None
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("* "):
            name = key(line[2:])
            if name in ("serpensa", "serpensb"):
                name = "serpens"
            current = by_name[name]
            patterns.setdefault(current, [])
        elif line.startswith("["):
            ids = json.loads(line)
            if current is None or any(not re.fullmatch(r"[0-9]+\*?", str(i)) for i in ids):
                raise ValueError(f"Invalid HIP path in {path}")
            ids = [f"HIP {int(str(i).rstrip('*'))}" for i in ids]
            patterns[current].extend({"first": a, "second": b} for a, b in zip(ids, ids[1:]) if a != b)
    return patterns


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lines", type=Path, default=ROOT / "Tools/StarCatalog/constellation_lines_iau.dat")
    parser.add_argument("--supplement", type=Path, default=ROOT / "Tools/StarCatalog/constellation_lines_supplement.dat")
    parser.add_argument("--catalog", type=Path, default=ROOT / "Resources/App/Catalog/stars.sqlite")
    args = parser.parse_args()
    data = json.loads(RESOURCE.read_text())
    constellations = data["constellations"]
    by_name = {key(c["latinName"]): c["id"] for c in constellations}
    patterns = read_patterns(args.lines, by_name)
    for ident, lines in read_patterns(args.supplement, by_name).items():
        if not patterns.get(ident):
            patterns[ident] = lines
    if len(constellations) != 88 or any(not patterns.get(c["id"]) for c in constellations):
        raise ValueError("Expected a line definition for every IAU constellation")
    for c in constellations:
        c["segments"] = patterns[c["id"]]
    if args.catalog.exists() and args.catalog.suffix == ".sqlite":
        with sqlite3.connect(f"{args.catalog.resolve().as_uri()}?mode=ro", uri=True) as db:
            rows = db.execute("SELECT id, hip, hr FROM stars").fetchall()
    else:
        fallback = ROOT / "Resources/App/Catalog/stars.json"
        rows = [(s["id"], s.get("hip"), s.get("hr")) for s in json.loads(fallback.read_text())["stars"]]
    available = {row[0] for row in rows} | {f"HIP {row[1]}" for row in rows if row[1]} | {f"HR {row[2]}" for row in rows if row[2]}
    required = {v for c in constellations for seg in c["segments"] for v in seg.values()}
    missing = required - available
    complete = sum(all(v in available for seg in c["segments"] for v in seg.values()) for c in constellations)
    fallback_complete = sum(bool(c["fallbackSegments"]) and all(v in available for seg in c["fallbackSegments"] for v in seg.values()) for c in constellations)
    temporary = RESOURCE.with_suffix(".tmp")
    data["source"] = "IAU chart figures by Alan MacRobert et al.; HIP transcription and Mensa/Microscopium supplements by Dominic Ford (2015–2025)"
    data["sourceSHA256"] = {"iau": hashlib.sha256(args.lines.read_bytes()).hexdigest(), "supplement": hashlib.sha256(args.supplement.read_bytes()).hexdigest()}
    temporary.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n")
    temporary.replace(RESOURCE)
    print(f"{len(constellations)} metadata records; {len(patterns)} line definitions; {complete} full definitions resolved; {fallback_complete} archived patterns resolved; {len(missing)} unique missing HIP endpoints")


if __name__ == "__main__":
    main()
