#!/bin/bash
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
B="$R/swift/.build/release/revival"
D="$R/work/full"
OUT="$R/out"
mkdir -p "$OUT"
cd "$D"
cp "$R/mixes/lowmusic.json" lowmusic.json
"$B" mix lowmusic.json
"$B" bassline lowmusic.wav bassline.wav bassline_rest.wav bassline_track.csv
rm lowmusic.wav bassline_rest.wav
sed -e 's/"limiter":true/"limiter":false/' -e 's/"out":"mix_bold.wav"/"out":"raw_bold.wav"/' "$R/mixes/bold.json" > raw_bold.json
"$B" mix raw_bold.json
"$B" bass raw_bold.wav raw_bold_bass.wav
"$B" master raw_bold_bass.wav "$OUT/gd1970-06-24_darkstar-medley.flac"
rm -f "$OUT/gd1970-06-24_darkstar-medley_phone.m4a"
afconvert -f m4af -d aac -b 80000 "$OUT/gd1970-06-24_darkstar-medley.flac" "$OUT/gd1970-06-24_darkstar-medley_phone.m4a"
ls -la "$OUT"
