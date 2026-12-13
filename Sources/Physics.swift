import Foundation
import simd

/// The plug-in animations that live on the screen's bottom edge: everything starts at the screen corner nearest the
/// MagSafe port and is then left to gravity, collisions, friction and restitution. Only the start differs per
/// connection (aim, strength, spin of each piece), so every plug-in looks different but never arbitrary.
enum PhysicsStyle: String, CaseIterable {
    case magnet, sparks, cells, pour, domino, popcorn, coins, bubbles, confetti, fireworks, planes, slinky, gummy, butterflies, paint
    var title: String {
        switch self {
        case .magnet: "Magnet"
        case .sparks: "Sparks"
        case .cells: "Batteries"
        case .pour: "Ball Pile"
        case .domino: "Dominoes"
        case .popcorn: "Popcorn"
        case .coins: "Coins"
        case .bubbles: "Soap Bubbles"
        case .confetti: "Confetti"
        case .fireworks: "Fireworks"
        case .planes: "Paper Planes"
        case .slinky: "Slinky"
        case .gummy: "Gummy Bears"
        case .butterflies: "Butterflies"
        case .paint: "Paint Splash"
        }
    }
}

/// A small 2D position-based (Verlet) rigid-body world. Rigid pieces are clusters of circles held by distance
/// constraints, so they tumble, roll and stack by themselves. Coordinates are points, y pointing down; the floor is
/// the screen's bottom edge (y = h) and the wall its left edge (x = 0). One substep = 1/240 s, like the jelly.
final class CornerPhysics {
    enum Kind { case bead, ball, filing, horseshoe, bear, cell, kernel, popcorn, coin, bubble }
    struct Mat { var e: Float; var mu: Float; var dens: Float; var mag: Bool }
    struct Particle {
        var x, y, px, py, r, im, e, mu: Float; var mag: Bool; var b: Int; var dead = false
        /// gravity factor (a soap bubble rises), air drag per substep, and a sideways sway (amplitude, rate, phase)
        var gf: Float = 1, drag: Float = 0, wob: Float = 0, wf: Float = 0, wp: Float = 0
    }
    struct Body {
        var kind: Kind; var first: Int; var count: Int; var mx, my, ref, r: Float; var tone: Int
        var dead = false
        /// popcorn: when the kernel pops and how it grows; coins: flip phase and rate; popcorn and bubbles: own phase
        var popAt: Float = -1, growT: Float = -1, r0: Float = 0, r1: Float = 0, ph: Float = 0, ws: Float = 0
        /// how far a round piece has rolled (radians), so a popcorn puff turns as it rolls
        var roll: Float = 0
        /// gummy bears: how strongly each pass pulls the bear back to its shape (0 = rigid), and its fitted turn
        var soft: Float = 0, th: Float = 0
    }
    struct Con { var i, j: Int; var len: Float; var b: Int }
    struct Spark { var x, y, vx, vy, age, life, sz, e: Float; var dead = false }
    /// a domino standing on the screen edge: `x` is its bottom-left corner, `th` how far it has tipped to the right
    struct Domino { var x: Float; var th: Float = 0; var om: Float = 0; var pips: (Int, Int) }
    /// a piece of confetti paper: `phi` is its flip (which way it faces the air), `rot` its turn on screen
    struct Paper { var x, y, vx, vy, phi, wphi, rot, wrot, w, h: Float; var col: Int; var rest = false; var flat: Float = 1 }
    struct RibbonNode { var x, y, px, py: Float; var live = false }
    /// a streamer that unrolls out of the port, one point at a time
    struct Ribbon { var nd: [RibbonNode]; var col: Int; var ph, t0, sp, dx, dy: Float }
    struct Drop { var x, y, vx, vy, age, life: Float }
    struct Ring { var x, y, r, age, life: Float; var warm: Bool }
    struct Glint { var x, y, age: Float }

    static let g: Float = 2400, dt: Float = 1.0 / 240, vmax: Float = 9, iters = 3, damp: Float = 0.9995
    static let magA: Float = 3e8, magMax: Float = 9000
    static let steel = Mat(e: 0.3, mu: 0.06, dens: 3, mag: true), iron = Mat(e: 0.08, mu: 0.4, dens: 3, mag: true)
    static let horseMat = Mat(e: 0.2, mu: 0.4, dens: 2.5, mag: true)
    static let cellMat = Mat(e: 0.25, mu: 0.35, dens: 0.6, mag: false), beadMat = Mat(e: 0.05, mu: 1.2, dens: 1, mag: false)
    static let kernelMat = Mat(e: 0.3, mu: 0.5, dens: 1.2, mag: false), coinMat = Mat(e: 0.28, mu: 0.45, dens: 4, mag: false)
    static let bubbleMat = Mat(e: 0.5, mu: 0.02, dens: 0.05, mag: false), gummyMat = Mat(e: 0.3, mu: 0.9, dens: 1, mag: false)
    static let domW: Float = 10, domH: Float = 32
    /// confetti and streamers fall in their own, slower gravity: paper is mostly air drag
    static let paperG: Float = 900

    /// how much bigger than 1 pt per unit the world is drawn: every piece, throw and pile scales with it
    static let zoom: Float = 1.3

