import Metal
import simd

/// A small 2D viscoelastic fluid (Clavet et al. 2005, "double density relaxation") living inside the
/// jelly battery. Positions are in points, local to the battery centre; one substep = 1/240 s.
final class JellyFluid {
    // liquid box (must match kBHalf - kInset / kBRad - kInset in the shader)
    static let half = SIMD2<Float>(45, 123)
    static let rad: Float = 6               // kBRad - kInset
    static let region = SIMD4<Float>(-50, -128, 100, 256)       // area the density texture covers
    static let pxPerPt = 2
    static let substepHz = 240.0

    // fluid parameters (substep units)
    let s0: Float = 3.2                // particle spacing at rest
    let h: Float = 8.0                 // interaction radius
    let g: Float = 2400.0 / Float(240 * 240)
    /// water: almost no viscosity, so the jet breaks into drops and the pool sloshes; jelly: thick and cohesive
    static var water = true
    var k: Float = 0.35
    var kNear: Float = 2.2
    var sigma: Float = JellyFluid.water ? 0.10 : 0.35     // linear viscosity
    var beta: Float = JellyFluid.water ? 0.03 : 0.06    // quadratic viscosity (keeps fast collisions stable)
    let pr: Float = 1.4                // collision radius against the glass
    private(set) var rho0: Float = 0

    // jet
    /// fast fill: the whole current level is squirted in over tStart…tEnd (flow ∝ level), then it eases off
    let tStart = 0.03, tEnd = 1.25
    /// After the fill a real charger adds ~1 % a minute — far too little volume to see in a few seconds — so the
    /// gentle stream that follows carries momentum only: it lifts the jelly above the nozzle without adding any.
    var charging: Bool
    let jetSpeed: Float = (JellyFluid.water ? 980.0 : 860.0) / 240.0   // a strong fountain that stays clear of the lid
    let nozzle = SIMD2<Float>(0, -123 + 1.0)

    private(set) var pos: [SIMD2<Float>] = []
    private var prev: [SIMD2<Float>] = []
    private var vel: [SIMD2<Float>] = []
    private var born: [Float] = []              // when each drop left the nozzle
    private(set) var simTime = 0.0
    let nStart: Int, nFinal: Int, maxN: Int
    private var emitted = 0
    private var seed: UInt32 = UInt32.random(in: 1...UInt32.max)   // a fresh splash every time
    // each connection is a little different, like a real tap: aim, pressure and a slight pressure wobble
    private let aim = Float.random(in: -0.07...0.07)
    private let pressure = Float.random(in: 0.90...1.07)
    private let wobbleHz = Double.random(in: 2.0...4.5), wobblePhase = Double.random(in: 0...6.283)
    private let wobbleAmp = Float.random(in: 0.02...0.06)

    // neighbour grid
    private let nx: Int, ny: Int
    private var cellStart: [Int32]
    private var sorted: [Int32] = []
    private var cellOf: [Int32] = []

    // GPU
    let buffer: MTLBuffer
    let texture: MTLTexture

    /// particles a completely full battery holds at rest
    static func capacity(spacing: Float, calib: Float = 1.0) -> Int {
        let area = 2 * half.x * 2 * half.y - (4 - Float.pi) * rad * rad
        return Int(area / (spacing * spacing * 0.866) * calib)
    }

    init(level: Double, charging: Bool = true, startShare: Double = 0.0, calib: Float = 0.75) {
        self.charging = charging
        let lv = min(max(level, 0.02), 1.0)
        let full = JellyFluid.capacity(spacing: 3.2, calib: calib)
        let deep = max(lv - 0.4, 0) / 0.6                // deep pools compress a bit more under their own weight
        nFinal = Int(Double(full) * lv * (1 + 0.13 * deep * deep))
        nStart = charging ? Int(Double(nFinal) * startShare) : nFinal
        maxN = nFinal + 64
        nx = Int(ceil(JellyFluid.region.z / 8.0)) + 1
        ny = Int(ceil(JellyFluid.region.w / 8.0)) + 1
        cellStart = [Int32](repeating: 0, count: nx * ny + 1)

        let dev = MetalContext.shared.device
        buffer = dev.makeBuffer(length: MemoryLayout<SIMD4<Float>>.stride * maxN, options: .storageModeShared)!
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                                                          width: Int(JellyFluid.region.z) * JellyFluid.pxPerPt,
                                                          height: Int(JellyFluid.region.w) * JellyFluid.pxPerPt, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = .private
        texture = dev.makeTexture(descriptor: td)!

        rho0 = restDensity()
        fillHex(count: nStart)
        // settle under gravity before the first frame, bleeding energy so the packing relaxes without a splash
        for i in 0..<80 {
            step(emit: false)
            let damp: Float = i < 65 ? 0.6 : 0.9
            for j in 0..<vel.count { vel[j] *= damp }
        }
        simTime = 0
    }

