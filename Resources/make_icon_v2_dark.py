# Generuje AppIcon.icns (wariant 2): ciemne tło z różową poświatą, otwarty komiks z kadrami, serce nad grzbietem, plakietka 18+.
import math, subprocess, os, shutil
from PIL import Image, ImageDraw, ImageFont, ImageFilter
S = 2048
here = os.path.dirname(os.path.abspath(__file__))
def lerp(a, b, t): return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))

# tło: granat → fiolet z różową poświatą u dołu
bg = Image.new("RGB", (S, S)); px = bg.load()
top, bot = (24, 14, 58), (96, 24, 120)
for y in range(S):
    row = lerp(top, bot, y / S)
    for x in range(S): px[x, y] = row
glow = Image.new("RGBA", (S, S), (0, 0, 0, 0)); gd = ImageDraw.Draw(glow)
gd.ellipse([S * 0.10, S * 0.45, S * 0.90, S * 1.15], fill=(255, 70, 150, 150))
glow = glow.filter(ImageFilter.GaussianBlur(160))
bg = Image.alpha_composite(bg.convert("RGBA"), glow)

mask = Image.new("L", (S, S), 0)
m = int(S * 0.098)
ImageDraw.Draw(mask).rounded_rectangle([m, m, S - m, S - m], radius=int(S * 0.19), fill=255)
icon = Image.new("RGBA", (S, S), (0, 0, 0, 0)); icon.paste(bg, (0, 0), mask)

