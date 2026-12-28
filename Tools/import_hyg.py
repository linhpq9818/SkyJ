#!/usr/bin/env python3
"""Convert official HYG v4.1 CSV or CSV.gz to a read-only SkyExplorer catalog."""
import argparse
import csv
import gzip
import hashlib
import math
import sqlite3
import tempfile
import unicodedata
from pathlib import Path
from contextlib import closing

ROOT = Path(__file__).resolve().parents[1]
SOURCE = "https://github.com/astronexus/HYG-Database/blob/main/hyg/CURRENT/hygdata_v41.csv"
LICENSE = "https://creativecommons.org/licenses/by-sa/4.0/"
HIP_CROSSMATCH = "HYG 118742 (HD 98231, HR 4375, Alula Australis A): HIP 55203A; original HYG hip blank. Source: https://simbad.u-strasbg.fr/simbad/sim-id?Ident=ksi+UMa+A&bibdisplay=none&protocol=html"
FIELDS = ("id", "hip", "hd", "hr", "proper", "bayer", "flam", "bf", "ra", "dec", "mag", "absmag", "ci", "spect", "dist", "con", "pmra", "pmdec", "comp", "comp_primary", "base")


def text(row, key):
    return row[key].strip() or None


def number(row, key):
    value = text(row, key)
    if value is None:
        return None
    result = float(value)
    return result if math.isfinite(result) else None


def identifier(row, key):
    value = text(row, key)
    if value is None:
        return None
    result = int(value)
    return result if result > 0 else None


def search_key(value):
    return "".join(c for c in unicodedata.normalize("NFKD", value.casefold()) if not unicodedata.combining(c) and not c.isspace())


def records(path):
    open_file = gzip.open if path.suffix == ".gz" else open
    with open_file(path, "rt", encoding="utf-8-sig", newline="") as stream:
        reader = csv.DictReader(stream)
        if not reader.fieldnames or not set(FIELDS).issubset(reader.fieldnames):
            raise ValueError("Input is missing required HYG v4.1 fields")
        for row in reader:
            hyg = int(row["id"])
            if hyg == 0 or (text(row, "proper") or "").casefold() == "sol":
                continue
            ra, dec, magnitude = (number(row, key) for key in ("ra", "dec", "mag"))
            if hyg < 0 or ra is None or dec is None or magnitude is None or not (0 <= ra < 24 and -90 <= dec <= 90):
                raise ValueError(f"Invalid required fields for HYG ID {hyg}")
            hip, hd, hr = (identifier(row, key) for key in ("hip", "hd", "hr"))
            # SIMBAD identifies the A component by both HD and HR; preserve the separate B component.
            if hyg == 118742 and hip is None and hd == 98231 and hr == 4375:
                hip = 55203
            distance = number(row, "dist")
            if distance is not None and not 0 < distance < 100000:
                distance = None
            name, bayer, flam, bf, spectral, constellation = (text(row, key) for key in ("proper", "bayer", "flam", "bf", "spect", "con"))
            aliases = [f"HYG {hyg}", name, bf, bayer, flam, f"{bayer} {constellation}" if bayer and constellation else None,
                       f"{flam} {constellation}" if flam and constellation else None]
            aliases += [f"{prefix} {value}" for prefix, value in (("HIP", hip), ("HD", hd), ("HR", hr)) if value is not None]
            a, d = math.radians(ra * 15), math.radians(dec)
            yield (hyg, hip, hd, hr, name, bayer, flam, bf, ra * 15, dec, magnitude,
                   number(row, "absmag"), number(row, "ci"), spectral, distance, constellation,
                   number(row, "pmra"), number(row, "pmdec"), text(row, "comp"), text(row, "comp_primary"), text(row, "base"),
                   math.cos(d) * math.cos(a), math.cos(d) * math.sin(a), math.sin(d),
                   "|" + "|".join(dict.fromkeys(search_key(alias) for alias in aliases if alias)) + "|")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path)
    parser.add_argument("--output", type=Path, default=ROOT / "Resources/App/Catalog/stars.sqlite")
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    sha = hashlib.sha256()
    with args.csv.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            sha.update(chunk)
    with tempfile.NamedTemporaryFile(dir=args.output.parent, suffix=".sqlite", delete=False) as temp:
        temporary = Path(temp.name)
    try:
        with closing(sqlite3.connect(temporary)) as db, db:
            db.executescript("""
                PRAGMA user_version = 2;
                CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
                CREATE TABLE stars (
                    hyg INTEGER PRIMARY KEY, hip INTEGER, hd INTEGER, hr INTEGER,
                    name TEXT, bayer TEXT, flam TEXT, bf TEXT, ra REAL NOT NULL, dec REAL NOT NULL, magnitude REAL NOT NULL,
                    absolute_magnitude REAL, color_index REAL, spectral_type TEXT, distance_parsecs REAL, constellation TEXT,
                    pmra REAL, pmdec REAL, component TEXT, component_primary TEXT, system_base TEXT,
                    x REAL NOT NULL, y REAL NOT NULL, z REAL NOT NULL, search_text TEXT NOT NULL,
                    id TEXT GENERATED ALWAYS AS ('HYG ' || hyg) VIRTUAL
                );
            """)
            db.executemany("INSERT INTO stars (hyg,hip,hd,hr,name,bayer,flam,bf,ra,dec,magnitude,absolute_magnitude,color_index,spectral_type,distance_parsecs,constellation,pmra,pmdec,component,component_primary,system_base,x,y,z,search_text) VALUES (" + ",".join("?" for _ in range(25)) + ")", records(args.csv))
            db.execute("CREATE INDEX stars_magnitude ON stars(magnitude)")
            count, named, constellations = db.execute("SELECT count(*), count(name), count(DISTINCT constellation) FROM stars").fetchone()
            # A full HYG v4.x catalog contains over 100,000 stellar entries and all 88 constellations.
            if count < 100000 or constellations != 88:
                raise ValueError("Source is incomplete; the full HYG v4.1 catalog is required")
            db.executemany("INSERT INTO metadata VALUES (?, ?)", [("version", "HYG v4.1"), ("epoch", "2000"), ("source", SOURCE),
                ("license", LICENSE), ("attribution", "David Nash / Astronexus, HYG Database v4.1"), ("source_sha256", sha.hexdigest()), ("star_count", str(count)), ("hip_crossmatch", HIP_CROSSMATCH)])
            if db.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
                raise ValueError("SQLite integrity check failed")
        temporary.chmod(0o644)
        temporary.replace(args.output)
        print(f"{count} stars; {named} named; {constellations} constellations; {args.output.stat().st_size} bytes")
        print("Retain HYG attribution and license. Regenerate the Xcode project to include the new resource.")
    finally:
        temporary.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
