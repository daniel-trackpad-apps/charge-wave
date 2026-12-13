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

    private static func rounded(_ r: CGRect, _ rad: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil) }
    private static func fill(_ c: CGContext, _ path: CGPath, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
        c.saveGState(); c.addPath(path); c.clip(); gradient(c, colors, from: from, to: to); c.restoreGState()
    }

    /// a 15" MacBook Air (Silver) seen from the front: aluminium rim, black glass, the notch, a flat base with the thumb
    /// scoop, and the MagSafe port at the base's left end
    private static func drawLaptop(_ c: CGContext, wall: CGImage, content: (CGContext) -> Void) {
        let b = base
        // soft shadow of the whole machine on the desk
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: 10), blur: 36, color: rgb(0, 0, 0, 0.55))
        c.setFillColor(rgb(40, 42, 46)); c.addPath(rounded(CGRect(x: b.minX + 20, y: b.maxY - 14, width: b.width - 40, height: 12), 6)); c.fillPath()
        c.restoreGState()

        // the lid: a thin anodised rim around black glass
        fill(c, rounded(lid, 30), [rgb(232, 234, 237), rgb(178, 182, 188), rgb(214, 217, 221)], from: CGPoint(x: lid.minX, y: lid.minY), to: CGPoint(x: lid.maxX, y: lid.maxY))
        let glass = lid.insetBy(dx: 5, dy: 5)
        c.addPath(rounded(glass, 25)); c.setFillColor(rgb(9, 9, 10)); c.fillPath()
        c.setStrokeColor(rgb(255, 255, 255, 0.10)); c.setLineWidth(1.5); c.addPath(rounded(glass.insetBy(dx: 1, dy: 1), 24)); c.strokePath()

        let s = screenRect
        c.saveGState()
        let panel = CGMutablePath()              // the panel: rounded top corners, nearly square bottom ones
        panel.addPath(rounded(s, 14))
        c.addPath(panel); c.clip()
        drawScreenImage(c, wall)
        content(c)
        // the notch, with the camera in it
        let nw: CGFloat = 186, nh: CGFloat = 36, nx = s.midX - nw / 2
        let notch = CGMutablePath()
        notch.move(to: CGPoint(x: nx - 8, y: s.minY))
        notch.addQuadCurve(to: CGPoint(x: nx, y: s.minY + 8), control: CGPoint(x: nx, y: s.minY))
        notch.addLine(to: CGPoint(x: nx, y: s.minY + nh - 12))
        notch.addQuadCurve(to: CGPoint(x: nx + 12, y: s.minY + nh), control: CGPoint(x: nx, y: s.minY + nh))
        notch.addLine(to: CGPoint(x: nx + nw - 12, y: s.minY + nh))
        notch.addQuadCurve(to: CGPoint(x: nx + nw, y: s.minY + nh - 12), control: CGPoint(x: nx + nw, y: s.minY + nh))
        notch.addLine(to: CGPoint(x: nx + nw, y: s.minY + 8))
        notch.addQuadCurve(to: CGPoint(x: nx + nw + 8, y: s.minY), control: CGPoint(x: nx + nw, y: s.minY))
        notch.closeSubpath()
        c.addPath(notch); c.setFillColor(rgb(9, 9, 10)); c.fillPath()
        c.restoreGState()
        let cam = CGPoint(x: s.midX, y: s.minY + 15)
        c.setFillColor(rgb(24, 26, 32)); c.fillEllipse(in: CGRect(x: cam.x - 6, y: cam.y - 6, width: 12, height: 12))
        c.setFillColor(rgb(40, 60, 90)); c.fillEllipse(in: CGRect(x: cam.x - 3, y: cam.y - 3, width: 6, height: 6))
        c.setFillColor(rgb(140, 170, 220, 0.8)); c.fillEllipse(in: CGRect(x: cam.x - 2.2, y: cam.y - 2.4, width: 1.8, height: 1.8))
        // a faint reflection across the glass
        c.saveGState(); c.addPath(rounded(glass, 25)); c.clip()
        let refl = CGMutablePath()
        refl.move(to: CGPoint(x: glass.minX + glass.width * 0.52, y: glass.minY)); refl.addLine(to: CGPoint(x: glass.minX + glass.width * 0.70, y: glass.minY))
        refl.addLine(to: CGPoint(x: glass.minX + glass.width * 0.38, y: glass.maxY)); refl.addLine(to: CGPoint(x: glass.minX + glass.width * 0.20, y: glass.maxY)); refl.closeSubpath()
        c.addPath(refl); c.setFillColor(rgb(255, 255, 255, 0.035)); c.fillPath()
        c.restoreGState()

        // the hinge, in the lid's shadow
        fill(c, CGPath(rect: CGRect(x: lid.minX + 40, y: lid.maxY - 3, width: lid.width - 80, height: 6), transform: nil),
             [rgb(30, 31, 34), rgb(70, 72, 76)], from: CGPoint(x: 0, y: lid.maxY - 3), to: CGPoint(x: 0, y: lid.maxY + 3))

        // the base: flat aluminium, lit from above, with rounded ends and the thumb scoop in the middle of its front edge
        let body = CGMutablePath()
        body.move(to: CGPoint(x: b.minX + 6, y: b.minY)); body.addLine(to: CGPoint(x: b.maxX - 6, y: b.minY))
        body.addQuadCurve(to: CGPoint(x: b.maxX, y: b.minY + 7), control: CGPoint(x: b.maxX, y: b.minY))
        body.addLine(to: CGPoint(x: b.maxX - 3, y: b.maxY - 10)); body.addQuadCurve(to: CGPoint(x: b.maxX - 22, y: b.maxY), control: CGPoint(x: b.maxX - 6, y: b.maxY))
        body.addLine(to: CGPoint(x: b.minX + 22, y: b.maxY)); body.addQuadCurve(to: CGPoint(x: b.minX + 3, y: b.maxY - 10), control: CGPoint(x: b.minX + 6, y: b.maxY))
        body.addLine(to: CGPoint(x: b.minX, y: b.minY + 7)); body.addQuadCurve(to: CGPoint(x: b.minX + 6, y: b.minY), control: CGPoint(x: b.minX, y: b.minY))
        body.closeSubpath()
        fill(c, body, [rgb(246, 247, 248), rgb(222, 224, 227), rgb(196, 199, 204), rgb(150, 153, 159)], from: CGPoint(x: 0, y: b.minY), to: CGPoint(x: 0, y: b.maxY))
        c.saveGState(); c.addPath(body); c.clip()
        // a brushed sheen that is brightest in the middle, and the bright chamfer along the top
        let sheen = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [rgb(255, 255, 255, 0), rgb(255, 255, 255, 0.35), rgb(255, 255, 255, 0)] as CFArray, locations: [0, 0.5, 1])!
        c.drawLinearGradient(sheen, start: CGPoint(x: b.minX, y: 0), end: CGPoint(x: b.maxX, y: 0), options: [])
        c.setFillColor(rgb(255, 255, 255, 0.9)); c.fill(CGRect(x: b.minX, y: b.minY, width: b.width, height: 2))
        c.setFillColor(rgb(120, 124, 130, 0.5)); c.fill(CGRect(x: b.minX, y: b.maxY - 2, width: b.width, height: 2))
        // the thumb scoop
        let sw: CGFloat = 150, sx = b.midX - sw / 2, scoop = CGMutablePath()
        scoop.move(to: CGPoint(x: sx, y: b.minY)); scoop.addQuadCurve(to: CGPoint(x: sx + sw, y: b.minY), control: CGPoint(x: b.midX, y: b.minY + 24))
        scoop.closeSubpath()
        fill(c, scoop, [rgb(150, 154, 160), rgb(205, 208, 212)], from: CGPoint(x: 0, y: b.minY), to: CGPoint(x: 0, y: b.minY + 12))
        c.restoreGState()
        // the MagSafe port at the left end: a dark rounded slot with a hint of the gold pins
        let port = CGRect(x: b.minX - 0.5, y: b.minY + 11, width: 4.5, height: 13)
        c.addPath(rounded(port, 3)); c.setFillColor(rgb(20, 21, 23)); c.fillPath()
        c.setFillColor(rgb(190, 160, 90, 0.7)); c.fill(CGRect(x: port.minX + 2.2, y: port.minY + 3, width: 1.2, height: port.height - 6))
    }

    /// the MagSafe 3 cable (Silver): an aluminium connector head with the LED on top, and a braided cable that falls away
    /// to the desk. `k` 0 = pulled away, 1 = seated in the port
    private static func drawPlug(_ c: CGContext, k: CGFloat, led: Bool) {
        let b = base, y = b.minY + 17.5, right = b.minX + 3.5 - 124 * (1 - k), plugW: CGFloat = 56, plugH: CGFloat = 17
        let head = CGRect(x: right - plugW, y: y - plugH / 2, width: plugW, height: plugH)
        // the braided cable: out of the back of the head, then down to the desk
        let start = CGPoint(x: head.minX - 12, y: y)
        let cable = CGMutablePath()
        cable.move(to: CGPoint(x: head.minX + 4, y: y)); cable.addLine(to: start)
        cable.addCurve(to: CGPoint(x: -80, y: y + 58), control1: CGPoint(x: start.x - 70, y: y), control2: CGPoint(x: start.x - 110, y: y + 50))
        c.saveGState(); c.setLineCap(.butt)
        c.setShadow(offset: CGSize(width: 0, height: 4), blur: 8, color: rgb(0, 0, 0, 0.45))
        c.addPath(cable); c.setStrokeColor(rgb(150, 153, 158)); c.setLineWidth(12); c.strokePath()
        c.restoreGState()
        c.addPath(cable); c.setStrokeColor(rgb(214, 216, 219)); c.setLineWidth(10); c.strokePath()
        for (off, a) in [(CGFloat(0), CGFloat(0.22)), (CGFloat(1.6), CGFloat(0.12))] {      // the weave
            c.saveGState(); c.setLineDash(phase: off, lengths: [1.6, 1.6])
            c.addPath(cable); c.setStrokeColor(rgb(90, 94, 100, a)); c.setLineWidth(10); c.strokePath(); c.restoreGState()
        }
        c.saveGState(); c.translateBy(x: 0, y: -2.6)
        c.addPath(cable); c.setStrokeColor(rgb(255, 255, 255, 0.55)); c.setLineWidth(2.2); c.strokePath(); c.restoreGState()
        // the strain relief, then the head
        let boot = CGRect(x: head.minX - 14, y: y - 6.5, width: 18, height: 13)
        fill(c, rounded(boot, 4), [rgb(240, 241, 242), rgb(176, 179, 184)], from: CGPoint(x: 0, y: boot.minY), to: CGPoint(x: 0, y: boot.maxY))
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: 3), blur: 6, color: rgb(0, 0, 0, 0.4))
        c.addPath(rounded(head, plugH / 2)); c.setFillColor(rgb(200, 203, 207)); c.fillPath()
        c.restoreGState()
        fill(c, rounded(head, plugH / 2), [rgb(250, 251, 252), rgb(226, 228, 231), rgb(178, 182, 188), rgb(132, 136, 142)], from: CGPoint(x: 0, y: head.minY), to: CGPoint(x: 0, y: head.maxY))
        c.saveGState(); c.addPath(rounded(head, plugH / 2)); c.clip()
        c.setFillColor(rgb(255, 255, 255, 0.85)); c.fill(CGRect(x: head.minX + 6, y: head.minY + 2, width: head.width - 12, height: 1.4))
        c.setFillColor(rgb(60, 62, 66)); c.fill(CGRect(x: head.maxX - 2.5, y: head.minY + 3, width: 2.5, height: head.height - 6))     // the magnetic face
        c.restoreGState()
        if led {                     // amber while charging, a small light in the top of the head, as on the real plug
            let p = CGPoint(x: head.maxX - 14, y: head.minY + 1.5)
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [rgb(255, 170, 60, 0.75), rgb(255, 150, 40, 0)] as CFArray, locations: [0, 1])!
            c.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: 11, options: [])
            c.setFillColor(rgb(255, 196, 92)); c.fillEllipse(in: CGRect(x: p.x - 3.2, y: p.y - 1.3, width: 6.4, height: 2.6))
        }
    }
}
