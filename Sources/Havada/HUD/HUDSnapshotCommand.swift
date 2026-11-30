// Created by Semih Silistre / https://ssilistre.dev
// `Havada --hud-snapshot <yol.png>`: HUD'u ekran dışında bitmap'e çizer. Pencere açmaz, ekrana dokunmaz.
// Sahne: ortam değişkeni HAVADA_HUD_SAHNE = engaging|dragging|scrolling|zooming|edge|corner|idle|pointing|pressing|grabbing
import AppKit
import ImageIO
import HavadaCore

// Açık avuç şablonu: bileğe göre (dx, yukarı) — yükseklik birimi. Anatomik oranlar: orta parmak en uzun.
private let openPalm: [(Double, Double)] = [
    (0, 0),
    (-0.045, 0.04), (-0.085, 0.10), (-0.115, 0.155), (-0.14, 0.20),   // baş parmak
    (-0.04, 0.21), (-0.05, 0.31), (-0.055, 0.38), (-0.06, 0.44),      // işaret
    (0, 0.225), (0, 0.335), (0, 0.41), (0, 0.475),                    // orta
    (0.04, 0.21), (0.05, 0.31), (0.055, 0.38), (0.06, 0.43),          // yüzük
    (0.08, 0.18), (0.10, 0.25), (0.11, 0.30), (0.12, 0.34),           // serçe
]

private func hand(cx: Double, wristY: Double, fist: Bool = false, pinch: Double = 0, mirror: Bool = false,
                  mode: HandMode, primary: Bool, progress: Double = 0) -> HandHUD {
    var t = openPalm
    if fist {
        for base in [5, 9, 13, 17] {
            let up = t[base].1
            t[base + 1].1 = up + 0.045; t[base + 2].1 = up + 0.035; t[base + 3].1 = up + 0.005
            for k in 1...3 { t[base + k].0 = t[base].0 }
        }
        t[2] = (-0.07, 0.10); t[3] = (-0.04, 0.17); t[4] = (-0.015, 0.20)
    } else if pinch > 0 {
        let tip = t[8], ip = t[7]
        t[4] = (t[4].0 + (tip.0 - t[4].0) * pinch, t[4].1 + (tip.1 - t[4].1) * pinch)
        t[3] = (t[3].0 + (ip.0 - t[3].0) * pinch * 0.5, t[3].1 + (ip.1 - t[3].1) * pinch * 0.5)
    }
    let aspect = 16.0 / 9.0, s = mirror ? -1.0 : 1.0
    let pts = t.map { Point(x: cx + s * $0.0 / aspect, y: wristY - $0.1) }
    return HandHUD(points: pts, mode: mode, pinch: pinch, engageProgress: progress, isPrimary: primary)
}

private func scene(_ name: String) -> (HUDState, GhostStyle) {
    switch name {
    case "engaging":
        return (HUDState(hands: [hand(cx: 0.5, wristY: 0.9, mode: .engaging, primary: true, progress: 0.62)]), .fullscreen)
    case "zooming":
        return (HUDState(hands: [hand(cx: 0.68, wristY: 0.9, pinch: 0.8, mode: .zooming, primary: true),
                                 hand(cx: 0.32, wristY: 0.9, pinch: 0.8, mirror: true, mode: .zooming, primary: false)]), .fullscreen)
    case "edge":
        return (HUDState(hands: [hand(cx: 0.93, wristY: 0.95, pinch: 0.5, mode: .pointing, primary: true)], edgeWarning: true), .fullscreen)
    case "corner":
        return (defaultState(), .corner)
    case "dragging", "scrolling", "idle", "pointing", "pressing", "grabbing":
        let m = HandMode(rawValue: name)!
        let pinch: Double = ["dragging": 1, "pressing": 0.9, "pointing": 0.5][name] ?? 0
        return (HUDState(hands: [hand(cx: 0.5, wristY: 0.9, fist: m == .grabbing, pinch: pinch, mode: m, primary: true)]), .fullscreen)
    default:
        return (defaultState(), .fullscreen)
    }
}

private func defaultState() -> HUDState {
    HUDState(hands: [hand(cx: 0.64, wristY: 0.9, pinch: 0.5, mode: .pointing, primary: true),
                     hand(cx: 0.27, wristY: 0.9, fist: true, mirror: true, mode: .grabbing, primary: false)])
}

/// `Havada --hud-snapshot <yol.png>`: HUD'u örnek durumla ekran dışında çizip PNG yazar. Çıkış kodu döndürür.
func hudSnapshotCommand(path: String) -> Int32 {
    MainActor.assumeIsolated { renderSnapshot(path: path) }
}

@MainActor private func renderSnapshot(path: String) -> Int32 {
    _ = NSApplication.shared // AppKit'i başlatır; pencere açmaz
    let name = ProcessInfo.processInfo.environment["HAVADA_HUD_SAHNE"] ?? ""
    let (state, style) = scene(name)
    let size = CGSize(width: 1440, height: 900), scale = 2
    let view = HUDView(frame: CGRect(origin: .zero, size: size))
    view.ghostStyle = style
    view.fixedCursor = CGPoint(x: 720, y: 450)
    view.update(hud: state, status: "60 fps · 14 ms")

    guard let ctx = CGContext(data: nil, width: Int(size.width) * scale, height: Int(size.height) * scale,
                              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let layer = view.layer else { return 1 }
    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    ctx.setFillColor(CGColor(red: 0x15 / 255.0, green: 0x18 / 255.0, blue: 0x1C / 255.0, alpha: 1))
    ctx.fill(CGRect(origin: .zero, size: size))
    layer.render(in: ctx)
    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)
    else { return 1 }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest) ? 0 : 1
}
