// Created by Semih Silistre / https://ssilistre.dev
// Kamera ve Erişilebilirlik izinleri: durum, istem, Sistem Ayarları bağlantıları.
import AppKit
import ApplicationServices
import AVFoundation

enum Permissions {
    static var cameraStatus: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }
    static var cameraGranted: Bool { cameraStatus == .authorized }
    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    /// Sistem istemini gösterir (izin yoksa). Dönüş: şu anki durum.
    @discardableResult static func promptAccessibility() -> Bool {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static var cameraText: String {
        switch cameraStatus {
        case .authorized: return "Verildi"
        case .notDetermined: return "Henüz sorulmadı"
        case .denied: return "Reddedildi"
        case .restricted: return "Kısıtlı"
        @unknown default: return "Bilinmiyor"
        }
    }
    static var accessibilityText: String {
        accessibilityGranted ? "Verildi" : "Verilmedi (önizleme kipi)"
    }

    static func openCameraSettings() { open("Privacy_Camera") }
    static func openAccessibilitySettings() { open("Privacy_Accessibility") }

    private static func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
