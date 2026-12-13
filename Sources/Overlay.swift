import AppKit
import MetalKit

/// Borderless, click-through window that may cover the menu bar and notch.
final class OverlayWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

extension NSScreen {
    var displayID: CGDirectDisplayID { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
    static var builtIn: NSScreen? { screens.first { CGDisplayIsBuiltin($0.displayID) != 0 } }
}

final class OverlayController {
    private var window: OverlayWindow?
    private var view: MTKView?
    private var renderer: WaveRenderer?
    private var physicsView: PhysicsView?
    private var driver: FrameDriver?
    var isPlaying: Bool { window != nil }
    /// frames drawn so far by what is on screen (for the menu test)
    var framesDrawn: Int { renderer?.frames ?? physicsView?.frames ?? 0 }
    /// opacity of the water (1 = solid, default 0.75); override with `--alpha 1`
    static var liquidOpacity: Float = {
        let a = CommandLine.arguments
        return a.firstIndex(of: "--alpha").flatMap { $0 + 1 < a.count ? Float(a[$0 + 1]) : nil } ?? 0.75
    }()

    static func makeUniforms(sizePt: CGSize, scale: CGFloat, intensity: Float, reduceMotion: Bool) -> WaveUniforms {
        var u = WaveUniforms()
        u.sizePt = SIMD2(Float(sizePt.width), Float(sizePt.height))
        u.scale = Float(scale)
        u.intensity = intensity
        u.reduceMotion = reduceMotion ? 1 : 0
        u.origin = SIMD2(4, 4)   // MagSafe sits on the left side: bottom-left corner of the screen
        return u
    }

