import AppKit
import ImageIO
import UniformTypeIdentifiers

/// `--demo-reel DIR --jelly-frames JDIR --bg wall.png [--fps 15]`: the frames of the README GIF. A MacBook seen from
/// the front with its whole screen, a MagSafe cable that snaps into the port, and a showcase of the plug-in animations in turn.
/// The battery's frames come from `--render-frames` (JDIR); the physics animations are simulated here.
enum DemoReel {
    // layout in points, y down: the screen is 1710 × 1112, like a 15" MacBook Air
    static let screen = CGSize(width: 1710, height: 1112), strip: CGFloat = 640
    static let canvas = CGSize(width: 2074, height: 1340)
    static let lid = CGRect(x: 200, y: 96, width: 22 + 1710 + 22, height: 22 + 1112 + 26)
    static var screenRect: CGRect { CGRect(x: lid.minX + 22, y: lid.minY + 22, width: screen.width, height: screen.height) }
    static var base: CGRect { CGRect(x: lid.minX - 50, y: lid.maxY, width: lid.width + 100, height: 34) }
    static let level = 0.62
    /// after the cable snaps in, the camera moves in on the bottom-left corner (the port and the screen corner beside it)
    static let zoomMax: CGFloat = 2, zoomAnchor = CGPoint(x: 140, y: 1312), zoomTime = 0.6

    /// how long each animation is worth watching in the GIF (seconds): until the pieces settle, not the full fade-out
    static let showcase: [PhysicsStyle: Double] = [.magnet: 3.4, .fireworks: 2.6, .gummy: 2.6, .planes: 3.2, .paint: 2.6,
                                                   .butterflies: 3.2, .pour: 3.6]
    enum Segment { case battery, physics(PhysicsStyle) }
    /// a showcase rather than all sixteen: every animation in turn would make the GIF far too heavy
    static let segments: [Segment] = [.battery] + ([.magnet, .fireworks, .gummy, .planes, .paint, .butterflies, .pour] as [PhysicsStyle]).map { .physics($0) }

