#!/bin/bash
# The Mac install video with a drawn step 5 (permission.html) in place of the recorded one:  bash build.sh <recorded video> <out.mp4>
# The recording (2026-11-13, 44.1 s) keeps its first 27.6 s and everything from 35.1 s on.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; OLD="$1"; OUT="$2"; FRAMES="$(mktemp -d)"
[ "$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$OLD" | cut -d. -f1)" = 44 ] || { echo "not the recording of 44 s: git show 694e3f5:site/assets/install/install-mac.mp4 > old.mp4" >&2; exit 1; }
BT709="setparams=range=tv:color_primaries=bt709:color_trc=bt709:colorspace=bt709"      # all three alike, or the drawn part turns greenish
node "$HERE/render.mjs" "$HERE/permission.html" "$FRAMES" 30
ffmpeg -v error -y -i "$OLD" -framerate 30 -i "$FRAMES/%04d.png" -filter_complex \
  "[0:v]$BT709,trim=0:27.6,setpts=PTS-STARTPTS,fps=30,format=yuv420p,setsar=1[a];[1:v]fps=30,scale=out_color_matrix=bt709:out_range=tv,format=yuv420p,$BT709,setsar=1[b];[0:v]$BT709,trim=start=35.1,setpts=PTS-STARTPTS,fps=30,format=yuv420p,setsar=1[c];[a][b][c]concat=n=3:v=1[v]" \
  -map "[v]" -an -c:v libx264 -profile:v high -level 3.1 -refs 5 -preset veryslow -crf 22 -pix_fmt yuv420p -colorspace bt709 -color_primaries bt709 -color_trc bt709 -movflags +faststart "$OUT"
ffprobe -v error -show_entries stream=width,height,r_frame_rate,nb_frames,duration -show_entries format=size -of compact "$OUT"
