"""separate.py <prepared.wav> <stems dir>: crowd, vocals, then htdemucs_ft, on a CPU with bfloat16. Models go in ./models."""
import sys,os,time,glob,torch,numpy as np,soundfile as sf
import torch
from audio_separator.separator.uvr_lib_v5.roformer import bs_roformer,mel_band_roformer
_c={}
def rot(emb,t,*a,**k):
    n,d=t.shape[-2:]; key=(id(emb),n)
    if key not in _c:
        f=emb.freqs.detach().float(); ang=torch.arange(n,dtype=torch.float32)[:,None]*f[None]
        _c[key]=torch.polar(torch.ones_like(ang),ang)
    z=torch.view_as_complex(t.float().contiguous().unflatten(-1,(d//2,2)))
    return torch.view_as_real(z*_c[key]).flatten(-2).to(t.dtype)
for m in (bs_roformer,mel_band_roformer):
    if hasattr(m,'_rotate_queries_or_keys'): m._rotate_queries_or_keys=rot
from audio_separator.separator import Separator
from audio_separator.separator.architectures import mdxc_separator as M
cls=[c for c in vars(M).values() if isinstance(c,type) and hasattr(c,'_run_roformer_model')][0]
orig=cls._run_roformer_model
def run(self,part):
    with torch.autocast('cpu',dtype=torch.bfloat16): return orig(self,part).float()
cls._run_roformer_model=run
src,D=sys.argv[1:3]; os.makedirs(D,exist_ok=True); P=lambda n:f'{D}/{n}.wav'
def rd(n): return sf.read(P(n),dtype='float32',always_2d=True)[0]
def wr(n,x): sf.write(P(n),x,44100,'FLOAT')
def stem(inp,model,want,out,rest):
    if os.path.exists(P(rest)): return
    t=time.time(); T=f'{D}/o_{out}'; s=Separator(model_file_dir='models',output_dir=T,output_format='WAV',normalization_threshold=1.0,log_level=30,mdxc_params={'segment_size':256,'override_model_segment_size':False,'batch_size':1,'overlap':2,'pitch_shift':0})
    s.load_model(model); s.separate(P(inp)); f=[g for g in glob.glob(T+'/*.wav') if f'({want})' in g]
    assert len(f)==1,(glob.glob(T+'/*'))
    v=sf.read(f[0],dtype='float32',always_2d=True)[0]; x=rd(inp); assert v.shape==x.shape,(v.shape,x.shape)
    wr(out,v); wr(rest,x-v); print(out,f'{10*np.log10((v**2).mean()/(x**2).mean()+1e-12):.1f} dB rel. input, {time.time()-t:.0f}s',flush=True)
if not os.path.exists(P('src')): sf.write(P('src'),sf.read(src,dtype='float32')[0],44100,'FLOAT')
stem('src','mel_band_roformer_crowd_aufr33_viperx_sdr_8.7144.ckpt','crowd','crowd','music')
# denoise model: its "dry" stem is what we keep; noise = music - dry
if not os.path.exists(P('dry')): os.link(P('music'),P('dry'))
stem('dry','vocals_mel_band_roformer.ckpt','vocals','vocals','inst')
if not os.path.exists(P('ft_residual')):
    t=time.time(); T=D+'/o_ft'; s=Separator(model_file_dir='models',output_dir=T,output_format='WAV',normalization_threshold=1.0,log_level=30,demucs_params={"segment_size":"Default","shifts":1,"overlap":0.25,"segments_enabled":True})
    s.load_model('htdemucs_ft.yaml'); s.separate(P('inst')); x=rd('inst'); r=x.copy()
    for n in ('bass','drums','other','vocals'):
        f=[g for g in glob.glob(T+'/*.wav') if f'({n})' in g.lower()]; assert len(f)==1,glob.glob(T+'/*')
        v=sf.read(f[0],dtype='float32',always_2d=True)[0]; r-=v; wr('ft_'+n,v); print(n,f'{10*np.log10((v**2).mean()/(x**2).mean()+1e-12):.1f} dB',flush=True)
    wr('ft_residual',r); print('demucs',f'{time.time()-t:.0f}s')
