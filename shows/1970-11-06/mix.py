"""mix.py stemsdir spec.json out.wav  - port of `revival mix|bass|master` (RBJ biquads for AVAudioUnitEQ, look-ahead limiter for Apple's)"""
import sys,json,numpy as np,soundfile as sf,pyloudnorm as pl
from scipy.signal import sosfilt,resample_poly
from scipy.ndimage import minimum_filter1d,uniform_filter1d
R=44100
def bq(t,f,g=0,bw=1):
    A=10**(g/40);w=2*np.pi*f/R;c,s=np.cos(w),np.sin(w)
    if t=='parametric':
        a=s*np.sinh(np.log(2)/2*bw*w/s);b=[1+a*A,-2*c,1-a*A];d=[1+a/A,-2*c,1-a/A]
    elif t in('highpass','lowpass'):
        a=s/np.sqrt(2);q=(1+c)/2 if t=='highpass' else (1-c)/2;b=[q,(-2 if t=='highpass' else 2)*q,q];d=[1+a,-2*c,1-a]
    else:
        a=s/2*np.sqrt(2);h=1 if t=='highshelf' else -1;k=2*np.sqrt(A)*a
        b=[A*((A+1)+h*(A-1)*c+k),-2*h*A*((A-1)+h*(A+1)*c),A*((A+1)+h*(A-1)*c-k)]
        d=[(A+1)-h*(A-1)*c+k,2*h*((A-1)-h*(A+1)*c),(A+1)-h*(A-1)*c-k]
    return np.r_[b,d]/d[0]
def eq(x,bands):
    return sosfilt(np.array([bq(b['type'],b['f'],b.get('g',0),b.get('bw',1)) for b in bands]),x,axis=0) if bands else x
def tighten(x,allow=6,maxcut=9,lift=4,hp=35):  # port of Bass.swift
    N,H=4096,1024;w=np.sqrt(np.hanning(N+1)[:-1]);n=len(x);x=np.pad(x,((N,N+H),(0,0)));k=np.arange(N//2+1)*R/N
    def band(lo,hi,e=25):
        r=lambda v:.5-.5*np.cos(np.pi*np.clip(v,0,1));return r((k-lo+e)/(2*e))*r((hi+e-k)/(2*e))
    hump=band(130,260);st=band(hp,R,12.5)*(1+(10**(lift/20)-1)*band(45,110))
    i1=(k>=130)&(k<260);i2=(k>=300)&(k<1200);at,rl=1-np.exp(-H/R/.03),1-np.exp(-H/R/.25);y=np.zeros_like(x);c=0;cs=[]
    for i in range(0,len(x)-N,H):
        X=np.fft.rfft(x[i:i+N]*w[:,None],axis=0);p=(abs(X)**2).sum(1)
        want=np.clip(10*np.log10((p[i1].mean()+1e-20)/(p[i2].mean()+1e-20))-allow,0,maxcut);c+=(at if want>c else rl)*(want-c);cs.append(c)
        y[i:i+N]+=np.fft.irfft(X*(st*(1+(10**(-c/20)-1)*hump))[:,None],axis=0)*w[:,None]/2
    print(f'hump cut mean {np.mean(cs):.1f} max {max(cs):.1f} dB');return y[N:N+n]
def tp(x): return 20*np.log10(max(abs(resample_poly(x[i:i+R*60],4,1,axis=0)).max() for i in range(0,len(x),R*60)))
def limit(x,ceil):  # 5 ms look-ahead, 4x peak detection
    L=220;pk=np.concatenate([abs(resample_poly(x[max(0,i-64):i+R*60+64],4,1,axis=0)).max(1)[4*min(i,64):] [:4*len(x[i:i+R*60])] for i in range(0,len(x),R*60)]).reshape(-1,4).max(1)
    g=np.minimum(1,ceil/(pk+1e-9));g=minimum_filter1d(g,2*L+1);g=uniform_filter1d(g,L);g=np.minimum(g,uniform_filter1d(minimum_filter1d(g,L),R//20))
    return x*g[:,None],g
def master(x,lufs=-16,peak=-1):
    M=pl.Meter(R);gr=0
    x=x*10**((lufs-M.integrated_loudness(x))/20)
    for _ in range(3):
        y,g=limit(x,10**((peak-.1)/20));d=lufs-M.integrated_loudness(y);gr=-20*np.log10(g[:len(g)//17640*17640].reshape(-1,17640).mean(1).min())
        if abs(d)<.03:break
        x=x*10**(d/20)
    y*=min(1,10**((peak-tp(y))/20));print(f'{M.integrated_loudness(y):.2f} LUFS, {tp(y):.2f} dBTP, max limiter reduction/400ms {gr:.2f} dB');return y
if __name__=='__main__':
    D,spec,out=sys.argv[1:4];S=json.load(open(spec));x=0
    for s in S['stems']:
        v=sf.read(f"{D}/{s['file']}")[0];x=x+eq(v,s.get('eq'))*10**(s['gain']/20)
    x=eq(x,S['master']);x=tighten(x,**S.get('bass',{}));sf.write(out,master(x),R,'PCM_24')