    /// `charging`: nil = ask the machine (charger attached and not yet full); true/false forces it (demo).
    func play(style: WaveStyle = .jelly, intensity: Float = 1, durationScale: Double = 1, charging: Bool? = nil) {
        if isPlaying { return }
        let screen = NSScreen.builtIn ?? NSScreen.main ?? NSScreen.screens[0]
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let nominal = reduce ? 1.4 : style.nominalDuration
        var uni = Self.makeUniforms(sizePt: screen.frame.size, scale: screen.backingScaleFactor,
                                    intensity: intensity, reduceMotion: reduce)
        uni.level = Float(PortProbe.batteryLevel())
        let lightUI = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        uni.color3.w = lightUI ? 1 : 0
        uni.color2.w = Self.liquidOpacity
        JellyHUD.light = lightUI
        let r = WaveRenderer(uniforms: uni, style: style, nominal: nominal, duration: nominal * durationScale)
        let level = Double(uni.level)
        let isCharging = charging ?? (PortProbe.externalPowerAttached() && level < 0.995)
        r.startCharging = isCharging
        if charging == nil { r.liveCharging = { PortProbe.externalPowerAttached() && PortProbe.batteryLevel() < 0.995 } }
        if style == .jelly && !reduce { r.fluid = JellyFluid(level: level, charging: isCharging) }
        Log.write("[\(style.title)] showing: battery \(Int((level * 100).rounded()))%, \(isCharging ? "charging (squirt)" : "not charging / full (no squirt)"), \(lightUI ? "light" : "dark") appearance")

        let w = Self.makeWindow(frame: screen.frame)

        let v = MTKView(frame: NSRect(origin: .zero, size: screen.frame.size), device: MetalContext.shared.device)
        v.colorPixelFormat = .bgra8Unorm
        v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        v.framebufferOnly = true
        v.layer?.isOpaque = false
        v.preferredFramesPerSecond = max(60, screen.maximumFramesPerSecond)
        v.delegate = r
        // MTKView's own timer stops while a menu is open (the hover preview runs under an open menu), so frames are
        // driven by a display link in the common run-loop modes instead
        v.isPaused = true
        v.enableSetNeedsDisplay = false
        let container = NSView(frame: v.frame)
        container.wantsLayer = true
        container.layer?.backgroundColor = .clear
        v.autoresizingMask = [.width, .height]
        container.addSubview(v)
        if style.hasHUD && !reduce {
            let hs: CGFloat = 400
            let hc = style == .jelly ? JellyHUD.batteryCenter : CGPoint(x: v.frame.width / 2, y: v.frame.height / 2)
            let hud = ChargeHUDView(frame: NSRect(x: hc.x - hs / 2, y: hc.y - hs / 2, width: hs, height: hs))
            hud.jelly = style == .jelly
            hud.wantsLayer = true
            let c = uni.color
            hud.glow = NSColor(calibratedRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
            container.addSubview(hud)
            r.onHUD = { [weak hud] st in hud?.state = st }
        }
        w.contentView = container

        if !reduce && style.usesSnapshot {
            ScreenSnapshot.capture(screen: screen) { [weak r] tex in r?.snapshot = tex }
        }

        let started = CACurrentMediaTime()
        r.onFinish = { [weak self] in
            guard let self else { return }
            let secs = CACurrentMediaTime() - started
            Log.write(String(format: "[\(style.title)] finished: %d frames in %.2f s (%.0f fps, slowest frame %.1f ms, display %d Hz, screen warp: %@)%@",
                             r.frames, secs, Double(r.frames) / secs, r.worstFrame * 1000, screen.maximumFramesPerSecond,
                             r.snapshot == nil ? "no" : "yes", reduce ? " [reduce motion]" : ""))
            self.stop()
        }
        window = w; view = v; renderer = r
        w.orderFrontRegardless()
        let d = FrameDriver(view: v); d.start(); driver = d
    }

    private static func makeWindow(frame: NSRect) -> OverlayWindow {
        let w = OverlayWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.setFrame(frame, display: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        return w
    }

    /// One of the physics plug-in animations, in a click-through strip along the bottom of the built-in screen.
    /// With Reduce Motion on, the calm battery plays instead.
    func playPhysics(_ style: PhysicsStyle, level forcedLevel: Double? = nil) {
        if isPlaying { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { play(style: .jelly); return }
        let screen = NSScreen.builtIn ?? NSScreen.main ?? NSScreen.screens[0]
        let strip = NSRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: min(640, screen.frame.height))
        let level = forcedLevel ?? PortProbe.batteryLevel()
        let light = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        let sim = CornerPhysics(style: style, width: Float(strip.width), height: Float(strip.height), level: level)
        Log.write("[\(style.title)] showing: battery \(Int((level * 100).rounded()))%, \(sim.summary), \(light ? "light" : "dark") appearance")
        let w = Self.makeWindow(frame: strip)
        let v = PhysicsView(frame: NSRect(origin: .zero, size: strip.size), sim: sim, light: light)
        let started = CACurrentMediaTime()
        v.onFinish = { [weak self, weak v] in
            guard let self, let v else { return }
            let secs = CACurrentMediaTime() - started
            Log.write(String(format: "[\(style.title)] finished: %d frames in %.2f s (%.0f fps, slowest frame %.1f ms, display %d Hz)",
                             v.frames, secs, Double(v.frames) / secs, v.worstFrame * 1000, screen.maximumFramesPerSecond))
            self.stop()
        }
        w.contentView = v
        window = w; physicsView = v
        w.orderFrontRegardless()
        v.start()
    }

    func stop() {
        driver?.stop(); driver = nil
        physicsView?.halt(); physicsView = nil
        view?.isPaused = true
        view?.delegate = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil; view = nil; renderer = nil
    }
}

/// Renders frames offscreen over a background image (also used as the "snapshot") and writes PNGs.
enum FrameDump {
    static func run(dir: URL, background: String?, times: [Float], style: WaveStyle, charging: Bool = true, level: Double? = nil, light: Bool = false, scale: Int = 1, crop: CGRect? = nil, widthPt: Int = 1710, heightPt: Int = 1112) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ctx = MetalContext.shared
        let W = widthPt * scale, H = heightPt * scale        // pixels
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false)
        td.usage = [.renderTarget]; td.storageMode = .shared
        let tex = ctx.device.makeTexture(descriptor: td)!
        let snap = background.flatMap { ScreenSnapshot.loadTexture(path: $0) }

        // background pixels at W×H (RGBA)
        var bg = [UInt8](repeating: 30, count: W * H * 4)
        if let path = background, let img = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let cs = CGColorSpaceCreateDeviceRGB()
            bg.withUnsafeMutableBytes { buf in
                let c = CGContext(data: buf.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
            }
        }
        var sheet: [CGImage] = []
        var seqIndex = 0
        var u = OverlayController.makeUniforms(sizePt: CGSize(width: widthPt, height: heightPt), scale: CGFloat(scale), intensity: 1, reduceMotion: false)
        u.hasCapture = snap == nil ? 0 : 1
        u.level = Float(level ?? PortProbe.batteryLevel())
        u.color3.w = light ? 1 : 0
        u.color2.w = OverlayController.liquidOpacity
        JellyHUD.light = light
        u.hud.x = style.particleMode
        let fluid = style == .jelly ? JellyFluid(level: Double(u.level), charging: charging) : nil
        for t in times {
            u.time = t
            var st = style.hudState(Double(t), level: Double(u.level), charging: charging)
            st.charging = charging
            if style.hasHUD { u.hud.y = Float(st.scale); u.hud.z = Float(st.alpha); u.hud.w = Float(st.fill) }
            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = tex
            rpd.colorAttachments[0].loadAction = .clear
            rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            rpd.colorAttachments[0].storeAction = .store
            let cb = ctx.queue.makeCommandBuffer()!
            if let fluid { fluid.advance(to: Double(t)); fluid.encode(cb) }
            let enc = cb.makeRenderCommandEncoder(descriptor: rpd)!
            ctx.encode(enc, fragment: style.fragmentName, uniforms: &u, snapshot: fluid?.texture ?? snap, particles: style.particleCount)
            enc.endEncoding(); cb.commit(); cb.waitUntilCompleted()
            var px = [UInt8](repeating: 0, count: W * H * 4)
            tex.getBytes(&px, bytesPerRow: W * 4, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
            var out = [UInt8](repeating: 255, count: W * H * 4)
            for i in stride(from: 0, to: W * H * 4, by: 4) {
                let a = Float(px[i + 3]) / 255
                for (o, s) in [(0, 2), (1, 1), (2, 0)] {
                    let v = Float(px[i + s]) + Float(bg[i + o]) * (1 - a)
                    out[i + o] = UInt8(min(255, v))
                }
            }
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: W * 4, bitsPerPixel: 32)!
            _ = out.withUnsafeBufferPointer { memcpy(rep.bitmapData!, $0.baseAddress!, W * H * 4) }
            rep.size = NSSize(width: widthPt, height: heightPt)      // draw the HUD in points
            if style.hasHUD, let g = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g
                if style == .jelly { JellyHUD.draw(center: JellyHUD.batteryCenter, state: st) } else {
                ChargeHUD.draw(center: CGPoint(x: widthPt / 2, y: heightPt / 2), state: st,
                              glow: NSColor(calibratedRed: CGFloat(u.color.x), green: CGFloat(u.color.y), blue: CGFloat(u.color.z), alpha: 1)) }
                NSGraphicsContext.restoreGraphicsState()
            }
            if times.count > 20 {                       // a sequence: stream PNGs, keep nothing in memory
                let url = dir.appendingPathComponent(String(format: "seq_%04d.png", seqIndex)); seqIndex += 1
                // optional crop, given in points from the top-left corner
                if let crop, let full = rep.cgImage,
                   let sub = full.cropping(to: CGRect(x: crop.minX * CGFloat(scale), y: crop.minY * CGFloat(scale),
                                                      width: crop.width * CGFloat(scale), height: crop.height * CGFloat(scale))) {
                    try? NSBitmapImageRep(cgImage: sub).representation(using: .png, properties: [:])?.write(to: url)
                } else {
                    try? rep.representation(using: .png, properties: [:])?.write(to: url)
                }
                continue
            }
            let url = dir.appendingPathComponent(String(format: "f_%.2f.jpg", t))
            try? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])?.write(to: url)
            if let cg = rep.cgImage { sheet.append(cg) }
        }
        if times.count > 20 { return }
        // contact sheet: 4 columns, quarter size, time label in the corner
        let cols = 4, tw = W / 3, th = H / 3, rows = (sheet.count + cols - 1) / cols
        let cs = CGColorSpaceCreateDeviceRGB()
        let c = CGContext(data: nil, width: cols * tw, height: rows * th, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(.black); c.fill(CGRect(x: 0, y: 0, width: cols * tw, height: rows * th))
        for (i, img) in sheet.enumerated() {
            let x = (i % cols) * tw, y = (rows - 1 - i / cols) * th
            c.draw(img, in: CGRect(x: x + 1, y: y + 1, width: tw - 2, height: th - 2))
            let ns = NSGraphicsContext(cgContext: c, flipped: false)
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
            (String(format: "%.2f", times[i]) as NSString).draw(at: NSPoint(x: x + 6, y: y + th - 22),
                withAttributes: [.font: NSFont.boldSystemFont(ofSize: 15), .foregroundColor: NSColor.systemRed])
            NSGraphicsContext.restoreGraphicsState()
        }
        if let img = c.makeImage() {
            let r = NSBitmapImageRep(cgImage: img)
            try? r.representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.write(to: dir.appendingPathComponent("sheet.jpg"))
        }
        print("frames: \(dir.path)")
    }
}

/// Draws an MTKView on every display refresh, menus open or not.
final class FrameDriver: NSObject {
    private weak var view: MTKView?
    private var link: CADisplayLink?
    init(view: MTKView) { self.view = view }
    func start() {
        guard let view else { return }
        let l = view.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }
    func stop() { link?.invalidate(); link = nil }
    @objc private func tick(_ l: CADisplayLink) { view?.draw() }
}