    let style: PhysicsStyle
    /// the world's size in its own units (the screen strip divided by `zoom`)
    let w: Float, h: Float, level: Float
    var cx: Float { 6 }
    var cy: Float { h - 6 }
    /// the MagSafe magnet itself, inside the chassis just below-left of the screen corner
    var mpx: Float { -24 }
    var mpy: Float { h + 24 }

    private(set) var parts: [Particle] = []
    private(set) var bodies: [Body] = []
    private var cons: [Con] = []
    /// every particle's place in its body's rest shape, around the body's centre
    private var rest: [SIMD2<Float>] = []
    /// the styles that are not piles of pieces run here
    private(set) var extras: CornerExtras?
    private(set) var sparks: [Spark] = []
    private(set) var dominoes: [Domino] = []
    private var domFront = 0, domKickAt: Float = 0, domKicked = false, domDone = false
    private(set) var papers: [Paper] = []
    private(set) var ribbons: [Ribbon] = []
    private(set) var drops: [Drop] = []
    private(set) var rings: [Ring] = []
    private(set) var glints: [Glint] = []
    private var queue: [(t: Float, f: () -> Bool)] = []
    private var qi = 0
    private(set) var simT: Float = 0
    private var acc: Float = 0
    private(set) var endAt: Float = 6
    private(set) var flash: Float = 0
    private var magOn: Float = 0
    /// what this connection rolled, for the log
    private(set) var summary = ""

    init(style: PhysicsStyle, width: Float, height: Float, level: Double) {
        self.style = style; w = width / Self.zoom; h = height / Self.zoom; self.level = Float(min(max(level, 0.02), 1))
        cell = style == .bubbles ? 48 : 16      // big bubbles need bigger grid cells to find each other
        build()
        queue.sort { $0.t < $1.t }
        flash = 1
    }

    /// 1 while playing, then fades out over 1.2 s
    var alpha: Float { simT <= endAt ? 1 : max(0, 1 - (simT - endAt) / 1.2) }
    var finished: Bool { alpha <= 0 }

    /// advance by real seconds (at most 1/15 s at a time, so a hitch slows the world rather than exploding it)
    func advance(by seconds: Double) {
        acc += Float(min(seconds, 1.0 / 15))
        while acc >= Self.dt { step(); acc -= Self.dt }
        flash = max(0, 1 - simT * 3.2)
    }

    // MARK: building

    private static func rnd(_ a: Float, _ b: Float) -> Float { Float.random(in: a...b) }
    private static func rad(_ d: Float) -> Float { d * .pi / 180 }

    private static func shape(_ k: Kind) -> [SIMD3<Float>] {
        switch k {
        case .bead: return [SIMD3(0, 0, rnd(4.2, 5.4))]
        case .ball: return [SIMD3(0, 0, rnd(3, 5))]
        case .filing: let l = rnd(2, 3.6); return [SIMD3(-l, 0, 1.4), SIMD3(l, 0, 1.4)]
        // a small horseshoe magnet, poles to the left: circles along both legs and around the bend
        case .horseshoe: return [SIMD3(-10, -6, 3.1), SIMD3(-4.5, -6, 3.1), SIMD3(1, -6, 3.1), SIMD3(5, -5.2, 3.1), SIMD3(8, 0, 3.1),
                                 SIMD3(5, 5.2, 3.1), SIMD3(1, 6, 3.1), SIMD3(-4.5, 6, 3.1), SIMD3(-10, 6, 3.1)]
        case .kernel, .popcorn: return [SIMD3(0, 0, rnd(2.2, 2.8))]
        // a coin seen tilted: a flat capsule the width of the coin
        case .coin: return [SIMD3(-4.6, 0, 2.5), SIMD3(0, 0, 2.5), SIMD3(4.6, 0, 2.5)]
        case .bubble: return [SIMD3(0, 0, 10)]
        // a gummy bear: head, belly, two arms, two feet (the ears are only drawn)
        case .bear: let s = rnd(0.9, 1.12)
            return [SIMD3(0, -6.5 * s, 4.6 * s), SIMD3(0, 2.5 * s, 5.6 * s), SIMD3(-5.6 * s, 0, 2.5 * s), SIMD3(5.6 * s, 0, 2.5 * s),
                    SIMD3(-3.4 * s, 8.2 * s, 2.9 * s), SIMD3(3.4 * s, 8.2 * s, 2.9 * s)]
        // the system battery symbol, 44 × 21 pt: a rounded capsule of circles
        case .cell: return [SIMD3(-11.5, 0, 10.5), SIMD3(-3.8, 0, 10.5), SIMD3(3.8, 0, 10.5), SIMD3(11.5, 0, 10.5)]
        }
    }

