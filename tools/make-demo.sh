#!/bin/zsh
# Rebuilds docs/demo-dark.gif and docs/demo-light.gif (needs ffmpeg). Everything temporary goes to build/demo.
set -e
cd "${0:A:h}/.."
./build.sh
B="build/גל טעינה.app/Contents/MacOS/ChargeWave"
mkdir -p build/demo docs
for m in dark light; do
  swift tools/demo.swift wallpaper $m build/demo/wall_$m.png
  rm -rf build/demo/seq_$m build/demo/c_$m
  "$B" --render-frames build/demo/seq_$m --fps 25 --level 0.62 --bg build/demo/wall_$m.png $([[ $m == light ]] && echo --light)
  swift tools/demo.swift compose $m build/demo/wall_$m.png build/demo/seq_$m build/demo/c_$m 25
  ffmpeg -loglevel error -y -framerate 25 -i build/demo/c_$m/c_%04d.png \
    -vf "scale=640:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=192:stats_mode=full[p];[b][p]paletteuse=dither=sierra2_4a" \
    -loop 0 docs/demo-$m.gif
done
echo "docs/demo-dark.gif docs/demo-light.gif"
