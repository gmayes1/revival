#!/bin/bash
# Needs: uv; the archive.org FLACs in sources/1970-11-06/. Output: out/gd1970-11-06.wav
set -euo pipefail
R="$(cd "$(dirname "$0")/../.." && pwd)"; H=$R/shows/1970-11-06
mkdir -p "$R/work/1970-11-06" "$R/out"; cd "$R/work/1970-11-06"
export MALLOC_MMAP_THRESHOLD_=4294967296 MALLOC_TRIM_THRESHOLD_=8589934592 MALLOC_TOP_PAD_=268435456
py() { uv run --project "$R" python "$@"; }
py "$H/prepare.py" "$R/sources/1970-11-06" prepared.wav
py "$H/separate.py" prepared.wav stems
py "$H/mix.py" stems "$H/mix.json" "$R/out/gd1970-11-06.wav"
