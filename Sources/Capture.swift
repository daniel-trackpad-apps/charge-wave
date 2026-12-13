import AppKit
import ScreenCaptureKit
import MetalKit

/// Takes one still of the built-in display (without our own windows) so the wave can refract it.
enum ScreenSnapshot {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    static func capture(screen: NSScreen, completion: @escaping (MTLTexture?) -> Void) {
        guard hasPermission else { completion(nil); return }
        let t0 = CACurrentMediaTime()
        let pxW = Int(screen.frame.width * screen.backingScaleFactor)
        let pxH = Int(screen.frame.height * screen.backingScaleFactor)
        let id = screen.displayID
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else {
                    await MainActor.run { completion(nil) }; return
                }
                let mine = content.applications.filter { $0.processID == getpid() }
                let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
                let cfg = SCStreamConfiguration()
                cfg.width = pxW
                cfg.height = pxH
                cfg.showsCursor = false
                cfg.captureResolution = .best
                let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
                let tex = try await MTKTextureLoader(device: MetalContext.shared.device)
                    .newTexture(cgImage: img, options: [.SRGB: false, .textureStorageMode: MTLStorageMode.private.rawValue])
                let ms = (CACurrentMediaTime() - t0) * 1000
                await MainActor.run {
                    Log.write(String(format: "Screen snapshot for warping: %.0f ms", ms))
                    completion(tex)
                }
            } catch {
                await MainActor.run { Log.write("Screen snapshot failed: \(error.localizedDescription)"); completion(nil) }
            }
        }
    }

    static func loadTexture(path: String) -> MTLTexture? {
        guard let img = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return try? MTKTextureLoader(device: MetalContext.shared.device).newTexture(cgImage: img, options: [.SRGB: false])
    }
}
