// Created by Semih Silistre / https://ssilistre.dev
// Pencere tutma/taşıma/kapatma (Accessibility). Karar vermez; çekirdeğin Action'larını uygular.
import ApplicationServices
import AppKit
import HavadaCore

final class WindowController {
    private let writeQueue = DispatchQueue(label: "havada.window-write", qos: .userInteractive)
    private let lock = NSLock()
    // lock altında: grab/move (çağıran kuyruk) ile writeQueue arasında paylaşılır.
    private var window: AXUIElement?
    private var target = CGPoint.zero
    private var writePending = false

    private static let timeout: Float = 0.05

    var isGrabbed: Bool { lock.lock(); defer { lock.unlock() }; return window != nil }

    /// Noktanın altındaki en öndeki normal pencereyi tutar ve öne alır.
    func grab(at p: Point) -> Bool {
        release(nil)
        let point = CGPoint(x: p.x, y: p.y)
        let me = getpid()
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let b = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: b), bounds.contains(point)
            else { continue }
            // İlk isabet en öndeki pencere; AX karşılığı yoksa (ör. izin yok) arkadakine geçmeyiz.
            guard let ax = Self.axWindow(pid: pid, frame: bounds) else { return false }
            AXUIElementSetMessagingTimeout(ax, Self.timeout)
            AXUIElementPerformAction(ax, kAXRaiseAction as CFString)
            DispatchQueue.main.async { NSRunningApplication(processIdentifier: pid)?.activate() }
            let origin = Self.position(of: ax) ?? bounds.origin
            lock.lock(); window = ax; target = origin; writePending = false; lock.unlock()
            return true
        }
        return false
    }

    /// Hedef konuma `dx/dy` eklenir; yazım "en son kazanır": yavaş uygulama kuyruk biriktirmez.
    func move(dx: Double, dy: Double) {
        lock.lock()
        guard window != nil else { lock.unlock(); return }
        target.x += dx; target.y += dy
        let start = !writePending
        writePending = true
        lock.unlock()
        if start { writeQueue.async { [self] in drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let w = window else { writePending = false; lock.unlock(); return }
            var t = target
            lock.unlock()
            guard let v = AXValueCreate(.cgPoint, &t) else { return }
            AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, v)
            lock.lock()
            if target == t || window == nil { writePending = false; lock.unlock(); return }
            lock.unlock() // yazarken hedef değişti: yalnız en sonuncuyu yaz
        }
    }

    func release(_ command: WindowCommand?) {
        lock.lock()
        let w = window
        window = nil; writePending = false
        lock.unlock()
        guard let w else { return }
        // Süren yazım bitsin (writeQueue seri); sonra komut ve zaman aşımı sıfırlama aynı kuyrukta.
        writeQueue.async {
            switch command {
            case .minimize?: AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            case .close?: Self.press(w, button: kAXCloseButtonAttribute)
            case .maximize?: Self.press(w, button: kAXZoomButtonAttribute)
            case nil: break
            }
            AXUIElementSetMessagingTimeout(w, 0) // varsayılan
        }
    }

    // MARK: AX yardımcıları

    private static func press(_ w: AXUIElement, button: String) {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, button as CFString, &ref) == .success, let b = ref else { return }
        AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString)
    }

    private static func axWindow(pid: pid_t, frame: CGRect) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref) == .success,
              let windows = ref as? [AXUIElement] else { return nil }
        return windows.first { w in
            guard let o = position(of: w), let s = size(of: w) else { return false }
            return abs(o.x - frame.minX) < 2 && abs(o.y - frame.minY) < 2
                && abs(s.width - frame.width) < 2 && abs(s.height - frame.height) < 2
        }
    }

    private static func position(of w: AXUIElement) -> CGPoint? {
        var ref: CFTypeRef?; var p = CGPoint.zero
        guard AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &ref) == .success,
              let v = ref, AXValueGetValue(v as! AXValue, .cgPoint, &p) else { return nil }
        return p
    }

    private static func size(of w: AXUIElement) -> CGSize? {
        var ref: CFTypeRef?; var s = CGSize.zero
        guard AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &ref) == .success,
              let v = ref, AXValueGetValue(v as! AXValue, .cgSize, &s) else { return nil }
        return s
    }
}
