import Foundation
import CoreGraphics

/// The plug-in animations that are not piles of rigid pieces: fireworks, paper planes, a slinky, butterflies and paint.
/// Same world as `CornerPhysics` (units, floor at y = h, wall at x = 0, port corner at (6, h − 6), 1/240 s substeps);
/// each system integrates its own physics.
final class CornerExtras {
    static let g: Float = 2400, dt: Float = 1.0 / 240
    private static func R(_ a: Float, _ b: Float) -> Float { Float.random(in: a...b) }
    private static func rad(_ d: Float) -> Float { d * .pi / 180 }
    /// a smooth wobble: a few sines at unrelated rates
    static func wav(_ t: Float, _ s: Float) -> Float { sin(t * 1.7 + s) * 0.5 + sin(t * 2.9 + s * 1.3) * 0.3 + sin(t * 4.3 + s * 2.1) * 0.2 }

    let style: PhysicsStyle, w: Float, h: Float, level: Float
    var cx: Float { 6 }
    var cy: Float { h - 6 }
    private(set) var simT: Float = 0
    /// once the action is over, the time at which the world may start fading
    private(set) var endBy: Float = .infinity
    private var queue: [(t: Float, f: () -> Void)] = []
    private var qi = 0

    init(style: PhysicsStyle, w: Float, h: Float, level: Float) { self.style = style; self.w = w; self.h = h; self.level = level }
    private func at(_ t: Float, _ f: @escaping () -> Void) { queue.append((t, f)) }

    /// sets up this connection; returns when to fade and what was rolled, for the log
    func build() -> (end: Float, summary: String) {
        let r: (Float, String)
        switch style {
        case .fireworks: r = buildFireworks()
        case .planes: r = buildPlanes()
        case .slinky: r = buildSlinky()
        case .butterflies: r = buildButterflies()
        case .paint: r = buildPaint()
        default: r = (6, "")
        }
        queue.sort { $0.t < $1.t }
        return r
    }

    func step() {
        while qi < queue.count, queue[qi].t <= simT { queue[qi].f(); qi += 1 }
        switch style {
        case .fireworks: stepFireworks()
        case .planes: stepPlanes()
        case .slinky: stepSlinky()
        case .butterflies: stepButterflies()
        case .paint: stepPaint()
        default: break
        }
        simT += Self.dt
    }

    // MARK: fireworks: rockets with thrust, drag and gravity; each shell bursts into a sphere of stars

    enum Shell { case peony, willow, crackle, ring, finale }
    struct Rocket { var x, y, vx, vy, a, A, burn, age: Float; var type: Shell; var col, col2: SIMD3<Float>; var dead = false }
    struct Star { var x, y, vx, vy, c, g, age, life: Float; var col: SIMD3<Float>; var type: Shell; var dead = false }
    struct Puff { var x, y, vx, vy, r, grow, age, life, a: Float }
    struct Flash { var x, y, age, life, R: Float; var col: SIMD3<Float> }
    struct Ember { var x, y, vx, vy, age, life: Float }
    private(set) var rockets: [Rocket] = [], stars: [Star] = [], smoke: [Puff] = [], flashes: [Flash] = [], embers: [Ember] = []
    private(set) var shake: Float = 0

    private func buildFireworks() -> (Float, String) {
        let n = max(1, Int((level * 4).rounded()))
        let cols: [SIMD3<Float>] = [SIMD3(255, 80, 120), SIMD3(255, 200, 70), SIMD3(90, 200, 255), SIMD3(200, 130, 255), SIMD3(255, 140, 50), SIMD3(255, 110, 200)]
        let types: [Shell] = [.peony, .willow, .crackle, .ring, .peony]
        var t: Float = 0
        for i in 0..<n {
            let last = i == n - 1, type = last ? Shell.finale : types.randomElement()!, col = last ? SIMD3<Float>(48, 209, 88) : cols.randomElement()!
            let col2 = last ? SIMD3<Float>(190, 255, 205) : [SIMD3<Float>(255, 235, 170), col].randomElement()!
            let a = Self.rad(Self.R(64, 84)), A = Self.R(6300, 7100), burn = Self.R(0.21, 0.25)
            at(t) { [unowned self] in self.rockets.append(Rocket(x: cx + 3, y: cy - 3, vx: 0, vy: 0, a: a, A: A, burn: burn, age: 0, type: type, col: col, col2: col2)) }
            t += Self.R(0.16, 0.3)
        }
        return (t + 2.1, "\(n) rockets")
    }

