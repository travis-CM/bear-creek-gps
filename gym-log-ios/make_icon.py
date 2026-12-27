# Draws the 1024x1024 app icon: a black bumper plate, TRAVIS and 40 YR, on Community Mechanical green. Run from the repo root (needs numpy, scipy, pillow).
import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter as G,affine_transform
N=2048; yy,xx=np.mgrid[0:N,0:N].astype(np.float32)
hx=lambda s:(np.array([int(s[i:i+2],16) for i in (1,3,5)],np.float32)/255)**2.2
ss=lambda a,b,x:(lambda t:t*t*(3-2*t))(np.clip((x-a)/(b-a),0,1))
rng=np.random.default_rng(7); noise=lambda s:(lambda g:g/g.std())(G(rng.standard_normal((N,N)).astype(np.float32),s))
MT=Image.open('ios/icon_letters.png').convert('L')
def face(R,paint):                      # straight-on face, centred, radius R
    c0=N/2; x=(xx-c0)/R; y=(yy-c0)/R; r=np.hypot(x,y); a=np.arctan2(y,x); px=R/1000
    h=24*ss(.865,.885,r)-14*(1-ss(.40,.44,r))+6*(1-ss(.27,.29,r))
    h-=26*ss(.965,1.0,r)**2
    z=int(2*R/.97); m0=np.asarray(MT.resize((z,z),Image.LANCZOS),np.float32)/255; m=np.zeros((N,N),np.float32); o=(N-z)//2
    if o>=0: m[o:o+z,o:o+z]=m0
    else: m=m0[-o:-o+N,-o:-o+N]
    h+=11*np.clip(G(m,3*px),0,1)
    steel=(r<.205)&(r>.12); hh=G(h,2.4*px)*px+np.where(steel,0,noise(1.6)*.10+noise(30)*.9)
    gy,gx=np.gradient(hh); nz=1/np.sqrt(gx*gx+gy*gy+1); nx=-gx*nz; ny=-gy*nz
    def L(l,p):
        l=np.array(l,np.float32); l/=np.linalg.norm(l); v=l+[0,0,1]; v/=np.linalg.norm(v)
        return np.clip(nx*l[0]+ny*l[1]+nz*l[2],0,1),np.clip(nx*v[0]+ny*v[1]+nz*v[2],0,1)**p
    d1,s1=L((-.6,-.8,.6),60); d2,s2=L((.8,.5,.45),50)
    ao=np.clip(1-(G(hh,20*px)-hh)/(40*px),.45,1.1)
    k=ss(.35,.65,G(m,1.2*px))[...,None]; alb=hx('#141715')*(1-k)+hx(paint)*k
    sheen=np.exp(-((x*.55+y*.83+.62)/.33)**2)*.055      # soft window glow on rubber
    col=alb*((.34+.95*d1+.15*d2)*ao)[...,None]+(sheen+.30*s1+.13*s2)[...,None]*(1-.6*k)
    ring=G(rng.standard_normal((1,4096)).astype(np.float32),(0,2))[0]; br=ring[np.clip((r*4000).astype(int),0,4095)]
    st=(.22+.75*(.5+.5*np.cos(2*(a+2.2)))**4+.05*br)*(1-.55*ss(.19,.205,r))
    inner=ss(.15,.12,r)if False else (r<.155)
    st=np.where(inner,st*.45+.25*np.clip(x*5,0,1),st)
    col=np.where(steel[...,None],np.clip(st,.03,1)[...,None]*np.array([.95,.98,.97]),col)
    return col,r
def bg(t,b): k=(yy/N)[...,None]; return hx(t)*(1-k)+hx(b)*k
def scene(top,bot,paint,angled):
    img=bg(top,bot); R=880 if not angled else 850
    col,r=face(R,paint); c0=N/2
    if not angled:
        hole=(r<.12); col=np.where(hole[...,None],bg(top,bot)*.16,col); al=1-ss(.996,1.003,r)
        sh=G((np.hypot(xx-c0-20,yy-c0-60)<R).astype(np.float32),55)*.6
        img=img*(1-sh[...,None]); return img*(1-al[...,None])+col*al[...,None]
    sx=.90; T=150; cx=c0+62; cy=c0            # turned: narrower face, thickness showing on the left
    warp=lambda q:affine_transform(q,[1,1/sx],offset=[0,c0-cx/sx],order=1,mode='nearest')
    col=np.stack([warp(col[...,i]) for i in range(3)],-1); rr=np.hypot((xx-cx)/(R*sx),(yy-cy)/R)
    sh=G((np.hypot((xx-cx+T*.5)/(R*sx+T*.4),(yy-cy-70)/R)<1).astype(np.float32),60)*.62; img=img*(1-sh[...,None])
    y=np.clip((yy-cy)/R,-1,1); half=R*sx*np.sqrt(1-y*y); ins=np.abs(yy-cy)<R
    left=cx-half; u=(left-xx)/T                # 0 at the face edge, 1 at the back edge
    w=ins*(1-ss(.985,1.0,u))*(xx<cx)*1.0
    ang=y; lit=.022+.10*np.exp(-((ang+.55)/.30)**2)+.02*np.exp(-((ang-.7)/.2)**2)
    lit=lit*(1-.45*np.clip(u,0,1))+.10*np.exp(-((u-.05)/.05)**2)*np.exp(-((ang+.45)/.5)**2)
    side=lit[...,None]*np.array([.92,1.0,.95])
    img=img*(1-w[...,None])+side*w[...,None]
    al=1-ss(.996,1.003,rr); img=img*(1-al[...,None])+col*al[...,None]
    hole=np.hypot((xx-cx)/(R*sx*.12),(yy-cy)/(R*.12)); far=np.hypot((xx-cx+T*.62)/(R*sx*.12),(yy-cy)/(R*.12))
    H=(1-ss(.97,1.03,hole))[...,None]; tube=np.clip(.10+.42*np.clip((xx-cx)/(R*.12),0,1)**1.5,0,1)[...,None]*np.array([.95,.98,.97])
    thru=(1-ss(.95,1.05,far))[...,None]; inside=tube*(1-thru)+bg(top,bot)*.8*thru
    return img*(1-H)+inside*H
V=('#22c878','#0f8f53','#ffffff',False)
o=(np.clip(scene(*V),0,1)**(1/2.2)*255).astype(np.uint8); Image.fromarray(o).resize((1024,1024),Image.LANCZOS).save('ios/iOS/Assets.xcassets/AppIcon.appiconset/icon.png')