    static func run(dir: URL, jellyDir: URL, background: String, fps: Double, outScale: CGFloat = 0.5) {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let wall = NSImage(contentsOfFile: background)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            print("no wallpaper at \(background)"); return
        }
        let jelly: [CGImage] = (0..<Int(4 * fps)).compactMap {
            NSImage(contentsOf: jellyDir.appendingPathComponent(String(format: "seq_%04d.png", $0)))?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        print("battery frames: \(jelly.count)")
        let dt = 1 / fps
        var n = 0
        func frame(plug: CGFloat, led: Bool, shake: CGFloat, title: String, cam: CGFloat = 0, content: (CGContext) -> Void) {
            let c = CGContext(data: nil, width: Int(canvas.width * outScale), height: Int(canvas.height * outScale), bitsPerComponent: 8,
                              bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.scaleBy(x: outScale, y: outScale)
            c.translateBy(x: 0, y: canvas.height); c.scaleBy(x: 1, y: -1)        // y down from here on
            drawDesk(c)
            c.saveGState()
            let e = cam * cam * (3 - 2 * cam), z = 1 + (zoomMax - 1) * e        // smoothstep
            c.translateBy(x: zoomAnchor.x, y: zoomAnchor.y); c.scaleBy(x: z, y: z); c.translateBy(x: -zoomAnchor.x, y: -zoomAnchor.y)
            c.translateBy(x: shake * sin(CGFloat(n) * 1.9), y: shake * 0.6 * cos(CGFloat(n) * 2.3))
            drawLaptop(c, wall: wall, content: content)
            drawPlug(c, k: plug, led: led)
            c.restoreGState()
            drawTitle(c, title: title, over: e)
            let url = dir.appendingPathComponent(String(format: "reel_%04d.png", n)) as CFURL
            if let img = c.makeImage(), let d = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
            }
            n += 1
        }
        let plain: (CGContext) -> Void = { _ in }
        for (i, seg) in segments.enumerated() {
            let title: String
            switch seg { case .battery: title = "Battery"; case .physics(let s): title = s.title }
            let label = "\(i + 1)/\(segments.count)   \(title)"
            // the whole screen at first; the camera moves in on the corner after the first connection and stays there
            // (a moving camera redraws every pixel, which a GIF pays for dearly), then pulls back out at the very end
            let first = i == 0, lastSeg = i == segments.count - 1, held: CGFloat = first ? 0 : 1
            for _ in 0..<Int((first ? 0.5 : 0.12) * fps) { frame(plug: 0, led: false, shake: 0, title: label, cam: held, content: plain) }     // unplugged
            let slide = Int(0.22 * fps)
            for f in 0..<slide { let k = CGFloat(f + 1) / CGFloat(slide); frame(plug: k * k, led: false, shake: 0, title: label, cam: held, content: plain) }
            var t = 0.0
            func shake() -> CGFloat { let s = 3 * exp(-16 * t); return s < 0.15 ? 0 : CGFloat(s) }
            func cam() -> CGFloat { first ? CGFloat(min(1, t / zoomTime)) : 1 }
            switch seg {
            case .battery:
                for img in jelly {
                    frame(plug: 1, led: true, shake: shake(), title: label, cam: cam()) { c in drawScreenImage(c, img) }
                    t += dt
                }
            case .physics(let style):
                let sim = CornerPhysics(style: style, width: Float(screen.width), height: Float(strip), level: level)
                print("[\(style.title)] \(sim.summary)")
                // only the lively part: once the pieces have settled (or the style is done), fade out quickly
                let showFor = min(Double(sim.endAt), showcase[style] ?? 4), fade = 0.35
                while t < showFor + fade {
                    sim.advance(by: dt)
                    let k = CGFloat(min(1, max(0, 1 - (t - showFor) / fade)))
                    frame(plug: 1, led: true, shake: shake(), title: label, cam: cam()) { c in
                        let s = screenRect
                        c.saveGState()
                        if k < 1 { c.setAlpha(k); c.beginTransparencyLayer(auxiliaryInfo: nil); c.setAlpha(1) }
                        c.clip(to: CGRect(x: s.minX, y: s.maxY - strip, width: s.width, height: strip))   // the app's overlay strip
                        c.translateBy(x: s.minX, y: s.maxY - strip)
                        PhysicsArt.draw(sim, in: c, light: true)
                        if k < 1 { c.endTransparencyLayer() }
                        c.restoreGState()
                    }
                    t += dt
                }
            }
            var endCam: CGFloat = 1
            if lastSeg {                            // the camera pulls back out to the whole screen
                let back = Int(zoomTime * fps)
                for f in 0..<back { frame(plug: 1, led: true, shake: 0, title: label, cam: 1 - CGFloat(f + 1) / CGFloat(back), content: plain) }
                endCam = 0
            }
            if lastSeg { for _ in 0..<Int(0.4 * fps) { frame(plug: 1, led: true, shake: 0, title: label, cam: endCam, content: plain) } }
            let out = Int(0.2 * fps)
            for f in 0..<out { let k = 1 - CGFloat(f + 1) / CGFloat(out); frame(plug: k, led: false, shake: 0, title: label, cam: endCam, content: plain) }
        }
        print("reel: \(n) frames in \(dir.path)")
    }

