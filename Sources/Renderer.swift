import AppKit
import Metal
import MetalKit
import QuartzCore

struct WaveUniforms {
    var time: Float = 0
    var intensity: Float = 1
    var sizePt = SIMD2<Float>(0, 0)
    var scale: Float = 2
    var reduceMotion: Float = 0
    var origin = SIMD2<Float>(4, 4)
    var hasCapture: Float = 0
    var level: Float = 0.5
    var color  = SIMD4<Float>(0.20, 0.86, 0.38, 1)   // charging green
    var color2 = SIMD4<Float>(0.86, 1.00, 0.88, 1)   // green-white highlight
    var color3 = SIMD4<Float>(0.05, 0.55, 0.32, 1)   // deep green
    var hud = SIMD4<Float>(0, 1, 0, 0)               // particle mode, ring scale, ring alpha, ring fill
}

enum WaveStyle: String, CaseIterable {
    case jelly, breath, sunrise
    var fragmentName: String { switch self { case .jelly: "fjelly"; case .breath: "fcharge"; case .sunrise: "fsunrise" } }
    var nominalDuration: Double { switch self { case .jelly: 4.0; case .breath: 2.6; case .sunrise: 3.3 } }
    var title: String { switch self { case .jelly: "Battery"; case .breath: "Breath"; case .sunrise: "Shockwave" } }
    var particleCount: Int { switch self { case .jelly: 0; case .breath: 70; case .sunrise: 3600 } }
    var particleMode: Float { self == .sunrise ? 1 : 2 }
    var hasHUD: Bool { self != .sunrise }
    var usesSnapshot: Bool { self == .sunrise }

    /// Values the shader and the text layer share: (y = scale or y-offset, z = alpha, w = fill).
    func hudState(_ s: Double, level: Double, charging: Bool = true) -> ChargeTimeline.State {
        switch self {
        case .jelly: return JellyTimeline.eval(s, level: level, charging: charging)
        default: return ChargeTimeline.eval(s, level: level)
        }
    }
}

private func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t)
}

/// Jelly battery: four squirts, each raises the level by a quarter. `scale` carries the battery's y-offset.
enum JellyTimeline {
    // the battery already holds some jelly; the fountain from below tops it up to the real level
    static let fillFrom = 0.08, fillTo = 1.40, startShare = 0.0
    static func eval(_ s: Double, level: Double, charging: Bool = true) -> ChargeTimeline.State {
        let appear = smooth(0.0, 0.30, s)
        let out = smooth(3.5, 3.95, s)
        let rise0 = 1 - pow(1 - min(max(s / 0.35, 0), 1), 3)
        if !charging {          // on battery (or full): just show the level, no fountain
            return ChargeTimeline.State(scale: -18 * (1 - rise0), alpha: appear * (1 - out), fill: level, charging: false)
        }
        let x = min(max((s - fillFrom) / (fillTo - fillFrom), 0), 1)
        let prog = 0.6 * x + 0.4 * x * x * (3 - 2 * x)
        let rise = 1 - pow(1 - min(max(s / 0.35, 0), 1), 3)
        return ChargeTimeline.State(scale: -18 * (1 - rise), alpha: appear * (1 - out),
                                    fill: level * (startShare + (1 - startShare) * prog))
    }
}

/// Ring timeline for the "breath" style, shared by the shader (via uniforms) and the bolt/percent layer.
enum ChargeTimeline {
    struct State { var scale: Double; var alpha: Double; var fill: Double; var charging = true }
    static func eval(_ s: Double, level: Double) -> State {
        let appear = smooth(0.55, 0.85, s)
        let p = min(max((s - 0.55) / 0.45, 0), 1)
        let c1 = 1.4, c3 = c1 + 1
        let back = 1 + c3 * pow(p - 1, 3) + c1 * pow(p - 1, 2)       // easeOutBack (soft)
        let scaleIn = 0.84 + 0.16 * back
        let fp = min(max((s - 0.65) / 0.65, 0), 1)
        let fill = level * (1 - pow(1 - fp, 3))                       // fast start, soft landing
        let pulse = exp(-pow((s - 1.45) / 0.11, 2))
        let out = smooth(2.00, 2.50, s)
        return State(scale: scaleIn * (1 + 0.035 * pulse) * (1 + 0.03 * out), alpha: appear * (1 - out), fill: fill)
    }
}

/// Shared Metal objects; built once at launch so the plug-in moment has no shader compile delay.
final class MetalContext {
    static let shared = MetalContext()
    let device: MTLDevice
    let queue: MTLCommandQueue
    let particlePipeline: MTLRenderPipelineState
    let splatPipeline: MTLRenderPipelineState
    let emptyTexture: MTLTexture
    private var pipelines: [String: MTLRenderPipelineState] = [:]
    private let library: MTLLibrary

