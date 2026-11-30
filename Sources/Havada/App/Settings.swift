// Created by Semih Silistre / https://ssilistre.dev
// Kullanıcı ayarları (UserDefaults). Varsayılanlar: göreli imleç, büyütme jesti, tam ekran hayalet.
import Foundation
import HavadaCore

enum Settings {
    private static let d = UserDefaults.standard

    static var cameraID: String? {
        get { d.string(forKey: "cameraID") }
        set { d.set(newValue, forKey: "cameraID") }
    }
    static var pointerMode: PointerMode {
        get { d.string(forKey: "pointerMode").flatMap(PointerMode.init(rawValue:)) ?? .relative }
        set { d.set(newValue.rawValue, forKey: "pointerMode") }
    }
    /// İmleç hızı çarpanı (göreli kip kazancı). Menüdeki seçeneklerden biri; varsayılan 1.0 (Normal).
    static let pointerSpeedChoices: [(name: String, value: Double)] = [
        ("Çok yavaş", 0.5), ("Yavaş", 0.75), ("Normal", 1.0), ("Hızlı", 1.4), ("Çok hızlı", 2.0)]
    static var pointerSpeed: Double {
        get { let v = d.double(forKey: "pointerSpeed"); return v > 0 ? v : 1.0 }
        set { d.set(newValue, forKey: "pointerSpeed") }
    }
    /// Fırlatma (bırakırken kapat/küçült/büyüt). Varsayılan kapalı.
    static var throwEnabled: Bool {
        get { d.bool(forKey: "throwEnabled") }
        set { d.set(newValue, forKey: "throwEnabled") }
    }
    static var zoomStyle: ZoomStyle {
        get { d.string(forKey: "zoomStyle") == "commandScroll" ? .commandScroll : .magnify }
        set { d.set(newValue == .commandScroll ? "commandScroll" : "magnify", forKey: "zoomStyle") }
    }
    static var ghostStyle: GhostStyle {
        get {
            switch d.string(forKey: "ghostStyle") {
            case "corner": return .corner
            case "off": return .off
            default: return .fullscreen
            }
        }
        set {
            let s: String
            switch newValue { case .fullscreen: s = "fullscreen"; case .corner: s = "corner"; case .off: s = "off" }
            d.set(s, forKey: "ghostStyle")
        }
    }
    static var diagnostics: Bool {
        get { d.bool(forKey: "diagnostics") }
        set { d.set(newValue, forKey: "diagnostics") }
    }
}
