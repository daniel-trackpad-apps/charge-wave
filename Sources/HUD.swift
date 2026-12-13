import AppKit
import IOKit.ps

/// Lightning bolt + battery percentage in the middle of the ring (crisp system glyphs).
enum ChargeHUD {
    static let ringRadius: CGFloat = 150     // keep in sync with kRingR in the shader

    private static let bolt: NSImage? = {
        let cfg = NSImage.SymbolConfiguration(pointSize: 62, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        return NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
    }()
    private static let font: NSFont = {
        let base = NSFont.systemFont(ofSize: 36, weight: .semibold)
        return NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: 36) ?? base
    }()

    /// Draws into the current graphics context; `center` in that context's (y-up) coordinates.
    static func draw(center: CGPoint, state: ChargeTimeline.State, glow: NSColor) {
        guard state.alpha > 0.002, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: state.scale, y: state.scale)
        ctx.setAlpha(state.alpha)
        let sh = NSShadow(); sh.shadowColor = glow.withAlphaComponent(0.9); sh.shadowBlurRadius = 14; sh.shadowOffset = .zero
        sh.set()
        if let bolt {
            let s = bolt.size
            bolt.draw(in: NSRect(x: -s.width / 2, y: 24 - s.height / 2, width: s.width, height: s.height),
                      from: .zero, operation: .sourceOver, fraction: state.alpha)
        }
        let text = "\(Int((state.fill * 100).rounded()))%" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let ts = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: -ts.width / 2, y: -50 - ts.height / 2), withAttributes: attrs)
        ctx.restoreGState()
    }
}

/// A small dark pill with "⚡ NN%" beside the battery, riding at the jelly's level.
enum JellyHUD {
    static let batteryCenter = CGPoint(x: 112, y: 58 + 128)   // kBX, kBBottom + kBHalf.y
    static let liquidHalfH: CGFloat = 128 - 5                    // kBHalf.y - kInset
    static let batteryHalfW: CGFloat = 50
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
    /// light appearance: a frosted white pill with dark text; dark appearance: a dark pill with white text
    static var light = false
    private static func boltImage(_ color: NSColor) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
    }
    private static let boltWhite = boltImage(.white), boltDark = boltImage(NSColor.black.withAlphaComponent(0.85))
    static func draw(center: CGPoint, state: ChargeTimeline.State) {
        guard state.alpha > 0.002, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        let y = center.y + state.scale - liquidHalfH + CGFloat(state.fill) * 2 * liquidHalfH
        ctx.translateBy(x: center.x + batteryHalfW + 12, y: y)
        ctx.setAlpha(state.alpha)
        let text = "\(Int((state.fill * 100).rounded()))%" as NSString
        let fg = light ? NSColor.black.withAlphaComponent(0.85) : NSColor.white
        let bolt = light ? boltDark : boltWhite
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fg]
        let ts = text.size(withAttributes: attrs)
        let showBolt = state.charging
        let bw = showBolt ? (bolt?.size.width ?? 0) : 0
        let h: CGFloat = 28, padX: CGFloat = 11, gap: CGFloat = showBolt ? 4 : 0
        let w = padX * 2 + bw + gap + ts.width
        let pill = NSBezierPath(roundedRect: NSRect(x: 0, y: -h / 2, width: w, height: h), xRadius: h / 2, yRadius: h / 2)
        (light ? NSColor.white.withAlphaComponent(0.82) : NSColor.black.withAlphaComponent(0.62)).setFill()
        pill.fill()
        if light { NSColor.black.withAlphaComponent(0.12).setStroke(); pill.lineWidth = 1; pill.stroke() }
        if showBolt, let bolt {
            let bs = bolt.size
            bolt.draw(in: NSRect(x: padX, y: -bs.height / 2, width: bs.width, height: bs.height), from: .zero, operation: .sourceOver, fraction: state.alpha)   // NSImage ignores the context alpha
        }
        text.draw(at: NSPoint(x: padX + bw + gap, y: -ts.height / 2 + 0.5), withAttributes: attrs)
        ctx.restoreGState()
    }
}

final class ChargeHUDView: NSView {
    var jelly = false
    var state = ChargeTimeline.State(scale: 1, alpha: 0, fill: 0) { didSet { needsDisplay = true } }
    var glow: NSColor = .cyan
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        if jelly { JellyHUD.draw(center: CGPoint(x: bounds.midX, y: bounds.midY), state: state) }
        else { ChargeHUD.draw(center: CGPoint(x: bounds.midX, y: bounds.midY), state: state, glow: glow) }
    }
}

extension PortProbe {
    static func batteryLevel() -> Double {
        let snap = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let list = IOPSCopyPowerSourcesList(snap).takeRetainedValue() as Array
        for ps in list {
            if let d = IOPSGetPowerSourceDescription(snap, ps)?.takeUnretainedValue() as? [String: Any],
               let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 {
                return Double(cur) / Double(max)
            }
        }
        return 0.8
    }
}
