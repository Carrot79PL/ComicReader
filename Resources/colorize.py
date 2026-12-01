#!/usr/bin/env python3
"""Automatyczne kolorowanie mangi (manga-colorization-v2, qweasdd). Użycie: colorize.py GENERATOR.pth --serve (linie "IN\tOUT").
Kolor (chroma) z sieci, jasność (kreska) z oryginału -> ostry wynik w pełnej rozdzielczości. Pliki tylko na RAM-dysku."""
import sys, os, numpy as np, torch
from PIL import Image, ImageDraw
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'colorizer'))
from networks.models import Colorizer

SIZE = 576
def load(path):
    dev = torch.device('mps' if torch.backends.mps.is_available() else 'cpu')
    c = Colorizer()
    c.generator.load_state_dict(torch.load(path, map_location='cpu', weights_only=True))
    return c.eval().to(dev), dev

@torch.no_grad()
def colorize(net, dev, src, dst, gain=1.8):
    orig = Image.open(src).convert('RGB')
    t = np.asarray(orig.resize((128, 128))).astype(int)
    if (t.max(2) - t.min(2)).mean() > 14:      # strona już kolorowa – bez zmian
        orig.save(dst); return
    im = orig.convert('L'); W, H = im.size
    if H < W: h = int(SIZE*1.5); w = int(np.ceil(W*h/H))
    else:     w = SIZE; h = int(np.ceil(H*w/W))
    w32, h32 = (w + 31)//32*32, (h + 31)//32*32
    small = im.resize((w, h), Image.LANCZOS)
    a = np.full((h32, w32), 255, np.uint8); a[:h,:w] = np.asarray(small)
    x = torch.from_numpy(a.astype(np.float32)/255)[None,None]
    x = torch.cat([x, torch.zeros(1,4,h32,w32)], 1).to(dev)
    fake,_ = net(x)
    rgb = (fake[0].cpu().permute(1,2,0).numpy()*0.5+0.5).clip(0,1)[:h,:w]
    col = Image.fromarray((rgb*255+0.5).astype(np.uint8)).resize((W,H), Image.BICUBIC).convert('YCbCr')
    _, cb, cr = col.split()
    def boost(c):   # sieć daje blade kolory – wzmocnienie chromy względem szarości (128)
        v = (np.asarray(c).astype(np.float32) - 128) * gain + 128
        return Image.fromarray(v.clip(0, 255).astype(np.uint8))
    Image.merge('YCbCr', (im, boost(cb), boost(cr))).convert('RGB').save(dst)

if __name__ == '__main__':
    net, dev = load(sys.argv[1])
    if len(sys.argv) > 2 and sys.argv[2] == '--serve':
        import tempfile                                  # rozgrzewka (kompilacja shaderów MPS) przed READY
        w = Image.new('L', (SIZE, SIZE*3//2), 255); ImageDraw.Draw(w).ellipse((100,100,400,500), outline=0, width=4)
        with tempfile.TemporaryDirectory() as td:
            w.save(td + '/w.png'); colorize(net, dev, td + '/w.png', td + '/o.png')
        print('READY', flush=True)
        for line in sys.stdin:
            parts = line.rstrip('\n').split('\t')
            a, b = parts[0], parts[1]; g = float(parts[2]) if len(parts) > 2 else 1.8
            try: colorize(net, dev, a, b, g); print('OK', flush=True)
            except Exception as e: print('ERR', e, flush=True)
    else:
        for i in range(2, len(sys.argv), 2): colorize(net, dev, sys.argv[i], sys.argv[i+1]); print('OK', sys.argv[i+1])
