#!/bin/bash
set -euo pipefail
R=/Users/mayesgillespie/Developer/revival
D=$R/work/full
mkdir -p $D && cd $D
sep() { uv run --project $R audio-separator "$1" -m "$2" --model_file_dir $R/work/models --output_format WAV --output_dir "$3" 2>&1 | grep -E "ERROR|Error" || true; }
pick() { mv "$1"/*"($2)"*.wav "$3"; }
[ -f lee.wav ] || ffmpeg -loglevel error -y -i $R/work/medley_speed.flac -c:a pcm_f32le lee.wav
echo "$(date +%T) crowd"; [ -f crowd.wav ] || { sep lee.wav mel_band_roformer_crowd_aufr33_viperx_sdr_8.7144.ckpt o; pick o crowd crowd.wav; pick o other music.wav; }
echo "$(date +%T) denoise"; [ -f dry.wav ] || { sep music.wav denoise_mel_band_roformer_aufr33_sdr_27.9959.ckpt o; pick o dry dry.wav; rm -f o/*.wav music.wav; }
echo "$(date +%T) vocals"; [ -f inst.wav ] || { sep dry.wav vocals_mel_band_roformer.ckpt o; pick o vocals vocals.wav; pick o other inst.wav; rm dry.wav; }
echo "$(date +%T) demucs"; [ -f ft_other.wav ] || { sep inst.wav htdemucs_ft.yaml o; for f in o/*.wav; do n=$(echo "$f" | sed -E 's/.*\(([A-Za-z]+)\).*/\1/' | tr A-Z a-z); mv "$f" "ft_$n.wav"; done; }
rmdir o 2>/dev/null || true
echo "$(date +%T) residual"
uv run --project $R python -I -c "
import soundfile as sf
names=['bass','drums','other','vocals']
ins=sf.SoundFile('inst.wav'); fs=[sf.SoundFile(f'ft_{n}.wav') for n in names]
with sf.SoundFile('ft_residual.wav','w',ins.samplerate,ins.channels,'FLOAT') as out:
    while True:
        a=ins.read(1<<20)
        if len(a)==0: break
        for f in fs: a=a-f.read(len(a))
        out.write(a)
"
rm inst.wav ft_vocals.wav
echo "$(date +%T) done"; ls -la
