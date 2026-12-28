"""Makes numbered test photos in a few folders: testphotos.py DIR"""
import os, random, sys
from PIL import Image, ImageDraw, ImageFont

root = sys.argv[1]
random.seed(1)
try:
    big = ImageFont.truetype('/System/Library/Fonts/Helvetica.ttc', 600)
    small = ImageFont.truetype('/System/Library/Fonts/Helvetica.ttc', 120)
except OSError:
    big = small = ImageFont.load_default()
n = 0
for folder, count in [('', 6), ('2025/旅行 京都', 9), ('2025/family', 7), ('2026/01', 8), ('2026/02', 6), ('.hidden', 2)]:
    os.makedirs(os.path.join(root, folder), exist_ok=True)
    for _ in range(count):
        n += 1
        w, h = random.choice([(4032, 3024), (3024, 4032), (4000, 2250)])
        im = Image.new('RGB', (w, h), tuple(random.randint(40, 200) for _ in range(3)))
        dr = ImageDraw.Draw(im)
        for _ in range(40):
            x, y = random.randint(0, w), random.randint(0, h)
            dr.ellipse((x, y, x + random.randint(100, 600), y + random.randint(100, 600)),
                       fill=tuple(random.randint(0, 255) for _ in range(3)))
        dr.text((w / 2, h / 2), str(n), font=big, fill='white', anchor='mm', stroke_width=12, stroke_fill='black')
        dr.text((w / 2, h / 2 + 450), folder or 'top', font=small, fill='white', anchor='mm', stroke_width=6, stroke_fill='black')
        im.save(os.path.join(root, folder, f'IMG_{n:04d}.jpg'), quality=90)
with open(os.path.join(root, 'notes.txt'), 'w') as f:
    f.write('not a photo\n')
