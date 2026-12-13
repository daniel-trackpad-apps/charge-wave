import Foundation
import IOKit
import IOKit.ps
import AppKit

/// Reads the state of the physical ports straight from the IORegistry.
enum PortProbe {
    struct PortInfo { let name: String; let type: String; let connected: Bool }

    /// All physical ports (class IOPort: USB-C, MagSafe 3 …) with their connection state.
    static func ports() -> [PortInfo] {
        var result: [PortInfo] = []
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPort"), &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }
        var svc = IOIteratorNext(iter)
        while svc != 0 {
            let type = (IORegistryEntryCreateCFProperty(svc, "PortTypeDescription" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String) ?? "?"
            let desc = (IORegistryEntryCreateCFProperty(svc, "PortDescription" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String) ?? "?"
            let active = (IORegistryEntryCreateCFProperty(svc, "ConnectionActive" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool) ?? false
            result.append(PortInfo(name: desc, type: type, connected: active))
            IOObjectRelease(svc)
            svc = IOIteratorNext(iter)
        }
        return result
    }

    /// nil = this Mac has no MagSafe port.
    static func magSafeConnected() -> Bool? {
        let ms = ports().filter { $0.type.localizedCaseInsensitiveContains("MagSafe") }
        if ms.isEmpty { return nil }
        return ms.contains { $0.connected }
    }

    static func externalPowerAttached() -> Bool {
        if IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() != nil { return true }
        let snap = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let type = IOPSGetProvidingPowerSourceType(snap).takeUnretainedValue() as String
        return type == kIOPSACPowerValue
    }

    static func adapterSummary() -> String {
        guard let d = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] else { return "no adapter" }
        let w = d[kIOPSPowerAdapterWattsKey] as? Int
        let keys = ["Name", "Manufacturer", "Model", "Description", "FamilyCode", "Source"]
        let extra = keys.compactMap { k in d[k].map { "\(k)=\($0)" } }.joined(separator: " ")
        return "\(w.map { "\($0)W" } ?? "?W") \(extra)"
    }

    static func describe() -> String {
        let p = ports().map { "\($0.name)[\($0.connected ? "connected" : "-")]" }.joined(separator: ", ")
        return "AC=\(externalPowerAttached() ? "yes" : "no") | \(p) | \(adapterSummary())"
    }
}

/// Fires `onMagSafeConnected` only on a real transition: no MagSafe power → MagSafe power.
/// Ignores the state restored right after waking from sleep.
final class PowerMonitor {
    var onMagSafeConnected: (() -> Void)?
    var onUSBCConnected: (() -> Void)?

    private var lastMagSafePowered = false
    private var lastAC = false
    private var suppressUntil = Date.distantPast
    private var asleep = false
    private var pending: DispatchWorkItem?
    private var source: CFRunLoopSource?

    func start() {
        lastAC = PortProbe.externalPowerAttached()
        lastMagSafePowered = lastAC && (PortProbe.magSafeConnected() ?? false)
        Log.write("Start: \(PortProbe.describe())")

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<PowerMonitor>.fromOpaque(ctx).takeUnretainedValue().powerChanged()
        }, ctx)?.takeRetainedValue() {
            source = src
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }

        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.asleep = true
            Log.write("Sleep")
        }
        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.asleep = false
            self.suppressUntil = Date().addingTimeInterval(4)
            self.rebaseline()
            Log.write("Wake: \(PortProbe.describe()) — ignoring changes for 4 s")
        }
    }

    private func rebaseline() {
        lastAC = PortProbe.externalPowerAttached()
        lastMagSafePowered = lastAC && (PortProbe.magSafeConnected() ?? false)
    }

    /// whether external power was already there when this burst of changes began (to tell USB-C apart)
    private var acAtStart = false
    private var usbcReported = false
    private var lastFired = Date.distantPast

    private func powerChanged() {
        // Port negotiation, the MagSafe port's state and the power-source update don't arrive together, and a quick
        // unplug + replug can come as a single notification. So after every change, keep looking for 3 s.
        if pending == nil { acAtStart = lastAC; usbcReported = false }
        pending?.cancel()
        evaluate(attempt: 0)
    }

    private func evaluate(attempt: Int) {
        let ac = PortProbe.externalPowerAttached()
        let ms = PortProbe.magSafeConnected() ?? false
        let magSafePowered = ac && ms
        let suppressed = asleep || Date() < suppressUntil

        if ac != lastAC || magSafePowered != lastMagSafePowered {
            Log.write("Power change (attempt \(attempt)): \(PortProbe.describe())\(suppressed ? " [suppressed: sleep/wake]" : "")")
        }

        if magSafePowered && !lastMagSafePowered {
            // a flicker while the port negotiates isn't a new connection: a real unplug + replug takes longer than 1.2 s
            if !suppressed && Date().timeIntervalSince(lastFired) > 1.2 {
                lastFired = Date()
                Log.write("⚡️ MagSafe connected — playing animation")
                onMagSafeConnected?()
            }
        } else if !magSafePowered && lastMagSafePowered {
            Log.write("MagSafe disconnected")
        }
        lastAC = ac
        lastMagSafePowered = magSafePowered

        let last = 20                                   // 20 × 0.15 s = 3 s
        if attempt < last {
            let item = DispatchWorkItem { [weak self] in self?.evaluate(attempt: attempt + 1) }
            pending = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
            return
        }
        pending = nil
        if ac && !ms && !acAtStart && !usbcReported {   // power came in, but never through MagSafe
            usbcReported = true
            Log.write("🔌 Power via USB-C — not playing")
            if !suppressed { onUSBCConnected?() }
        }
    }
}

import os

/// Writes to the unified system log (read with: log show --predicate 'subsystem == "io.github.chargewave"').
/// Nothing is written to disk by the app itself, so no folder-access prompts.
enum Log {
    private static let logger = Logger(subsystem: "io.github.chargewave", category: "app")
    static func write(_ s: String) {
        logger.notice("\(s, privacy: .public)")
        FileHandle.standardError.write("\(s)\n".data(using: .utf8)!)
    }
}
