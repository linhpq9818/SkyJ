#!/usr/bin/env python3
"""Import OpenNGC CC-BY-SA-4.0 NGC.csv and addendum.csv into a read-only app catalog."""
import argparse
import csv
import hashlib
import sqlite3
import re
from pathlib import Path

def angle(value, hours=False):
    sign = -1 if value.startswith("-") else 1
    a, b, c = map(float, value.lstrip("+-").split(":"))
    return sign * (a + b / 60 + c / 3600) * (15 if hours else 1)

def number(value):
    return float(value) if value else None

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("inputs", type=Path, nargs="+")
    args = parser.parse_args()
    temporary = args.output.with_suffix(".tmp")
    with sqlite3.connect(temporary) as db:
        db.executescript("""DROP TABLE IF EXISTS objects;
        CREATE TABLE objects(id TEXT PRIMARY KEY, name TEXT, type TEXT NOT NULL,
        ra REAL NOT NULL, dec REAL NOT NULL, constellation TEXT, magnitude REAL,
        major REAL, minor REAL, messier TEXT, aliases TEXT, sources TEXT, distance_ly REAL);
        CREATE INDEX object_magnitude ON objects(magnitude);
        CREATE INDEX object_constellation ON objects(constellation);
        CREATE INDEX object_messier ON objects(messier);""")
        duplicates = []
        for path in args.inputs:
            with path.open(encoding="utf-8-sig", newline="") as source:
                for row in csv.DictReader(source, delimiter=";"):
                    if row["Type"] == "Dup":
                        duplicates.append(row)
                        continue
                    if not row["RA"] or not row["Dec"] or (row["Type"] in {"NonEx", "*", "**", "Other"} and not row["M"]):
                        continue
                    db.execute("INSERT OR REPLACE INTO objects VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)", (
                        row["Name"], row["Common names"] or None, row["Type"], angle(row["RA"], True),
                        angle(row["Dec"]), row["Const"], number(row["V-Mag"]), number(row["MajAx"]),
                        number(row["MinAx"]), row["M"] or None, ",".join([row["Identifiers"],*("NGC"+x for x in row["NGC"].split(",") if x),*("IC"+x for x in row["IC"].split(",") if x)]), row["Sources"], None))
        # NASA Hubble Messier 102 uses NGC 5866; the historical identification is disputed.
        db.execute("UPDATE objects SET messier='102',distance_ly=44000000,sources=coalesce(sources,'')||'|M:NASA Hubble Messier 102' WHERE id='NGC5866' AND messier IS NULL")
        db.execute("CREATE TABLE IF NOT EXISTS aliases(alias TEXT NOT NULL, object_id TEXT NOT NULL, PRIMARY KEY(alias,object_id)) WITHOUT ROWID")
        db.execute("DELETE FROM aliases")
        for object_id, name, messier, aliases in db.execute("SELECT id,name,messier,aliases FROM objects").fetchall():
            terms = [object_id, name or "", *(aliases or "").split(",")]
            if messier:
                terms += ["M"+str(int(messier))]
            for prefix in ("NGC","IC"):
                if object_id.startswith(prefix):
                    terms.append(prefix + object_id[len(prefix):].lstrip("0"))
            for term in terms:
                key = "".join(term.lower().split())
                if key:
                    db.execute("INSERT OR IGNORE INTO aliases VALUES (?,?)",(key,object_id))
        for row in duplicates:
            for prefix in ("NGC","IC"):
                for entry in row[prefix].split(","):
                    if not entry: continue
                    target=prefix+entry.strip()
                    if db.execute("SELECT 1 FROM objects WHERE id=?",(target,)).fetchone():
                        alias=row["Name"]
                        matching=re.match(r"(NGC|IC)0*(\d+)(.*)",alias)
                        keys=[alias.lower()]
                        if matching: keys.append("".join(matching.groups()).lower())
                        db.executemany("INSERT OR IGNORE INTO aliases VALUES (?,?)",[(key,target) for key in keys])
        db.execute("CREATE TABLE IF NOT EXISTS metadata(key TEXT PRIMARY KEY,value TEXT NOT NULL)")
        db.execute("DELETE FROM metadata")
        db.executemany("INSERT INTO metadata VALUES (?,?)",[("epoch","2000"),("source","OpenNGC CC-BY-SA-4.0"),*(("sha256:"+path.name,hashlib.sha256(path.read_bytes()).hexdigest()) for path in args.inputs)])
        assert db.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
    temporary.replace(args.output)

if __name__ == "__main__":
    main()
