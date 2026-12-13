#!/bin/bash
set -euo pipefail
R=/Users/mayesgillespie/Developer/revival
cd "$1"
sep() { uv run --project $R audio-separator "$1" -m "$2" --model_file_dir $R/work/models --output_format WAV --output_dir "$3" >/dev/null 2>&1; }
pick() { mv "$1"/*"($2)"*.wav "$3"; }
sep lee.wav mel_band_roformer_crowd_aufr33_viperx_sdr_8.7144.ckpt o; pick o crowd crowd.wav; pick o other music.wav
sep music.wav denoise_mel_band_roformer_aufr33_sdr_27.9959.ckpt o; pick o dry dry.wav; pick o other noise.wav
sep dry.wav deverb_bs_roformer_8_384dim_10depth.ckpt o; pick o noreverb dryer.wav; pick o reverb verb.wav
sep dryer.wav vocals_mel_band_roformer.ckpt o; pick o vocals vocals.wav; pick o other inst.wav
sep inst.wav htdemucs_ft.yaml o
for f in o/*.wav; do n=$(echo "$f" | sed -E 's/.*\(([A-Za-z]+)\).*/\1/' | tr A-Z a-z); mv "$f" "ft_$n.wav"; done
rmdir o
uv run --project $R python -I -c "
import soundfile as sf, numpy as np
db=lambda x:10*np.log10(np.mean(x**2)+1e-20)
i,sr=sf.read('inst.wav'); s=sum(sf.read(f'ft_{n}.wav')[0] for n in ['bass','drums','other','vocals']); sf.write('ft_residual.wav',i-s,sr,subtype='FLOAT')
for f in ['lee','crowd','noise','verb','vocals','ft_bass','ft_drums','ft_other','ft_vocals','ft_residual']: print(f, round(db(sf.read(f+'.wav')[0]),1))"