    private func stepFireworks() {
        let dt = Self.dt
        shake *= 1 - 16 * dt
        for i in rockets.indices where !rockets[i].dead {
            var r = rockets[i]
            r.age += dt
            let burning = r.age < r.burn
            var ax: Float = 0, ay = Self.g
            if burning {                // thrust along the launch line while the motor burns
                let dx = cos(r.a), dy = -sin(r.a)
                ax += dx * r.A; ay += dy * r.A
                if Self.R(0, 1) < 0.6 { embers.append(Ember(x: r.x, y: r.y, vx: -dx * Self.R(80, 220) + Self.R(-40, 40), vy: -dy * Self.R(80, 220) + Self.R(-40, 40), age: 0, life: Self.R(0.15, 0.35))) }
            }
            ax -= 0.4 * r.vx; ay -= 0.4 * r.vy
            r.vx += ax * dt; r.vy += ay * dt; r.x += r.vx * dt; r.y += r.vy * dt
            if Self.R(0, 1) < 0.3 { smoke.append(Puff(x: r.x, y: r.y, vx: Self.R(-12, 12), vy: Self.R(-18, -4), r: 1.2, grow: Self.R(10, 18), age: 0, life: Self.R(0.7, 1.2), a: 0.2)) }
            if !burning && (r.vy > -70 || r.age > r.burn + 1.3) { r.dead = true; burst(r) }
            rockets[i] = r
        }
        for i in stars.indices where !stars[i].dead {
            var s = stars[i]
            s.age += dt
            if s.age > s.life {
                s.dead = true
                if s.type == .crackle || (s.type == .finale && Self.R(0, 1) < 0.35) {
                    for _ in 0..<3 { flashes.append(Flash(x: s.x + Self.R(-5, 5), y: s.y + Self.R(-5, 5), age: -Self.R(0, 0.1), life: 0.05, R: 4.5, col: SIMD3(255, 255, 235))) }
                }
            } else {                    // linear air drag slows a star fast; then it sinks at its slow terminal speed
                let k = 1 - s.c * dt
                s.vx *= k; s.vy = s.vy * k + s.g * dt; s.x += s.vx * dt; s.y += s.vy * dt
                if s.y > h - 1 { s.dead = true }
            }
            stars[i] = s
        }
        for i in embers.indices { embers[i].age += dt; embers[i].vy += Self.g * 0.5 * dt; embers[i].x += embers[i].vx * dt; embers[i].y += embers[i].vy * dt }
        for i in smoke.indices { smoke[i].age += dt; smoke[i].x += smoke[i].vx * dt; smoke[i].y += smoke[i].vy * dt; smoke[i].r += smoke[i].grow * dt; smoke[i].vy -= 4 * dt }
        for i in flashes.indices { flashes[i].age += dt }
        if Int(simT * 240) % 30 == 0 {
            stars.removeAll { $0.dead }; embers.removeAll { $0.age >= $0.life }; smoke.removeAll { $0.age >= $0.life }; flashes.removeAll { $0.age >= $0.life }
        }
    }

    private func burst(_ r: Rocket) {
        let big = r.type == .finale, willow = r.type == .willow
        let m = big ? 160 : willow ? 80 : r.type == .ring ? 64 : Int(Self.R(90, 120)), s0 = big ? Self.R(330, 380) : Self.R(270, 340)
        let tilt = Self.R(0.25, 1), rot = Self.R(0, 3.14)
        flashes.append(Flash(x: r.x, y: r.y, age: 0, life: 0.18, R: big ? 150 : 105, col: r.col))
        for i in 0..<m {
            var vx: Float, vy: Float
            if r.type == .ring {
                let a = Float(i) / Float(m) * 6.283, ux = cos(a) * s0, uy = sin(a) * s0 * tilt
                vx = ux * cos(rot) - uy * sin(rot); vy = ux * sin(rot) + uy * cos(rot)
            } else {                    // a sphere of stars seen from the side: denser in the middle, like the real thing
                let a = Self.R(0, 6.283), z = Self.R(-1, 1), k = (1 - z * z).squareRoot(), sp = s0 * Self.R(0.9, 1.05)
                vx = cos(a) * k * sp; vy = sin(a) * k * sp
            }
            let life = willow ? Self.R(1.3, 1.7) : big ? Self.R(1.1, 1.4) : Self.R(0.8, 1.15)
            let col = willow ? SIMD3<Float>(255, 196, 90) : (i % 5 == 0 ? r.col2 : r.col)
            stars.append(Star(x: r.x, y: r.y, vx: vx + r.vx * 0.4, vy: vy + r.vy * 0.4, c: willow ? 1.9 : Self.R(3.3, 3.9), g: willow ? 520 : 640,
                              age: 0, life: life, col: col, type: r.type))
        }
        shake = max(shake, big ? 2 : 1)
        for _ in 0..<14 {
            smoke.append(Puff(x: r.x + Self.R(-22, 22), y: r.y + Self.R(-22, 22), vx: Self.R(-15, 15), vy: Self.R(-10, 5), r: Self.R(4, 9), grow: Self.R(10, 20), age: 0, life: Self.R(1.2, 2), a: 0.07))
        }
    }

    // MARK: paper planes: gliders with lift and drag (the phugoid), each thrown and folded a little differently

    /// paper is light: like confetti, it feels gravity through a lot of air
    static let planeG: Float = 1300
    struct TrailDot { var x, y, t: Float }
    struct Plane {
        var x, y, V, gam, cL, cD, ph, ga, bank, sz: Float; var col: Int
        var state = 0                   // 0 flying, 1 sliding, 2 resting, 3 gone
        var vx: Float = 0, ang: Float = 0, tt: Float = 0
        var trail: [TrailDot] = []; var dust: [Puff] = []
    }
    private(set) var planes: [Plane] = []

    private func buildPlanes() -> (Float, String) {
        let n = 2 + Int((level * 4).rounded()), lv = level
        var t: Float = 0
        for _ in 0..<n {
            at(t) { [unowned self] in
                // every plane is thrown differently: harder or softer, steeper or flatter, and its fold sets how well it glides
                let E = (2.4 + 4.6 * lv) * Self.R(0.6, 1.3), Vt = Self.R(250, 310), cL = Self.planeG / (Vt * Vt)
                self.planes.append(Plane(x: cx + 10, y: cy - 8, V: Vt * Self.R(1.8, 3.2), gam: Self.rad(Self.R(3, 42)), cL: cL, cD: cL / E,
                                         ph: Self.R(0, 9), ga: Self.R(0.3, 1.3), bank: Self.R(0, 6), sz: Self.R(1.1, 1.45), col: Int.random(in: 0..<5)))
            }
            t += Self.R(0.12, 0.35)
        }
        return (14, "\(n) planes")
    }

