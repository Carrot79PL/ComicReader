# Generuje AppIcon.icns (wariant 3): pop-artowy komiks – żółte tło z półtonem, wybuchowa chmurka, dymek z „?!”, ramka kadru.
import math, subprocess, os, shutil
from PIL import Image, ImageDraw, ImageFont, ImageFilter
S = 2048
here = os.path.dirname(os.path.abspath(__file__))
INK = (20, 16, 30, 255)

# tło: żółty z czerwonym półtonem (kropki rosną ku dołowi) i promieniami
bg = Image.new("RGBA", (S, S), (255, 214, 10, 255)); d = ImageDraw.Draw(bg)
cx, cy = S * 0.5, S * 0.47
for i in range(24):                       # promienie
    a0 = math.pi * 2 * i / 24; a1 = a0 + math.pi / 24
    d.polygon([(cx, cy), (cx + S * math.cos(a0), cy + S * math.sin(a0)), (cx + S * math.cos(a1), cy + S * math.sin(a1))], fill=(255, 196, 0, 255))
step = int(S * 0.045)
for gy in range(0, S + step, step):
    for gx in range(0, S + step, step):
        x = gx + (step // 2 if (gy // step) % 2 else 0)
        r = step * 0.46 * max(0, (gy / S - 0.45)) * 1.9
        if r > 1: d.ellipse([x - r, gy - r, x + r, gy + r], fill=(232, 50, 60, 255))

mask = Image.new("L", (S, S), 0); m = int(S * 0.098)
ImageDraw.Draw(mask).rounded_rectangle([m, m, S - m, S - m], radius=int(S * 0.19), fill=255)
icon = Image.new("RGBA", (S, S), (0, 0, 0, 0)); icon.paste(bg, (0, 0), mask)

def shadow(layer, off=34, alpha=150, blur=0):
    a = layer.split()[3]
    if blur: a = a.filter(ImageFilter.GaussianBlur(blur))
    a = a.point(lambda v: v * alpha // 255)
    sh = Image.new("RGBA", (S, S), (0, 0, 0, 0)); sh.paste((20, 10, 30, 255), (off, off), a); return sh

# wybuchowa chmurka w tle (niebieska, z czarnym obrysem)
burst = Image.new("RGBA", (S, S), (0, 0, 0, 0)); bd = ImageDraw.Draw(burst)
pts = []; n = 16
for i in range(n * 2):
    ang = math.pi * i / n - math.pi / 2; rr = S * (0.40 if i % 2 == 0 else 0.30)
    pts.append((S * 0.52 + rr * math.cos(ang), S * 0.44 + rr * math.sin(ang)))
bd.polygon(pts, fill=(38, 120, 235, 255), outline=INK, width=26)
icon = Image.alpha_composite(icon, shadow(burst)); icon = Image.alpha_composite(icon, burst)

# dymek mowy z ogonkiem
bub = Image.new("RGBA", (S, S), (0, 0, 0, 0)); b2 = ImageDraw.Draw(bub)
box = [S * 0.20, S * 0.26, S * 0.80, S * 0.66]
b2.ellipse(box, fill=(255, 255, 255, 255), outline=INK, width=30)
b2.polygon([(S * 0.36, S * 0.60), (S * 0.30, S * 0.80), (S * 0.52, S * 0.64)], fill=(255, 255, 255, 255))
b2.line([(S * 0.355, S * 0.628), (S * 0.30, S * 0.80), (S * 0.50, S * 0.655)], fill=INK, width=30, joint="curve")
# zamaż obrys w miejscu wejścia ogonka
b2.polygon([(S * 0.375, S * 0.62), (S * 0.32, S * 0.74), (S * 0.50, S * 0.645)], fill=(255, 255, 255, 255))
icon = Image.alpha_composite(icon, shadow(bub)); icon = Image.alpha_composite(icon, bub)

# „?!” w dymku
t = Image.new("RGBA", (S, S), (0, 0, 0, 0)); td = ImageDraw.Draw(t)
fnt = None
for f in ["/System/Library/Fonts/Supplemental/Arial Black.ttf", "/System/Library/Fonts/Supplemental/Impact.ttf", "/System/Library/Fonts/Helvetica.ttc"]:
    if os.path.exists(f): fnt = ImageFont.truetype(f, int(S * 0.27)); break
td.text((S * 0.50, S * 0.45), "?!", font=fnt, fill=(228, 40, 60, 255), anchor="mm", stroke_width=14, stroke_fill=INK)
icon = Image.alpha_composite(icon, t)

icon.putalpha(Image.composite(icon.split()[3], Image.new("L", (S, S), 0), mask))   # nic nie wystaje poza ikonę
# ramka kadru
fr = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(fr).rounded_rectangle([m + 28, m + 28, S - m - 28, S - m - 28], radius=int(S * 0.15), outline=INK, width=26)
fr.putalpha(Image.composite(fr.split()[3], Image.new("L", (S, S), 0), mask))
icon = Image.alpha_composite(icon, fr)

out = icon.resize((1024, 1024), Image.LANCZOS)
out.save(os.path.join(here, "AppIcon-1024.png"))
iconset = os.path.join(here, "AppIcon.iconset"); os.makedirs(iconset, exist_ok=True)
for sz in [16, 32, 128, 256, 512]:
    out.resize((sz, sz), Image.LANCZOS).save(f"{iconset}/icon_{sz}x{sz}.png")
    out.resize((sz*2, sz*2), Image.LANCZOS).save(f"{iconset}/icon_{sz}x{sz}@2x.png")
subprocess.run(["iconutil", "-c", "icns", iconset, "-o", os.path.join(here, "AppIcon.icns")], check=True)
shutil.rmtree(iconset); print("OK")