    private func addBody(_ kind: Kind, _ m: Mat, x cx: Float, y cy: Float, vx: Float, vy: Float, ang: Float, spin: Float, radius: Float? = nil) {
        let pts = radius.map { [SIMD3<Float>(0, 0, $0)] } ?? Self.shape(kind)
        let mx = pts.reduce(0) { $0 + $1.x } / Float(pts.count), my = pts.reduce(0) { $0 + $1.y } / Float(pts.count)
        let c = cos(ang), s = sin(ang), bi = bodies.count, first = parts.count
        var loc: [SIMD2<Float>] = []
        for p in pts {
            let lx = p.x - mx, ly = p.y - my
            let x = cx + c * lx - s * ly, y = cy + s * lx + c * ly
            let pvx = vx - spin * (y - cy), pvy = vy + spin * (x - cx)
            parts.append(Particle(x: x, y: y, px: x - pvx * Self.dt, py: y - pvy * Self.dt, r: p.z,
                                  im: 1 / (m.dens * p.z * p.z), e: m.e, mu: m.mu, mag: m.mag, b: bi))
            loc.append(SIMD2(lx, ly)); rest.append(SIMD2(lx, ly))
        }
        for i in 0..<pts.count { for j in (i + 1)..<max(i + 1, pts.count) {
            cons.append(Con(i: first + i, j: first + j, len: simd_distance(loc[i], loc[j]), b: bi))
        } }
        let ref = pts.count > 1 ? atan2(loc[1].y - loc[0].y, loc[1].x - loc[0].x) : 0
        bodies.append(Body(kind: kind, first: first, count: pts.count, mx: mx, my: my, ref: ref, r: pts[0].z,
                           tone: Int.random(in: 0...2)))
    }

    /// shoot a piece out of the corner; `a` is degrees above the screen's bottom edge
    private func launch(_ kind: Kind, _ m: Mat, a: Float, speed: Float, spin: Float, dist: Float, orient: Float? = nil) {
        let dx = cos(Self.rad(a)), dy = -sin(Self.rad(a)), j = Self.rnd(-4, 4)
        addBody(kind, m, x: cx + dx * dist - dy * j, y: cy + dy * dist + dx * j, vx: dx * speed, vy: dy * speed,
                ang: orient ?? Self.rnd(0, 6.28), spin: spin)
    }

    private func isFree(_ x: Float, _ y: Float, _ r: Float) -> Bool {
        for p in parts where !p.dead { if hypot(p.x - x, p.y - y) < p.r + r + 0.3 { return false } }
        return true
    }

    private func at(_ t: Float, _ f: @escaping () -> Bool) { queue.append((t, f)) }

