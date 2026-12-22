import soundfile as sf, numpy as np, sys
for f in sys.argv[1:]:
    x,sr=sf.read(f,always_2d=True); x=x[:110*sr]; X=np.abs(np.fft.rfft(x.mean(1)))**2; fr=np.fft.rfftfreq(len(x),1/sr); t=X.sum()
    print(f.split('/')[-1][:18].ljust(18),' '.join(f'{lo/1000:g}-{hi/1000:g}k:{10*np.log10(X[(fr>=lo)&(fr<hi)].sum()/t):.1f}' for lo,hi in [(1000,3000),(3000,4500),(4500,6000),(6000,8000),(8000,10000),(10000,13000),(13000,16000),(16000,20000)]), 'pk', round(20*np.log10(abs(x).max()),1))
