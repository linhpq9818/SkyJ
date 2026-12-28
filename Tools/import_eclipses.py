#!/usr/bin/env python3
"""Convert NASA five-millennium century catalogs from TD to approximate UT."""
import argparse
from datetime import datetime, timezone, timedelta
import html
import json
import re
from pathlib import Path
parser = argparse.ArgumentParser()
parser.add_argument("output", type=Path)
parser.add_argument("catalogs", nargs="+", type=Path)
args = parser.parse_args()
rows = {}
for path in args.catalogs:
    kind = "solar" if "SE" in path.name else "lunar"
    for line in path.read_text(encoding="latin-1").splitlines():
        plain = html.unescape(re.sub(r"<[^>]+>", "", line)).strip()
        match = re.match(r"^(\d{5})\s+(\d{4} [A-Z][a-z]{2} \d{1,2})\s+(\d\d:\d\d:\d\d)\s+(-?\d+)\s+-?\d+\s+\d+\s+([APTHN]\S*)\s", plain)
        if not match:
            continue
        identifier, day, time, delta, classification = match.groups()
        if not 1900 <= int(day[:4]) <= 2100: continue
        instant = datetime.strptime(day+" "+time, "%Y %b %d %H:%M:%S").replace(tzinfo=timezone.utc)-timedelta(seconds=int(delta))
        key = kind+"."+identifier
        rows[key] = {"key":key,"kind":kind,"type":classification[0],"unix":instant.timestamp()}
assert len(rows) == 913, len(rows)
args.output.write_text(json.dumps(sorted(rows.values(),key=lambda x:x["unix"]),separators=(",",":")))
