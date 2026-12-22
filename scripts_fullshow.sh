#!/bin/bash
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
D="$R/work/full"
mkdir -p "$D" && cd "$D"
sep() { uv run --project "$R" audio-separator "$1" -m "$2" --model_file_dir "$R/work/models" --output_format WAV --output_dir "$3" 2>&1 | grep -E "ERROR|Error" || true; }
pick() { mv "$1"/*"($2)"*.wav "$3"; }
fresh() { rm -rf o; }
have() { for f in "$@"; do [ -f "$f" ] || return 1; done; }
stems="ft_bass.wav ft_drums.wav ft_other.wav"
[ -f lee.wav ] || { ffmpeg -loglevel error -y -i "$R/work/medley_speed.flac" -c:a pcm_f32le lee.part.wav; mv lee.part.wav lee.wav; }
if have crowd.wav vocals.wav ft_residual.wav $stems; then echo "$(date +%T) stems already done"; ls -la; exit; fi
echo "$(date +%T) crowd"; have crowd.wav || { fresh; sep lee.wav mel_band_roformer_crowd_aufr33_viperx_sdr_8.7144.ckpt o; pick o other music.wav; pick o crowd crowd.wav; }
echo "$(date +%T) denoise"; have dry.wav || have inst.wav || { fresh; sep music.wav denoise_mel_band_roformer_aufr33_sdr_27.9959.ckpt o; pick o dry dry.wav; }
rm -f music.wav
echo "$(date +%T) vocals"; have inst.wav || { fresh; sep dry.wav vocals_mel_band_roformer.ckpt o; pick o vocals vocals.wav; pick o other inst.wav; }
rm -f dry.wav
echo "$(date +%T) demucs"; have ft_vocals.wav $stems || { fresh; sep inst.wav htdemucs_ft.yaml o; for f in o/*.wav; do n=$(echo "$f" | sed -E 's/.*\(([A-Za-z]+)\).*/\1/' | tr A-Z a-z); mv "$f" "ft_$n.wav"; done; }
fresh
echo "$(date +%T) residual"
uv run --project "$R" python -I -c "
import soundfile as sf
names=['bass','drums','other','vocals']
ins=sf.SoundFile('inst.wav'); fs=[sf.SoundFile(f'ft_{n}.wav') for n in names]
with sf.SoundFile('ft_residual.part.wav','w',ins.samplerate,ins.channels,'FLOAT') as out:
    while True:
        a=ins.read(1<<20)
        if len(a)==0: break
        for f in fs: a=a-f.read(len(a))
        out.write(a)
"
mv ft_residual.part.wav ft_residual.wav
rm inst.wav ft_vocals.wav
echo "$(date +%T) done"; ls -la
