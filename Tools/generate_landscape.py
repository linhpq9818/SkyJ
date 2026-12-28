"""Generate SkyExplorer's original illustrative meadow and ridge masks.

Run with Pillow and Arm astcenc. No external images or geographic data.
The maps contain linear material weights, never baked illumination or opacity.
"""
import math
from pathlib import Path
import random
import struct
import subprocess
import sys
import tempfile
from PIL import Image, ImageDraw

OUTPUT = Path(__file__).resolve().parents[1] / "Resources/App"
rng = random.Random(73159)


def noise(size, cells):
    """Repeatable bicubic noise with wrapped neighbors at each boundary."""
    tile = Image.frombytes("L", (cells, cells), rng.randbytes(cells * cells))
    padded = Image.new("L", (cells * 3, cells * 3))
    for y in range(3):
        for x in range(3):
            padded.paste(tile, (x * cells, y * cells))
    return padded.resize((size, size), Image.Resampling.BICUBIC,
                         box=(cells, cells, 2 * cells, 2 * cells))


def meadow():
    size = 1024
    soil = Image.blend(noise(size, 32), noise(size, 128), 0.55)
    soil = Image.blend(soil, noise(size, 512), 0.42)
    grass = Image.blend(noise(size, 8), noise(size, 64), 0.36)
    grass = grass.point(lambda p: min(255, max(0, 2 * p - 95)))
    stones = Image.new("L", (size, size))
    blades, rocks = ImageDraw.Draw(grass), ImageDraw.Draw(stones)

    def copies(x, y, radius):
        for dx in (0, -size, size):
            for dy in (0, -size, size):
                if -radius <= x + dx <= size + radius and -radius <= y + dy <= size + radius:
                    yield x + dx, y + dy

    for _ in range(18000):
        x, y = rng.randrange(size), rng.randrange(size)
        if rng.randrange(240) > grass.getpixel((x, y)):
            continue
        length = rng.uniform(2, 10)
        angle = rng.random() * math.tau
        dx, dy = length * math.cos(angle), length * math.sin(angle)
        for a, b in copies(x, y, 14):
            blades.line((a, b, a + dx, b + dy), fill=245, width=2)
            blades.line((a, b, a + dx * 0.6, b + dy * 0.6), fill=45)
    for _ in range(350):
        x, y = rng.randrange(size), rng.randrange(size)
        w, h = rng.uniform(1.5, 8), rng.uniform(1.5, 5)
        for a, b in copies(x, y, 12):
            rocks.ellipse((a-w, b-h, a+w, b+h), fill=75)
            rocks.ellipse((a-w, b-h, a+w*0.7, b+h*0.6), fill=165)
            rocks.ellipse((a-w*0.8, b-h*0.8, a+w*0.3, b+h*0.1), fill=230)
    return Image.merge("RGB", (soil, grass, stones))


def ridge():
    # Top +0.08, bottom -0.10 in sine of elevation, matching skyGroundFragment.
    width, height = 4096, 256
    def row(elevation):
        return (0.08 - elevation) * height / 0.18

    def profile(frequencies):
        waves = [(n, amp, rng.random() * math.tau) for n, amp in frequencies]
        return [sum(amp * math.sin(n * x * math.tau / width + phase) for n, amp, phase in waves)
                for x in range(width)]

    hills = profile([(3,.011), (5,.009), (9,.006), (13,.004), (23,.002), (53,.001), (103,.0005)])
    treeLine = profile([(4,.007), (7,.006), (22,.004), (47,.0025), (119,.001)])
    far, trees, bushes = [Image.new("L", (width, height)) for _ in range(3)]
    f, t, b = [ImageDraw.Draw(layer) for layer in (far, trees, bushes)]
    for x in range(width):
        f.line((x, row(.032 + hills[x]), x, height), fill=255)
        t.line((x, row(.004 + treeLine[x]), x, height), fill=255)

    for _ in range(1650):
        x = rng.randrange(width)
        base = row(.004 + treeLine[x]) + 6
        h = rng.uniform(6, 29)
        w = rng.uniform(1.5, 5.5)
        for a in (x, x-width, x+width):
            if not -10 < a < width+10:
                continue
            t.line((a, base, a, base-h), fill=255)
            for i in range(8):
                y = base - h * (0.2 + i * .1)
                span = w * (1 - .1 * i)
                t.polygon([(a, y-h*.25), (a-span, y), (a+span, y)], fill=255)
    for _ in range(43):
        x = rng.randrange(width)
        base = row(rng.uniform(-.083,-.055))
        for _ in range(26):
            dx, dy = rng.uniform(-19,19), rng.uniform(-35,-4)
            radius = rng.uniform(2,10)
            for a in (x, x-width, x+width):
                if -32 < a < width+32:
                    b.ellipse((a+dx-radius,base+dy-radius,a+dx+radius,base+dy+radius),fill=255)
                    b.line((a+dx,base+dy,a+dx*.85,base),fill=255,width=4)
    return Image.merge("RGB", (far, trees, bushes))


def encode(image, name, encoder):
    w, h = image.size
    levels = max(w,h).bit_length()
    header = b"\xabKTX 11\xbb\r\n\x1a\n" + struct.pack(
        "<13I", 0x04030201, 0, 1, 0, 0x93B4, 0x1908, w, h, 0, 0, 1, levels, 0)
    with tempfile.TemporaryDirectory() as tmp, (OUTPUT / (name + ".ktx")).open("wb") as out:
        out.write(header)
        src, dst = Path(tmp)/"level.png", Path(tmp)/"level.astc"
        for _ in range(levels):
            image.save(src)
            subprocess.run([encoder, "-cl", str(src), str(dst), "6x6", "-medium", "-silent"], check=True)
            data = dst.read_bytes()[16:]
            assert len(data) == 16 * math.ceil(image.width/6) * math.ceil(image.height/6)
            out.write(struct.pack("<I",len(data)))
            out.write(data)
            image = image.resize((max(1,image.width//2), max(1,image.height//2)), Image.Resampling.BOX)


if __name__ == "__main__":
    encode(meadow(), "meadow", sys.argv[1])
    encode(ridge(), "ridge", sys.argv[1])
