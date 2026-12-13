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
uv run --project $R python -I - <<'PY' > gains.txt
import soundfile as sf, pyloudnorm as pyln
m=pyln.Meter(44100)
for v in ['raw_bold','raw_bold_bass']:
    x,sr=sf.read(v+'.wav'); print(v, round(-16-m.integrated_loudness(x)+1, 2))
PY
while read v g; do
  printf '{"stems":[{"file":"%s.wav","gain":%s}],"master":[],"limiter":true,"out":"staged_%s.wav"}' $v $g $v > staged_$v.json
  $B mix staged_$v.json
done < gains.txt
uv run --project $R python -I - <<'PY'
import soundfile as sf, numpy as np, pyloudnorm as pyln
m=pyln.Meter(44100)
for v,name in [('raw_bold','gd1970-06-24_darkstar-medley_bold'),('raw_bold_bass','gd1970-06-24_darkstar-medley_bold-bass')]:
    y,sr=sf.read(f'staged_{v}.wav')
    y*=min(10**((-16-m.integrated_loudness(y))/20), 10**(-1/20)/np.abs(y).max())
    sf.write(f'/Users/mayesgillespie/Developer/revival/out/{name}.flac',y,sr,subtype='PCM_24')
    b=60*sr
    print(name, '%.1f LUFS, peak %.1f dBFS' % (m.integrated_loudness(y), 20*np.log10(np.abs(y).max())))
    print('  per-minute LUFS', ' '.join(f'{m.integrated_loudness(y[i:i+b]):.0f}' for i in range(0,len(y)-b,b)))
PY
rm -f staged_raw_bold.wav staged_raw_bold_bass.wav
ls -la $OUT
