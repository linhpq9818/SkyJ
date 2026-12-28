#!/usr/bin/env python3
"""Validate a downloaded CelesTrak OMM JSON file and produce an offline seed cache."""
import argparse
import datetime
import json
import math
from pathlib import Path
parser=argparse.ArgumentParser()
parser.add_argument("source",type=Path)
parser.add_argument("output",type=Path)
args=parser.parse_args()
values=[]
for row in json.loads(args.source.read_text()):
    epoch=datetime.datetime.fromisoformat(row["EPOCH"].removesuffix("Z")).replace(tzinfo=datetime.timezone.utc).timestamp()-978307200
    fields={key:float(row[source]) for key,source in {
        "meanMotion":"MEAN_MOTION","eccentricity":"ECCENTRICITY","inclination":"INCLINATION","raan":"RA_OF_ASC_NODE",
        "argumentOfPerigee":"ARG_OF_PERICENTER","meanAnomaly":"MEAN_ANOMALY","bstar":"BSTAR",
        "ndot":"MEAN_MOTION_DOT","nddot":"MEAN_MOTION_DDOT"}.items()}
    assert all(math.isfinite(x) for x in fields.values()) and 0<fields["meanMotion"]<=20 and 0<=fields["eccentricity"]<1 and 0<=fields["inclination"]<=180
    values.append(dict(id=int(row["NORAD_CAT_ID"]),name=row["OBJECT_NAME"],epoch=epoch,**fields))
assert values and len({x["id"] for x in values})==len(values)
args.output.write_text(json.dumps({"downloaded":datetime.datetime.now(datetime.timezone.utc).timestamp()-978307200,"orbits":values},separators=(",",":")))
