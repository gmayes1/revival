import sys,numpy as np,soundfile as sf
from scipy.signal import resample_poly
# tuning offset: circular mean of spectral-peak cents deviations from A440 semitones
def tune(p):
    x,r=sf.read(p); m=x.mean(1); m=resample_poly(m,1,4); r=r/4; N=16384; w=np.hanning(N); C=[];W=[]
    for i in range(0,len(m)-N,N//2):
        X=np.abs(np.fft.rfft(m[i:i+N]*w)); l=np.log(X+1e-12)
        lo,hi=int(150*N/r),int(1200*N/r); k=np.arange(lo,hi)
        pk=k[(X[k]>X[k-1])&(X[k]>X[k+1])&(X[k]>8*np.median(X[lo:hi]))]
        d=.5*(l[pk-1]-l[pk+1])/(l[pk-1]-2*l[pk]+l[pk+1]); f=(pk+d)*r/N
        C.append(1200*np.log2(f/440)); W.append(np.sqrt(X[pk]))
    c=np.concatenate(C);w=np.concatenate(W); z=(w*np.exp(2j*np.pi*c/100)).sum()/w.sum()
    return np.angle(z)*100/2/np.pi,abs(z),len(c)
for p in sys.argv[1:]: print(p,'%.1f cents, conc %.2f, n=%d'%tune(p))
