// Builds the README demo: a stylised laptop corner, a MagSafe-style cable snapping in, then the
// rendered overlay frames on its screen. Pure CoreGraphics; frames are turned into a GIF by ffmpeg.
//
//   swift tools/demo.swift wallpaper <dark|light> <out.png>
//   swift tools/demo.swift compose <dark|light> <wallpaper.png> <seqDir> <outDir> <fps>
import AppKit

let args = CommandLine.arguments
let W = 1710, H = 1112                                  // rendered screen size, points

func ctx(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
func load(_ p: String) -> CGImage { NSImage(contentsOfFile: p)!.cgImage(forProposedRect: nil, context: nil, hints: nil)! }
func save(_ img: CGImage, _ p: String) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: p))
}

// MARK: an abstract, original wallpaper (soft colour fields)
func wallpaper(dark: Bool) -> CGImage {
    let c = ctx(W, H)
    let base = dark ? [rgb(0.06, 0.07, 0.16), rgb(0.13, 0.08, 0.22)] : [rgb(0.86, 0.90, 0.97), rgb(0.97, 0.91, 0.88)]
    let g = CGGradient(colorsSpace: nil, colors: base as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: .zero, end: CGPoint(x: W, y: H), options: [])
    let blobs: [(CGFloat, CGFloat, CGFloat, CGColor)] = dark
        ? [(0.18, 0.30, 520, rgb(0.20, 0.25, 0.60, 0.55)), (0.75, 0.70, 640, rgb(0.45, 0.20, 0.55, 0.45)), (0.55, 0.15, 420, rgb(0.10, 0.35, 0.50, 0.40))]
        : [(0.20, 0.25, 560, rgb(0.70, 0.82, 1.00, 0.70)), (0.80, 0.75, 620, rgb(1.00, 0.80, 0.72, 0.60)), (0.55, 0.20, 420, rgb(0.85, 0.78, 1.00, 0.50))]
    for (x, y, r, col) in blobs {
        let rg = CGGradient(colorsSpace: nil, colors: [col, col.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        let p = CGPoint(x: x * CGFloat(W), y: y * CGFloat(H))
        c.drawRadialGradient(rg, startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: [])
    }
    return c.makeImage()!
}

// MARK: one composed frame
// Canvas 760×540 (drawn at 2× for crisp edges, downscaled by ffmpeg). The screen shows the bottom-left
// 480×343 pt of the display; under it a thin laptop base with the MagSafe port on its left end.
let CW: CGFloat = 760, CH: CGFloat = 540, S: CGFloat = 2
let screenRect = CGRect(x: 170, y: 118, width: 560, height: 400)    // canvas points, bottom-left origin
let crop = CGRect(x: 0, y: CGFloat(H) - 343, width: 480, height: 343) // from the rendered frame (top-left origin), shown ×1.17

func frame(dark: Bool, screen: CGImage, plug: CGFloat, led: CGFloat, ledColor: CGColor) -> CGImage {
    let c = ctx(Int(CW * S), Int(CH * S))
    c.scaleBy(x: S, y: S)
    // studio backdrop
    let bd = dark ? [rgb(0.11, 0.11, 0.12), rgb(0.05, 0.05, 0.06)] : [rgb(0.96, 0.96, 0.97), rgb(0.88, 0.88, 0.90)]
    c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: bd as CFArray, locations: [0, 1])!,
                         start: CGPoint(x: 0, y: CH), end: .zero, options: [])

    // lid: black bezel around the visible part of the display (left + bottom edges are real edges)
    let bezel: CGFloat = 14
    let lid = CGRect(x: screenRect.minX - bezel, y: screenRect.minY - bezel, width: screenRect.width + bezel + 60, height: screenRect.height + bezel + 60)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -6), blur: 24, color: rgb(0, 0, 0, dark ? 0.6 : 0.25))
    c.addPath(CGPath(roundedRect: lid, cornerWidth: 18, cornerHeight: 18, transform: nil))
    c.setFillColor(rgb(0.04, 0.04, 0.05)); c.fillPath()
    c.restoreGState()
    if let sub = screen.cropping(to: crop) {
        c.saveGState()
        c.addPath(CGPath(roundedRect: screenRect.insetBy(dx: 0, dy: 0), cornerWidth: 6, cornerHeight: 6, transform: nil)); c.clip()
        c.interpolationQuality = .high
        c.draw(sub, in: screenRect)
        c.restoreGState()
    }

    // base: a thin aluminium slab seen from the front, its rounded left end holding the port
    let baseCol = dark ? rgb(0.20, 0.21, 0.24) : rgb(0.78, 0.79, 0.81)
    let baseHi  = dark ? rgb(0.32, 0.33, 0.37) : rgb(0.90, 0.91, 0.92)
    let base = CGRect(x: screenRect.minX - bezel - 26, y: 58, width: CW, height: 34)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -8), blur: 20, color: rgb(0, 0, 0, dark ? 0.7 : 0.30))
    c.addPath(CGPath(roundedRect: base, cornerWidth: 10, cornerHeight: 10, transform: nil))
    c.setFillColor(baseCol); c.fillPath()
    c.restoreGState()
    c.setFillColor(baseHi); c.fill(CGRect(x: base.minX + 8, y: base.maxY - 3, width: base.width, height: 3))   // top edge
    c.setFillColor(rgb(0, 0, 0, 0.35)); c.fill(CGRect(x: screenRect.minX - bezel, y: base.maxY, width: lid.width, height: 4)) // hinge
    // port on the left end
    let port = CGRect(x: base.minX - 1, y: base.midY - 7, width: 6, height: 14)
    c.addPath(CGPath(roundedRect: port, cornerWidth: 2, cornerHeight: 2, transform: nil))
    c.setFillColor(rgb(0.02, 0.02, 0.03)); c.fillPath()

    // cable + connector, sliding in from the left (plug = 0 → off-canvas, 1 → seated)
    let seatX = base.minX - 46                                       // connector's left edge when seated
    let cx = -60 + (seatX + 60) * plug
    let conn = CGRect(x: cx, y: base.midY - 10, width: 46, height: 20)
    let cableCol = dark ? rgb(0.80, 0.80, 0.82) : rgb(0.70, 0.71, 0.73)
    c.setStrokeColor(cableCol); c.setLineWidth(9); c.setLineCap(.round)
    c.move(to: CGPoint(x: -20, y: conn.midY - 34)); c.addCurve(to: CGPoint(x: conn.minX - 12, y: conn.midY),
        control1: CGPoint(x: conn.minX - 90, y: conn.midY - 34), control2: CGPoint(x: conn.minX - 50, y: conn.midY))
    c.strokePath()
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -2), blur: 6, color: rgb(0, 0, 0, 0.35))
    c.addPath(CGPath(roundedRect: CGRect(x: conn.minX - 16, y: conn.midY - 6.5, width: 18, height: 13), cornerWidth: 4, cornerHeight: 4, transform: nil))
    c.setFillColor(cableCol); c.fillPath()                         // strain relief
    c.addPath(CGPath(roundedRect: conn, cornerWidth: 7, cornerHeight: 7, transform: nil))
    c.setFillColor(dark ? rgb(0.70, 0.71, 0.74) : rgb(0.62, 0.63, 0.66)); c.fillPath()
    c.restoreGState()
    // status light on the connector
    if led > 0 {
        let p = CGPoint(x: conn.minX + 14, y: conn.maxY - 0.5)
        let glow = CGGradient(colorsSpace: nil, colors: [ledColor.copy(alpha: 0.7 * led)!, ledColor.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        c.drawRadialGradient(glow, startCenter: p, startRadius: 0, endCenter: p, endRadius: 14, options: [])
        c.setFillColor(ledColor.copy(alpha: led)!); c.fillEllipse(in: CGRect(x: p.x - 3, y: p.y - 2, width: 6, height: 4))
    }
    return c.makeImage()!
}

func ease(_ x: CGFloat) -> CGFloat { let t = min(max(x, 0), 1); return 1 - pow(1 - t, 3) }

switch args.count > 1 ? args[1] : "" {
case "wallpaper":
    save(wallpaper(dark: args[2] == "dark"), args[3])
case "compose":
    let dark = args[2] == "dark", wall = load(args[3]), seqDir = args[4], outDir = args[5]
    let fps = CGFloat(Double(args[6])!)
    try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    let seq = (try! FileManager.default.contentsOfDirectory(atPath: seqDir)).filter { $0.hasPrefix("seq_") }.sorted()
    let amber = rgb(1.0, 0.62, 0.10)
    var n = 0
    func emit(_ img: CGImage) { save(img, outDir + String(format: "/c_%04d.png", n)); n += 1 }
    // 0.5 s still, 0.55 s slide-in, then the overlay (connector light on), then 0.7 s rest
    let still = Int(0.5 * fps), slide = Int(0.55 * fps), rest = Int(0.7 * fps)
    for _ in 0..<still { emit(frame(dark: dark, screen: wall, plug: 0, led: 0, ledColor: amber)) }
    for i in 0..<slide { emit(frame(dark: dark, screen: wall, plug: ease(CGFloat(i + 1) / CGFloat(slide)), led: 0, ledColor: amber)) }
    for (i, f) in seq.enumerated() {
        let led = min(CGFloat(i) / (0.15 * fps), 1)
        emit(frame(dark: dark, screen: load(seqDir + "/" + f), plug: 1, led: led, ledColor: amber))
    }
    for _ in 0..<rest { emit(frame(dark: dark, screen: wall, plug: 1, led: 1, ledColor: amber)) }
    print("frames: \(n)")
default:
    print("usage: demo.swift wallpaper|compose …")
}
