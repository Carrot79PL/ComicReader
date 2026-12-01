#!/usr/bin/env python3
"""Real-ESRGAN anime 6B (x4) -> wynik zmniejszany do 2x. Użycie: upscale.py MODEL.pth IN OUT [IN OUT ...]
Pliki wejściowe/wyjściowe mają leżeć na RAM-dysku. Kafelki 192 px, MPS/CPU."""
import sys, copy, torch, torch.nn as nn, torch.nn.functional as F, numpy as np
from PIL import Image

class RDB(nn.Module):
    def __init__(s, nf=64, gc=32):
        super().__init__()
        s.conv1=nn.Conv2d(nf,gc,3,1,1); s.conv2=nn.Conv2d(nf+gc,gc,3,1,1); s.conv3=nn.Conv2d(nf+2*gc,gc,3,1,1)
        s.conv4=nn.Conv2d(nf+3*gc,gc,3,1,1); s.conv5=nn.Conv2d(nf+4*gc,nf,3,1,1); s.a=nn.LeakyReLU(0.2,True)
    def forward(s,x):
        x1=s.a(s.conv1(x)); x2=s.a(s.conv2(torch.cat((x,x1),1))); x3=s.a(s.conv3(torch.cat((x,x1,x2),1)))
        x4=s.a(s.conv4(torch.cat((x,x1,x2,x3),1))); x5=s.conv5(torch.cat((x,x1,x2,x3,x4),1))
        return x5*0.2+x
class RRDB(nn.Module):
    def __init__(s, nf=64, gc=32):
        super().__init__(); s.rdb1=RDB(nf,gc); s.rdb2=RDB(nf,gc); s.rdb3=RDB(nf,gc)
    def forward(s,x): return s.rdb3(s.rdb2(s.rdb1(x)))*0.2+x
class Net(nn.Module):
    def __init__(s, nb=6, nf=64, gc=32):
        super().__init__()
        s.conv_first=nn.Conv2d(3,nf,3,1,1); s.body=nn.Sequential(*[RRDB(nf,gc) for _ in range(nb)])
        s.conv_body=nn.Conv2d(nf,nf,3,1,1); s.conv_up1=nn.Conv2d(nf,nf,3,1,1); s.conv_up2=nn.Conv2d(nf,nf,3,1,1)
        s.conv_hr=nn.Conv2d(nf,nf,3,1,1); s.conv_last=nn.Conv2d(nf,3,3,1,1); s.a=nn.LeakyReLU(0.2,True)
    def forward(s,x):
        f=s.conv_first(x); f=f+s.conv_body(s.body(f))
        f=s.a(s.conv_up1(F.interpolate(f,scale_factor=2,mode='nearest')))
        f=s.a(s.conv_up2(F.interpolate(f,scale_factor=2,mode='nearest')))
        return s.conv_last(s.a(s.conv_hr(f)))

def load(path):
    dev = torch.device('mps' if torch.backends.mps.is_available() else 'cpu')
    sd = torch.load(path, map_location='cpu', weights_only=True)
    sd = sd.get('params_ema', sd.get('params', sd))
    n = Net(); n.load_state_dict(sd, strict=True); return n.eval().to(dev), dev

_cpu = {}
def _run(net, dev, x):
    return net(x.contiguous().to(dev)).clamp(0, 1).cpu()

def _bad(r, x):
    """Kafelek jest zły, gdy zawiera NaN/Inf albo po zmniejszeniu bardzo odbiega od wejścia (czarne/białe plamy z błędów MPS)."""
    if not torch.isfinite(r).all(): return True
    d = F.avg_pool2d(r, 4) - F.interpolate(x, size=(r.shape[2]//4, r.shape[3]//4), mode='area')
    return d.abs().mean().item() > 0.12

@torch.no_grad()
def up4(net, dev, img, tile=192, pad=12):
    a = torch.from_numpy(np.asarray(img.convert('RGB'),dtype=np.float32)/255).permute(2,0,1)[None].contiguous()
    _,_,H,W = a.shape; out = torch.zeros(1,3,H*4,W*4)
    for y in range(0,H,tile):
        for x in range(0,W,tile):
            y0,y1=max(y-pad,0),min(y+tile+pad,H); x0,x1=max(x-pad,0),min(x+tile+pad,W)
            xin = a[:,:,y0:y1,x0:x1].contiguous()
            r = _run(net, dev, xin)
            if _bad(r, xin):
                if not torch.isfinite(r).all():     # błąd numeryczny MPS -> spróbuj CPU
                    if 'net' not in _cpu: _cpu['net'] = copy.deepcopy(net).to('cpu')
                    r = _run(_cpu['net'], torch.device('cpu'), xin)
                # drobny raster/tony: model robi z nich czarne plamy – wtedy zwykłe powiększenie zachowuje wygląd strony
                if _bad(r, xin): r = F.interpolate(xin, scale_factor=4, mode='bicubic', align_corners=False).clamp(0, 1)
            ty,tx=(y-y0)*4,(x-x0)*4; h=min(tile,H-y)*4; w=min(tile,W-x)*4
            out[:,:,y*4:y*4+h,x*4:x*4+w]=r[:,:,ty:ty+h,tx:tx+w]
    return Image.fromarray((out[0].permute(1,2,0).numpy()*255+0.5).astype(np.uint8))

def one(net, dev, a, b):
    im = Image.open(a); big = up4(net,dev,im)
    big.resize((im.width*2, im.height*2), Image.LANCZOS).save(b)

if __name__=='__main__':
    if len(sys.argv)==3 and sys.argv[2]=='--serve':   # tryb serwera: linie "IN\tOUT" na stdin
        net,dev = load(sys.argv[1]); print('READY', flush=True)
        for line in sys.stdin:
            a,_,b = line.rstrip('\n').partition('\t')
            try: one(net,dev,a,b); print('OK', flush=True)
            except Exception as e: print('ERR', e, flush=True)
        sys.exit(0)
    net,dev = load(sys.argv[1]); args=sys.argv[2:]
    for i in range(0,len(args),2):
        im = Image.open(args[i]); big = up4(net,dev,im)
        big.resize((im.width*2, im.height*2), Image.LANCZOS).save(args[i+1])
        print('OK', args[i+1], flush=True)
