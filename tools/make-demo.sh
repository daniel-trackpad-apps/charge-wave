#!/bin/zsh
# Rebuilds docs/demo.gif: the bottom-left corner of a MacBook Air display at native Retina resolution (2×),
# light appearance, over the MacBook Air (M4) wallpaper "Radial Sky Blue" that ships with macOS. Needs ffmpeg. Temporary files go to build/demo.
set -e
cd "${0:A:h}/.."
./build.sh
B="build/Charge Wave.app/Contents/MacOS/ChargeWave"
D=build/demo
rm -rf $D && mkdir -p $D/all docs
sips -s format png "/System/Library/Desktop Pictures/Radial Sky Blue.heic" --out $D/wall_src.png >/dev/null
# fill the 1710×1112 pt (2×) screen the way macOS does: scale to cover, crop the middle
ffmpeg -loglevel error -y -i $D/wall_src.png -vf "scale=3420:3420,crop=3420:2224:0:598" $D/wall.png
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