    private func build() {
        let lv = level, R = Self.rnd
        switch style {
        case .magnet:
            let n = Int((50 + 130 * lv).rounded()), th = R(18, 48), pw = R(0.85, 1.15)
            for _ in 0..<n {
                let ball = R(0, 1) < 0.35, a = th + R(-14, 14), sp = R(330, 820) * pw
                at(R(0, 0.45)) { [unowned self] in
                    self.launch(ball ? .ball : .filing, ball ? Self.steel : Self.iron, a: a, speed: sp, spin: R(-20, 20), dist: R(6, 16)); return true }
            }
            // and a few little horseshoe magnets, which the MagSafe pulls back like the rest
            let hs = 2 + Int((lv * 2).rounded())
            for _ in 0..<hs {
                let a = th + R(-12, 12), sp = R(380, 720) * pw
                at(R(0.05, 0.4)) { [unowned self] in self.launch(.horseshoe, Self.horseMat, a: a, speed: sp, spin: R(-14, 14), dist: R(14, 22)); return true }
            }
            endAt = 7; summary = String(format: "aim %.0f°, power ×%.2f, %d pieces", th, pw, n)
        case .sparks:
            let n = Int((220 + 380 * lv).rounded()), th = R(25, 65), pw = R(0.85, 1.15)
            for i in 0..<n {
                let early = Float(i) < Float(n) * 0.5, t = early ? R(0, 0.08) : R(0.08, 1)
                let a = Self.rad(th + R(-26, 26)), sp = R(350, 1500) * pw * (early ? 1 : 0.7)
                at(t) { [unowned self] in
                    self.sparks.append(Spark(x: self.cx + R(-2, 2), y: self.cy + R(-2, 2), vx: cos(a) * sp, vy: -sin(a) * sp,
                                             age: 0, life: R(0.6, 1.8), sz: R(1, 2.4), e: R(0.25, 0.5))); return true }
            }
            endAt = 3; summary = String(format: "aim %.0f°, power ×%.2f, %d sparks", th, pw, n)
        case .cells:
            let n = max(1, Int((lv * 10).rounded())), th = R(38, 62), pw = R(0.9, 1.1)
            for i in 0..<n {
                let a = th + R(-7, 7), sp = R(720, 900) * pw, spin = R(-12, 12)
                at(Float(i) * 0.2) { [unowned self] in
                    self.launch(.cell, Self.cellMat, a: a, speed: sp, spin: spin, dist: 30, orient: -Self.rad(a)); return true }
            }
            endAt = 6.5; summary = String(format: "aim %.0f°, power ×%.2f, %d batteries", th, pw, n)
        case .pour:
            let n = Int((70 + 330 * lv).rounded()), th = R(52, 72), pw = R(0.9, 1.1), dur = 1.4 + 2.6 * lv
            let drift = R(0.4, 0.8), wp = R(0, 6.28)
            for i in 0..<n {
                at(Float(i) / Float(n) * dur) { [unowned self] in
                    // one steady stream: the aim only drifts slowly and slightly, so it pours instead of pulsing
                    let a = th + 1.5 * sin(self.simT * drift * 6.283 + wp) + R(-1.2, 1.2)
                    let dx = cos(Self.rad(a)), dy = -sin(Self.rad(a))
                    // mostly small balls, some medium, a few big ones: a big ball is heavier and shoulders the small ones aside
                    let u = R(0, 1), r = u < 0.55 ? R(3, 4.4) : u < 0.85 ? R(4.4, 6.2) : R(6.2, 8.6)
                    // the stream is a few balls wide, so each ball finds room right at the spout and the pour stays
                    // even; once the pile buries the spout, the stream comes out at the pile's surface
                    var d: Float = 12
                    while d < 260 {
                        for _ in 0..<4 {
                            let j = R(-11, 11), x = self.cx + dx * d - dy * j, y = self.cy + dy * d + dx * j
                            if self.isFree(x, y, r) {
                                let sp = R(550, 575) * pw
                                self.addBody(.bead, Self.beadMat, x: x, y: y, vx: dx * sp, vy: dy * sp, ang: 0, spin: 0, radius: r)
                                return true
                            }
                        }
                        d += 4
                    }
                    return false
                }
            }
            endAt = dur + 4; summary = String(format: "aim %.0f°, power ×%.2f, %d balls", th, pw, n)
        case .domino:
            // a row of dominoes stands up along the edge, as long as the charge; a spark from the port tips the first
            let n = max(3, Int((lv * 40).rounded())), rise = 0.016 * Float(n) + 0.25
            dominoes = (0..<n).map { Domino(x: 26 + Float($0) * 19, pips: (Int.random(in: 0...6), Int.random(in: 0...6))) }
            domKickAt = rise + 0.12
            for _ in 0..<24 {
                let a = Self.rad(R(4, 24)), sp = R(500, 900), life = R(0.25, 0.6), sz = R(1, 1.8)
                at(rise + R(0, 0.05)) { [unowned self] in
                    self.sparks.append(Spark(x: self.cx, y: self.cy - 2, vx: cos(a) * sp, vy: -sin(a) * sp, age: 0, life: life, sz: sz, e: 0.3)); return true }
            }
            endAt = rise + 3 + Float(n) * 0.2; summary = "\(n) dominoes"
        case .popcorn:
            // kernels pop one by one, in the air or on the pile: a popped one grows, jumps and turns light
            let n = Int((40 + 110 * lv).rounded()), th = R(48, 72), pw = R(0.9, 1.1)
            for _ in 0..<n {
                let t = R(0, 0.55), a = th + R(-18, 18), sp = R(200, 480) * pw, dud = R(0, 1) < 0.07, pt = t + R(0.18, 1.5), d = R(5, 12)
                at(t) { [unowned self] in
                    self.launch(.kernel, Self.kernelMat, a: a, speed: sp, spin: 0, dist: d)
                    if !dud { self.bodies[self.bodies.count - 1].popAt = pt }
                    return true
                }
            }
            endAt = 6.5; summary = String(format: "aim %.0f°, power ×%.2f, %d kernels", th, pw, n)
        case .coins:
            let n = Int((18 + 62 * lv).rounded()), th = R(38, 62), pw = R(0.9, 1.1)
            for i in 0..<n {
                let t = Float(i) / Float(n) * 0.75 + R(0, 0.05), a = th + R(-16, 16), sp = R(480, 950) * pw, spin = R(-16, 16), d = R(10, 18)
                let ph = R(0, 6.28), ws = R(14, 28) * (Bool.random() ? -1 : 1)
                at(t) { [unowned self] in
                    self.launch(.coin, Self.coinMat, a: a, speed: sp, spin: spin, dist: d)
                    let k = self.bodies.count - 1; self.bodies[k].ph = ph; self.bodies[k].ws = ws
                    return true
                }
            }
            endAt = 6; summary = String(format: "aim %.0f°, power ×%.2f, %d coins", th, pw, n)
        case .bubbles:
            // soap bubbles: negative gravity with air drag, a gentle sway, and each one pops after its own time
            let n = Int((10 + 28 * lv).rounded()), th = R(40, 70), dur = 0.6 + 1.6 * lv
            for i in 0..<n {
                let t = Float(i) / Float(n) * dur + R(0, 0.04)
                at(t) { [unowned self] in
                    let r = R(6, 17) * (R(0, 1) < 0.15 ? 1.4 : 1), a = th + R(-14, 14), dx = cos(Self.rad(a)), dy = -sin(Self.rad(a))
                    var d = r + 4
                    while d < 180, !self.isFree(self.cx + dx * d, self.cy + dy * d, r) { d += 4 }
                    guard d < 180 else { return true }
                    let sp = R(260, 520)
                    self.addBody(.bubble, Self.bubbleMat, x: self.cx + dx * d, y: self.cy + dy * d, vx: dx * sp, vy: dy * sp, ang: 0, spin: 0, radius: r)
                    let k = self.parts.count - 1
                    self.parts[k].gf = -0.075; self.parts[k].drag = 0.0045
                    self.parts[k].wob = R(90, 180); self.parts[k].wf = R(2, 4); self.parts[k].wp = R(0, 6.28)
                    let b = self.bodies.count - 1
                    self.bodies[b].popAt = self.simT + R(1.6, 4); self.bodies[b].ph = R(0, 6.28)
                    return true
                }
            }
            endAt = dur + 4.2; summary = String(format: "aim %.0f°, %d bubbles", th, n)
        case .confetti:
            let n = Int((110 + 260 * lv).rounded()), th = R(38, 58), pw = R(0.9, 1.1)
            for _ in 0..<n {
                let a = Self.rad(th + R(-24, 24)), sp = R(600, 1800) * pw
                let p = Paper(x: cx + R(-3, 3), y: cy + R(-3, 3), vx: cos(a) * sp, vy: -sin(a) * sp, phi: R(0, 6.28),
                              wphi: R(8, 22) * (Bool.random() ? -1 : 1), rot: R(0, 6.28), wrot: R(-9, 9), w: R(4, 7), h: R(2.4, 3.6),
                              col: Int.random(in: 0..<9))
                at(R(0, 0.06)) { [unowned self] in self.papers.append(p); return true }
            }
            for _ in 0..<6 {
                let a = Self.rad(th + R(-14, 14)), sp = R(1150, 1550) * pw, col = Int.random(in: 0..<7), ph = R(0, 6.28)
                at(R(0, 0.05)) { [unowned self] in
                    let node = RibbonNode(x: self.cx, y: self.cy, px: self.cx, py: self.cy)
                    self.ribbons.append(Ribbon(nd: Array(repeating: node, count: 18), col: col, ph: ph, t0: self.simT, sp: sp, dx: cos(a), dy: -sin(a)))
                    return true
                }
            }
            endAt = 6.5; summary = String(format: "aim %.0f°, power ×%.2f, %d pieces and 6 streamers", th, pw, n)
        case .gummy:
            let n = Int((6 + 22 * lv).rounded()), th = R(40, 62), pw = R(0.9, 1.1)
            var t: Float = 0
            for _ in 0..<n {
                let a = Self.rad(th + R(-12, 12)), sp = R(520, 820) * pw, dx = cos(a), dy = -sin(a)
                at(t) { [unowned self] in
                    self.addBody(.bear, Self.gummyMat, x: self.cx + dx * 18, y: self.cy + dy * 18, vx: dx * sp, vy: dy * sp, ang: R(0, 6.28), spin: R(-12, 12))
                    self.bodies[self.bodies.count - 1].soft = 0.28; self.bodies[self.bodies.count - 1].tone = Int.random(in: 0..<7)
                    return true
                }
                t += R(0.035, 0.07)
            }
            endAt = 6.5; summary = String(format: "aim %.0f°, power ×%.2f, %d bears", th, pw, n)
        case .fireworks, .planes, .slinky, .butterflies, .paint:
            let e = CornerExtras(style: style, w: w, h: h, level: lv)
            (endAt, summary) = e.build()
            extras = e
        }
    }

