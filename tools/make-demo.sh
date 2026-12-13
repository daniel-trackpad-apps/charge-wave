#!/bin/zsh
# Rebuilds docs/demo.gif: the bottom-left corner of a MacBook Air display at native Retina resolution (2×),
# light appearance, over the built-in "Mac Blue" wallpaper. Needs ffmpeg. Temporary files go to build/demo.
set -e
cd "${0:A:h}/.."
./build.sh
B="build/Charge Wave.app/Contents/MacOS/ChargeWave"
D=build/demo
rm -rf $D && mkdir -p $D/all docs
sips -s format png "/System/Library/Desktop Pictures/Mac Blue.heic" --out $D/wall_src.png >/dev/null
sips -z 2224 3420 $D/wall_src.png --out $D/wall.png >/dev/null          # 1710×1112 pt at 2×
"$B" --render-frames $D/seq --fps 25 --level 0.62 --light --scale 2 --crop 0,712,540,400 --bg $D/wall.png
n=0
add() { cp "$1" $D/all/a_$(printf %04d $n).png; n=$((n + 1)) }
for i in {1..15}; do add $D/seq/seq_0000.png; done                     # 0.6 s before the plug-in
for f in $D/seq/seq_*.png; do add $f; done
for i in {1..15}; do add $D/seq/seq_0000.png; done                     # 0.6 s rest before looping
ffmpeg -loglevel error -y -framerate 25 -i $D/all/a_%04d.png \
  -vf "format=rgb24,split[a][b];[a]palettegen=max_colors=256:stats_mode=diff[p];[b][p]paletteuse=dither=sierra2_4a:diff_mode=rectangle" \
  -loop 0 docs/demo.gif
echo "docs/demo.gif"