    // MARK: setup
    private func restDensity() -> Float {
        var r: Float = 0
        let dy = s0 * 0.866
        for j in -4...4 { for i in -4...4 {
            if i == 0 && j == 0 { continue }
            let p = SIMD2<Float>(Float(i) * s0 + (j & 1 == 0 ? 0 : s0 * 0.5), Float(j) * dy)
            let d = length(p)
            if d < h { let q = 1 - d / h; r += q * q }
        } }
        return r
    }

    private func fillHex(count: Int) {
        let s0 = self.s0 * 1.14                      // the spacing this fluid actually rests at
        let dy = s0 * 0.866
        var row = 0
        var y = -JellyFluid.half.y + s0 * 0.6
        while pos.count < count && y < JellyFluid.half.y {
            var x = -JellyFluid.half.x + s0 * (row & 1 == 0 ? 0.6 : 1.1)
            while x < JellyFluid.half.x && pos.count < count {
                let p = SIMD2<Float>(x, y)
                if sdBox(p) < -pr { pos.append(p); prev.append(p); vel.append(.zero); born.append(-10) }
                x += s0
            }
            y += dy; row += 1
        }
    }

    private func rand() -> Float {
        seed = seed &* 1664525 &+ 1013904223
        return Float(seed >> 8) / Float(1 << 24)
    }

    // MARK: geometry
    @inline(__always) private func sdBox(_ p: SIMD2<Float>) -> Float {
        let b = JellyFluid.half, r = JellyFluid.rad
        let q = abs(p) - b + r
        return length(simd_max(q, .zero)) + min(max(q.x, q.y), 0) - r
    }
    @inline(__always) private func boxNormal(_ p: SIMD2<Float>) -> SIMD2<Float> {
        let b = JellyFluid.half, r = JellyFluid.rad
        let q = abs(p) - (b - r)
        let sx: Float = p.x < 0 ? -1 : 1, sy: Float = p.y < 0 ? -1 : 1
        if q.x > 0 && q.y > 0 { let n = normalize(q); return SIMD2(n.x * sx, n.y * sy) }
        return q.x > q.y ? SIMD2(sx, 0) : SIMD2(0, sy)
    }

    // MARK: simulation
    /// Steps the fluid up to time `t` (seconds since the animation started).
    func advance(to t: Double) {
        let dt = 1.0 / JellyFluid.substepHz
        var n = 0
        while simTime + dt <= t && n < 40 { simTime += dt; step(emit: true); n += 1 }
        if n == 40 { simTime = t }                     // fell far behind (hitch): skip ahead rather than spiral
    }

    private func emitTarget(_ t: Double) -> Int {
        let x = min(max((t - tStart) / (tEnd - tStart), 0), 1)
        return Int(Double(nFinal - nStart) * x)
    }

