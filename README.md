# Charge Wave

A tiny macOS menu-bar app. When you plug in **MagSafe**, a battery appears in the bottom-left corner of the
screen, right next to the port, and fills with water from a real-time fluid simulation up to your current charge.

<p align="center">
  <img src="docs/demo.gif" width="540" alt="Charge Wave: plugging in MagSafe fills a battery with water up to the current charge">
</p>
<p align="center"><sub>The bottom-left corner of a MacBook Air screen at actual size, right after plugging in MagSafe.</sub></p>

## What it does
- **MagSafe only.** Plugging in over USB-C doesn't trigger it, and neither does waking from sleep.
- **Real physics.** The amount of water matches your charge: the jet is thicker when there's more to move,
  and it calms down once the level is reached. Every connection looks a little different.
- **While charging**, a gentle stream keeps running as long as the battery is on screen; **at 100% or on battery
  power** it just shows the current level.
- **Dark and light appearance.** A translucent frame in the style of the system battery, and Apple's
  `systemGreen` in the right shade for each appearance.
- **Click the menu-bar icon** to show the battery at any time; right-click for the menu.
- A transparent click-through overlay rendered with Metal at 60 fps. With *Reduce Motion* on, it shows a gentle
  flash instead.

## Build and run
Requires macOS 14 or later on Apple Silicon, and the Xcode Command Line Tools.

```bash
./build.sh                                         # everything is built into build/
open "build/Charge Wave.app"                       # a ⚡ icon appears in the menu bar
open "build/Charge Wave.app" --args --demo-charging   # play it right away, as if charging
```

Developer flags:
- `--probe` – print the state of the ports and the power adapter.
- `--fluid-test` – check the simulation's volume calibration and timing.
- `--alpha 1` – water opacity (default 0.75; 1 = solid).
- `--render-frames <dir> [--level 0.6] [--light] [--fps 25] [--scale 2] [--crop x,y,w,h]` – render frames offscreen, without a window.
- `tools/make-demo.sh` – rebuilds the demo GIF above (needs ffmpeg).

## How it works
**Detecting MagSafe.** Physical ports show up in the IORegistry as `IOPort` objects. The MagSafe port has
`PortTypeDescription = "MagSafe 3"`, and `ConnectionActive` tells whether a plug is seated. The animation only
plays on the transition from "no power through MagSafe" to "power through MagSafe", and changes in the seconds
after waking from sleep are ignored. Searching ioreg for the word "MagSafe" is not enough: USB-C accessories such
as an AirPods charging case contain it too.

**The water.** A 2D particle-based viscoelastic fluid (Clavet et al. 2005, *double density relaxation*), stepped
240 times a second. Particles are splatted into a density texture in Metal, and a single fragment shader turns it
into a smooth water surface with clean edges.

---
A personal project, not affiliated with Apple. MagSafe is a trademark of Apple Inc.
