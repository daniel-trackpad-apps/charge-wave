import AppKit

/// Draws a `CornerPhysics` world with Core Graphics, into a context whose y axis points down (a flipped view or a
/// flipped bitmap). Round things are cached sprites; the rest are small vector drawings.
enum PhysicsArt {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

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

        if !sim.dominoes.isEmpty { drawDominoes(sim, ctx) }
        let P = sim.parts
        var filings = false
        for b in sim.bodies where !b.dead {
            let p = P[b.first]
            switch b.kind {
            case .filing: filings = true
            case .bead, .ball:
                let (img, R) = sprite(b.kind, r: b.r, tone: b.tone)
                ctx.draw(img, in: CGRect(x: CGFloat(p.x) - R, y: CGFloat(p.y) - R, width: 2 * R, height: 2 * R))
            case .kernel, .popcorn:
                let (img, R) = cornSprite(b.kind, r: b.r, tone: b.tone)
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(p.x), y: CGFloat(p.y)); ctx.rotate(by: CGFloat(b.roll))
                ctx.draw(img, in: CGRect(x: -R, y: -R, width: 2 * R, height: 2 * R))
                ctx.restoreGState()
            case .bubble:
                drawBubble(b, p, t: sim.simT, light: light, ctx)
            case .bear:
                drawBear(b, P, ctx)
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
        drawExtras(sim, ctx)
        if let e = sim.extras { ExtrasArt.draw(e, ctx, light: light) }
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

    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    private static func rounded(_ r: CGRect, _ radius: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) -> CGPath {
        CGPath(roundedRect: r.offsetBy(dx: dx, dy: dy), cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private static func shape(_ b: CornerPhysics.Body, ang: CGFloat, _ c: CGContext) {
        switch b.kind {
        case .cell:
            drawBattery(c, ang: ang)
        case .coin:
            drawCoin(b, c)
        case .horseshoe:
            drawHorseshoe(c)
        default: break
        }
    }

    /// The system's charging battery symbol made solid. The light comes from the top of the screen and the thickness
    /// falls down-right on screen, whichever way the battery has turned, so both are worked out in its own frame.
    /// a red horseshoe magnet with bare steel poles, opening to the left
    private static func drawHorseshoe(_ c: CGContext) {
        let u = CGMutablePath()
        u.move(to: CGPoint(x: -12.5, y: -6)); u.addLine(to: CGPoint(x: 2, y: -6))
        u.addArc(center: CGPoint(x: 2, y: 0), radius: 6, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        u.addLine(to: CGPoint(x: -12.5, y: 6))
        c.setLineJoin(.round)
        c.setStrokeColor(rgb(92, 10, 16)); c.setLineWidth(7.4); c.addPath(u); c.strokePath()
        c.setStrokeColor(rgb(214, 38, 46)); c.setLineWidth(5.8); c.addPath(u); c.strokePath()
        c.saveGState(); c.translateBy(x: -0.4, y: -1.1)
        c.setStrokeColor(rgb(255, 130, 130, 0.55)); c.setLineWidth(1.3); c.addPath(u); c.strokePath(); c.restoreGState()
        for y: CGFloat in [-6, 6] {      // the steel pole ends
            let r = CGRect(x: -13.2, y: y - 3.7, width: 6.4, height: 7.4)
            c.setFillColor(rgb(200, 205, 212)); c.fill(r)
            c.setFillColor(rgb(240, 242, 245)); c.fill(CGRect(x: r.minX, y: r.minY + 0.8, width: r.width, height: 1.4))
            c.setStrokeColor(rgb(80, 86, 94)); c.setLineWidth(0.7); c.stroke(r)
        }
    }

    private static let gum: [(CGColor, CGColor)] = [(rgb(255, 59, 48), rgb(196, 29, 20)), (rgb(255, 149, 0), rgb(198, 106, 0)),
        (rgb(255, 214, 10), rgb(201, 163, 0)), (rgb(48, 209, 88), rgb(27, 138, 59)), (rgb(48, 209, 88), rgb(27, 138, 59)),
        (rgb(242, 242, 244), rgb(185, 188, 196)), (rgb(255, 95, 162), rgb(196, 46, 112))]
    /// a translucent gummy bear, drawn on its (squashed) circles, so it squashes on screen too
    private static func drawBear(_ b: CornerPhysics.Body, _ P: [CornerPhysics.Particle], _ c: CGContext) {
        let p = (b.first..<(b.first + b.count)).map { P[$0] }, h = p[0], sc = CGFloat(p[1].r / 5.6)
        let co = CGFloat(cos(b.th)), si = CGFloat(sin(b.th)), (c0, c1) = gum[b.tone % gum.count]
        func at(_ o: CornerPhysics.Particle, _ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
            CGPoint(x: CGFloat(o.x) + (co * dx - si * dy) * sc, y: CGFloat(o.y) + (si * dx + co * dy) * sc)
        }
        func shape(_ ox: CGFloat, _ oy: CGFloat) -> CGPath {
            let m = CGMutablePath()
            for q in p { m.addEllipse(in: CGRect(x: CGFloat(q.x - q.r) + ox, y: CGFloat(q.y - q.r) + oy, width: CGFloat(2 * q.r), height: CGFloat(2 * q.r))) }
            for sx: CGFloat in [-1, 1] { let e = at(h, sx * 3.4, -3.9); m.addEllipse(in: CGRect(x: e.x + ox - 1.9 * sc, y: e.y + oy - 1.9 * sc, width: 3.8 * sc, height: 3.8 * sc)) }
            return m
        }
        c.saveGState(); c.setAlpha(0.9)
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        c.setFillColor(c1); c.addPath(shape(0.5, 0.9)); c.fillPath()
        c.saveGState(); c.addPath(shape(0, 0)); c.clip()
        let g = CGGradient(colorsSpace: space, colors: [rgb(255, 255, 255, 0.55), c0, c1] as CFArray, locations: [0, 0.35, 1])!
        c.drawRadialGradient(g, startCenter: CGPoint(x: CGFloat(p[1].x) - 2, y: CGFloat(p[1].y) - 3), startRadius: 1,
                             endCenter: CGPoint(x: CGFloat(p[1].x), y: CGFloat(p[1].y)), endRadius: 13 * sc, options: [.drawsAfterEndLocation])
        c.restoreGState()
        c.endTransparencyLayer(); c.restoreGState()
        // light catches the top of the head and the belly; two eyes and a nose
        c.setFillColor(rgb(255, 255, 255, 0.55))
        for (o, dx, dy, rx, ry) in [(h, -1.6, -2.2, 1.6, 0.9), (p[1], -1.8, -2.2, 2.0, 1.1)] as [(CornerPhysics.Particle, CGFloat, CGFloat, CGFloat, CGFloat)] {
            let e = at(o, dx, dy)
            c.saveGState(); c.translateBy(x: e.x, y: e.y); c.rotate(by: CGFloat(b.th) - 0.5)
            c.fillEllipse(in: CGRect(x: -rx * sc, y: -ry * sc, width: 2 * rx * sc, height: 2 * ry * sc)); c.restoreGState()
        }
        c.setFillColor(rgb(0, 0, 0, 0.35))
        for sx: CGFloat in [-1, 1] { let e = at(h, sx * 1.6, -0.4); c.fillEllipse(in: CGRect(x: e.x - 0.65 * sc, y: e.y - 0.65 * sc, width: 1.3 * sc, height: 1.3 * sc)) }
        let n = at(h, 0, 1.5)
        c.saveGState(); c.translateBy(x: n.x, y: n.y); c.rotate(by: CGFloat(b.th))
        c.fillEllipse(in: CGRect(x: -0.9 * sc, y: -0.6 * sc, width: 1.8 * sc, height: 1.2 * sc)); c.restoreGState()
    }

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


    // MARK: the newer styles

    private static let boltPoints = [p(1.6, -8.2), p(-4.4, 1.3), p(-0.4, 1.3), p(-2.4, 8.2), p(4.6, -1.4), p(0.8, -1.4), p(3.2, -8.2)]
    private static func boltPath() -> CGPath { let b = CGMutablePath(); b.addLines(between: boltPoints); b.closeSubpath(); return b }
    private static let confettiColors = [rgb(48, 209, 88), rgb(52, 199, 89), rgb(255, 214, 10), rgb(255, 159, 10), rgb(255, 55, 95),
                                         rgb(100, 210, 255), rgb(191, 90, 242), rgb(255, 255, 255), rgb(10, 132, 255)]
    private static let pipSpots: [[(CGFloat, CGFloat)]] = [[], [(0, 0)], [(-1, -1), (1, 1)], [(-1, -1), (0, 0), (1, 1)],
        [(-1, -1), (1, -1), (-1, 1), (1, 1)], [(-1, -1), (1, -1), (0, 0), (-1, 1), (1, 1)], [(-1, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (1, 1)]]

    /// ivory dominoes with pips; the last one is green with the charging bolt. Each rises into place one after another.
    private static func drawDominoes(_ sim: CornerPhysics, _ c: CGContext) {
        let W = CGFloat(CornerPhysics.domW), H = CGFloat(CornerPhysics.domH), h = CGFloat(sim.h), n = sim.dominoes.count
        let ivory = CGGradient(colorsSpace: space, colors: [rgb(255, 253, 246), rgb(217, 212, 198)] as CFArray, locations: [0, 1])!
        let green = CGGradient(colorsSpace: space, colors: [rgb(95, 224, 138), rgb(31, 154, 69)] as CFArray, locations: [0, 1])!
        for (i, d) in sim.dominoes.enumerated() {
            let k = CGFloat(min(1, max(0, (sim.simT - 0.016 * Float(i)) / 0.18)))
            guard k > 0 else { continue }
            let e = 1 - pow(1 - k, 3), last = i == n - 1
            c.saveGState()
            c.setAlpha(e)
            c.translateBy(x: CGFloat(d.x) + W, y: h + (1 - e) * H * 0.6)
            c.rotate(by: CGFloat(d.th))
            let body = rounded(CGRect(x: -W, y: -H, width: W, height: H), 1.8)
            c.saveGState(); c.addPath(body); c.clip()
            c.drawLinearGradient(last ? green : ivory, start: p(-W, 0), end: p(0, 0), options: [])
            c.restoreGState()
            c.addPath(body); c.setStrokeColor(last ? rgb(13, 90, 38) : rgb(30, 30, 30, 0.55)); c.setLineWidth(0.8); c.strokePath()
            if last {
                c.translateBy(x: -W / 2, y: -H / 2); c.scaleBy(x: 0.55, y: 0.55)
                c.addPath(boltPath()); c.setFillColor(.white); c.fillPath()
            } else {
                c.setFillColor(rgb(40, 40, 40, 0.5)); c.fill(CGRect(x: -W + 1.5, y: -H / 2 - 0.4, width: W - 3, height: 0.8))
                c.setFillColor(rgb(34, 34, 34))
                for (half, cy) in [(d.pips.0, -H * 0.75), (d.pips.1, -H * 0.25)] {
                    for (x, y) in pipSpots[half] { c.fillEllipse(in: CGRect(x: -W / 2 + x * 2.4 - 0.95, y: cy + y * 4 - 0.95, width: 1.9, height: 1.9)) }
                }
            }
            c.restoreGState()
        }
    }

    /// a gold coin seen at a tilt that changes as it flips, with its edge and an embossed bolt
    private static func drawCoin(_ b: CornerPhysics.Body, _ c: CGContext) {
        let rx: CGFloat = 7.4, ry = 2.6 + 4.6 * abs(CGFloat(sin(b.ph)))
        let face = CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry)
        c.setFillColor(rgb(138, 90, 6)); c.fillEllipse(in: face.offsetBy(dx: 0, dy: 1.3))
        c.saveGState(); c.addEllipse(in: face); c.clip()
        let g = CGGradient(colorsSpace: space, colors: [rgb(255, 243, 176), rgb(245, 197, 52), rgb(184, 128, 15)] as CFArray, locations: [0, 0.45, 1])!
        c.drawLinearGradient(g, start: p(0, -ry), end: p(0, ry), options: [])
        c.restoreGState()
        c.setStrokeColor(rgb(138, 90, 6)); c.setLineWidth(0.6); c.strokeEllipse(in: face)
        c.setStrokeColor(rgb(150, 95, 0, 0.55)); c.strokeEllipse(in: face.insetBy(dx: rx * 0.24, dy: ry * 0.24))
        if ry > 3.6 {
            c.saveGState(); c.scaleBy(x: 0.5, y: 0.5 * ry / rx)
            c.addPath(boltPath()); c.setFillColor(rgb(165, 108, 5, 0.8)); c.fillPath()
            c.restoreGState()
        }
    }

    /// a soap bubble: almost clear, with a rainbow rim that slides round, a highlight and a soft reflection
    private static func drawBubble(_ b: CornerPhysics.Body, _ p: CornerPhysics.Particle, t: Float, light: Bool, _ c: CGContext) {
        let r = CGFloat(p.r), w = 1 + 0.045 * CGFloat(sin(t * 8 + b.ph))
        c.saveGState()
        c.translateBy(x: CGFloat(p.x), y: CGFloat(p.y)); c.scaleBy(x: w, y: 1 / w)
        let disc = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
        c.saveGState(); c.addEllipse(in: disc); c.clip()
        let fill = CGGradient(colorsSpace: space, colors: [rgb(255, 255, 255, 0.03), rgb(210, 240, 255, 0.10), rgb(230, 250, 255, 0.34)] as CFArray,
                              locations: [0, 0.8, 1])!
        c.drawRadialGradient(fill, startCenter: .zero, startRadius: r * 0.2, endCenter: .zero, endRadius: r, options: [])
        c.restoreGState()
        if light { c.setStrokeColor(rgb(40, 70, 110, 0.18)); c.setLineWidth(2.2); c.strokeEllipse(in: disc) }
        let hues: [SIMD3<Float>] = [SIMD3(255, 120, 200), SIMD3(255, 220, 110), SIMD3(120, 255, 170), SIMD3(100, 210, 255), SIMD3(190, 140, 255)]
        let segs = 20, turn = CGFloat(t * 1.5 + b.ph)
        c.setLineWidth(1.3); c.setLineCap(.butt)
        for i in 0..<segs {
            let f = Float(i) / Float(segs) * Float(hues.count), a = hues[Int(f) % hues.count], z = hues[(Int(f) + 1) % hues.count]
            let col = a + (z - a) * (f - f.rounded(.down))
            let a0 = turn + CGFloat(i) / CGFloat(segs) * 2 * .pi
            c.setStrokeColor(rgb(CGFloat(col.x), CGFloat(col.y), CGFloat(col.z), 0.8))
            c.addArc(center: .zero, radius: r, startAngle: a0, endAngle: a0 + 2 * .pi / CGFloat(segs) + 0.02, clockwise: false)
            c.strokePath()
        }
        c.saveGState()
        c.translateBy(x: -r * 0.38, y: -r * 0.42); c.rotate(by: -0.7)
        c.setFillColor(rgb(255, 255, 255, 0.85)); c.fillEllipse(in: CGRect(x: -r * 0.2, y: -r * 0.11, width: r * 0.4, height: r * 0.22))
        c.restoreGState()
        c.setStrokeColor(rgb(255, 255, 255, 0.4)); c.setLineWidth(1)
        c.addArc(center: .zero, radius: r * 0.72, startAngle: 0.3, endAngle: 1.2, clockwise: false); c.strokePath()
        c.restoreGState()
    }

    /// streamers, confetti, and the short-lived bits: pop rings, droplets and coin glints
    private static func drawExtras(_ sim: CornerPhysics, _ c: CGContext) {
        c.setLineJoin(.round); c.setLineCap(.round)
        for r in sim.ribbons {
            let nd = r.nd.filter(\.live).map { p(CGFloat($0.x), CGFloat($0.y)) }
            guard nd.count >= 2 else { continue }
            let path = CGMutablePath()
            path.move(to: nd[0])
            for i in 1..<(nd.count - 1) { path.addQuadCurve(to: p((nd[i].x + nd[i + 1].x) / 2, (nd[i].y + nd[i + 1].y) / 2), control: nd[i]) }
            path.addLine(to: nd[nd.count - 1])
            c.addPath(path); c.setStrokeColor(confettiColors[r.col]); c.setLineWidth(2.4); c.strokePath()
            c.addPath(path); c.setStrokeColor(rgb(255, 255, 255, 0.35)); c.setLineWidth(0.8); c.strokePath()
        }
        c.setLineCap(.butt)
        for q in sim.papers {
            let face = q.rest ? q.flat : cos(q.phi)
            let rect = CGRect(x: CGFloat(-q.w / 2), y: CGFloat(-q.h / 2), width: CGFloat(q.w), height: CGFloat(q.h))
            c.saveGState()
            c.translateBy(x: CGFloat(q.x), y: CGFloat(q.y)); c.rotate(by: CGFloat(q.rot)); c.scaleBy(x: 1, y: CGFloat(max(0.12, abs(face))))
            c.setFillColor(confettiColors[q.col]); c.fill(rect)
            if face < 0 && !q.rest { c.setFillColor(rgb(0, 0, 0, 0.22)); c.fill(rect) }      // the back of the paper is a little darker
            c.restoreGState()
        }
        c.setLineWidth(1.2)
        for g in sim.rings {
            let k = CGFloat(g.age / g.life), rr = CGFloat(g.r) * (0.6 + 0.5 * k)
            c.setStrokeColor(g.warm ? rgb(255, 250, 235, 0.8 * (1 - k)) : rgb(235, 250, 255, 0.8 * (1 - k)))
            c.strokeEllipse(in: CGRect(x: CGFloat(g.x) - rr, y: CGFloat(g.y) - rr, width: 2 * rr, height: 2 * rr))
        }
        for d in sim.drops {
            c.setFillColor(rgb(225, 246, 255, CGFloat(1 - d.age / d.life)))
            c.fillEllipse(in: CGRect(x: CGFloat(d.x) - 1.1, y: CGFloat(d.y) - 1.1, width: 2.2, height: 2.2))
        }
        c.setFillColor(rgb(255, 250, 215, 0.95))
        for g in sim.glints {
            let s = CGFloat(sin(g.age / 0.35 * .pi)) * 5, x = CGFloat(g.x), y = CGFloat(g.y)
            c.addLines(between: [p(x - s, y), p(x, y - 0.8), p(x + s, y), p(x, y + 0.8)]); c.closePath()
            c.addLines(between: [p(x, y - s), p(x + 0.8, y), p(x, y + s), p(x - 0.8, y)]); c.closePath()
            c.fillPath()
        }
    }

    private static var cornSprites: [String: (CGImage, CGFloat)] = [:]
    /// a corn kernel, or a popped puff made of a few overlapping cream blobs (a different puff per tone)
    private static func cornSprite(_ kind: CornerPhysics.Kind, r rIn: Float, tone: Int) -> (CGImage, CGFloat) {
        let r = CGFloat((rIn * 2).rounded() / 2), key = "\(kind)\(r)\(tone)"
        if let s = cornSprites[key] { return s }
        let R = r + 2, K: CGFloat = 4, n = Int(ceil(R * 2 * K))
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: K, y: K); c.translateBy(x: R, y: R)
        if kind == .kernel {
            let g = CGGradient(colorsSpace: space, colors: [rgb(255, 233, 168), rgb(240, 169, 37), rgb(168, 98, 12)] as CFArray, locations: [0, 0.5, 1])!
            let e = CGRect(x: -r * 1.05, y: -r * 0.9, width: r * 2.1, height: r * 1.8)
            c.saveGState(); c.addEllipse(in: e); c.clip()
            c.drawRadialGradient(g, startCenter: p(-0.35 * r, -0.4 * r), startRadius: r * 0.1, endCenter: .zero, endRadius: r, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            c.restoreGState()
            c.setStrokeColor(rgb(90, 50, 0, 0.45)); c.setLineWidth(0.5); c.strokeEllipse(in: e)
        } else {
            let m = 4 + tone % 3, o = [0, 1.3, 2.5][tone % 3]
            var blobs: [(CGFloat, CGFloat, CGFloat)] = (0..<m).map { k in
                let a = o + Double(k) * 2 * .pi / Double(m) + .random(in: -0.5...0.5), d = r * .random(in: 0.2...0.42)
                return (CGFloat(cos(a)) * d, CGFloat(sin(a)) * d, r * .random(in: 0.48...0.66))
            }
            blobs.sort { $0.1 < $1.1 }
            let g = CGGradient(colorsSpace: space, colors: [rgb(255, 253, 245), rgb(251, 239, 207), rgb(227, 201, 142)] as CFArray, locations: [0, 0.7, 1])!
            for (x, y, q) in blobs {
                let e = CGRect(x: x - q, y: y - q, width: 2 * q, height: 2 * q)
                c.saveGState(); c.addEllipse(in: e); c.clip()
                c.drawRadialGradient(g, startCenter: p(x - q * 0.35, y - q * 0.4), startRadius: q * 0.1, endCenter: p(x, y), endRadius: q, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                c.restoreGState()
                c.setStrokeColor(rgb(140, 105, 40, 0.35)); c.setLineWidth(0.45); c.strokeEllipse(in: e)
            }
            let hull = blobs[min(2, blobs.count - 1)]
            c.setFillColor(rgb(217, 146, 31))
            c.fillEllipse(in: CGRect(x: hull.0 * 0.6 - r * 0.18, y: hull.1 * 0.6 - r * 0.12, width: r * 0.36, height: r * 0.24))
        }
        let s = (c.makeImage()!, R)
        cornSprites[key] = s
        return s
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