    private func step(emit: Bool) {
        // 1. the jet: new jelly leaves the nozzle, spread evenly along this substep's travel
        if emit && charging {
            let target = emitTarget(simTime)
            let k = min(target - emitted, 24)
            if k > 0 {
                let u = Float((simTime - tStart) / (tEnd - tStart))
                let ease = 1 - 0.35 * max(u - 0.7, 0) / 0.3          // the jet softens as the level is reached
                // continuity: more volume per second → a wider jet (area per particle ≈ 11.7 pt² at rest)
                let rate = Float(nFinal - nStart) / Float((tEnd - tStart) * JellyFluid.substepHz)
                let width = min(max(rate * 11.7 / (jetSpeed * ease), 3.0), 40.0)
                // the jet first shoves the jelly sitting on the nozzle upward (entrainment) to make room
                let vUp = jetSpeed * ease * 0.75
                for i in 0..<pos.count {
                    let dx = abs(pos[i].x - nozzle.x), dy = pos[i].y - nozzle.y
                    if dx < width * 0.5 + 4 && dy < 14 && vel[i].y < vUp {
                        vel[i].y = vUp; prev[i] = pos[i] - vel[i]
                    }
                }
                var spawned = 0
                for e in 0..<k where pos.count < maxN {
                    let a = aim + wobbleAmp * Float(sin(simTime * wobbleHz * 6.283 + wobblePhase)) + (rand() - 0.5) * 0.05
                    let sp = jetSpeed * ease * pressure * (1 + (rand() - 0.5) * 0.06)
                    let v = SIMD2<Float>(sin(a), cos(a)) * sp
                    let fr = rand()
                    let lane = (Float(e) + rand()) / Float(k) - 0.5          // spread across the nozzle width
                    let p = nozzle + v * fr + SIMD2(lane * width, 0)
                    // only where there is room: new jelly can't appear inside old jelly
                    var free = true
                    for j in 0..<pos.count {
                        let d = pos[j] - p
                        if d.x * d.x + d.y * d.y < 2.1 * 2.1 { free = false; break }
                    }
                    if !free { continue }
                    pos.append(p); prev.append(p - v); vel.append(v); born.append(Float(simTime))
                    spawned += 1
                }
                emitted += spawned
            }
        }
        let n = pos.count
        if n == 0 { return }

        // gentle stream after the fill: a narrow upward push above the nozzle (momentum, no volume)
        var pump: Float = 0
        if emit && charging {
            pump = Float(min(max((simTime - (tEnd - 0.15)) / 0.4, 0), 1)) * (JellyFluid.water ? 0.016 : 0.075)
        }
        // 2. gravity, advect
        for i in 0..<n {
            if pump > 0 {
                let dx = pos[i].x - nozzle.x, dy = pos[i].y - nozzle.y
                if abs(dx) < 9 && dy < 90 {
                    let w = (1 - abs(dx) / 9) * (1 - dy / 90)
                    vel[i].y += pump * w
                }
            }
            vel[i].y -= g
            prev[i] = pos[i]
            pos[i] += vel[i]
        }
        buildGrid()

        // 3. double density relaxation
        let hh = h, ih = 1 / h, kk = k, kn = kNear, r0 = rho0
        let pull: Float = JellyFluid.water ? 0.2 : 1.0      // water barely clings to itself in flight → it breaks into drops
        let breakAge = Float(simTime) - 0.22                 // …but a fresh jet stays a smooth column for its first ~0.2 s
        pos.withUnsafeMutableBufferPointer { P in
            sorted.withUnsafeBufferPointer { S in
                cellStart.withUnsafeBufferPointer { C in
                    for i in 0..<n {
                        let pi = P[i]
                        let (cx, cy) = cellCoord(pi)
                        var rho: Float = 0, rhoN: Float = 0
                        for gy in max(cy - 1, 0)...min(cy + 1, ny - 1) {
                            for gx in max(cx - 1, 0)...min(cx + 1, nx - 1) {
                                let c = gy * nx + gx
                                var s = Int(C[c]); let e = Int(C[c + 1])
                                while s < e {
                                    let j = Int(S[s]); s += 1
                                    if j == i { continue }
                                    let d = P[j] - pi
                                    let r2 = d.x * d.x + d.y * d.y
                                    if r2 < hh * hh {
                                        let q = 1 - r2.squareRoot() * ih
                                        rho += q * q; rhoN += q * q * q
                                    }
                                }
                            }
                        }
                        // only lone drops lose their cling; the pool and the jet keep full cohesion (and volume)
                        let press = kk * (rho - r0) * (rho < r0 * 0.42 && born[i] < breakAge ? pull : 1), pressN = kn * rhoN
                        var dx = SIMD2<Float>.zero
                        for gy in max(cy - 1, 0)...min(cy + 1, ny - 1) {
                            for gx in max(cx - 1, 0)...min(cx + 1, nx - 1) {
                                let c = gy * nx + gx
                                var s = Int(C[c]); let e = Int(C[c + 1])
                                while s < e {
                                    let j = Int(S[s]); s += 1
                                    if j == i { continue }
                                    let d = P[j] - pi
                                    let r2 = d.x * d.x + d.y * d.y
                                    if r2 < hh * hh && r2 > 1e-8 {
                                        let r = r2.squareRoot()
                                        let q = 1 - r * ih
                                        let D = d * ((press * q + pressN * q * q) * 0.5 / r)
                                        P[j] += D
                                        dx -= D
                                    }
                                }
                            }
                        }
                        P[i] = pi + dx
                    }
                }
            }
        }

        // 4. glass walls (+ a guard against numerical blow-ups)
        for i in 0..<n {
            if !(pos[i].x.isFinite && pos[i].y.isFinite) { pos[i] = SIMD2(0, -100); prev[i] = pos[i] }
            let d = pos[i] - prev[i]
            let m = length(d)
            if m > 10 { prev[i] = pos[i] - d * (10 / m) }
            let sd = sdBox(pos[i])
            if sd > -pr {
                let nrm = boxNormal(pos[i])
                pos[i] -= nrm * (sd + pr)
                // a little friction along the side walls and floor (none under the lid, so nothing hangs there)
                if nrm.y < 0.5 {
                    let v = pos[i] - prev[i]
                    let vt = v - nrm * dot(v, nrm)
                    prev[i] += vt * 0.08
                }
            }
        }

        // 5. new velocities, then viscosity (makes it hold together like jelly)
        for i in 0..<n { vel[i] = pos[i] - prev[i] }
        // real water is incompressible, so a settled pool can't bob up and down as a whole; this particle
        // model is slightly springy, so bleed off that one bulk mode (waves and splashes are untouched)
        if JellyFluid.water && simTime > tEnd + 0.6 {           // only once the water has landed (never slows a fall)
            let old = Float(simTime) - 0.35
            var sum: Float = 0, cnt = 0
            for i in 0..<n where born[i] < old { sum += vel[i].y; cnt += 1 }
            if cnt > 50 {
                let corr = sum / Float(cnt) * 0.05
                for i in 0..<n where born[i] < old { vel[i].y -= corr; prev[i] = pos[i] - vel[i] }
            }
        }
        let sg = sigma, bt = beta
        vel.withUnsafeMutableBufferPointer { V in
            pos.withUnsafeBufferPointer { P in
                sorted.withUnsafeBufferPointer { S in
                    cellStart.withUnsafeBufferPointer { C in
                        for i in 0..<n {
                            let pi = P[i]
                            let (cx, cy) = cellCoord(pi)
                            for gy in max(cy - 1, 0)...min(cy + 1, ny - 1) {
                                for gx in max(cx - 1, 0)...min(cx + 1, nx - 1) {
                                    let c = gy * nx + gx
                                    var s = Int(C[c]); let e = Int(C[c + 1])
                                    while s < e {
                                        let j = Int(S[s]); s += 1
                                        if j <= i { continue }
                                        let d = P[j] - pi
                                        let r2 = d.x * d.x + d.y * d.y
                                        if r2 < hh * hh && r2 > 1e-8 {
                                            let r = r2.squareRoot()
                                            let rh = d / r
                                            let u = dot(V[i] - V[j], rh)
                                            if u > 0 {
                                                let q = 1 - r * ih
                                                let I = rh * (q * (sg * u + bt * u * u) * 0.5)
                                                V[i] -= I; V[j] += I
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @inline(__always) private func cellCoord(_ p: SIMD2<Float>) -> (Int, Int) {
        let fx = (p.x - JellyFluid.region.x) / 8.0, fy = (p.y - JellyFluid.region.y) / 8.0
        let x = fx.isFinite ? Int(min(max(fx, -1), 1000)) : 0, y = fy.isFinite ? Int(min(max(fy, -1), 1000)) : 0
        return (min(max(x, 0), nx - 1), min(max(y, 0), ny - 1))
    }

    private func buildGrid() {
        let n = pos.count
        if cellOf.count < n { cellOf = [Int32](repeating: 0, count: maxN); sorted = [Int32](repeating: 0, count: maxN) }
        for c in 0..<cellStart.count { cellStart[c] = 0 }
        for i in 0..<n {
            let (x, y) = cellCoord(pos[i])
            let c = y * nx + x
            cellOf[i] = Int32(c)
            cellStart[c + 1] += 1
        }
        for c in 0..<(nx * ny) { cellStart[c + 1] += cellStart[c] }
        var fillPtr = Array(cellStart[0..<(nx * ny)])
        for i in 0..<n {
            let c = Int(cellOf[i])
            sorted[Int(fillPtr[c])] = Int32(i)
            fillPtr[c] += 1
        }
    }

    // MARK: rendering
    /// Splats every particle into the density texture (r = density, g = density × speed).
    func encode(_ cb: MTLCommandBuffer) {
        let n = pos.count
        let p = buffer.contents().bindMemory(to: SIMD4<Float>.self, capacity: maxN)
        for i in 0..<n {
            let sp = min(length(vel[i]) / 3.0, 1)
            p[i] = SIMD4(pos[i].x, pos[i].y, sp, 0)
        }
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = texture
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rpd.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rpd) else { return }
        if n > 0 {
            enc.setRenderPipelineState(MetalContext.shared.splatPipeline)
            enc.setVertexBuffer(buffer, offset: 0, index: 0)
            var r = JellyFluid.region
            enc.setVertexBytes(&r, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: n)
        }
        enc.endEncoding()
    }

    /// Surface height (local y) ≈ 97th percentile of particle heights; used to calibrate and in tests.
    func surfaceY() -> Float {
        let ys = pos.map { $0.y }.sorted()
        return ys.isEmpty ? -JellyFluid.half.y : ys[Int(Float(ys.count - 1) * 0.97)]
    }
    var count: Int { pos.count }
    var target: Int { nFinal }
}