    /// shape matching: pull every point of a soft body a little toward where its rest shape, fitted to it, would put it
    private func shapeMatch(_ k: Int) {
        let b = bodies[k], r = b.first..<(b.first + b.count)
        var cx: Float = 0, cy: Float = 0
        for i in r { cx += parts[i].x; cy += parts[i].y }
        cx /= Float(b.count); cy /= Float(b.count)
        var sc: Float = 0, sd: Float = 0
        for i in r { let rx = parts[i].x - cx, ry = parts[i].y - cy, q = rest[i]; sc += q.x * rx + q.y * ry; sd += q.x * ry - q.y * rx }
        let th = atan2(sd, sc), c = cos(th), s = sin(th)
        bodies[k].th = th
        for i in r {
            let q = rest[i], gx = cx + c * q.x - s * q.y, gy = cy + s * q.x + c * q.y
            parts[i].x += (gx - parts[i].x) * b.soft; parts[i].y += (gy - parts[i].y) * b.soft
        }
    }

    // MARK: simulation

    private func step() {
        while qi < queue.count, queue[qi].t <= simT { if !queue[qi].f() { break }; qi += 1 }
        if style == .popcorn { popStep() }
        if style == .bubbles { bubbleStep() }
        magOn = style == .magnet ? min(1, max(0, (simT - 0.75) / 0.5)) : 0
        let dt2 = Self.dt * Self.dt
        for k in parts.indices where !parts[k].dead {
            var p = parts[k]
            var vx = (p.x - p.px) * Self.damp, vy = (p.y - p.py) * Self.damp
            if p.drag > 0 { vx *= 1 - p.drag; vy *= 1 - p.drag }
            let v = hypot(vx, vy)
            if v > Self.vmax { vx *= Self.vmax / v; vy *= Self.vmax / v }
            var ax: Float = p.wob != 0 ? p.wob * sin(simT * p.wf + p.wp) : 0, ay = Self.g * p.gf
            if p.mag && magOn > 0 {
                let dx = mpx - p.x, dy = mpy - p.y, d2 = dx * dx + dy * dy + 300, d = d2.squareRoot()
                let a = min(Self.magA / d2, Self.magMax) * magOn
                ax += a * dx / d; ay += a * dy / d
            }
            p.px = p.x; p.py = p.y; p.x += vx + ax * dt2; p.y += vy + ay * dt2
            parts[k] = p
        }
        for it in 0..<Self.iters {
            for c in cons where !bodies[c.b].dead && bodies[c.b].soft == 0 {
                let a = parts[c.i], b = parts[c.j]
                let dx = b.x - a.x, dy = b.y - a.y, d = max(hypot(dx, dy), 1e-6), k = (d - c.len) / d / (a.im + b.im)
                parts[c.i].x += dx * k * a.im; parts[c.i].y += dy * k * a.im
                parts[c.j].x -= dx * k * b.im; parts[c.j].y -= dy * k * b.im
            }
            for k in bodies.indices where bodies[k].soft > 0 && !bodies[k].dead { shapeMatch(k) }
            collide(first: it == 0)
            for k in parts.indices where !parts[k].dead { wall(k, first: it == 0) }
        }
        stepSparks()
        extraStep()
        if let e = extras { e.step(); endAt = min(endAt, e.endBy) }
        simT += Self.dt
    }