def shadow(layer, blur=30, off=26, alpha=130):
    a = layer.split()[3].filter(ImageFilter.GaussianBlur(blur)).point(lambda v: v * alpha // 255)
    sh = Image.new("RGBA", (S, S), (0, 0, 0, 0)); sh.paste((20, 0, 40, 255), (0, off), a); return sh

# otwarty komiks: dwie strony w perspektywie
book = Image.new("RGBA", (S, S), (0, 0, 0, 0)); bd = ImageDraw.Draw(book)
cx, cy = S * 0.5, S * 0.60
L = [(S*0.17, cy - S*0.20), (cx - 8, cy - S*0.14), (cx - 8, cy + S*0.24), (S*0.17, cy + S*0.18)]
R = [(cx + 8, cy - S*0.14), (S*0.83, cy - S*0.20), (S*0.83, cy + S*0.18), (cx + 8, cy + S*0.24)]
bd.polygon([(S*0.145, cy - S*0.215), (S*0.855, cy - S*0.215), (S*0.855, cy + S*0.215), (S*0.145, cy + S*0.215)], fill=(255, 79, 150, 255))  # okładka
bd.polygon(L, fill=(255, 252, 247, 255)); bd.polygon(R, fill=(255, 252, 247, 255))
def lerp2(p, q, t): return (p[0] + (q[0]-p[0])*t, p[1] + (q[1]-p[1])*t)
def quad(P, u0, u1, v0, v1):
    tl, tr, br, bl = P
    def pt(u, v): return lerp2(lerp2(tl, tr, u), lerp2(bl, br, u), v)
    return [pt(u0, v0), pt(u1, v0), pt(u1, v1), pt(u0, v1)]
# kadry (siatka paneli) z różowymi akcentami
for P, flip in ((L, False), (R, True)):
    cells = [(0.10, 0.56, 0.10, 0.46), (0.60, 0.90, 0.10, 0.46), (0.10, 0.40, 0.54, 0.90), (0.48, 0.90, 0.54, 0.90)]
    if flip: cells = [(1 - b, 1 - a, c, d) for a, b, c, d in cells]
    for i, (u0, u1, v0, v1) in enumerate(cells):
        bd.polygon(quad(P, u0, u1, v0, v1), fill=(255, 205, 225, 255) if i % 2 == 0 else (221, 190, 255, 255), outline=(40, 20, 60, 255), width=10)
# zagięty róg prawej strony (przewracanie kartki)
tr = R[1]; br = R[2]
bd.polygon([(tr[0] - S*0.17, tr[1] + S*0.015), (tr[0] + 4, tr[1] + 4), (tr[0] - 6, tr[1] + S*0.16)], fill=(255, 79, 150, 255))
bd.polygon([(tr[0] - S*0.17, tr[1] + S*0.015), (tr[0] - 6, tr[1] + S*0.16), (tr[0] - S*0.10, tr[1] + S*0.12)], fill=(255, 215, 232, 255))
icon = Image.alpha_composite(icon, shadow(book)); icon = Image.alpha_composite(icon, book)

# serce z poświatą nad grzbietem
def heart_pts(x, y, w):
    pts = []
    for i in range(360):
        t = math.radians(i)
        pts.append((x + 16 * math.sin(t) ** 3 * w / 34, y - (13 * math.cos(t) - 5 * math.cos(2*t) - 2 * math.cos(3*t) - math.cos(4*t)) * w / 34))
    return pts
hx, hy = S * 0.5, S * 0.27
hl = Image.new("RGBA", (S, S), (0, 0, 0, 0)); hd = ImageDraw.Draw(hl)
hd.polygon(heart_pts(hx, hy, S * 0.34), fill=(255, 60, 140, 255))
halo = hl.filter(ImageFilter.GaussianBlur(40)); icon = Image.alpha_composite(icon, halo); icon = Image.alpha_composite(icon, halo)
icon = Image.alpha_composite(icon, hl)
sd = ImageDraw.Draw(icon)
sd.ellipse([hx - S*0.105, hy - S*0.105, hx - S*0.05, hy - S*0.055], fill=(255, 255, 255, 170))

# plakietka 18+ (lewy dolny róg)
bx, by, br_ = S * 0.255, S * 0.80, S * 0.095
bdg = Image.new("RGBA", (S, S), (0, 0, 0, 0)); ImageDraw.Draw(bdg).ellipse([bx-br_, by-br_, bx+br_, by+br_], fill=(255, 255, 255, 255))
icon = Image.alpha_composite(icon, shadow(bdg, 16, 12, 120)); icon = Image.alpha_composite(icon, bdg)
d2 = ImageDraw.Draw(icon)
d2.ellipse([bx-br_*0.84, by-br_*0.84, bx+br_*0.84, by+br_*0.84], fill=(255, 60, 140, 255))
for f in ["/System/Library/Fonts/Supplemental/Arial Black.ttf", "/System/Library/Fonts/Helvetica.ttc"]:
    if os.path.exists(f): fnt = ImageFont.truetype(f, int(S * 0.078)); break
d2.text((bx, by), "18+", font=fnt, fill=(255, 255, 255, 255), anchor="mm")

# iskierki
def sparkle(x, y, r, a):
    pts = []
    for i in range(8):
        ang = math.pi / 4 * i - math.pi / 2; rr = r if i % 2 == 0 else r * 0.26
        pts.append((x + rr * math.cos(ang), y + rr * math.sin(ang)))
    d2.polygon(pts, fill=(255, 255, 255, a))
sparkle(S*0.80, S*0.23, S*0.07, 240); sparkle(S*0.22, S*0.20, S*0.042, 210); sparkle(S*0.86, S*0.80, S*0.035, 200)

rim = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(rim).rounded_rectangle([m, m, S - m, S - m], radius=int(S * 0.19), outline=(255, 255, 255, 60), width=8)
icon = Image.alpha_composite(icon, rim)

out = icon.resize((1024, 1024), Image.LANCZOS)
out.save(os.path.join(here, "AppIcon-1024.png"))
iconset = os.path.join(here, "AppIcon.iconset"); os.makedirs(iconset, exist_ok=True)
for sz in [16, 32, 128, 256, 512]:
    out.resize((sz, sz), Image.LANCZOS).save(f"{iconset}/icon_{sz}x{sz}.png")
    out.resize((sz*2, sz*2), Image.LANCZOS).save(f"{iconset}/icon_{sz}x{sz}@2x.png")
subprocess.run(["iconutil", "-c", "icns", iconset, "-o", os.path.join(here, "AppIcon.icns")], check=True)
shutil.rmtree(iconset); print("OK")
