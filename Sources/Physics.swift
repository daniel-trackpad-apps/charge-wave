import Foundation
import simd

/// The plug-in animations that live on the screen's bottom edge: everything starts at the screen corner nearest the
/// MagSafe port and is then left to gravity, collisions, friction and restitution. Only the start differs per
/// connection (aim, strength, spin of each piece), so every plug-in looks different but never arbitrary.
enum PhysicsStyle: String, CaseIterable {
    case burst, magnet, sparks, cells, pour
    var title: String {
        switch self {
        case .burst: "E-Waste Burst"
        case .magnet: "Magnet"
        case .sparks: "Sparks"
        case .cells: "Batteries"
        case .pour: "Ball Pile"
        }
    }
}

/// A small 2D position-based (Verlet) rigid-body world. Rigid pieces are clusters of circles held by distance
/// constraints, so they tumble, roll and stack by themselves. Coordinates are points, y pointing down; the floor is
/// the screen's bottom edge (y = h) and the wall its left edge (x = 0). One substep = 1/240 s, like the jelly.
final class CornerPhysics {
    enum Kind { case bead, ball, filing, screw, chip, pcb, resistor, capacitor, wire, cell }
    struct Mat { var e: Float; var mu: Float; var dens: Float; var mag: Bool }
    struct Particle { var x, y, px, py, r, im, e, mu: Float; var mag: Bool; var b: Int; var dead = false }
    struct Body {
        var kind: Kind; var first: Int; var count: Int; var mx, my, ref, r: Float; var tone: Int
        /// the piece's own outline points: a wire's bends, a board fragment's broken edge
        var outline: [SIMD2<Float>] = []
        var dead = false
    }
    struct Con { var i, j: Int; var len: Float; var b: Int }
    struct Spark { var x, y, vx, vy, age, life, sz, e: Float; var dead = false }

