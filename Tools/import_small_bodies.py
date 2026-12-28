#!/usr/bin/env python3
"""Fetch selected JPL SBDB elliptic elements sequentially and produce a validated cache seed."""
import argparse
import datetime
import json
import math
import urllib.parse
import urllib.request
from pathlib import Path
parser = argparse.ArgumentParser()
parser.add_argument("output", type=Path)
parser.add_argument("designations", nargs="+")
args = parser.parse_args()
results = []
jd = datetime.datetime.now(datetime.timezone.utc).timestamp()/86400+2440587.5
def horizons(obj, values):
    command = "DES="+obj["des"]+";CAP;NOFRAG" if obj["kind"].startswith("c") else "DES="+obj["spkid"]+";"
    params = {"format":"json","COMMAND":"'"+command+"'","MAKE_EPHEM":"'YES'","EPHEM_TYPE":"'ELEMENTS'","CENTER":"'500@10'","TLIST":"'"+str(jd)+"'","REF_PLANE":"'ECLIPTIC'","OUT_UNITS":"'AU-D'","CSV_FORMAT":"'YES'","OBJ_DATA":"'NO'"}
    with urllib.request.urlopen("https://ssd.jpl.nasa.gov/api/horizons.api?"+urllib.parse.urlencode(params),timeout=30) as response:
        result=json.load(response)["result"]
    assert "Ecliptic of J2000.0" in result and "$$SOE" in result
    row=result.split("$$SOE")[1].split("$$EOE")[0].strip().split(",")
    epoch,e,i,om,w,n,ma,a=[float(row[index]) for index in [0,2,4,5,6,8,9,11]]
    assert 0<=e<1 and a>0
    return epoch,dict(e=e,i=i,om=om,w=w,n=n,ma=ma,a=a)

for designation in args.designations:
    url = "https://ssd-api.jpl.nasa.gov/sbdb.api?" + urllib.parse.urlencode({"sstr":designation,"full-prec":"true"})
    try:
        with urllib.request.urlopen(url, timeout=30) as response:
            data = json.load(response)
        assert data["signature"]["version"] == "1.3"
        obj, orbit = data["object"], data["orbit"]
        assert orbit["equinox"] == "J2000"
        e = {x["name"]:float(x["value"]) for x in orbit["elements"] if x["name"] in {"e","a","i","om","w","ma","n"}}
        assert all(math.isfinite(x) for x in e.values()) and 0 <= e["e"] < 1 and e["a"] > 0 and e["n"] > 0
        try:
            epoch,e=horizons(obj,e)
            solution="Horizons / "+orbit["orbit_id"]
        except Exception:
            epoch=float(orbit["epoch"])
            solution=orbit["orbit_id"]
        results.append(dict(id=obj["spkid"],name=obj["fullname"],classification=obj["orbit_class"]["name"],
            epochTDB=epoch,solution=solution,eccentricity=e["e"],semimajorAxis=e["a"],
            inclination=e["i"],node=e["om"],argument=e["w"],meanAnomaly=e["ma"],meanMotion=e["n"],
            nearEarth=obj.get("neo",False),comet=obj["kind"].startswith("c"),conditionCode=orbit.get("condition_code"),
            downloaded=datetime.datetime.now(datetime.timezone.utc).timestamp()-978307200))
        print(designation, obj["fullname"], orbit["epoch"])
    except Exception as error:
        print(designation, error)
assert results
args.output.write_text(json.dumps(results,separators=(",",":")))
