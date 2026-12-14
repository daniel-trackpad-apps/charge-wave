import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let overlay = OverlayController()
    let monitor = PowerMonitor()
    var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ n: Notification) {
        for st in WaveStyle.allCases { _ = MetalContext.shared.pipeline(st.fragmentName) }   // warm up every style
        monitor.onMagSafeConnected = { [weak self] in self?.playOnConnect() }
        monitor.start()
        setupStatusItem()
        if CommandLine.arguments.contains("--demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.playOnConnect() }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--physics"), i + 1 < CommandLine.arguments.count,
           let st = PhysicsStyle(rawValue: CommandLine.arguments[i + 1]) {
            let lv = CommandLine.arguments.firstIndex(of: "--level").flatMap { $0 + 1 < CommandLine.arguments.count ? Double(CommandLine.arguments[$0 + 1]) : nil }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.overlay.playPhysics(st, level: lv) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--menu-test"), i + 1 < CommandLine.arguments.count {
            let id = CommandLine.arguments[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.runMenuTest(id) }
        }
        if CommandLine.arguments.contains("--demo-charging") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.overlay.play(style: .jelly, charging: true) }
        }
    }

    private let menu = NSMenu()

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "bolt.circle", accessibilityDescription: "Charge Wave")
        item.button?.toolTip = "Click: show battery · Right-click: menu"
        item.button?.target = self
        item.button?.action = #selector(statusClicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        menu.addItem(withTitle: "Show Battery", action: #selector(showBattery), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let anim = menu.addItem(withTitle: "Animation on Connect", action: nil, keyEquivalent: "")
        anim.submenu = animationMenu
        for (id, title) in ConnectAnimation.choices {
            if id == ConnectAnimation.random { animationMenu.addItem(.separator()) }
            let it = animationMenu.addItem(withTitle: title, action: #selector(chooseAnimation(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = id
        }
        animationMenu.delegate = self
        refreshAnimationMenu()
        menu.addItem(.separator())
        let login = menu.addItem(withTitle: "Open at Login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "Quit Charge Wave", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem = item
    }

    private let animationMenu = NSMenu()

    private func refreshAnimationMenu() {
        for it in animationMenu.items { it.state = (it.representedObject as? String) == ConnectAnimation.current ? .on : .off }
    }

    /// Picks what plays when MagSafe connects. If its hover preview is already on screen it carries on; otherwise it plays now.
    @objc func chooseAnimation(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        ConnectAnimation.current = id
        refreshAnimationMenu()
        Log.write("Animation on connect: \(id)")
        if overlay.isPlaying && previewing == id { return }
        overlay.stop()
        play(ConnectAnimation.resolve(id))
    }

    // MARK: hover preview: resting on a name in "Animation on Connect" plays it in the corner while the menu stays open

    private var hoverTimer: Timer?
    private var previewing: String?

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        hoverTimer?.invalidate(); hoverTimer = nil
        guard let id = item?.representedObject as? String else { return }
        // a short rest, so names the pointer only passes over on its way down do not start
        let t = Timer(timeInterval: 0.22, repeats: false) { [weak self] _ in self?.preview(id) }
        RunLoop.main.add(t, forMode: .common)       // .common: timers in the default mode wait while a menu is open
        hoverTimer = t
    }

    func menuDidClose(_ menu: NSMenu) { hoverTimer?.invalidate(); hoverTimer = nil }

    /// `--menu-test ID`: opens "Animation on Connect", rests on ID the way the pointer would, and logs how many frames the
    /// preview draws while the menu is still open (a menu runs the run loop in its own mode, which can freeze animations)
    private func runMenuTest(_ id: String) {
        guard let item = animationMenu.items.first(where: { ($0.representedObject as? String) == id }) else { Log.write("menu-test: no item \(id)"); exit(2) }
        let hover = Timer(timeInterval: 0.3, repeats: false) { [unowned self] _ in self.menu(self.animationMenu, willHighlight: item) }
        let check = Timer(timeInterval: 2.0, repeats: false) { [unowned self] _ in
            Log.write("menu-test \(id): playing=\(self.overlay.isPlaying) frames=\(self.overlay.framesDrawn) in mode \(RunLoop.current.currentMode?.rawValue ?? "?")")
            self.animationMenu.cancelTracking()
        }
        RunLoop.main.add(hover, forMode: .common); RunLoop.main.add(check, forMode: .common)
        // away from the pointer, so only the simulated rest counts and not whatever the real pointer sits on
        let scr = NSScreen.main?.visibleFrame ?? .zero
        let spot = NSEvent.mouseLocation.x > scr.midX ? NSPoint(x: scr.minX + 20, y: scr.maxY - 20) : NSPoint(x: scr.maxX - 260, y: scr.maxY - 20)
        animationMenu.popUp(positioning: nil, at: spot, in: nil)
        Log.write("menu-test: menu closed, chosen animation still \(ConnectAnimation.current)")
        exit(0)
    }

    /// plays an animation without choosing it; a different one already on screen is replaced at once
    private func preview(_ id: String) {
        if overlay.isPlaying && previewing == id { return }
        overlay.stop()
        previewing = id
        Log.write("Preview: \(id)")
        play(ConnectAnimation.resolve(id))
    }

    /// MagSafe clicked in: if an animation is still on screen (unplugged and plugged in again), start over right away
    func playOnConnect() {
        previewing = nil
        overlay.stop()
        play(ConnectAnimation.resolve(ConnectAnimation.current))
    }

    private func play(_ id: String) {
        if overlay.isPlaying { return }
        ConnectAnimation.lastPlayed = id
        if let st = PhysicsStyle(rawValue: id) { overlay.playPhysics(st) } else { overlay.play() }
    }

    @objc func statusClicked(_ sender: NSStatusBarButton) {
        let ev = NSApp.currentEvent
        if ev?.type == .rightMouseUp || ev?.modifierFlags.contains(.control) == true {
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else {
            showBattery()
        }
    }

    /// Charge Wave has to be running to notice MagSafe, so offer to start it with the Mac.
    @objc func toggleLogin(_ item: NSMenuItem) {
        LoginItem.set(!LoginItem.isOn)
        item.state = LoginItem.isOn ? .on : .off
    }
    @objc func showBattery() { previewing = nil; overlay.play(style: .jelly) }
}

