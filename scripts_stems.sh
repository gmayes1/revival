#!/bin/bash
set -euo pipefail
cd "$1"
sep() { uv run --project "$ROOT" audio-separator "$1" -m "$2" --model_file_dir "$ROOT/work/models" --output_format WAV --output_dir "$3" 2>&1 | grep -E "Separation duration|ERROR" || true; }
ROOT=/Users/mayesgillespie/Developer/revival
mv dn/*"(dry)"*.wav dry.wav; mv dn/*"(other)"*.wav noise.wav
sep dry.wav vocals_mel_band_roformer.ckpt voc
mv voc/*"(vocals)"*.wav vocals.wav; mv voc/*"(other)"*.wav inst.wav
sep inst.wav htdemucs_6s.yaml st
for f in st/*.wav; do n=$(echo "$f" | sed -E 's/.*\(([A-Za-z]+)\).*/\1/' | tr A-Z a-z); mv "$f" "stem_$n.wav"; done
rmdir dn voc st
ls
