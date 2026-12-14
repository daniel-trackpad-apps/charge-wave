# Charge Wave

A tiny macOS menu-bar app. When you plug in **MagSafe**, a battery appears in the bottom-left corner of the
screen, right next to the port, and fills with water from a real-time fluid simulation up to your current charge.
Or pick one of fifteen physics animations that burst out of that same corner and land on the screen's bottom edge.

<p align="center">
  <a href="https://www.producthunt.com/posts/charge-wave?embed=true&utm_source=badge-featured&utm_medium=badge&utm_campaign=badge-charge-wave" target="_blank" rel="noopener"><img src="https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=1361048&theme=light" alt="Charge Wave on Product Hunt" width="250" height="54" /></a>
  <a href="https://macnative.io/apps/charge-wave?utm_source=macnative-badge&utm_medium=referral" target="_blank" rel="noopener"><img src="https://macnative.io/badge?kind=listed&theme=default&slug=charge-wave" alt="Listed on MacNative" width="212" height="58" /></a>
</p>

<p align="center">
  <img src="docs/demo.gif" width="720" alt="Charge Wave: a MagSafe cable snaps into a MacBook and plug-in animations play in turn: the water battery, a magnet, fireworks, gummy bears, paper planes, paint, butterflies and a ball pile">
</p>
<p align="center"><sub>A 15" MacBook Air: the cable snaps in, then a close-up of the corner by the port as some of the animations play in turn.</sub></p>

<img src="docs/bitcoin-qr.svg" width="150" align="right" alt="Bitcoin QR code: scan to tip">

**Your battery fills with water. The tip jar fills with sats.**

Charge Wave is free and open source, with no ads and no tracking. If it made plugging in a little nicer, drop a few sats in the jar <img src="docs/bitcoin-coin.svg" height="20" alt="₿" align="top">

```
bc1qzr9dywd2un4ff2xuhyqak0gs779cdrrfvsah9f
```

<sub>Click the copy icon on the address, or scan the code. Prefer fiat? [Buy me a coffee on Ko-fi](https://ko-fi.com/daniel553).</sub>

<br clear="right">

## Install
1. Download the **ChargeWave .dmg** from the [latest release](https://github.com/daniel-trackpad-apps/charge-wave/releases/latest).
2. Open it and drag **Charge Wave** into **Applications**.
3. Open Charge Wave. It isn't notarized by Apple, so the first time macOS says it can't verify it: click **Done**,
   then go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
4. A ⚡ icon appears in the menu bar. Right-click it and turn on **Open at Login** so it's always ready.

Requires macOS 14 or later on a Mac with Apple Silicon and a MagSafe port.

To uninstall, choose **Quit Charge Wave** from the menu and move the app from Applications to the Trash
(turn off **Open at Login** first if you turned it on).

## What it does
- **MagSafe only.** Plugging in over USB-C doesn't trigger it, and neither does waking from sleep.
- **Sixteen animations.** Right-click the menu-bar icon and choose **Animation on Connect**: the water **Battery**,
  **Magnet** (steel balls, iron filings and little horseshoe magnets that the MagSafe magnet pulls back into the corner),
  **Sparks**, **Batteries** (one per 10 % of charge), **Ball Pile** (a steady stream of balls of mixed sizes),
  **Dominoes**, **Popcorn**, **Coins**, **Soap Bubbles**, **Confetti**, **Fireworks**, **Paper Planes** (each one
  thrown and folded a little differently, so each flies its own path), **Slinky**, **Gummy Bears** (soft bodies that
  squash and wobble), **Butterflies** or **Paint Splash** (paint that drips until it is too thin to flow).
  **Random Each Time** picks a different one on every connection. Resting the pointer on one plays a preview.
- **Gravity, not keyframes.** Every physics animation starts at the screen corner nearest the port; only the aim,
  strength and spin change from one connection to the next. Collisions, friction and bounce do the rest, so pieces
  tumble, roll and pile up differently every time, and how much flies out matches your charge.
- **Real physics.** The amount of water matches your charge: the jet is thicker when there's more to move,
  and it calms down once the level is reached. Every connection looks a little different.
- **While charging**, a gentle stream keeps running as long as the battery is on screen; **at 100% or on battery
  power** it just shows the current level.
- **Dark and light appearance.** A translucent frame in the style of the system battery, and Apple's
  `systemGreen` in the right shade for each appearance.
- **Click the menu-bar icon** to show the battery at any time; right-click for the menu, including **Open at Login**.
- A transparent click-through overlay rendered with Metal at 60 fps. With *Reduce Motion* on, it shows a gentle
  flash instead.

## Build from source
Requires macOS 14 or later on Apple Silicon, and the Xcode Command Line Tools.

```bash
./build.sh                                         # everything is built into build/
open "build/Charge Wave.app"                       # a ⚡ icon appears in the menu bar
open "build/Charge Wave.app" --args --demo-charging   # play it right away, as if charging
```

Developer flags:
- `--probe` – print the state of the ports and the power adapter.
- `--login-item on|off|status` – the same as the Open at Login menu item.
- `--fluid-test` – check the simulation's volume calibration and timing.
- `--alpha 1` – water opacity (default 0.75; 1 = solid).
- `--render-frames <dir> [--level 0.6] [--light] [--fps 25] [--scale 2] [--crop x,y,w,h]` – render frames offscreen, without a window.
- `--physics magnet|sparks|cells|pour|domino|popcorn|coins|bubbles|confetti|fireworks|planes|slinky|gummy|butterflies|paint [--level 0.6]` – play one of the physics animations right away.
- `--physics-frames <dir> --physics <name> [--level 0.6] [--bg wallpaper.png] [--light]` – PNGs of the bottom-left corner.
- `tools/make-demo.sh` – rebuilds the demo GIF above (needs ffmpeg).
- `tools/make-release.sh` – builds the installer DMG into build/release (signed ad hoc).

## How it works
**Detecting MagSafe.** Physical ports show up in the IORegistry as `IOPort` objects. The MagSafe port has
`PortTypeDescription = "MagSafe 3"`, and `ConnectionActive` tells whether a plug is seated. The animation only
plays on the transition from "no power through MagSafe" to "power through MagSafe", and changes in the seconds
after waking from sleep are ignored. Searching ioreg for the word "MagSafe" is not enough: USB-C accessories such
as an AirPods charging case contain it too.

**The physics animations.** A small 2D position-based (Verlet) rigid-body world, also stepped 240 times a second.
Each piece is a cluster of circles held together by distance constraints, so it tumbles, rolls and stacks on its own,
with Coulomb friction and its own bounce. Gummy bears are soft: each pass pulls their circles back toward the bear's
rest shape (shape matching), so they squash and spring back. Fireworks, paper planes (glider equations: lift, drag and
pitch damping), the slinky, butterflies and paint run their own small simulations in the same world. It is all drawn
with Core Graphics in a click-through strip along the bottom of the screen.

**The water.** A 2D particle-based viscoelastic fluid (Clavet et al. 2005, *double density relaxation*), stepped
240 times a second. Particles are splatted into a density texture in Metal, and a single fragment shader turns it
into a smooth water surface with clean edges.

---
Free and open source under the [MIT License](LICENSE). Not affiliated with Apple. MagSafe is a trademark of Apple Inc.
