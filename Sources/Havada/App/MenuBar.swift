// Created by Semih Silistre / https://ssilistre.dev
// Menü çubuğu simgesi ve Türkçe menü. Menü her açılışta güncel durumla yeniden kurulur.
import AppKit
import AVFoundation
import HavadaCore

private final class ActionItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, key: String = "", checked: Bool = false, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        state = checked ? .on : .off
        isEnabled = enabled
    }
    required init(coder: NSCoder) { fatalError() }
    @objc func fire() { handler() }
}

@MainActor final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private unowned let app: AppDelegate
    private var guideWindow: NSWindow?

    init(app: AppDelegate) {
        self.app = app
        super.init()
        menu.delegate = self
        item.menu = menu
        setPaused(false)
    }

    func setPaused(_ paused: Bool) {
        item.button?.image = NSImage(systemSymbolName: paused ? "hand.raised.slash" : "hand.raised",
                                     accessibilityDescription: "Havada")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let n = app.notice {
            let w = NSMenuItem(title: "⚠︎ \(n)", action: nil, keyEquivalent: "")
            w.isEnabled = false
            menu.addItem(w)
            menu.addItem(.separator())
        }
        let toggle = ActionItem("Havada etkin", key: "h", checked: !app.paused) { [app] in app.togglePause() }
        toggle.keyEquivalentModifierMask = [.control, .option, .command]
        menu.addItem(toggle)
        menu.addItem(.separator())

        menu.addItem(submenu("Kamera", cameraItems()))
        menu.addItem(submenu("İmleç kipi", [
            ActionItem("Göreli (havada trackpad)", checked: Settings.pointerMode == .relative) { [app] in app.setPointerMode(.relative) },
            ActionItem("Mutlak (el konumu = ekran konumu)", checked: Settings.pointerMode == .absolute) { [app] in app.setPointerMode(.absolute) },
        ]))
        menu.addItem(submenu("İmleç hızı", Settings.pointerSpeedChoices.map { c in
            ActionItem(c.name, checked: abs(Settings.pointerSpeed - c.value) < 1e-9) { [app] in app.setPointerSpeed(c.value) }
        }))
        menu.addItem(ActionItem("Fırlatma (kapat/küçült/büyüt)", checked: Settings.throwEnabled) { [app] in app.setThrow(!Settings.throwEnabled) })
        menu.addItem(submenu("Zoom", [
            ActionItem("Büyütme jesti", checked: Settings.zoomStyle == .magnify) { [app] in app.setZoomStyle(.magnify) },
            ActionItem("⌘ + kaydırma", checked: Settings.zoomStyle == .commandScroll) { [app] in app.setZoomStyle(.commandScroll) },
        ]))
        menu.addItem(submenu("El hayaleti", [
            ActionItem("Tam ekran", checked: Settings.ghostStyle == .fullscreen) { [app] in app.setGhostStyle(.fullscreen) },
            ActionItem("Köşe", checked: Settings.ghostStyle == .corner) { [app] in app.setGhostStyle(.corner) },
            ActionItem("Kapalı", checked: Settings.ghostStyle == .off) { [app] in app.setGhostStyle(.off) },
        ]))
        menu.addItem(ActionItem("Tanılama göster", checked: Settings.diagnostics) { [app] in app.toggleDiagnostics() })
        menu.addItem(.separator())

        let rec = app.recorder.isRecording
        menu.addItem(ActionItem(rec ? "Kaydı durdur" : "El izi kaydı başlat") { [app] in app.toggleRecording() })
        menu.addItem(ActionItem("Kayıt klasörünü aç") { [app] in app.openRecordings() })
        menu.addItem(.separator())

        menu.addItem(ActionItem("Kamera izni: \(Permissions.cameraText)") { Permissions.openCameraSettings() })
        menu.addItem(ActionItem("Erişilebilirlik izni: \(Permissions.accessibilityText)") { Permissions.openAccessibilitySettings() })
        menu.addItem(.separator())

        menu.addItem(ActionItem("Jest rehberi") { [weak self] in self?.showGuide() })
        menu.addItem(ActionItem("Çıkış", key: "q") { NSApp.terminate(nil) })
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: title)
        items.forEach(sub.addItem)
        parent.submenu = sub
        return parent
    }

    private func cameraItems() -> [NSMenuItem] {
        let devices = CameraCapture.devices()
        guard !devices.isEmpty else {
            let n = NSMenuItem(title: "Kamera bulunamadı", action: nil, keyEquivalent: "")
            n.isEnabled = false
            return [n]
        }
        // CameraCapture varsayılanı: yerleşik geniş açı, yoksa ilk aygıt.
        let fallback = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)?.uniqueID
            ?? devices[0].id
        let selected = devices.contains { $0.id == Settings.cameraID } ? Settings.cameraID : fallback
        return devices.map { d in
            ActionItem("\(d.name) — \(Int(d.maxFrameRate.rounded())) fps", checked: d.id == selected) { [app] in
                app.selectCamera(d.id)
            }
        }
    }

    // MARK: Jest rehberi

    private static let guideLines = [
        "İşaret parmağını uzat (açık avuç da olur) ve kısa süre tut: denetim devreye girer.",
        "Elini hareket ettir: imleç hareket eder.",
        "İşaret parmağını trackpad'e basar gibi indirip kaldır: tıkla. Hızlıca iki kez: çift tıkla.",
        "Başparmak ucunu işaret parmağının ucuna sıkıca değdirip tut ve hareket ettir: sürükle.",
        "Başparmak + orta parmağı birleştirip bırak: sağ tıkla. Birleştirip hareket ettir: kaydır.",
        "İki elle aynı anda pinch yapıp elleri aç/kapa: yakınlaştır/uzaklaştır.",
        "Yumruk yap (başparmak işaret parmağından uzakta): imlecin altındaki pencereyi tut ve taşı. Fırlatma menüden açılırsa: bırakırken fırlat; aşağı küçültür, yukarı büyütür, yana kapatır.",
        "Elini indir ya da kadrajdan çıkar: denetim devreden çıkar.",
        "⌃⌥⌘H: Havada'yı duraklat/sürdür.",
    ]

    /// Kalıcı olmayan, bloke etmeyen küçük pencere (modal döngü ana kuyruğu/sinyalleri aksatmasın).
    private func showGuide() {
        if let w = guideWindow { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil); return }
        let para = NSMutableParagraphStyle()
        para.headIndent = 14
        para.paragraphSpacing = 8
        let text = NSAttributedString(
            string: Self.guideLines.map { "•  \($0)" }.joined(separator: "\n"),
            attributes: [.font: NSFont.systemFont(ofSize: 13), .paragraphStyle: para, .foregroundColor: NSColor.labelColor])
        let label = NSTextField(wrappingLabelWithString: "")
        label.attributedStringValue = text
        label.preferredMaxLayoutWidth = 460
        label.translatesAutoresizingMaskIntoConstraints = false
        let box = NSView()
        box.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -20),
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 20),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12),
            label.widthAnchor.constraint(equalToConstant: 460),
        ])
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Havada — Jest rehberi"
        w.isReleasedWhenClosed = false
        w.contentView = box
        w.setContentSize(box.fittingSize)
        w.center()
        guideWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}