/// What plays when MagSafe connects: the battery, one of the physics animations, or a random one each time.
enum ConnectAnimation {
    static let battery = "battery", random = "random"
    private static let key = "connectAnimation"
    static let choices: [(String, String)] = [(battery, "Battery")] + PhysicsStyle.allCases.map { ($0.rawValue, $0.title) }
        + [(random, "Random Each Time")]
    static var current: String {
        get {
            let v = UserDefaults.standard.string(forKey: key) ?? battery
            return choices.contains { $0.0 == v } ? v : battery
        }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    /// the animation that played last, so "Random Each Time" never shows the same one twice in a row
    static var lastPlayed: String? {
        get { UserDefaults.standard.string(forKey: "lastAnimation") }
        set { UserDefaults.standard.set(newValue, forKey: "lastAnimation") }
    }
    /// "random" → one of the real choices, never the one that played last
    static func resolve(_ id: String) -> String {
        guard id == random else { return id }
        let pool = choices.map(\.0).filter { $0 != random && $0 != lastPlayed }
        return pool.randomElement() ?? battery
    }
}

let args = CommandLine.arguments

if let i = args.firstIndex(of: "--login-item") {          // --login-item on|off|status (same code as the menu item)
    if i + 1 < args.count, args[i + 1] != "status" { LoginItem.set(args[i + 1] == "on") }
    print("Open at Login: \(LoginItem.isOn ? "on" : "off") (\(SMAppService.mainApp.status.rawValue))")
    exit(0)
}
if args.contains("--probe") {
    print(PortProbe.describe())
    exit(0)
}
if args.contains("--fluid-test") {
    // calibration: how high does the settled jelly stand for a given level?
    for lv in [0.2, 0.39, 0.7, 1.0] {
        let t0 = CACurrentMediaTime()
        let f = JellyFluid(level: lv)
        let t1 = CACurrentMediaTime()
        var worst = 0.0
        var t = 0.0
        var at15 = 0
        while t < 3.4 {
            let a = CACurrentMediaTime(); t += 1.0 / 60; f.advance(to: t); worst = max(worst, CACurrentMediaTime() - a)
            if at15 == 0 && t >= 1.5 { at15 = f.count }
        }
        print("  emitted by 1.5s: \(at15)/\(f.target)")
        let expect = -123 + Float(lv) * 246
        print(String(format: "level %.2f: n=%d surface=%.1f expected=%.1f  init %.1f ms, worst sim frame %.2f ms",
                     lv, f.count, f.surfaceY(), expect, (t1 - t0) * 1000, worst * 1000))
    }
    exit(0)
}

if let i = args.firstIndex(of: "--demo-reel"), i + 1 < args.count {
    // --demo-reel DIR --jelly-frames JDIR --bg wall.png [--fps 15]: frames of the README GIF (see tools/make-demo.sh)
    let jd = args.firstIndex(of: "--jelly-frames").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "build/demo/jelly"
    let bg = args.firstIndex(of: "--bg").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "build/demo/wall.png"
    let fps = args.firstIndex(of: "--fps").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 15
    DemoReel.run(dir: URL(fileURLWithPath: args[i + 1]), jellyDir: URL(fileURLWithPath: jd), background: bg, fps: fps)
    exit(0)
}

if let i = args.firstIndex(of: "--physics-frames"), i + 1 < args.count {
    // --physics-frames DIR --physics NAME [--level 0.62] [--bg wallpaper.png] [--light] [--times 0.5,1,2]: PNGs of the bottom-left corner
    let st = args.firstIndex(of: "--physics").flatMap { $0 + 1 < args.count ? PhysicsStyle(rawValue: args[$0 + 1]) : nil } ?? .pour
    let lv = args.firstIndex(of: "--level").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 0.62
    let bg = args.firstIndex(of: "--bg").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    PhysicsDump.run(dir: URL(fileURLWithPath: args[i + 1]), style: st, level: lv, background: bg, light: args.contains("--light"),
                    times: args.firstIndex(of: "--times").flatMap { $0 + 1 < args.count ? args[$0 + 1].split(separator: ",").compactMap { Double($0) } : nil }
                        ?? [0.1, 0.3, 0.6, 1.0, 1.6, 2.4, 3.5, 5.0])
    exit(0)
}

if let i = args.firstIndex(of: "--render-frames"), i + 1 < args.count {
    // default: a 15-frame contact sheet; --fps N renders a smooth sequence (used for the README demo)
    let fps = args.firstIndex(of: "--fps").flatMap { $0 + 1 < args.count ? Float(args[$0 + 1]) : nil }
    let times: [Float] = fps.map { f in (0..<Int(4.0 * f)).map { Float($0) / f } }
        ?? stride(from: Float(0.05), through: 3.95, by: 0.26).map { $0 }
    let bgPath = args.firstIndex(of: "--bg").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    let style = args.firstIndex(of: "--style").flatMap { $0 + 1 < args.count ? WaveStyle(rawValue: args[$0 + 1]) : nil } ?? .jelly
    FrameDump.run(dir: URL(fileURLWithPath: args[i + 1]), background: bgPath, times: times, style: style,
                  charging: !args.contains("--idle"),
                  level: args.firstIndex(of: "--level").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil },
                  light: args.contains("--light"),
                  scale: args.firstIndex(of: "--scale").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 1,
                  crop: args.firstIndex(of: "--crop").flatMap { i -> CGRect? in
                      guard i + 1 < args.count else { return nil }
                      let v = args[i + 1].split(separator: ",").compactMap { Double($0) }
                      return v.count == 4 ? CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) : nil
                  })
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

/// Charge Wave has to be running to notice MagSafe; this starts it with the Mac.
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Log.write("Open at Login failed: \(error.localizedDescription)")
        }
    }
}
