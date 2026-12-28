#!/usr/bin/env python3
"""Download unmodified Johan Meuris FAL artwork and convert verified Stellarium HIP anchors."""
import argparse
import concurrent.futures
import json
import pathlib
import struct
import urllib.request
parser=argparse.ArgumentParser()
parser.add_argument("index",type=pathlib.Path)
parser.add_argument("directory",type=pathlib.Path)
parser.add_argument("output",type=pathlib.Path)
parser.add_argument("--base",default="https://raw.githubusercontent.com/Stellarium/stellarium/master/skycultures/modern/")
args=parser.parse_args()
args.directory.mkdir(parents=True,exist_ok=True)
definitions=json.loads(args.index.read_text())["constellations"]
def convert(row):
    image=row.get("image")
    if not image:return None
    source=image["file"]
    file=args.directory/pathlib.Path(source).name
    if not file.exists():
        with urllib.request.urlopen(args.base+source,timeout=45) as response:
            data=response.read()
        assert data[:8]==b"\x89PNG\r\n\x1a\n"
        file.write_bytes(data)
    data=file.read_bytes()
    width,height=struct.unpack(">II",data[16:24])
    assert [width,height]==image["size"] and len(image["anchors"])==3
    anchors=[]
    for anchor in image["anchors"]:
        x,y=anchor["pos"]
        assert 0<=x<=width and 0<=y<=height and anchor["hip"]>0
        anchors.append(dict(starID="HIP "+str(anchor["hip"]),u=x/width,v=y/height))
    return row["id"].split()[-1],dict(texture="Artwork/"+file.name,anchors=anchors)
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    rows=list(pool.map(convert,definitions))
result=dict(x for x in rows if x)
assert len(result)==85
args.output.write_text(json.dumps(result,separators=(",",":")))
