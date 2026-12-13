#!/bin/zsh
# Rebuilds docs/demo.gif (and the site's copy): a 15" MacBook Air seen from the front with its whole screen, a MagSafe
# cable that snaps into the port, then a close-up of the corner by the port for a showcase of the plug-in animations, over the wallpaper "Radial Sky Blue" that ships
# with macOS, in light appearance. Needs ffmpeg. Temporary files go to build/demo.
set -e
cd "${0:A:h}/.."
./build.sh
B="build/Charge Wave.app/Contents/MacOS/ChargeWave"
D=build/demo
FPS=15
rm -rf $D && mkdir -p $D docs
sips -s format png "/System/Library/Desktop Pictures/Radial Sky Blue.heic" --out $D/wall_src.png >/dev/null
# fill the 1710×1112 pt screen the way macOS does: scale to cover, crop the middle
ffmpeg -loglevel error -y -i $D/wall_src.png -vf "scale=1710:1710,crop=1710:1112:0:299" $D/wall.png
"$B" --render-frames $D/jelly --fps $FPS --level 0.62 --light --bg $D/wall.png        # the battery, 4 s
"$B" --demo-reel $D/reel --jelly-frames $D/jelly --bg $D/wall.png --fps $FPS           # everything else, and the laptop
ffmpeg -loglevel error -y -framerate $FPS -i $D/reel/reel_%04d.png \
  -vf "scale=800:-2:flags=lanczos,format=rgb24,split[a][b];[a]palettegen=max_colors=256:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
  -loop 0 docs/demo.gif
cp docs/demo.gif site/demo.gif
ls -lh docs/demo.gif
