#!/bin/bash
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
S="$R/sources/1970-06-24"
mkdir -p "$R/work"
for t in T03-DarkStar T04-Attics T05-DarkStar T06-SugarMag T07-DarkStar T08-StStephen T09-ChinaCat T10-Rider; do echo "file '$S/Dead-NRPS1970-6-24LD5$t.flac'"; done > "$R/work/medley.txt"
ffmpeg -loglevel error -y -f concat -safe 0 -i "$R/work/medley.txt" -c:a flac "$R/work/medley_src.flac"
"$R/swift/.build/release/revival" speed "$R/work/medley_src.flac" "$R/work/medley_speed.wav" -15.2
ffmpeg -loglevel error -y -i "$R/work/medley_speed.wav" -c:a flac -sample_fmt s32 -bits_per_raw_sample 24 "$R/work/medley_speed.flac"
rm "$R/work/medley_speed.wav"
