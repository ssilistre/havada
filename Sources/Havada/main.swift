// Created by Semih Silistre / https://ssilistre.dev
// Giriş: geliştirici komutları (pencere/kamera açmaz) ya da menü çubuğu uygulaması.
import AppKit
import Foundation
import HavadaCore

let arguments = CommandLine.arguments
if let i = arguments.firstIndex(of: "--detect-image"), i + 1 < arguments.count {
    exit(detectImageCommand(path: arguments[i + 1]))
}
if let i = arguments.firstIndex(of: "--hud-snapshot"), i + 1 < arguments.count {
    exit(hudSnapshotCommand(path: arguments[i + 1]))
}

if let i = arguments.firstIndex(of: "--replay"), i + 1 < arguments.count {
    var screen: String?
    if let j = arguments.firstIndex(of: "--ekran"), j + 1 < arguments.count { screen = arguments[j + 1] }
    exit(replayCommand(path: arguments[i + 1], screen: screen))
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