    private init() {
        device = MTLCreateSystemDefaultDevice()!
        queue = device.makeCommandQueue()!
        do { library = try device.makeLibrary(source: waveShaderSource, options: nil) }
        catch { fatalError("Shader compile failed: \(error)") }

        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "vparticle")
        d.fragmentFunction = library.makeFunction(name: "fparticle")
        let ca = d.colorAttachments[0]!
        ca.pixelFormat = .bgra8Unorm
        ca.isBlendingEnabled = true
        ca.rgbBlendOperation = .add; ca.alphaBlendOperation = .add
        ca.sourceRGBBlendFactor = .one; ca.destinationRGBBlendFactor = .one
        ca.sourceAlphaBlendFactor = .one; ca.destinationAlphaBlendFactor = .one
        particlePipeline = try! device.makeRenderPipelineState(descriptor: d)

        let sd = MTLRenderPipelineDescriptor()
        sd.vertexFunction = library.makeFunction(name: "vsplat")
        sd.fragmentFunction = library.makeFunction(name: "fsplat")
        let sa = sd.colorAttachments[0]!
        sa.pixelFormat = .rgba16Float
        sa.isBlendingEnabled = true
        sa.rgbBlendOperation = .add; sa.alphaBlendOperation = .add
        sa.sourceRGBBlendFactor = .one; sa.destinationRGBBlendFactor = .one
        sa.sourceAlphaBlendFactor = .one; sa.destinationAlphaBlendFactor = .one
        splatPipeline = try! device.makeRenderPipelineState(descriptor: sd)

        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        emptyTexture = device.makeTexture(descriptor: td)!
    }

    func pipeline(_ fragment: String) -> MTLRenderPipelineState {
        if let p = pipelines[fragment] { return p }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "vmain")
        d.fragmentFunction = library.makeFunction(name: fragment)
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        let p = try! device.makeRenderPipelineState(descriptor: d)
        pipelines[fragment] = p
        return p
    }

    func encode(_ enc: MTLRenderCommandEncoder, fragment: String, uniforms: inout WaveUniforms, snapshot: MTLTexture?, particles: Int) {
        enc.setRenderPipelineState(pipeline(fragment))
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<WaveUniforms>.stride, index: 0)
        enc.setFragmentTexture(snapshot ?? emptyTexture, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        if uniforms.reduceMotion < 0.5 && particles > 0 {
            enc.setRenderPipelineState(particlePipeline)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<WaveUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: particles)
        }
    }
}

final class WaveRenderer: NSObject, MTKViewDelegate {
    var uniforms: WaveUniforms
    var snapshot: MTLTexture? { didSet { uniforms.hasCapture = snapshot == nil ? 0 : 1 } }
    let style: WaveStyle
    var onHUD: ((ChargeTimeline.State) -> Void)?
    var fluid: JellyFluid?
    /// fill timeline mode chosen at start; `liveCharging` re-checks the charger while the battery is on screen
    var startCharging = true
    var liveCharging: (() -> Bool)?
    private var nextPoll: Double = 0.5
    private var chargingNow = true
    let nominal: Double      // style timeline length
    let duration: Double     // real seconds
    var onFinish: (() -> Void)?
    private var start: CFTimeInterval?
    private var finished = false
    private(set) var frames = 0
    private(set) var worstFrame: Double = 0
    private var last: CFTimeInterval?

    init(uniforms: WaveUniforms, style: WaveStyle, nominal: Double, duration: Double) {
        self.uniforms = uniforms; self.style = style; self.nominal = nominal; self.duration = duration
        self.uniforms.hud.x = style.particleMode
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard !finished else { return }
        let now = CACurrentMediaTime()
        if start == nil { start = now }
        if let last { worstFrame = max(worstFrame, now - last) }
        last = now
        let elapsed = now - start!
        if elapsed >= duration {
            finished = true
            DispatchQueue.main.async { self.onFinish?() }
            return
        }
        uniforms.time = Float(elapsed / duration * nominal)
        if style.hasHUD {
            if let liveCharging, elapsed >= nextPoll {
                nextPoll = elapsed + 0.5
                let c = startCharging && liveCharging()
                if c != chargingNow { chargingNow = c; fluid?.charging = c }
            }
            var st = style.hudState(Double(uniforms.time), level: Double(uniforms.level), charging: startCharging)
            st.charging = startCharging && chargingNow
            uniforms.hud.y = Float(st.scale); uniforms.hud.z = Float(st.alpha); uniforms.hud.w = Float(st.fill)
            onHUD?(st)
        }
        guard let rpd = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cb = MetalContext.shared.queue.makeCommandBuffer() else { return }
        if let fluid {
            fluid.advance(to: Double(uniforms.time))
            fluid.encode(cb)
        }
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rpd) else { return }
        MetalContext.shared.encode(enc, fragment: style.fragmentName, uniforms: &uniforms, snapshot: fluid?.texture ?? snapshot,
                                   particles: uniforms.reduceMotion > 0.5 ? 0 : style.particleCount)
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
        frames += 1
    }
}