    private func stepPlanes() {
        let dt = Self.dt, G = Self.planeG
        var busy = qi < queue.count
        for i in planes.indices {
            var p = planes[i]
            switch p.state {
            case 0:
                // flight-path equations of a glider; the tail damps pitching, so the path turns at a quarter of the bare rate
                let gust = p.ga * Self.wav(simT * 2.3, p.ph), V = max(p.V, 125)
                let dV = -G * sin(p.gam) - p.cD * p.V * p.V, dg = (p.cL * V * V - G * cos(p.gam)) / V / 4 + gust
                p.V = max(5, p.V + dV * dt); p.gam += dg * dt
                p.x += p.V * cos(p.gam) * dt; p.y -= p.V * sin(p.gam) * dt; p.ang = p.gam; p.bank += dt * 2
                if p.x < 10 && cos(p.gam) < 0 { p.gam = .pi - p.gam; p.V *= 0.6; p.x = 10 }
                if p.y < 10 && sin(p.gam) > 0 { p.gam = -p.gam; p.V *= 0.7 }
                if p.y >= h - 2.5 && sin(p.gam) < 0 {
                    p.state = 1; p.y = h - 2.5; p.vx = p.V * cos(p.gam) * 0.75; p.ang = max(p.gam, -0.5)
                    for _ in 0..<8 { p.dust.append(Puff(x: p.x, y: h - 1, vx: Self.R(-30, 60) + p.vx * 0.15, vy: Self.R(-40, -10), r: Self.R(1.5, 3), grow: 6, age: 0, life: Self.R(0.4, 0.8), a: 0.35)) }
                }
                if p.x > w + 40 { p.state = 3 }
            case 1:                     // sliding friction on the edge; the nose settles flat
                let s: Float = p.vx < 0 ? -1 : 1
                p.vx -= s * 0.5 * G * dt
                if (p.vx < 0 ? -1 : 1) != s { p.vx = 0 }
                p.x += p.vx * dt; p.ang *= 1 - 6 * dt
                if p.vx == 0 { p.state = 2 }
            default: p.ang *= 1 - 6 * dt
            }
            if p.state < 2 { busy = true }
            p.tt += dt
            if p.state == 0 && p.tt > 0.022 { p.tt = 0; p.trail.append(TrailDot(x: p.x, y: p.y, t: simT)) }
            if p.trail.first.map({ simT - $0.t > 1.4 }) == true { p.trail.removeAll { simT - $0.t > 1.4 } }
            for k in p.dust.indices {
                var d = p.dust[k]
                d.age += dt; d.vx *= 1 - 2 * dt; d.vy = d.vy * (1 - 2 * dt) + 40 * dt; d.x += d.vx * dt; d.y += d.vy * dt; d.r += d.grow * dt
                p.dust[k] = d
            }
            planes[i] = p
        }
        if !busy && simT > 0.5 { endBy = min(endBy, simT + 1.6) }
    }

    // MARK: slinky: a coil spring hooked in the port, flung out; it can stretch but not get shorter than its touching coils

    struct Node { var x, y, px, py: Float }
    private(set) var coil: [Node] = []
    private(set) var hue: Float = 0
    static let coilL0: Float = 2.3, coilR: Float = 7.5

    private func buildSlinky() -> (Float, String) {
        let N = 30, l0 = Self.coilL0, a = Self.rad(Self.R(55, 70)), sp = Self.R(1200, 1400) * (0.55 + 0.6 * level), dx = cos(a), dy = -sin(a)
        hue = Self.R(0, 360)
        // one end stays hooked in the port; the rest is flung out, the far end fastest, like a spring thrown from one end
        for i in 0..<N {
            let f = Float(i) / Float(N - 1), x = cx + 5 + dx * Float(i) * l0, y = cy - 5 + dy * Float(i) * l0, v = sp * f * (1 + Self.R(-0.03, 0.03))
            coil.append(Node(x: x, y: y, px: x - dx * v * Self.dt, py: y - dy * v * Self.dt))
        }
        return (6.5, String(format: "aim %.0f°, %d coils", a * 180 / .pi, N))
    }

    private func stepSlinky() {
        let N = coil.count, R: Float = 6.5, l0 = Self.coilL0, ks: Float = 0.004, pt: Float = 0.04, kb: Float = 0.03, grip: Float = 0.12
        let dt2 = Self.dt * Self.dt
        for i in 1..<N {
            var n = coil[i]
            let vx = (n.x - n.px) * 0.999, vy = (n.y - n.py) * 0.999
            n.px = n.x; n.py = n.y; n.x += vx; n.y += vy + Self.g * dt2
            coil[i] = n
        }
        for it in 0..<8 {
            for i in 0..<(N - 1) {
                let a = coil[i], b = coil[i + 1], dx = b.x - a.x, dy = b.y - a.y, d = max(hypot(dx, dy), 1e-6)
                // touching coils cannot get closer; stretched, it pulls back, with the pre-tension a real slinky is wound with
                let k = d < l0 ? (d - l0) / d * 0.5 : min(0.5, (ks * (d - l0) + pt) / d)
                let wa: Float = i == 0 ? 0 : 1, wb: Float = i == 0 ? 2 : 1
                coil[i].x += dx * k * wa; coil[i].y += dy * k * wa; coil[i + 1].x -= dx * k * wb; coil[i + 1].y -= dy * k * wb
            }
            for i in 2..<(N - 1) {      // the coil resists bending a little
                let mx = (coil[i - 1].x + coil[i + 1].x) / 2, my = (coil[i - 1].y + coil[i + 1].y) / 2
                let ex = (mx - coil[i].x) * kb, ey = (my - coil[i].y) * kb
                coil[i].x += ex; coil[i].y += ey
                coil[i - 1].x -= ex / 2; coil[i - 1].y -= ey / 2; coil[i + 1].x -= ex / 2; coil[i + 1].y -= ey / 2
            }
            for i in 1..<N {
                var n = coil[i]
                if n.y > h - R {
                    n.y = h - R
                    if it == 0 { n.px = n.x - (n.x - n.px) * (1 - grip) }
                    if n.py < n.y { n.py = n.y }
                }
                if n.x < R { n.x = R; if n.px < n.x { n.px = n.x } }
                coil[i] = n
            }
        }
    }

