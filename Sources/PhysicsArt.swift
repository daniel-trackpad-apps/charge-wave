import AppKit

/// Draws a `CornerPhysics` world with Core Graphics, into a context whose y axis points down (a flipped view or a
/// flipped bitmap). Round things are cached sprites; the metal parts are small vector drawings.
enum PhysicsArt {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }
    private static let metal = rgb(198, 203, 210), metalDark = rgb(102, 109, 118)

    static func draw(_ sim: CornerPhysics, in ctx: CGContext, light: Bool) {
        let alpha = CGFloat(sim.alpha)
        guard alpha > 0 else { return }
        ctx.saveGState()
        if alpha < 1 { ctx.setAlpha(alpha); ctx.beginTransparencyLayer(auxiliaryInfo: nil); ctx.setAlpha(1) }
        let z = CGFloat(CornerPhysics.zoom)
        ctx.scaleBy(x: z, y: z)          // world units → points, anchored at the top-left; the floor lands on the screen edge
        let h = CGFloat(sim.h)

        if sim.flash > 0 {           // the moment of contact, at the screen corner nearest the port
            let f = CGFloat(sim.flash)
            let g = CGGradient(colorsSpace: space, colors: [rgb(170, 255, 190, 0.7 * f), rgb(48, 209, 88, 0)] as CFArray, locations: [0, 1])!
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 0, y: h), startRadius: 0, endCenter: CGPoint(x: 0, y: h), endRadius: 110, options: [])
        }

        let P = sim.parts
        var filings = false
        for b in sim.bodies where !b.dead {
            let p = P[b.first]
            switch b.kind {
            case .filing: filings = true
            case .bead, .ball:
                let (img, R) = sprite(b.kind, r: b.r, tone: b.tone)
                ctx.draw(img, in: CGRect(x: CGFloat(p.x) - R, y: CGFloat(p.y) - R, width: 2 * R, height: 2 * R))
            default:
                var cx: Float = 0, cy: Float = 0
                for i in b.first..<(b.first + b.count) { cx += P[i].x; cy += P[i].y }
                cx /= Float(b.count); cy /= Float(b.count)
                let q = P[b.first + 1], ang = atan2(q.y - p.y, q.x - p.x) - b.ref
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(cx), y: CGFloat(cy))
                ctx.rotate(by: CGFloat(ang))
                ctx.translateBy(x: CGFloat(-b.mx), y: CGFloat(-b.my))
                shape(b, ang: CGFloat(ang), ctx)
                ctx.restoreGState()
            }
        }
        if filings {                 // iron filings: steel needles with a dark edge, so they read on any wallpaper
            let path = CGMutablePath()
            for b in sim.bodies where !b.dead && b.kind == .filing {
                let p = P[b.first], q = P[b.first + 1]
                let dx = q.x - p.x, dy = q.y - p.y, d = max(hypot(dx, dy), 1), ex = dx / d * 1.3, ey = dy / d * 1.3
                path.move(to: CGPoint(x: CGFloat(p.x - ex), y: CGFloat(p.y - ey)))
                path.addLine(to: CGPoint(x: CGFloat(q.x + ex), y: CGFloat(q.y + ey)))
            }
            ctx.setLineCap(.round)
            ctx.setStrokeColor(rgb(20, 24, 28, 0.75)); ctx.setLineWidth(3.2); ctx.addPath(path); ctx.strokePath()
            ctx.setStrokeColor(rgb(176, 183, 192)); ctx.setLineWidth(1.6); ctx.addPath(path); ctx.strokePath()
        }
        if !sim.sparks.isEmpty {
            ctx.setLineCap(.round)
            for s in sim.sparks where !s.dead {
                let T = 1 - s.age / s.life, a = CGFloat(min(1, (s.life - s.age) / 0.35)), (r, g, bl) = heat(T)
                let p0 = CGPoint(x: CGFloat(s.x - s.vx * 0.014), y: CGFloat(s.y - s.vy * 0.014)), p1 = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                let sz = CGFloat(s.sz)
                if light {           // a faint dark edge so hot sparks read on a bright wallpaper
                    ctx.setStrokeColor(rgb(70, 35, 0, 0.22 * a)); ctx.setLineWidth(sz + 1.2)
                    ctx.move(to: p0); ctx.addLine(to: p1); ctx.strokePath()
                }
                ctx.setStrokeColor(rgb(r, g, bl, 0.25 * a)); ctx.setLineWidth(sz * 3)
                ctx.move(to: p0); ctx.addLine(to: p1); ctx.strokePath()
                ctx.setStrokeColor(rgb(r, g, bl, a)); ctx.setLineWidth(sz)
                ctx.move(to: p0); ctx.addLine(to: p1); ctx.strokePath()
            }
        }
        if alpha < 1 { ctx.endTransparencyLayer() }
        ctx.restoreGState()
    }

    /// white-hot → yellow → green as a spark cools
    private static func heat(_ t: Float) -> (CGFloat, CGFloat, CGFloat) {
        let stops: [(Float, SIMD3<Float>)] = [(0, SIMD3(40, 200, 80)), (0.45, SIMD3(150, 235, 90)), (0.72, SIMD3(255, 205, 95)), (1, SIMD3(255, 252, 236))]
        let t = min(max(t, 0), 1)
        for i in 1..<stops.count where t <= stops[i].0 {
            let (a, ca) = stops[i - 1], (b, cb) = stops[i], f = (t - a) / (b - a), c = ca + (cb - ca) * f
            return (CGFloat(c.x), CGFloat(c.y), CGFloat(c.z))
        }
        return (255, 252, 236)
    }

    // MARK: sprites (drawn y-up, so the highlight sits low here and ends up top-left once drawn flipped)

    private static var sprites: [String: (CGImage, CGFloat)] = [:]
    private static func sprite(_ kind: CornerPhysics.Kind, r rIn: Float, tone: Int) -> (CGImage, CGFloat) {
        let r = CGFloat((rIn * 2).rounded() / 2), key = "\(kind)\(r)\(tone)"
        if let s = sprites[key] { return s }
        let pad: CGFloat = 1.5, R = r + pad, K: CGFloat = 4, n = Int(ceil(R * 2 * K))
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: K, y: K); c.translateBy(x: R, y: R)
        let hl = CGPoint(x: -0.35 * r, y: -0.4 * r)
        let colors: [CGColor], locs: [CGFloat]
        switch kind {
        case .bead:
            let mid = [rgb(52, 199, 89), rgb(45, 177, 82), rgb(71, 213, 108)][tone % 3]
            colors = [rgb(196, 246, 211), mid, rgb(27, 131, 58)]; locs = [0, 0.5, 1]
        default:
            colors = [rgb(255, 255, 255), rgb(203, 208, 214), rgb(95, 101, 110)]; locs = [0, 0.4, 1]
        }
        let circle = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
        c.saveGState(); c.addEllipse(in: circle); c.clip()
        let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locs)!
        c.drawRadialGradient(g, startCenter: hl, startRadius: r * 0.1, endCenter: .zero, endRadius: r, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
        c.setStrokeColor(rgb(0, 0, 0, 0.3)); c.setLineWidth(0.6); c.strokeEllipse(in: circle)
        let s = (c.makeImage()!, R)
        sprites[key] = s
        return s
    }

    // MARK: parts, in their own coordinates (x along the part, y down)

    private static let silver = rgb(201, 206, 213)
    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    private static func rounded(_ r: CGRect, _ radius: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) -> CGPath {
        CGPath(roundedRect: r.offsetBy(dx: dx, dy: dy), cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private static func shape(_ b: CornerPhysics.Body, ang: CGFloat, _ c: CGContext) {
        switch b.kind {
        case .screw:
            c.setFillColor(metal); c.setStrokeColor(metalDark); c.setLineWidth(0.8)
            c.move(to: p(-4, -2.1)); c.addLine(to: p(6, -2.1)); c.addLine(to: p(8, 0))
            c.addLine(to: p(6, 2.1)); c.addLine(to: p(-4, 2.1)); c.closePath(); c.drawPath(using: .fillStroke)
            for x in stride(from: CGFloat(-3), to: 6, by: 1.7) { c.move(to: p(x, -2.1)); c.addLine(to: p(x + 1, 2.1)) }
            c.strokePath()
            c.addPath(rounded(CGRect(x: -10.4, y: -4.6, width: 6.4, height: 9.2), 1.8)); c.drawPath(using: .fillStroke)
            c.setFillColor(metalDark); c.fill(CGRect(x: -10.4, y: -0.6, width: 3.2, height: 1.2))
        case .chip:                  // a black IC with legs on both long sides
            c.setFillColor(silver)
            for x: CGFloat in [-6.75, -2.25, 2.25, 6.75] {
                c.fill(CGRect(x: x - 0.8, y: -7.2, width: 1.6, height: 2.4)); c.fill(CGRect(x: x - 0.8, y: 4.8, width: 1.6, height: 2.4))
            }
            c.setFillColor(rgb(29, 31, 35)); c.setStrokeColor(.black); c.setLineWidth(0.5)
            c.addPath(rounded(CGRect(x: -8.5, y: -5, width: 17, height: 10), 1)); c.drawPath(using: .fillStroke)
            c.setFillColor(rgb(54, 58, 64)); c.fill(CGRect(x: -8, y: -4.5, width: 16, height: 1.2))
            c.setFillColor(rgb(74, 79, 87)); c.fillEllipse(in: CGRect(x: -6.9, y: -3.1, width: 1.8, height: 1.8))
            c.setFillColor(rgb(205, 210, 215, 0.55)); c.fill(CGRect(x: -4, y: 0.2, width: 9, height: 0.9)); c.fill(CGRect(x: -4, y: 2, width: 6, height: 0.9))
        case .pcb:                   // a broken piece of circuit board with copper traces and pads
            let edge = b.outline.map { p(CGFloat($0.x), CGFloat($0.y)) }
            c.addLines(between: edge); c.closePath()
            c.setFillColor(rgb(31, 122, 58)); c.setStrokeColor(rgb(13, 71, 32)); c.setLineWidth(0.7); c.drawPath(using: .fillStroke)
            c.setStrokeColor(rgb(201, 141, 62)); c.setLineWidth(0.9); c.setLineJoin(.round)
            c.addLines(between: [p(-10, -3), p(-3, -3), p(0, 0), p(9, 0)])
            c.addLines(between: [p(-10, 3), p(4, 3), p(7, 4.6)])
            c.addLines(between: [p(-6, -5.5), p(-6, -3)])
            c.strokePath()
            for q in [p(-10, -3), p(9, 0), p(-10, 3), p(7, 4.6)] {
                c.setFillColor(rgb(216, 181, 106)); c.fillEllipse(in: CGRect(x: q.x - 1.4, y: q.y - 1.4, width: 2.8, height: 2.8))
                c.setFillColor(rgb(15, 42, 24)); c.fillEllipse(in: CGRect(x: q.x - 0.5, y: q.y - 0.5, width: 1, height: 1))
            }
            c.setFillColor(silver); c.fillEllipse(in: CGRect(x: 2.4, y: -5, width: 3.2, height: 3.2))
            c.setFillColor(rgb(34, 37, 42)); c.fill(CGRect(x: -4.5, y: 0.8, width: 3.6, height: 1.8))
        case .resistor:              // beige body, colour bands, wire legs
            c.setStrokeColor(rgb(195, 200, 207)); c.setLineWidth(0.8)
            c.move(to: p(-10.5, 0)); c.addLine(to: p(10.5, 0)); c.strokePath()
            c.setFillColor(rgb(214, 191, 143)); c.setStrokeColor(rgb(154, 132, 87)); c.setLineWidth(0.5)
            c.addPath(rounded(CGRect(x: -5.5, y: -2.2, width: 11, height: 4.4), 2.2)); c.drawPath(using: .fillStroke)
            let sets: [[CGColor]] = [[rgb(107, 59, 29), rgb(17, 17, 17), rgb(214, 58, 42), rgb(200, 162, 60)],
                                     [rgb(214, 58, 42), rgb(138, 63, 209), rgb(107, 59, 29), rgb(200, 162, 60)],
                                     [rgb(224, 138, 42), rgb(224, 138, 42), rgb(17, 17, 17), rgb(185, 190, 197)]]
            for (x, col) in zip([CGFloat(-3.6), -1.8, 0, 2.8], sets[b.tone % 3]) { c.setFillColor(col); c.fill(CGRect(x: x, y: -2.2, width: 1, height: 4.4)) }
        case .capacitor:             // a blue electrolytic can lying on its side
            c.setStrokeColor(rgb(195, 200, 207)); c.setLineWidth(0.7)
            c.move(to: p(-7, -1.3)); c.addLine(to: p(-11, -1.7)); c.move(to: p(-7, 1.3)); c.addLine(to: p(-11, 1.9)); c.strokePath()
            c.setFillColor(rgb(46, 95, 209)); c.setStrokeColor(rgb(24, 58, 138)); c.setLineWidth(0.5)
            c.addPath(rounded(CGRect(x: -7, y: -3.6, width: 14, height: 7.2), 1.5)); c.drawPath(using: .fillStroke)
            c.setFillColor(rgb(205, 215, 240, 0.8)); c.fill(CGRect(x: -7, y: -3.6, width: 14, height: 1.6))
            c.setFillColor(silver); c.fill(CGRect(x: 5.6, y: -3.6, width: 1.4, height: 7.2))
            c.setFillColor(rgb(255, 255, 255, 0.28)); c.fill(CGRect(x: -6, y: 0.6, width: 11, height: 0.8))
        case .wire:                  // a bent piece of insulated wire with bare copper ends
            let pts = b.outline.map { p(CGFloat($0.x), CGFloat($0.y)) }
            guard let a = pts.first, let z = pts.last else { return }
            c.setLineJoin(.round); c.setLineCap(.round)
            c.setStrokeColor(rgb(213, 138, 60)); c.setLineWidth(1.2)
            c.move(to: p(a.x - 3, a.y)); c.addLine(to: a); c.move(to: z); c.addLine(to: p(z.x + 3, z.y)); c.strokePath()
            let insulation = [rgb(211, 58, 44), rgb(43, 111, 214), rgb(232, 194, 58)][b.tone % 3]
            c.setStrokeColor(rgb(0, 0, 0, 0.4)); c.setLineWidth(3.8); c.addLines(between: pts); c.strokePath()
            c.setStrokeColor(insulation); c.setLineWidth(2.8); c.addLines(between: pts); c.strokePath()
            c.setLineCap(.butt)
        case .cell:
            drawBattery(c, ang: ang)
        default: break
        }
    }

    /// The system's charging battery symbol made solid. The light comes from the top of the screen and the thickness
    /// falls down-right on screen, whichever way the battery has turned, so both are worked out in its own frame.
    private static func drawBattery(_ c: CGContext, ang: CGFloat) {
        let s = sin(ang), co = cos(ang)
        let up = CGVector(dx: -s, dy: -co)                                   // screen up, in the battery's frame
        let depth = CGVector(dx: 1.4 * co + 2.8 * s, dy: -1.4 * s + 2.8 * co) // screen (1.4, 2.8)
        func body(_ k: CGFloat) -> CGPath {
            let path = CGMutablePath()
            path.addPath(rounded(CGRect(x: -22, y: -10.5, width: 44, height: 21), 7.5, dx: depth.dx * k, dy: depth.dy * k))
            path.addPath(rounded(CGRect(x: 21.5, y: -4, width: 4.5, height: 8), 2.25, dx: depth.dx * k, dy: depth.dy * k))
            return path
        }
        c.addPath(body(1)); c.setFillColor(rgb(11, 63, 28)); c.fillPath()
        c.addPath(body(0.5)); c.setFillColor(rgb(18, 96, 43)); c.fillPath()
        let front = body(0)
        c.saveGState()
        c.addPath(front); c.clip()
        let g = CGGradient(colorsSpace: space, colors: [rgb(140, 245, 168), rgb(54, 201, 92), rgb(27, 138, 59)] as CFArray, locations: [0, 0.45, 1])!
        c.drawLinearGradient(g, start: p(up.dx * 11, up.dy * 11), end: p(-up.dx * 11, -up.dy * 11), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
        c.addPath(front); c.setStrokeColor(rgb(8, 70, 30, 0.9)); c.setLineWidth(1.5); c.strokePath()
        c.addPath(rounded(CGRect(x: -20.4, y: -8.9, width: 40.8, height: 17.8), 6)); c.setStrokeColor(rgb(255, 255, 255, 0.3)); c.setLineWidth(1); c.strokePath()
        func bolt(_ k: CGFloat) -> CGPath {
            let path = CGMutablePath()
            let pts = [p(1.6, -8.2), p(-4.4, 1.3), p(-0.4, 1.3), p(-2.4, 8.2), p(4.6, -1.4), p(0.8, -1.4), p(3.2, -8.2)]
            path.addLines(between: pts.map { p($0.x + depth.dx * k, $0.y + depth.dy * k) }); path.closeSubpath()
            return path
        }
        c.setLineJoin(.round)
        c.addPath(bolt(0.45)); c.setFillColor(rgb(0, 60, 20, 0.55)); c.fillPath()
        c.addPath(bolt(0)); c.setFillColor(.white); c.fillPath()
        c.addPath(bolt(0)); c.setStrokeColor(rgb(0, 80, 30, 0.45)); c.setLineWidth(0.6); c.strokePath()
        c.saveGState()                // a soft gloss on the side that faces up
        c.addPath(front); c.clip()
        c.translateBy(x: up.dx * 6.5, y: up.dy * 6.5); c.rotate(by: atan2(up.dy, up.dx) + .pi / 2)
        c.setFillColor(rgb(255, 255, 255, 0.32)); c.fillEllipse(in: CGRect(x: -17, y: -3.2, width: 34, height: 6.4))
        c.restoreGState()
    }
}

/// Transparent, click-through view along the bottom of the screen that runs one physics plug-in animation.
final class PhysicsView: NSView {
    let sim: CornerPhysics
    let light: Bool
    var onFinish: (() -> Void)?
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private(set) var frames = 0
    private(set) var worstFrame: Double = 0

    init(frame: NSRect, sim: CornerPhysics, light: Bool) {
        self.sim = sim; self.light = light
        super.init(frame: frame)
        wantsLayer = true
        layer?.isOpaque = false
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func start() {
        let l = displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }
    func halt() { link?.invalidate(); link = nil }

    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = last.map { now - $0 } ?? 1.0 / 60
        if last != nil { worstFrame = max(worstFrame, dt) }
        last = now
        sim.advance(by: dt)
        frames += 1
        needsDisplay = true
        if sim.finished {
            halt()
            DispatchQueue.main.async { self.onFinish?() }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        PhysicsArt.draw(sim, in: ctx, light: light)
    }
}

/// `--physics-frames DIR --physics NAME`: renders the bottom-left corner over a wallpaper to PNGs, for checking.
enum PhysicsDump {
    static func run(dir: URL, style: PhysicsStyle, level: Double, background: String?, light: Bool, times: [Double],
                    widthPt: Int = 1710, heightPt: Int = 1112, cropW: Int = 1000, stripH: Int = 600, scale: Int = 2) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sim = CornerPhysics(style: style, width: Float(widthPt), height: Float(stripH), level: level)
        print("[\(style.title)] \(sim.summary)")
        let W = cropW * scale, H = stripH * scale
        let bg = background.flatMap { NSImage(contentsOfFile: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        var t = 0.0
        for (n, target) in times.enumerated() {
            while t < target - 1e-9 { sim.advance(by: 1.0 / 60); t += 1.0 / 60 }
            let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            if let bg {          // the wallpaper fills the whole screen; this is its bottom strip
                c.draw(bg, in: CGRect(x: 0, y: 0, width: widthPt, height: heightPt))
            } else {
                c.setFillColor(light ? CGColor(gray: 0.85, alpha: 1) : CGColor(gray: 0.12, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: cropW, height: stripH))
            }
            c.translateBy(x: 0, y: CGFloat(stripH)); c.scaleBy(x: 1, y: -1)
            PhysicsArt.draw(sim, in: c, light: light)
            let url = dir.appendingPathComponent(String(format: "%@_%02d_%.2fs.png", style.rawValue, n, target))
            if let img = c.makeImage() { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url) }
        }
        print("frames: \(dir.path)")
    }
}
