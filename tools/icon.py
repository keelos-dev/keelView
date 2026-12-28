"""Draws the app icon (a photo on the keel teal tile): icon.py OUT.png  (needs Pillow)"""
import sys
from PIL import Image, ImageDraw

S = 4  # drawn large, then scaled down for smooth edges
N = 1024 * S
top, bottom = (0x16, 0x87, 0x8b), (0x0d, 0x6b, 0x6f)
im = Image.new('RGB', (N, N))
dr = ImageDraw.Draw(im)
for y in range(N):
    t = y / (N - 1)
    dr.line([(0, y), (N, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))

def box(x0, y0, x1, y1):
    return [x0 * S, y0 * S, x1 * S, y1 * S]

# The photo: a light card, and inside it a sky with a sun and two hills.
dr.rounded_rectangle(box(182, 252, 842, 772), radius=64 * S, fill=(0xe4, 0xea, 0xed))
inner = Image.new('RGB', (N, N), (0xbf, 0xe3, 0xe4))
di = ImageDraw.Draw(inner)
di.ellipse(box(610, 330, 730, 450), fill=(0xff, 0xd4, 0x6b))
di.polygon([(c[0] * S, c[1] * S) for c in [(150, 760), (420, 420), (640, 760)]], fill=(0x16, 0x87, 0x8b))
di.polygon([(c[0] * S, c[1] * S) for c in [(430, 760), (650, 520), (880, 760)]], fill=(0x0d, 0x6b, 0x6f))
mask = Image.new('L', (N, N), 0)
ImageDraw.Draw(mask).rounded_rectangle(box(222, 292, 802, 732), radius=34 * S, fill=255)
im.paste(inner, (0, 0), mask)
im.resize((1024, 1024), Image.LANCZOS).save(sys.argv[1])