    // MARK: butterflies: every wingbeat is a push up and forward; gravity pulls back down in between

    struct Butterfly {
        var x, y, vx, vy, ph, f, A, wan, tx, sz, lift: Float; var lands: Bool; var pal: Int
        var state = 0                   // 0 flying, 1 landed, 2 gone
    }
    private(set) var flies: [Butterfly] = []

    private func buildButterflies() -> (Float, String) {
        let n = Int((4 + 12 * level).rounded())
        var t: Float = 0, landing = 0
        for _ in 0..<n {
            let lands = Bool.random()
            if lands { landing += 1 }
            at(t) { [unowned self] in
                let a = Self.rad(Self.R(35, 80)), sp = Self.R(160, 300)
                self.flies.append(Butterfly(x: cx + 8, y: cy - 8, vx: cos(a) * sp, vy: -sin(a) * sp, ph: Self.R(0, 6.28), f: Self.R(8, 11.5),
                                            A: Self.R(2.25, 2.6) * 1300, wan: Self.R(0, 9), tx: Self.R(50, 580), sz: Self.R(0.85, 1.2),
                                            lift: Self.R(-0.8, -0.35), lands: lands, pal: Int.random(in: 0..<7)))
            }
            t += Self.R(0.05, 0.14)
        }
        return (7.5, "\(n) butterflies, \(landing) landing")
    }

    private func stepButterflies() {
        let dt = Self.dt, g: Float = 1300
        for i in flies.indices where flies[i].state != 2 {
            var b = flies[i]
            if b.state == 1 { b.ph += dt * Self.R(1.5, 3); flies[i] = b; continue }
            b.ph += 6.283 * b.f * dt
            let s = max(0, sin(b.ph)), beat = 2 * s * s        // lift only on the downstroke
            var hx: Float, amp: Float = 1
            if b.lands && simT > 0.9 {
                hx = min(1, max(-1, (b.tx - b.x) / 60)); amp = abs(b.tx - b.x) < 30 ? 0.72 : 0.95
            } else { hx = cos(b.lift + 0.6 * Self.wav(simT * 1.1, b.wan)) }
            let F = b.A * amp * beat
            b.vx += (F * 0.42 * hx - 2.4 * b.vx) * dt
            b.vy += (-F + g - 2.4 * b.vy + 120 * Self.wav(simT * 3, b.wan * 2)) * dt
            b.x += b.vx * dt; b.y += b.vy * dt
            if b.x < 8 { b.x = 8; b.vx = abs(b.vx) }
            if b.y > h - 6 {
                b.y = h - 6
                if b.lands && abs(b.tx - b.x) < 40 && simT > 0.9 { b.state = 1; b.ph = 0 } else { b.vy = -abs(b.vy) * 0.4 }
            }
            if b.y < -30 || b.x > w + 30 { b.state = 2 }
            flies[i] = b
        }
    }

    // MARK: paint: globs of paint hit the glass; heavy splats drip until the paint is too thin to flow (a yield-stress fluid)

    struct Glob { var x, y, vx, vy, m, hit: Float; var dead = false }
    struct SplatAnim { var x, y, R, age: Float }
    struct Drip { var x, y, m, v, w: Float; var dead = false }
    private(set) var globs: [Glob] = [], splats: [SplatAnim] = [], drips: [Drip] = []
    private(set) var pool: [Float] = []
    private(set) var paintCol = 0
    /// the paint already on the glass, in three layers: a darker edge, the paint, and its wet highlights (2 px per unit)
    private(set) var layers: [CGContext] = []
    static let paints: [[SIMD3<Float>]] = [[SIMD3(48, 209, 88), SIMD3(31, 154, 69), SIMD3(185, 245, 201)],
                                           [SIMD3(52, 199, 89), SIMD3(29, 138, 59), SIMD3(194, 242, 207)],
                                           [SIMD3(94, 224, 127), SIMD3(40, 169, 74), SIMD3(214, 251, 224)]]
    var layerW: Float { min(w, 760) }
    static let layerScale: Float = 2.6
    /// set whenever paint lands on the glass, so the layer images are remade only then
    var paintDirty = true