    private func wall(_ k: Int, first: Bool) {
        var p = parts[k]
        if p.y > h - p.r {
            let vy = p.y - p.py, vx = p.x - p.px, pen = p.y - (h - p.r)
            p.y = h - p.r
            if first {
                if vy > 2.2 && bodies[p.b].kind == .coin && glints.count < 50 && Float.random(in: 0...1) < 0.45 {
                    glints.append(Glint(x: p.x + Self.rnd(-4, 4), y: p.y - 3, age: 0))     // a hard landing glints
                }
                p.py = p.y + (vy > 1.1 ? vy * p.e : 0)
                p.px += (vx < 0 ? -1 : 1) * min(abs(vx), p.mu * pen)      // Coulomb friction
            } else if p.y - p.py > 0 { p.py = p.y }
        }
        if p.x < p.r {
            let vx = p.x - p.px, vy = p.y - p.py, pen = p.r - p.x
            p.x = p.r
            if first {
                p.px = p.x + (-vx > 1.1 ? vx * p.e : 0)
                p.py += (vy < 0 ? -1 : 1) * min(abs(vy), p.mu * pen)
            } else if p.x - p.px < 0 { p.px = p.x }
        }
        parts[k] = p
        if p.x > w + 80 || p.y < -3000 { kill(p.b) }
    }

    private func kill(_ b: Int) {
        bodies[b].dead = true
        for i in bodies[b].first..<(bodies[b].first + bodies[b].count) { parts[i].dead = true }
    }

    // neighbour grid (counting sort), 16 pt cells
    private let cell: Float
    private var cellStart: [Int32] = [], sorted: [Int32] = [], cellOf: [Int32] = []
    private var gnx = 0, gny = 0

    private func gridCoord(_ x: Float, _ y: Float) -> (Int, Int) {
        (min(max(Int((x + 120) / cell), 0), gnx - 1), min(max(Int((y + 1200) / cell), 0), gny - 1))
    }

