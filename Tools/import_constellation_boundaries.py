#!/usr/bin/env python3
"""Derive IAU boundary segments from Roman (1987) B1875 membership intervals.

The declination-ordered rectangular regions are partitioned on all distinct
RA/declination thresholds. An edge exists only where adjoining cell membership
differs. Output retains B1875 coordinates; the renderer samples the small-circle
segments before applying its B1875-to-J2000 rotation.
"""
import argparse
import collections
import json
from pathlib import Path
parser=argparse.ArgumentParser()
parser.add_argument("source",type=Path)
parser.add_argument("output",type=Path)
args=parser.parse_args()
rows=[]
for line in args.source.read_text().splitlines():
    parts=line.split()
    if len(parts)==4 and not line.startswith("#"):
        rows.append((float(parts[0]),float(parts[1]),float(parts[2]),parts[3]))
ra=sorted({0.,24.,*(x for row in rows for x in row[:2])})
dec=sorted({-90.,90.,*(row[2] for row in rows)})
def member(a,d):
    return next(c for lo,hi,min_dec,c in rows if lo<=a<hi and d>=min_dec)
cells=[[member((ra[i]+ra[i+1])/2,(dec[j]+dec[j+1])/2) for i in range(len(ra)-1)] for j in range(len(dec)-1)]
edges=collections.defaultdict(list)
def emit(c1,c2,a,b):
    if c1==c2:return
    line={"points":[{"raDegrees":a[0]*15,"decDegrees":a[1]},{"raDegrees":b[0]*15,"decDegrees":b[1]}]}
    for c in (c1,c2):edges[c].append(line)
# merge consecutive cells with the same membership pair on a common boundary
for i in range(len(ra)-1):
    j=0
    while j<len(cells):
        pair=(cells[j][i-1],cells[j][i])
        end=j+1
        while end<len(cells) and (cells[end][i-1],cells[end][i])==pair:end+=1
        emit(*pair,(ra[i],dec[j]),(ra[i],dec[end]))
        j=end
for j in range(1,len(dec)-1):
    i=0
    while i<len(ra)-1:
        pair=(cells[j-1][i],cells[j][i])
        end=i+1
        while end<len(ra)-1 and (cells[j-1][end],cells[j][end])==pair:end+=1
        emit(*pair,(ra[i],dec[j]),(ra[end],dec[j]))
        i=end
assert len(edges)==88
args.output.write_text(json.dumps(edges,separators=(",",":")))
