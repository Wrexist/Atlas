"""Python twin of Shared/RepCountEngine.swift, for tuning on recordings.

Keep the two in step: change a threshold here, check it with evaluate.py
against the recordings, then make the same change in the Swift engine.
Samples are (t, x, y, z): raw acceleration in g, gravity included.
"""
import math, random
minP, maxP = 0.8, 6.0
def project(S):
    n=len(S); m=[sum(s[i] for s in S)/n for i in (1,2,3)]
    c=[[0]*3 for _ in range(3)]
    for s in S:
        d=[s[1]-m[0],s[2]-m[1],s[3]-m[2]]
        for i in range(3):
            for j in range(3): c[i][j]+=d[i]*d[j]
    v=[1,1,1]
    for _ in range(50):
        w=[sum(c[i][j]*v[j] for j in range(3)) for i in range(3)]
        nn=math.sqrt(sum(x*x for x in w))
        if nn<1e-12: return [0]*n
        v=[x/nn for x in w]
    return [(s[1]-m[0])*v[0]+(s[2]-m[1])*v[1]+(s[3]-m[2])*v[2] for s in S]
def smooth(vals,w):
    if w<=1 or len(vals)<=w: return vals
    out=[0]*len(vals); s=0
    for i,x in enumerate(vals):
        s+=x
        if i>=w: s-=vals[i-w]
        out[i]=s/min(i+1,w)
    sh=w//2
    return out[sh:]+[out[-1]]*sh
def active(sig,rate):
    w=max(2,int(round(rate)))
    if len(sig)<=w: return None
    sp=[]
    for i in range(len(sig)):
        lo=max(0,i-w//2); hi=min(len(sig),i+w//2); sl=sig[lo:hi]; m=sum(sl)/len(sl)
        sp.append(math.sqrt(sum((x-m)**2 for x in sl)/len(sl)))
    pk=max(sp)
    if pk<=0.02: return None
    th=max(0.02,0.25*pk); br=int(2.5*rate)
    best=None; start=None; last=-1
    def longer(a,b): return b if a is None or (b[1]-b[0])>(a[1]-a[0]) else a
    for i,x in enumerate(sp):
        if x>=th:
            if start is None or i-last>br:
                if start is not None and last>=start: best=longer(best,(start,last+1))
                start=i
            last=i
    if start is not None and last>=start: best=longer(best,(start,last+1))
    if best is None or (best[1]-best[0])/rate<2*minP: return None
    return best
def period(seg,rate):
    m=sum(seg)/len(seg); x=[v-m for v in seg]; e=sum(v*v for v in x)
    if e<=0: return None
    lo=int(minP*rate); hi=min(int(maxP*rate), len(x)*2//3)
    if hi<=lo: return None
    bl=0; best=-1e9; prev=1e9; trough=1e9; rising=False
    for lag in range(lo,hi+1):
        s=sum(x[i]*x[i+lag] for i in range(len(x)-lag))
        r=s/e*len(x)/(len(x)-lag)
        trough=min(trough,r)
        if r>trough+0.1: rising=True
        if rising and r<prev and prev>0.3:
            bl=lag-1; best=prev; break
        if r>best: best=r; bl=lag
        prev=r
    if best<=0.3 or bl<=0: return None
    return bl/rate
def peaks(vals,gap):
    m=sum(vals)/len(vals); sd=math.sqrt(sum((v-m)**2 for v in vals)/len(vals)); fl=m+sd/3
    hs=[]; lp=-gap
    for i in range(1,len(vals)-1):
        if vals[i]>fl and vals[i]>=vals[i-1] and vals[i]>vals[i+1]:
            if i-lp>=gap: hs.append(vals[i]-m); lp=i
            elif hs and vals[i]-m>hs[-1]: hs[-1]=vals[i]-m; lp=i
    if not hs: return 0
    med=sorted(hs)[len(hs)//2]
    return sum(1 for h in hs if h>=0.5*med)
def count(S, settle=None):
    if len(S)<20: return None
    d=S[-1][0]-S[0][0]
    if d<2*minP: return None
    rate=(len(S)-1)/d
    sig=smooth(project(S),max(1,int(round(0.2*rate))))
    a=active(sig,rate)
    if not a: return None
    seg=sig[a[0]:a[1]]
    p=period(seg,rate)
    if not p: return None
    g=max(1,int(round(0.6*p*rate)))
    mx=peaks(seg,g); mn=peaks([-v for v in seg],g); ex=len(seg)/rate/p
    r=min(mx,mn)
    if settle is not None and (len(sig)-a[1])/rate<settle: return None
    return r if 1<=r<=50 else None
def synth(reps, per, still=3.0, amp=0.3, noise=0.02, rate=50, seed=1, shape='cos'):
    random.seed(seed); S=[]; t=0
    total=still+reps*per+still
    n=int(total*rate)
    for k in range(n):
        t=k/rate
        if still<=t<still+reps*per:
            ph=(t-still)/per*2*math.pi
            v=amp*(1-math.cos(ph))/2 if shape=='cos' else amp*math.sin(ph)
        else: v=0
        S.append((t, 0.1+v*0.8+random.gauss(0,noise), -0.9+v*0.5+random.gauss(0,noise), 0.3+v*0.2+random.gauss(0,noise)))
    return S