    static let g: Float = 2400, dt: Float = 1.0 / 240, vmax: Float = 9, iters = 3, damp: Float = 0.9995
    static let magA: Float = 3e8, magMax: Float = 9000
    static let metal = Mat(e: 0.25, mu: 0.35, dens: 3, mag: false)
    // e-waste: a board fragment slides and stops, a capacitor rolls, a resistor skitters
    static let chipMat = Mat(e: 0.2, mu: 0.45, dens: 2, mag: false), pcbMat = Mat(e: 0.12, mu: 0.6, dens: 1.6, mag: false)
    static let resMat = Mat(e: 0.3, mu: 0.2, dens: 1.5, mag: false), capMat = Mat(e: 0.3, mu: 0.08, dens: 1.4, mag: false)
    static let wireMat = Mat(e: 0.2, mu: 0.4, dens: 3, mag: false)
    static let steel = Mat(e: 0.3, mu: 0.06, dens: 3, mag: true), iron = Mat(e: 0.08, mu: 0.4, dens: 3, mag: true)
    static let cellMat = Mat(e: 0.25, mu: 0.35, dens: 0.6, mag: false), beadMat = Mat(e: 0.05, mu: 1.2, dens: 1, mag: false)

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
    private(set) var sparks: [Spark] = []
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
        case .screw: return [SIMD3(-6.5, 0, 3.9), SIMD3(0, 0, 2.1), SIMD3(4.8, 0, 2.1)]
        case .chip: return [SIMD3(-3, 0, 5.5), SIMD3(3, 0, 5.5)]
        case .pcb: return [SIMD3(-7, 0, 5.2), SIMD3(0, 0, 5.2), SIMD3(7, 0, 5.2)]
        case .resistor: return [SIMD3(-4, 0, 2), SIMD3(0, 0, 2), SIMD3(4, 0, 2)]
        case .capacitor: return [SIMD3(-3.2, 0, 3.6), SIMD3(3.2, 0, 3.6)]
        case .wire: return (0..<4).map { SIMD3(Float($0) * 6 - 9, rnd(-2.4, 2.4), 1.5) }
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
            loc.append(SIMD2(lx, ly))
        }
        for i in 0..<pts.count { for j in (i + 1)..<max(i + 1, pts.count) {
            cons.append(Con(i: first + i, j: first + j, len: simd_distance(loc[i], loc[j]), b: bi))
        } }
        let ref = pts.count > 1 ? atan2(loc[1].y - loc[0].y, loc[1].x - loc[0].x) : 0
        var outline: [SIMD2<Float>] = []
        if kind == .wire { outline = pts.map { SIMD2($0.x, $0.y) } }
        if kind == .pcb {           // a broken-off corner of a board: a slightly different edge every time
            let base: [SIMD2<Float>] = [SIMD2(-12.5, -6), SIMD2(-2, -6.5), SIMD2(6, -5.5), SIMD2(12.5, -6.3), SIMD2(11, -1), SIMD2(12.8, 3),
                                        SIMD2(12, 6.3), SIMD2(3, 5.8), SIMD2(-5, 6.4), SIMD2(-12.6, 6), SIMD2(-11.5, 1)]
            outline = base.map { $0 + SIMD2(Self.rnd(-1, 1), Self.rnd(-1, 1)) }
        }
        bodies.append(Body(kind: kind, first: first, count: pts.count, mx: mx, my: my, ref: ref, r: pts[0].z,
                           tone: Int.random(in: 0...2), outline: outline))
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
        case .burst:
            let n = Int((30 + 85 * lv).rounded()), th = R(28, 62), pw = R(0.85, 1.15)
            let mix: [(Kind, Mat)] = [(.pcb, Self.pcbMat), (.pcb, Self.pcbMat), (.pcb, Self.pcbMat), (.chip, Self.chipMat), (.chip, Self.chipMat),
                                      (.resistor, Self.resMat), (.resistor, Self.resMat), (.resistor, Self.resMat),
                                      (.capacitor, Self.capMat), (.capacitor, Self.capMat), (.wire, Self.wireMat), (.wire, Self.wireMat),
                                      (.screw, Self.metal)]
            for i in 0..<n {
                let early = Float(i) < Float(n) * 0.45, t = early ? R(0, 0.12) : R(0.12, 0.8)
                let (kind, mat) = mix.randomElement()!, a = th + R(-20, 20)
                let sp = (early ? R(700, 1250) : R(380, 900)) * pw
                at(t) { [unowned self] in self.launch(kind, mat, a: a, speed: sp, spin: R(-14, 14), dist: R(9, 20)); return true }
            }
            endAt = 6; summary = String(format: "aim %.0f°, power ×%.2f, %d pieces", th, pw, n)
        case .magnet:
            let n = Int((50 + 130 * lv).rounded()), th = R(18, 48), pw = R(0.85, 1.15)
            for _ in 0..<n {
                let ball = R(0, 1) < 0.35, a = th + R(-14, 14), sp = R(330, 820) * pw
                at(R(0, 0.45)) { [unowned self] in
                    self.launch(ball ? .ball : .filing, ball ? Self.steel : Self.iron, a: a, speed: sp, spin: R(-20, 20), dist: R(6, 16)); return true }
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
            let n = Int((70 + 330 * lv).rounded()), th = R(52, 72), pw = R(0.9, 1.1), dur = 0.9 + 1.4 * lv
            let wf = R(2, 4.5), wp = R(0, 6.28)
            for i in 0..<n {
                at(Float(i) / Float(n) * dur) { [unowned self] in
                    let a = th + 5 * sin(self.simT * wf * 6.283 + wp) + R(-2, 2)
                    let dx = cos(Self.rad(a)), dy = -sin(Self.rad(a)), j = R(-5, 5)
                    // the spout may be buried by its own pile: the stream then comes out at the pile's surface
                    // mostly small balls, some medium, a few big ones: a big ball is heavier and shoulders the small ones aside
                    let u = R(0, 1), r = u < 0.55 ? R(3, 4.4) : u < 0.85 ? R(4.4, 6.2) : R(6.2, 8.6)
                    var d: Float = 12
                    while d < 260 {
                        let x = self.cx + dx * d - dy * j, y = self.cy + dy * d + dx * j
                        if self.isFree(x, y, r) {
                            let sp = R(520, 600) * pw
                            self.addBody(.bead, Self.beadMat, x: x, y: y, vx: dx * sp, vy: dy * sp, ang: 0, spin: 0, radius: r)
                            return true
                        }
                        d += 5
                    }
                    return false
                }
            }
            endAt = dur + 5; summary = String(format: "aim %.0f°, power ×%.2f, %d balls", th, pw, n)
        }
    }

    // MARK: simulation

    private func step() {
        while qi < queue.count, queue[qi].t <= simT { if !queue[qi].f() { break }; qi += 1 }
        magOn = style == .magnet ? min(1, max(0, (simT - 0.75) / 0.5)) : 0
        let dt2 = Self.dt * Self.dt
        for k in parts.indices where !parts[k].dead {
            var p = parts[k]
            var vx = (p.x - p.px) * Self.damp, vy = (p.y - p.py) * Self.damp
            let v = hypot(vx, vy)
            if v > Self.vmax { vx *= Self.vmax / v; vy *= Self.vmax / v }
            var ax: Float = 0, ay = Self.g
            if p.mag && magOn > 0 {
                let dx = mpx - p.x, dy = mpy - p.y, d2 = dx * dx + dy * dy + 300, d = d2.squareRoot()
                let a = min(Self.magA / d2, Self.magMax) * magOn
                ax += a * dx / d; ay += a * dy / d
            }
            p.px = p.x; p.py = p.y; p.x += vx + ax * dt2; p.y += vy + ay * dt2
            parts[k] = p
        }
        for it in 0..<Self.iters {
            for c in cons where !bodies[c.b].dead {
                let a = parts[c.i], b = parts[c.j]
                let dx = b.x - a.x, dy = b.y - a.y, d = max(hypot(dx, dy), 1e-6), k = (d - c.len) / d / (a.im + b.im)
                parts[c.i].x += dx * k * a.im; parts[c.i].y += dy * k * a.im
                parts[c.j].x -= dx * k * b.im; parts[c.j].y -= dy * k * b.im
            }
            collide(first: it == 0)
            for k in parts.indices where !parts[k].dead { wall(k, first: it == 0) }
        }
        stepSparks()
        simT += Self.dt
    }

    private func wall(_ k: Int, first: Bool) {
        var p = parts[k]
        if p.y > h - p.r {
            let vy = p.y - p.py, vx = p.x - p.px, pen = p.y - (h - p.r)
            p.y = h - p.r
            if first {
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
    private let cell: Float = 16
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
}
