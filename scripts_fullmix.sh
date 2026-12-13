#!/bin/bash
set -euo pipefail
R=/Users/mayesgillespie/Developer/revival
B=$R/swift/.build/release/revival
D=$R/work/full
OUT=$R/out
mkdir -p $OUT
cd $D
sed -e 's/"limiter":true/"limiter":false/' -e 's/"out":"mix_bold.wav"/"out":"raw_bold.wav"/' $R/mixes/bold.json > raw_bold.json
$B mix raw_bold.json
$B bass raw_bold.wav raw_bold_bass.wav
for v in raw_bold raw_bold_bass; do
  printf '{"stems":[{"file":"%s.wav","gain":0}],"master":[],"limiter":true,"out":"lim_%s.wav"}' $v $v > lim_$v.json
  $B mix lim_$v.json
done
uv run --project $R python -I - <<'PY'
import soundfile as sf, numpy as np, pyloudnorm as pyln
m=pyln.Meter(44100)
for src,name in [('lim_raw_bold.wav','gd1970-06-24_darkstar-medley_bold'),('lim_raw_bold_bass.wav','gd1970-06-24_darkstar-medley_bold-bass')]:
    x,sr=sf.read(src); g=10**((-16-m.integrated_loudness(x))/20); y=x*g; pk=np.abs(y).max()
    if pk>0.977: y*=0.977/pk
    sf.write(f'/Users/mayesgillespie/Developer/revival/out/{name}.flac',y,sr,subtype='PCM_24')
    blk=60*sr; lou=[m.integrated_loudness(y[i:i+blk]) for i in range(0,len(y)-blk,blk)]
    print(name, 'integrated %.1f LUFS, peak %.1f dBFS' % (m.integrated_loudness(y), 20*np.log10(np.abs(y).max())))
    print('  per-minute LUFS', ' '.join(f'{v:.0f}' for v in lou))
x,sr=sf.read('lee.wav'); blk=60*sr
print('input per-minute LUFS', ' '.join(f'{m.integrated_loudness(x[i:i+blk]):.0f}' for i in range(0,len(x)-blk,blk)))
PY
ls -la $OUT
