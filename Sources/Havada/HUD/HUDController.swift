// Created by Semih Silistre / https://ssilistre.dev
// Her ekranda tıklamaları geçiren, şeffaf, odak çalmayan HUD paneli.
import AppKit
import HavadaCore

@MainActor final class HUDController {
    var ghostStyle: GhostStyle = .fullscreen {
        didSet { views.forEach { $0.ghostStyle = ghostStyle } }
    }

    /// Kamera en-boy oranı; değişince tüm görünümlere gider, paneller yeniden kurulunca korunur.
    var cameraAspect: CGFloat = 16.0 / 9.0 {
        didSet { views.forEach { $0.cameraAspect = cameraAspect } }
    }

    private var panels: [NSPanel] = []
    private var observer: NSObjectProtocol?
    private var hud = HUDState()
    private var status: String?

    private var views: [HUDView] { panels.compactMap { $0.contentView as? HUDView } }

    init() {}

    func show() {
        rebuild()
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
    }

    func hide() {
        if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
        panels.forEach { $0.close() }
        panels = []
    }

    func update(hud: HUDState, status: String?) {
        self.hud = hud; self.status = status
        views.forEach { $0.update(hud: hud, status: status) }
    }

    private func rebuild() {
        panels.forEach { $0.close() }
        panels = NSScreen.screens.map { screen in
            let p = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.animationBehavior = .none
            let v = HUDView(frame: CGRect(origin: .zero, size: screen.frame.size))
            v.ghostStyle = ghostStyle
            v.cameraAspect = cameraAspect
            v.update(hud: hud, status: status)
            p.contentView = v
            p.setFrame(screen.frame, display: false)
            p.orderFrontRegardless()
            return p
        }
    }
}