    private func buildPaint() -> (Float, String) {
        let n = 3 + Int((level * 9).rounded())
        paintCol = Int.random(in: 0..<3)
        pool = [Float](repeating: 0, count: Int(layerW / 2) + 2)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        for _ in 0..<3 {
            let k = Self.layerScale
            let c = CGContext(data: nil, width: Int(layerW * k), height: Int(h * k), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.translateBy(x: 0, y: CGFloat(h * k)); c.scaleBy(x: CGFloat(k), y: CGFloat(-k)); c.setLineCap(.round)
            layers.append(c)
        }
        for i in 0..<n {
            let big = i < 2, t = big ? Self.R(0, 0.05) : Self.R(0.05, 0.7)
            at(t) { [unowned self] in
                let a = Self.rad(Self.R(28, 78)), sp = Self.R(380, 880)
                self.globs.append(Glob(x: cx + 6, y: cy - 6, vx: cos(a) * sp, vy: -sin(a) * sp, m: Self.R(20, 50) * (big ? 2 : 1), hit: simT + Self.R(0.07, 0.38)))
            }
        }
        return (7, "\(n) globs")
    }

    private func color(_ k: Int, _ a: CGFloat = 1) -> CGColor {
        let c = Self.paints[paintCol][k]
        return CGColor(srgbRed: CGFloat(c.x) / 255, green: CGFloat(c.y) / 255, blue: CGFloat(c.z) / 255, alpha: a)
    }

    private func paintBlob(_ x: Float, _ y: Float, _ r: Float) {
        paintDirty = true
        let X = CGFloat(x), Y = CGFloat(y), r = CGFloat(r)
        layers[0].setFillColor(color(1)); layers[0].fillEllipse(in: CGRect(x: X - r - 0.6, y: Y - r - 0.1, width: 2 * r + 1.2, height: 2 * r + 1.2))
        layers[1].setFillColor(color(0)); layers[1].fillEllipse(in: CGRect(x: X - r, y: Y - r, width: 2 * r, height: 2 * r))
        layers[2].setFillColor(color(2, 0.55)); layers[2].fillEllipse(in: CGRect(x: X - r * 0.65, y: Y - r * 0.65, width: r * 0.6, height: r * 0.6))
    }

    private func paintLine(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float, _ wd: Float) {
        paintDirty = true
        let a = CGPoint(x: CGFloat(x0), y: CGFloat(y0)), b = CGPoint(x: CGFloat(x1), y: CGFloat(y1)), wd = CGFloat(wd)
        for (k, c) in layers.enumerated() {
            if k == 2 {
                c.setStrokeColor(color(2, 0.5)); c.setLineWidth(max(0.4, wd * 0.22))
                c.move(to: CGPoint(x: a.x - wd * 0.28, y: a.y)); c.addLine(to: CGPoint(x: b.x - wd * 0.28, y: b.y)); c.strokePath()
            } else {
                c.setStrokeColor(color(k == 0 ? 1 : 0)); c.setLineWidth(wd + (k == 0 ? 1.2 : 0))
                c.move(to: a); c.addLine(to: b); c.strokePath()
            }
        }
    }

    /// a splat is round with fingers, longest the way the glob was flying; small drops fly on and land beyond them
    private func splat(_ x: Float, _ y: Float, _ vx: Float, _ vy: Float, _ m: Float, main: Bool) {
        paintDirty = true
        let R = m.squareRoot() * 1.25, dir = atan2(vy, vx), sp = hypot(vx, vy)
        var fing: [(a: Float, w: Float, l: Float)] = []
        if main {
            for _ in 0..<Int.random(in: 6...12) {
                let toward = Self.R(0, 1) < 0.6
                fing.append((toward ? dir + Self.R(-0.7, 0.7) : Self.R(0, 6.28), Self.R(0.08, 0.2), R * Self.R(0.25, 0.8) * (toward ? 1.5 : 1)))
            }
        }
        let el = main ? min(0.45, sp / 2000) : 0
        let path = CGMutablePath(), edge = CGMutablePath()
        for k in 0..<48 {
            let a = Float(k) / 48 * 6.283
            var r = R * (1 + 0.06 * sin(a * 5 + m))
            for f in fing { let d = abs(fmodf(a - f.a + 9.42, 6.283) - 3.14); r += f.l * exp(-(d / f.w) * (d / f.w)) }
            let s = 1 + el * pow(cos(a - dir), 2), px = x + cos(a) * r * s, py = y + sin(a) * r * s
            let p = CGPoint(x: CGFloat(px), y: CGFloat(py)), e = CGPoint(x: CGFloat(px + (px - x) * 0.03), y: CGFloat(py + (py - y) * 0.03 + 0.5))
            if k == 0 { path.move(to: p); edge.move(to: e) } else { path.addLine(to: p); edge.addLine(to: e) }
        }
        path.closeSubpath(); edge.closeSubpath()
        layers[0].setFillColor(color(1)); layers[0].addPath(edge); layers[0].fillPath()
        layers[1].setFillColor(color(0)); layers[1].addPath(path); layers[1].fillPath()
        for f in fing where Bool.random() {
            let d = R + f.l + Self.R(2, 6), r = CGFloat(Self.R(0.8, 1.8))
            layers[1].fillEllipse(in: CGRect(x: CGFloat(x + cos(f.a) * d) - r, y: CGFloat(y + sin(f.a) * d) - r, width: 2 * r, height: 2 * r))
        }
        let hl = layers[2]
        hl.saveGState(); hl.translateBy(x: CGFloat(x - R * 0.35), y: CGFloat(y - R * 0.4)); hl.rotate(by: -0.6)
        hl.setFillColor(color(2, 0.5)); hl.fillEllipse(in: CGRect(x: CGFloat(-R * 0.35), y: CGFloat(-R * 0.18), width: CGFloat(R * 0.7), height: CGFloat(R * 0.36)))
        hl.restoreGState()
        splats.append(SplatAnim(x: x, y: y, R: R, age: 0))
        guard main else { return }
        for _ in 0..<Int(m / 6) {
            let a = dir + Self.R(-0.5, 0.5), s = sp * Self.R(0.15, 0.45)
            globs.append(Glob(x: x, y: y, vx: cos(a) * s, vy: sin(a) * s, m: Self.R(0.8, 3), hit: simT + Self.R(0.02, 0.09)))
        }
        // heavier splats hold more paint than the film can: they let go one, two or three drips
        let nd = m > 70 ? 3 : m > 32 ? 2 : m > 14 ? 1 : 0
        for _ in 0..<nd {
            let ox = Self.R(-R * 0.7, R * 0.7)
            drips.append(Drip(x: x + ox, y: y + (R * R - ox * ox).squareRoot() * 0.85, m: (m - 12) / Float(nd) * Self.R(0.35, 0.6), v: 0, w: 2.5))
        }
    }

    private func stepPaint() {
        let dt = Self.dt
        var i = 0
        while i < globs.count {
            if !globs[i].dead {
                var g = globs[i]
                g.vy += Self.g * dt; g.x += g.vx * dt; g.y += g.vy * dt
                if simT >= g.hit || g.y > h - 3 || g.x < 3 || g.x > layerW - 20 {
                    g.dead = true; globs[i] = g
                    splat(g.x, min(g.y, h - 3), g.vx, g.vy, g.m, main: true)
                } else { globs[i] = g }
            }
            i += 1
        }
        for k in splats.indices { splats[k].age += dt }
        for k in drips.indices where !drips[k].dead {
            var d = drips[k]
            let ex = d.m - 1.6
            if ex <= 0 { d.dead = true; drips[k] = d; paintBlob(d.x, d.y, d.w * 0.75); continue }
            d.v += (min(150, 16 * ex) - d.v) * 5 * dt
            let dy = d.v * dt, nx = d.x + Self.R(-0.08, 0.08)
            paintLine(d.x, d.y, nx, d.y + dy, d.w)
            d.m -= dy * 0.06 * d.w; d.x = nx; d.y += dy; d.w = 1.1 + max(0, d.m).squareRoot() * 0.55
            if d.y >= h - 1 { d.dead = true; let j = min(pool.count - 1, max(0, Int(d.x / 2))); pool[j] += d.m * 0.6 }
            drips[k] = d
        }
        for j in 0..<(pool.count - 1) { let d = pool[j] - pool[j + 1]; if abs(d) > 0.25 { pool[j] -= d * 0.08; pool[j + 1] += d * 0.08 } }
        if splats.count > 40 { splats.removeAll { $0.age >= 0.07 } }
    }
}

/// Draws `CornerExtras` in world units, in a context whose y axis points down.
enum ExtrasArt {
    private static func rgb(_ c: SIMD3<Float>, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c.x) / 255, green: CGFloat(c.y) / 255, blue: CGFloat(c.z) / 255, alpha: a)
    }
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func draw(_ e: CornerExtras, _ c: CGContext, light: Bool) {
        switch e.style {
        case .fireworks: fireworks(e, c, light: light)
        case .planes: planes(e, c, light: light)
        case .slinky: slinky(e, c)
        case .butterflies: butterflies(e, c)
        case .paint: paint(e, c)
        default: break
        }
    }

    private static func dot(_ c: CGContext, _ x: Float, _ y: Float, _ r: CGFloat) {
        c.fillEllipse(in: CGRect(x: CGFloat(x) - r, y: CGFloat(y) - r, width: 2 * r, height: 2 * r))
    }
    private static func glow(_ c: CGContext, _ x: Float, _ y: Float, _ R: CGFloat, _ col: CGColor, _ edge: CGColor) {
        let g = CGGradient(colorsSpace: space, colors: [col, edge] as CFArray, locations: [0, 1])!
        let p = CGPoint(x: CGFloat(x), y: CGFloat(y))
        c.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: R, options: [])
    }

    private static func fireworks(_ e: CornerExtras, _ c: CGContext, light: Bool) {
        let sm: SIMD3<Float> = light ? SIMD3(95, 105, 120) : SIMD3(150, 160, 175)
        for m in e.smoke where m.age < m.life { c.setFillColor(rgb(sm, CGFloat(m.a * (1 - m.age / m.life)))); dot(c, m.x, m.y, CGFloat(m.r)) }
        c.saveGState()
        if !light { c.setBlendMode(.plusLighter) }
        for f in e.flashes where f.age >= 0 && f.age <= f.life {
            let k = CGFloat(1 - f.age / f.life)
            glow(c, f.x, f.y, CGFloat(f.R), rgb(f.col, 0.6 * k), rgb(f.col, 0))
        }
        c.setLineCap(.round)
        for s in e.stars where !s.dead {
            var a = CGFloat(min(1, (s.life - s.age) / 0.45))
            if s.age > s.life * 0.6 && s.type != .ring { a *= CGFloat(Float.random(in: 0.5...1)) }
            let tl: Float = s.type == .willow ? 0.1 : 0.032
            let p0 = CGPoint(x: CGFloat(s.x - s.vx * tl), y: CGFloat(s.y - s.vy * tl)), p1 = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
            if light { c.setStrokeColor(rgb(20, 30, 60, 0.25 * a)); c.setLineWidth(2.6); c.move(to: p0); c.addLine(to: p1); c.strokePath() }
            c.setStrokeColor(rgb(s.col, 0.22 * a)); c.setLineWidth(4.5); c.move(to: p0); c.addLine(to: p1); c.strokePath()
            c.setStrokeColor(rgb(s.col, a)); c.setLineWidth(1.6); c.move(to: p0); c.addLine(to: p1); c.strokePath()
            c.setFillColor(rgb(255, 255, 245, 0.9 * a)); dot(c, s.x, s.y, 0.95)
        }
        for m in e.embers where m.age < m.life {
            let k = CGFloat(m.age / m.life)
            c.setFillColor(rgb(255, 200 - 120 * k, 80, 1 - k)); c.fill(CGRect(x: CGFloat(m.x) - 0.9, y: CGFloat(m.y) - 0.9, width: 1.8, height: 1.8))
        }
        for r in e.rockets where !r.dead { glow(c, r.x, r.y, 8, rgb(255, 235, 180), rgb(255, 150, 50, 0)) }
        c.restoreGState()
    }

    private static let paperCols: [CGColor] = [rgb(255, 255, 255), rgb(255, 255, 255), rgb(234, 248, 238), rgb(232, 241, 255), rgb(255, 246, 220)]
    private static func planes(_ e: CornerExtras, _ c: CGContext, light: Bool) {
        for p in e.planes {
            c.setFillColor(light ? rgb(20, 40, 80, 0.3) : rgb(255, 255, 255, 0.45))
            for q in p.trail { c.setAlpha(CGFloat(1 - (e.simT - q.t) / 1.4)); dot(c, q.x, q.y, 0.8) }
            c.setAlpha(1)
            for d in p.dust where d.age < d.life {
                c.setFillColor(light ? rgb(120, 125, 135, CGFloat(0.35 * (1 - d.age / d.life))) : rgb(200, 205, 215, CGFloat(0.35 * (1 - d.age / d.life))))
                dot(c, d.x, d.y, CGFloat(d.r))
            }
        }
        for p in e.planes where p.state != 3 {
            let cb = CGFloat(cos(p.state == 0 ? 0.35 * sin(p.bank) : 0))
            c.saveGState()
            c.translateBy(x: CGFloat(p.x), y: CGFloat(p.y)); c.rotate(by: CGFloat(-p.ang)); c.scaleBy(x: CGFloat(p.sz), y: CGFloat(p.sz))
            c.setLineJoin(.round); c.setStrokeColor(rgb(60, 70, 85, 0.7)); c.setLineWidth(0.6)
            func tri(_ a: CGPoint, _ b: CGPoint, _ d: CGPoint, _ col: CGColor) {
                c.setFillColor(col); c.move(to: a); c.addLine(to: b); c.addLine(to: d); c.closePath(); c.drawPath(using: .fillStroke)
            }
            // keel under the wings, the far wing behind, the near wing in front
            tri(CGPoint(x: 14, y: 0), CGPoint(x: -10, y: 0.2), CGPoint(x: -8, y: 4.2), rgb(201, 206, 214))
            tri(CGPoint(x: 14, y: 0), CGPoint(x: -11, y: -6.5 * cb), CGPoint(x: -8, y: -0.4), rgb(232, 235, 239))
            tri(CGPoint(x: 14, y: 0.2), CGPoint(x: -11, y: 2.6 * cb + 0.4), CGPoint(x: -9.5, y: -1.8 * cb), paperCols[p.col])
            c.setStrokeColor(rgb(48, 209, 88, 0.9)); c.setLineWidth(0.9); c.move(to: CGPoint(x: 2, y: 0.1)); c.addLine(to: CGPoint(x: -9, y: -1)); c.strokePath()
            c.restoreGState()
        }
    }

    private static func slinky(_ e: CornerExtras, _ c: CGContext) {
        let nd = e.coil, N = nd.count, R = CGFloat(CornerExtras.coilR)
        guard N > 1 else { return }
        c.setLineCap(.round)
        // every coil is a ring seen almost edge-on, square to the spring's line: back halves first, then front halves
        for front in [false, true] {
            for i in 0..<N {
                let a = nd[max(0, i - 1)], b = nd[min(N - 1, i + 1)], n = nd[i]
                let tx = CGFloat(b.x - a.x), ty = CGFloat(b.y - a.y), L = max(hypot(tx, ty), 1), ux = -ty / L, uy = tx / L, wx = tx / L, wy = ty / L
                let hue = (CGFloat(e.hue) + CGFloat(i) * 360 / CGFloat(N)).truncatingRemainder(dividingBy: 360) / 360
                let col = hsl(hue, front ? 0.85 : 0.7, front ? 0.58 : 0.36)
                c.setStrokeColor(col); c.setLineWidth(front ? 1.7 : 1.5)
                for k in 0...12 {
                    let t = (front ? 0 : CGFloat.pi) + CGFloat(k) / 12 * .pi
                    let p = CGPoint(x: CGFloat(n.x) + ux * cos(t) * R + wx * sin(t) * 1.6, y: CGFloat(n.y) + uy * cos(t) * R + wy * sin(t) * 1.6)
                    if k == 0 { c.move(to: p) } else { c.addLine(to: p) }
                }
                c.strokePath()
            }
        }
    }
    private static func hsl(_ h: CGFloat, _ s: CGFloat, _ l: CGFloat) -> CGColor {
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
        func f(_ t0: CGFloat) -> CGFloat {
            var t = t0; if t < 0 { t += 1 }; if t > 1 { t -= 1 }
            return t < 1 / 6 ? p + (q - p) * 6 * t : t < 1 / 2 ? q : t < 2 / 3 ? p + (q - p) * (2 / 3 - t) * 6 : p
        }
        return CGColor(srgbRed: f(h + 1 / 3), green: f(h), blue: f(h - 1 / 3), alpha: 1)
    }

    private static let flyPal: [(CGColor, CGColor, CGColor)] = [
        (rgb(48, 209, 88), rgb(29, 154, 69), rgb(11, 63, 28)), (rgb(48, 209, 88), rgb(29, 154, 69), rgb(11, 63, 28)),
        (rgb(94, 224, 127), rgb(40, 177, 76), rgb(11, 63, 28)), (rgb(255, 159, 10), rgb(224, 116, 0), rgb(42, 21, 5)),
        (rgb(58, 139, 255), rgb(29, 95, 209), rgb(11, 31, 74)), (rgb(255, 214, 10), rgb(227, 184, 0), rgb(90, 69, 0)),
        (rgb(245, 245, 247), rgb(220, 220, 226), rgb(85, 85, 92))]
    private static func butterflies(_ e: CornerExtras, _ c: CGContext) {
        for b in e.flies where b.state != 2 {
            let open = CGFloat(b.state == 1 ? 0.25 + 0.75 * (0.5 + 0.5 * sin(b.ph)) : 0.18 + 0.82 * abs(cos(b.ph)))
            let tilt = CGFloat(b.state == 1 ? 0 : min(0.5, max(-0.5, b.vx * 0.0015)))
            let (c1, c2, c3) = flyPal[b.pal]
            c.saveGState()
            c.translateBy(x: CGFloat(b.x), y: CGFloat(b.y)); c.rotate(by: tilt); c.scaleBy(x: CGFloat(b.sz), y: CGFloat(b.sz))
            for sx: CGFloat in [-1, 1] {
                c.saveGState(); c.scaleBy(x: sx * open, y: 1)
                c.setStrokeColor(c3); c.setLineWidth(0.8)
                c.move(to: CGPoint(x: 0, y: -1)); c.addCurve(to: CGPoint(x: -11, y: -4), control1: CGPoint(x: -4, y: -10), control2: CGPoint(x: -12, y: -11))
                c.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: -10, y: -1), control2: CGPoint(x: -4, y: 0))
                c.setFillColor(c1); c.drawPath(using: .fillStroke)
                c.move(to: CGPoint(x: 0, y: 0.5)); c.addCurve(to: CGPoint(x: -5, y: 8.5), control1: CGPoint(x: -7, y: 1), control2: CGPoint(x: -9, y: 8))
                c.addCurve(to: CGPoint(x: 0, y: 1.5), control1: CGPoint(x: -2, y: 8.8), control2: CGPoint(x: -1, y: 4))
                c.setFillColor(c2); c.drawPath(using: .fillStroke)
                c.setFillColor(rgb(255, 255, 255, 0.8)); dot(c, -9, -6, 0.9); dot(c, -7.6, -8.2, 0.6)
                c.restoreGState()
            }
            c.setFillColor(rgb(28, 28, 30)); c.fillEllipse(in: CGRect(x: -1, y: -4, width: 2, height: 10))
            c.setStrokeColor(rgb(28, 28, 30)); c.setLineWidth(0.6)
            c.move(to: CGPoint(x: 0, y: -3.5)); c.addQuadCurve(to: CGPoint(x: -3, y: -8), control: CGPoint(x: -1.5, y: -7))
            c.move(to: CGPoint(x: 0, y: -3.5)); c.addQuadCurve(to: CGPoint(x: 3, y: -8), control: CGPoint(x: 1.5, y: -7)); c.strokePath()
            c.restoreGState()
        }
    }

    private static var layerImgs: [CGImage] = []
    private static func paint(_ e: CornerExtras, _ c: CGContext) {
        guard e.layers.count == 3 else { return }
        if e.paintDirty || layerImgs.count != 3 { layerImgs = e.layers.compactMap { $0.makeImage() }; e.paintDirty = false }
        let r = CGRect(x: 0, y: 0, width: CGFloat(e.layerW), height: CGFloat(e.h))
        // the layers are drawn y-down like the world, so they go in flipped back
        for img in layerImgs { c.saveGState(); c.translateBy(x: 0, y: r.height); c.scaleBy(x: 1, y: -1); c.draw(img, in: r); c.restoreGState() }
        let pc = CornerExtras.paints[e.paintCol]
        for s in e.splats where s.age < 0.07 {
            let k = CGFloat(s.age / 0.07), R = CGFloat(s.R) * (0.6 + 0.6 * k)
            c.setFillColor(rgb(pc[0], 0.6 * (1 - k))); c.fillEllipse(in: CGRect(x: CGFloat(s.x) - R, y: CGFloat(s.y) - R, width: 2 * R, height: 2 * R))
        }
        for g in e.globs where !g.dead {
            let rr = CGFloat(g.m.squareRoot() * 0.55)
            c.saveGState(); c.translateBy(x: CGFloat(g.x), y: CGFloat(g.y)); c.rotate(by: CGFloat(atan2(g.vy, g.vx)))
            c.setFillColor(rgb(pc[1])); c.fillEllipse(in: CGRect(x: -rr * 1.5, y: -rr * 0.85, width: rr * 3, height: rr * 1.7))
            c.setFillColor(rgb(pc[0])); c.fillEllipse(in: CGRect(x: -rr * 1.35 - 0.3, y: -rr * 0.7 - 0.3, width: rr * 2.7, height: rr * 1.4))
            c.restoreGState()
        }
        for d in e.drips where !d.dead {
            let w = CGFloat(d.w)
            c.setFillColor(rgb(pc[1])); c.fillEllipse(in: CGRect(x: CGFloat(d.x) - w * 0.85, y: CGFloat(d.y) + 0.6 - w * 0.85, width: w * 1.7, height: w * 1.7))
            c.setFillColor(rgb(pc[0])); c.fillEllipse(in: CGRect(x: CGFloat(d.x) - w * 0.8, y: CGFloat(d.y) - w * 0.8, width: w * 1.6, height: w * 1.6))
            c.setFillColor(rgb(pc[2], 0.7)); c.fillEllipse(in: CGRect(x: CGFloat(d.x) - w * 0.55, y: CGFloat(d.y) - w * 0.55, width: w * 0.5, height: w * 0.5))
        }
        let path = CGMutablePath(), h = CGFloat(e.h)
        path.move(to: CGPoint(x: 0, y: h))
        for (j, v) in e.pool.enumerated() { path.addLine(to: CGPoint(x: CGFloat(j) * 2, y: h - CGFloat(min(7, v.squareRoot() * 1.1)))) }
        path.addLine(to: CGPoint(x: CGFloat(e.pool.count) * 2, y: h)); path.closeSubpath()
        c.setFillColor(rgb(pc[1])); c.addPath(path); c.fillPath()
    }
}