    /// draws an image the right way up inside the screen (the context is y-down)
    private static func drawScreenImage(_ c: CGContext, _ img: CGImage) {
        let s = screenRect
        c.saveGState()
        c.translateBy(x: s.minX, y: s.maxY); c.scaleBy(x: 1, y: -1)
        c.draw(img, in: CGRect(origin: .zero, size: s.size))
        c.restoreGState()
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }
    private static func gradient(_ c: CGContext, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private static func drawDesk(_ c: CGContext) {
        gradient(c, [rgb(32, 35, 39), rgb(18, 20, 22)], from: .zero, to: CGPoint(x: 0, y: canvas.height))
    }

    /// the segment's name at the top; once the camera has moved in it sits on a dark pill over the wallpaper
    private static func drawTitle(_ c: CGContext, title: String, over e: CGFloat) {
        if e > 0 {
            c.setFillColor(rgb(18, 20, 22, 0.78 * e))
            c.addPath(CGPath(roundedRect: CGRect(x: lid.minX - 22, y: 16, width: lid.width + 44, height: 66), cornerWidth: 33, cornerHeight: 33, transform: nil))
            c.fillPath()
        }
        let ns = NSGraphicsContext(cgContext: c, flipped: true)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
        let font = NSFont.systemFont(ofSize: 40, weight: .semibold)
        (title as NSString).draw(at: NSPoint(x: lid.minX, y: 26), withAttributes: [.font: font, .foregroundColor: NSColor(white: 0.93, alpha: 1)])
        let note = "Plug in MagSafe" as NSString, small = NSFont.systemFont(ofSize: 30, weight: .regular)
        let w = note.size(withAttributes: [.font: small]).width
        note.draw(at: NSPoint(x: lid.maxX - w, y: 34), withAttributes: [.font: small, .foregroundColor: NSColor(white: 0.6, alpha: 1)])
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawLaptop(_ c: CGContext, wall: CGImage, content: (CGContext) -> Void) {
        c.addPath(CGPath(roundedRect: lid, cornerWidth: 28, cornerHeight: 28, transform: nil))
        c.setFillColor(rgb(12, 12, 13)); c.fillPath()
        c.setStrokeColor(rgb(70, 72, 76)); c.setLineWidth(2)
        c.addPath(CGPath(roundedRect: lid.insetBy(dx: 1, dy: 1), cornerWidth: 27, cornerHeight: 27, transform: nil)); c.strokePath()
        let s = screenRect
        c.saveGState()
        c.addPath(CGPath(roundedRect: s, cornerWidth: 12, cornerHeight: 12, transform: nil)); c.clip()
        drawScreenImage(c, wall)
        content(c)
        c.restoreGState()
        // base: the aluminium front edge, with the MagSafe port at its left end
        let b = base
        c.saveGState()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: b.minX, y: b.minY)); path.addLine(to: CGPoint(x: b.maxX, y: b.minY))
        path.addLine(to: CGPoint(x: b.maxX - 8, y: b.maxY - 4)); path.addQuadCurve(to: CGPoint(x: b.maxX - 30, y: b.maxY), control: CGPoint(x: b.maxX - 12, y: b.maxY))
        path.addLine(to: CGPoint(x: b.minX + 30, y: b.maxY)); path.addQuadCurve(to: CGPoint(x: b.minX + 8, y: b.maxY - 4), control: CGPoint(x: b.minX + 12, y: b.maxY))
        path.closeSubpath()
        c.addPath(path); c.clip()
        gradient(c, [rgb(236, 237, 238), rgb(196, 199, 203), rgb(141, 144, 150)], from: CGPoint(x: 0, y: b.minY), to: CGPoint(x: 0, y: b.maxY))
        c.restoreGState()
        c.setFillColor(rgb(26, 27, 29))
        c.addPath(CGPath(roundedRect: CGRect(x: b.minX - 1, y: b.minY + 9, width: 7, height: 16), cornerWidth: 2, cornerHeight: 2, transform: nil)); c.fillPath()
    }

    /// the MagSafe cable: `k` 0 = pulled away, 1 = seated in the port
    private static func drawPlug(_ c: CGContext, k: CGFloat, led: Bool) {
        let b = base, y = b.minY + 17, right = b.minX - 1 - 120 * (1 - k), plugW: CGFloat = 62, plugH: CGFloat = 22
        let cableEnd = right - plugW - 14
        c.saveGState()
        c.addRect(CGRect(x: -20, y: y - 8, width: cableEnd + 20, height: 16)); c.clip()
        gradient(c, [rgb(236, 231, 222), rgb(185, 178, 165)], from: CGPoint(x: 0, y: y - 8), to: CGPoint(x: 0, y: y + 8))
        c.setStrokeColor(rgb(120, 110, 95, 0.35)); c.setLineWidth(1.5)
        for x in stride(from: CGFloat(-20), to: cableEnd, by: 6) { c.move(to: CGPoint(x: x, y: y + 8)); c.addLine(to: CGPoint(x: x + 6, y: y - 8)) }
        c.strokePath()
        c.restoreGState()
        c.setFillColor(rgb(217, 212, 203))
        c.addPath(CGPath(roundedRect: CGRect(x: cableEnd - 2, y: y - 10, width: 18, height: 20), cornerWidth: 4, cornerHeight: 4, transform: nil)); c.fillPath()
        let plug = CGRect(x: right - plugW, y: y - plugH / 2, width: plugW, height: plugH)
        c.saveGState()
        c.addPath(CGPath(roundedRect: plug, cornerWidth: 6, cornerHeight: 6, transform: nil)); c.clip()
        gradient(c, [rgb(244, 245, 246), rgb(162, 166, 172)], from: CGPoint(x: 0, y: plug.minY), to: CGPoint(x: 0, y: plug.maxY))
        c.restoreGState()
        if led {                     // amber while charging, as on the real plug
            let p = CGPoint(x: plug.midX, y: plug.minY + 2)
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [rgb(255, 168, 50, 0.9), rgb(255, 168, 50, 0)] as CFArray, locations: [0, 1])!
            c.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: 14, options: [])
            c.setFillColor(rgb(255, 168, 50)); c.fillEllipse(in: CGRect(x: p.x - 5, y: p.y - 2, width: 10, height: 4))
        }
    }
}