    private func collide(first: Bool) {
        if gnx == 0 {
            gnx = Int((w + 240) / cell) + 1; gny = Int((h + 1240) / cell) + 1
            cellStart = [Int32](repeating: 0, count: gnx * gny + 1)
        }
        let n = parts.count
        if cellOf.count < n { cellOf = [Int32](repeating: 0, count: n); sorted = [Int32](repeating: 0, count: n) }
        for i in cellStart.indices { cellStart[i] = 0 }
        for i in 0..<n {
            if parts[i].dead { cellOf[i] = -1; continue }
            let (gx, gy) = gridCoord(parts[i].x, parts[i].y)
            let c = gy * gnx + gx; cellOf[i] = Int32(c); cellStart[c + 1] += 1
        }
        for i in 0..<(gnx * gny) { cellStart[i + 1] += cellStart[i] }
        var fill = cellStart
        for i in 0..<n where cellOf[i] >= 0 { let c = Int(cellOf[i]); sorted[Int(fill[c])] = Int32(i); fill[c] += 1 }

        parts.withUnsafeMutableBufferPointer { P in
            for i in 0..<n where !P[i].dead {
                let (gx, gy) = gridCoord(P[i].x, P[i].y)
                for oy in -1...1 {
                    let yy = gy + oy; if yy < 0 || yy >= gny { continue }
                    for ox in -1...1 {
                        let xx = gx + ox; if xx < 0 || xx >= gnx { continue }
                        let c = yy * gnx + xx
                        for s in Int(cellStart[c])..<Int(cellStart[c + 1]) {
                            let j = Int(sorted[s]); if j <= i || P[j].b == P[i].b { continue }
                            let dx = P[j].x - P[i].x, dy = P[j].y - P[i].y, rs = P[i].r + P[j].r, d2 = dx * dx + dy * dy
                            if d2 >= rs * rs || d2 < 1e-9 { continue }
                            let d = d2.squareRoot(), nx = dx / d, ny = dy / d, ov = rs - d
                            let wsum = P[i].im + P[j].im, wp = P[i].im / wsum, wq = P[j].im / wsum
                            P[i].x -= nx * ov * wp; P[i].y -= ny * ov * wp; P[j].x += nx * ov * wq; P[j].y += ny * ov * wq
                            if first {
                                let rvx = (P[i].x - P[i].px) - (P[j].x - P[j].px), rvy = (P[i].y - P[i].py) - (P[j].y - P[j].py)
                                let vn = rvx * nx + rvy * ny, tx = rvx - vn * nx, ty = rvy - vn * ny, tl = hypot(tx, ty)
                                if tl > 1e-9 {
                                    let red = min(tl, (P[i].mu + P[j].mu) * 0.5 * ov) / tl
                                    P[i].px += tx * red * wp; P[i].py += ty * red * wp
                                    P[j].px -= tx * red * wq; P[j].py -= ty * red * wq
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func stepSparks() {
        let k = 1 - 1.6 * Self.dt
        var born: [Spark] = []
        for i in sparks.indices where !sparks[i].dead {
            var s = sparks[i]
            s.age += Self.dt
            if s.age > s.life { s.dead = true; sparks[i] = s; continue }
            s.vx *= k; s.vy = s.vy * k + Self.g * Self.dt
            s.x += s.vx * Self.dt; s.y += s.vy * Self.dt
            if s.y > h {
                s.y = h
                if s.vy > 0 {
                    if s.vy > 520 && s.sz > 1.2 && Float.random(in: 0...1) < 0.4 {     // a fast spark splits on impact
                        s.sz *= 0.7
                        born.append(Spark(x: s.x, y: s.y, vx: s.vx * Self.rnd(0.4, 1.2), vy: -s.vy * Self.rnd(0.2, 0.45),
                                          age: s.age, life: s.life, sz: s.sz, e: s.e))
                    }
                    s.vy *= -s.e; s.vx *= 0.75
                }
                if abs(s.vy) < 40 { s.vx *= 0.97 }
            }
            if s.x < 0 { s.x = 0; s.vx *= -s.e }
            sparks[i] = s
        }
        sparks += born
    }

    // MARK: the newer styles

    private func popStep() {
        for k in bodies.indices where !bodies[k].dead && (bodies[k].kind == .kernel || bodies[k].kind == .popcorn) {
            let i = bodies[k].first
            if bodies[k].kind == .kernel && bodies[k].popAt >= 0 && simT >= bodies[k].popAt {
                bodies[k].kind = .popcorn; bodies[k].r0 = parts[i].r; bodies[k].r1 = Self.rnd(6.2, 9); bodies[k].growT = simT
                parts[i].e = 0.35; parts[i].mu = 0.7
                parts[i].px -= Self.rnd(-140, 140) * Self.dt; parts[i].py += Self.rnd(380, 780) * Self.dt     // the pop kicks it up
                rings.append(Ring(x: parts[i].x, y: parts[i].y, r: bodies[k].r1 * 1.6, age: 0, life: 0.14, warm: true))
            }
            if bodies[k].kind == .popcorn && bodies[k].growT >= 0 {
                let f = min(1, (simT - bodies[k].growT) / 0.07), r = bodies[k].r0 + (bodies[k].r1 - bodies[k].r0) * f
                parts[i].r = r; parts[i].im = 1 / (0.25 * r * r); bodies[k].r = r
                if f >= 1 { bodies[k].growT = -1 }
            }
            bodies[k].roll += (parts[i].x - parts[i].px) / parts[i].r
        }
    }

    private func bubbleStep() {
        for k in bodies.indices where !bodies[k].dead && bodies[k].kind == .bubble {
            let p = parts[bodies[k].first]
            guard simT >= bodies[k].popAt || p.y - p.r < 3 else { continue }
            kill(k)
            rings.append(Ring(x: p.x, y: p.y, r: p.r * 1.25, age: 0, life: 0.12, warm: false))
            for _ in 0..<(6 + Int(p.r / 2)) {
                let a = Self.rnd(0, 6.28), sp = Self.rnd(80, 240)
                drops.append(Drop(x: p.x + cos(a) * p.r, y: p.y + sin(a) * p.r, vx: cos(a) * sp, vy: sin(a) * sp, age: 0, life: Self.rnd(0.35, 0.7)))
            }
        }
    }

    /// where domino `j`'s top-right corner is, relative to the face of the next one (tipped by `tn`): ≥ 0 means touching
    private func contact(_ j: Int, _ tj: Float, _ tn: Float) -> Float {
        let W = Self.domW, H = Self.domH
        let tx = dominoes[j].x + W + H * sin(tj), ty = H * cos(tj)
        let ax = dominoes[j + 1].x + W - W * cos(tn), ay = W * sin(tn)
        return (tx - ax) * cos(tn) - (ty - ay) * sin(tn)
    }

    /// the angle at which domino `j` rests on the next one
    private func lean(_ j: Int, on tn: Float) -> Float {
        if contact(j, .pi / 2, tn) < 0 { return .pi / 2 }
        var lo: Float = 0, hi: Float = .pi / 2
        for _ in 0..<24 { let m = (lo + hi) / 2; if contact(j, m, tn) < 0 { lo = m } else { hi = m } }
        return lo
    }

    /// The front domino is a plank pivoting on its bottom-right corner under gravity (plus the push of the row leaning
    /// on it); when its top touches the next one, that one takes over. The fallen ones lean on their neighbours.
    private func dominoStep() {
        if !domKicked {
            guard simT >= domKickAt else { return }
            domKicked = true; dominoes[0].om = 7.5
        }
        let W = Self.domW, H = Self.domH, f = domFront, n = dominoes.count
        if !domDone {
            var th = dominoes[f].th, om = dominoes[f].om
            var al = Self.g * (H / 2 * sin(th) - W / 2 * cos(th)) / ((W * W + H * H) / 3)
            if f > 0 { al += 30 }
            om += al * Self.dt; th += om * Self.dt
            if th < 0 { th = 0; om = 0 }
            if th >= .pi / 2 {
                th = .pi / 2; om = -om * 0.18
                if abs(om) < 0.6 { om = 0; if f == n - 1 { domDone = true; endAt = min(endAt, simT + 2.2) } }
            }
            dominoes[f].th = th; dominoes[f].om = om
            if f + 1 < n && contact(f, th, 0) >= 0 { dominoes[f + 1].om = max(om * 0.85, 5.5); domFront = f + 1 }
        }
        if domFront > 0 { for j in stride(from: domFront - 1, through: 0, by: -1) { dominoes[j].th = lean(j, on: dominoes[j + 1].th) } }
    }

    private func ribbonStep(_ r: inout Ribbon) {
        let f: Float = 0.984, dt = Self.dt
        let out = min(r.nd.count, 1 + Int((simT - r.t0) / (6 / r.sp)))
        for i in 0..<out {
            var n = r.nd[i]
            if !n.live {         // this point leaves the port now, a little slower than the one before it
                n.live = true
                let s = r.sp * (1 - Float(i) * 0.02)
                n.x = cx; n.y = cy; n.px = n.x - r.dx * s * dt; n.py = n.y - r.dy * s * dt
            }
            let vx = (n.x - n.px) * f, vy = (n.y - n.py) * f
            n.px = n.x; n.py = n.y
            let curl = sin(Float(i) * 0.9 + simT * 7 + r.ph) * 320
            n.x += vx + curl * dt * dt; n.y += vy + Self.paperG * 0.7 * dt * dt
            if n.y > h - 1 { n.y = h - 1; n.px = n.x - vx * 0.4; n.py = n.y }
            if n.x < 1 { n.x = 1 }
            r.nd[i] = n
        }
        guard out > 1 else { return }
        for _ in 0..<3 {
            for i in 0..<(out - 1) {
                let a = r.nd[i], b = r.nd[i + 1], dx = b.x - a.x, dy = b.y - a.y, d = max(hypot(dx, dy), 1e-6), k = (d - 6) / d * 0.5
                r.nd[i].x += dx * k; r.nd[i].y += dy * k; r.nd[i + 1].x -= dx * k; r.nd[i + 1].y -= dy * k
            }
        }
    }

    private func extraStep() {
        let dt = Self.dt
        if !dominoes.isEmpty { dominoStep() }
        if style == .coins {        // a coin flips while it flies and slows its flip as it settles
            for k in bodies.indices where !bodies[k].dead && bodies[k].kind == .coin {
                let p = parts[bodies[k].first + 1], v = hypot(p.x - p.px, p.y - p.py) / dt
                if v > 40 { bodies[k].ph += bodies[k].ws * dt * min(1, v / 300) }
            }
        }
        // confetti: quadratic air drag that depends on how the paper faces the air, and a sideways lift that makes it flutter
        for i in papers.indices where !papers[i].rest {
            var c = papers[i]
            let v = max(hypot(c.vx, c.vy), 1e-6), k = 0.0022 + 0.0075 * abs(cos(c.phi))
            var ax = -k * v * c.vx, ay = Self.paperG - k * v * c.vy
            let lift = k * v * v * 0.35 * sin(2 * c.phi)
            ax += -c.vy / v * lift; ay += c.vx / v * lift
            c.vx += ax * dt; c.vy += ay * dt; c.x += c.vx * dt; c.y += c.vy * dt
            c.phi += c.wphi * dt; c.rot += c.wrot * dt
            if c.x < 1 { c.x = 1; c.vx = abs(c.vx) * 0.3 }
            if c.y >= h - 1 { c.y = h - 1; c.rest = true; c.rot = Self.rnd(-0.12, 0.12); c.flat = Self.rnd(0.3, 0.5) }
            papers[i] = c
        }
        for i in ribbons.indices { ribbonStep(&ribbons[i]) }
        for i in drops.indices {
            drops[i].age += dt; drops[i].vy += Self.g * 0.5 * dt
            drops[i].x += drops[i].vx * dt; drops[i].y += drops[i].vy * dt
        }
        for i in rings.indices { rings[i].age += dt }
        for i in glints.indices { glints[i].age += dt }
        if !drops.isEmpty { drops.removeAll { $0.age >= $0.life } }
        if !rings.isEmpty { rings.removeAll { $0.age >= $0.life } }
        if !glints.isEmpty { glints.removeAll { $0.age >= 0.35 } }
    }
}
