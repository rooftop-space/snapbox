#!/usr/bin/env python3
"""흰 배경 위에 그려진 아이콘 그림(버택스 시안)을 macOS 앱 아이콘으로 만든다.
사용: python3 icon_from_png.py icon_vertex/v2_3d.png   →  AppIcon.icns, icon_preview.png
"""
import os, shutil, subprocess, sys
from PIL import Image, ImageDraw

SRC = sys.argv[1]
BODY, RADIUS, CANVAS, SS = 824, 186, 1024, 4  # macOS 규격: 1024 안에 824 몸통

im = Image.open(SRC).convert("RGB")
# 어두운 몸통만 찾는다 (흰 배경과 옅은 그림자는 제외)
gray = im.convert("L")
l, t, r, b = gray.point(lambda v: 255 if v < 110 else 0).getbbox()
# 몸통이 어두우면 그 테두리 줄이 거의 다 어둡다. 아니면 밝은 몸통(유리 시안)이라 흰색이 아닌 곳으로 다시 찾는다.
edge = gray.crop((l, t + (b - t) // 2, l + 4, t + (b - t) // 2 + 1)).getextrema()[1]
if edge > 110 or (r - l) < im.width * 0.7:
    l, t, r, b = gray.point(lambda v: 255 if v < 247 else 0).getbbox()
side = max(r - l, b - t)
cx, cy = (l + r) / 2, (t + b) / 2
inset = side * 0.012  # 가장자리의 흐린 테두리를 살짝 잘라낸다
half = side / 2 - inset
body = im.crop((round(cx - half), round(cy - half), round(cx + half), round(cy + half))).resize((BODY, BODY), Image.LANCZOS)

mask = Image.new("L", (BODY * SS, BODY * SS), 0)
ImageDraw.Draw(mask).rounded_rectangle((0, 0, BODY * SS - 1, BODY * SS - 1), RADIUS * SS, fill=255)
mask = mask.resize((BODY, BODY), Image.LANCZOS)

icon = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
off = (CANVAS - BODY) // 2
icon.paste(body, (off, off), mask)
icon.save("icon_preview.png")

iconset = "AppIcon.iconset"
shutil.rmtree(iconset, ignore_errors=True)
os.makedirs(iconset)
for base in (16, 32, 128, 256, 512):
    icon.resize((base, base), Image.LANCZOS).save(f"{iconset}/icon_{base}x{base}.png")
    icon.resize((base * 2, base * 2), Image.LANCZOS).save(f"{iconset}/icon_{base}x{base}@2x.png")
subprocess.check_call(["iconutil", "-c", "icns", iconset, "-o", "AppIcon.icns"])
shutil.rmtree(iconset)
print("완성: AppIcon.icns  (몸통 찾은 자리:", (l, t, r, b), ")")
