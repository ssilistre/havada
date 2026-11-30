// Created by Semih Silistre / https://ssilistre.dev
import Foundation
import HavadaCore

/// `Havada --replay <kayit.jsonl> [--ekran GxY] [--iz <saniye>]`: kayıtlı el izini jest motorundan geçirip özet basar.
/// `--iz N`: her N saniyede bir `t kip imlecX imlecY ci im pi pm olcek gecerli` satırı (birincil el; yoksa ilk geçerli el).
/// `--kip goreli|mutlak`: `Config.pointerMode`; `--hiz <çarpan>`: `Config.pointerSpeed` (varsayılan: Config varsayılanı).
/// Kamera, pencere, CGEvent açmaz. Çıkış kodu: dosya okunamazsa 1, yoksa 0.
func replayCommand(path: String, screen: String?) -> Int32 {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
        FileHandle.standardError.write(Data("Kayıt okunamadı: \(path)\n".utf8))
        return 1
    }
    var w = 1728.0, h = 1117.0
    if let s = screen {
        let p = s.lowercased().split(whereSeparator: { $0 == "x" || $0 == "×" }).compactMap { Double($0) }
        if p.count == 2, p[0] > 0, p[1] > 0 { w = p[0]; h = p[1] }
        else { FileHandle.standardError.write(Data("--ekran GxY biçiminde olmalı; varsayılan kullanıldı.\n".utf8)) }
    }

    // `--iz` argümanı kabuk girişinden bağımsız okunur (main.swift'e dokunulmaz).
    let args = CommandLine.arguments
    var traceEvery: Double?
    if let k = args.firstIndex(of: "--iz"), k + 1 < args.count, let v = Double(args[k + 1]), v > 0 { traceEvery = v }

    var config = Config()
    if let k = args.firstIndex(of: "--kip"), k + 1 < args.count {
        switch args[k + 1].lowercased() {
        case "goreli", "göreli": config.pointerMode = .relative
        case "mutlak": config.pointerMode = .absolute
        default: FileHandle.standardError.write(Data("--kip goreli|mutlak olmalı; varsayılan kullanıldı.\n".utf8))
        }
    }
    if let k = args.firstIndex(of: "--hiz"), k + 1 < args.count {
        if let v = Double(args[k + 1]), v > 0 { config.pointerSpeed = v }
        else { FileHandle.standardError.write(Data("--hiz pozitif sayı olmalı; varsayılan kullanıldı.\n".utf8)) }
    }

    let dec = JSONDecoder()
    var frames: [HandFrame] = []
    var bad = 0
    for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
        if let f = try? dec.decode(HandFrame.self, from: Data(line)) { frames.append(f) } else { bad += 1 }
    }
    print("Kayıt: \(path)")
    print("Ekran: \(Int(w))x\(Int(h)) · kare: \(frames.count) · bozuk satır: \(bad)")
    guard let first = frames.first else { print("Kare yok."); return 0 }

    print("Kip: \(config.pointerMode == .absolute ? "mutlak" : "göreli") · hız çarpanı: \(config.pointerSpeed)")
    let engine = GestureEngine(config: config)
    let screenRect = Rect(x: 0, y: 0, width: w, height: h)
    var cursor = Point(x: w / 2, y: h / 2)
    let t0 = first.time

    var handSeen = 0, validSeen = 0
    var scales: [Double] = [], pinchI: [Double] = [], pinchM: [Double] = []
    var curls: [[Double]] = [[], [], [], []]
    var dts: [Double] = []
    var modeTime: [String: Double] = [:]
    var timeline: [String] = []
    var steps: [Double] = []
    var moves = 0
    var lastMove: Point?
    var prevMode = "yok"
    var prevTime = t0
    var lastGood: HandFeatures?
    var nextTrace = 0.0
    var traceLines: [String] = []
    var curMin = Point(x: .infinity, y: .infinity), curMax = Point(x: -.infinity, y: -.infinity)
    // Bileşik ölçek sıçramaları (ardışık geçerli karede), işaret özelliği ölçüm oranı, durağan imleç titremesi.
    var prevScale = 0.0, prevRaw = 0.0, scaleJumps = 0, rawJumps = 0
    var tapMeasuredN = 0, curlMeasuredN = 0
    var palmSamples: [(t: Double, p: Point)] = []
    var stepSamples: [(t: Double, step: Double)] = []

    for f in frames {
        let dt = f.time - prevTime
        if dt > 0 { dts.append(dt); modeTime[prevMode, default: 0] += dt }
        prevTime = f.time

        if !f.hands.isEmpty { handSeen += 1 }
        var traceFeat: HandFeatures?
        for hand in f.hands {
            // Motorun gördüğü gibi: güvensiz özellikler son bilinen değerde tutulur.
            let ft = HandFeatures(hand, aspect: f.aspect, config: config, previous: lastGood, time: f.time)
            if ft.isValid {
                lastGood = ft
                if traceFeat == nil { traceFeat = ft }
                validSeen += 1
                if prevScale > 0, max(ft.handScale / prevScale, prevScale / ft.handScale) > 1.3 { scaleJumps += 1 }
                if prevRaw > 0, ft.rawScale > 0, max(ft.rawScale / prevRaw, prevRaw / ft.rawScale) > 1.3 { rawJumps += 1 }
                prevScale = ft.handScale; prevRaw = ft.rawScale > 0 ? ft.rawScale : prevRaw
                if ft.tapMeasured { tapMeasuredN += 1 }
                if ft.indexCurlMeasured { curlMeasuredN += 1 }
                palmSamples.append((f.time - t0, Point(x: ft.palmCenter.x * f.aspect, y: ft.palmCenter.y)))
                scales.append(ft.handScale); pinchI.append(ft.pinchIndex); pinchM.append(ft.pinchMiddle)
                curls[0].append(ft.curlIndex); curls[1].append(ft.curlMiddle)
                curls[2].append(ft.curlRing); curls[3].append(ft.curlLittle)
                break
            }
        }

        let out = engine.process(f, context: PointerContext(cursor: cursor, screen: screenRect))
        let t = f.time - t0
        for a in out.actions {
            switch a {
            case .moveTo(let p):
                moves += 1
                if let l = lastMove { let st = hypot(p.x - l.x, p.y - l.y); steps.append(st); stepSamples.append((f.time - t0, st)) }
                lastMove = p; cursor = p
            case .warpTo(let p): cursor = p; lastMove = p
            default: if let e = Tani.olay(a) { timeline.append(String(format: "t=%.2f ", t) + e) }
            }
        }
        let mode = Tani.primaryMode(out.hud)
        if let step = traceEvery, t >= nextTrace {
            nextTrace = (t / step).rounded(.down) * step + step
            let im: Double = {   // işaret ucu–işaret MCP / ölçek (ham, bilgi amaçlı)
                guard let h = f.hands.first, h.points.count == 21, let ft = traceFeat, ft.handScale > 1e-6 else { return 0 }
                let dx = (h.points[Joint.indexTip.rawValue].x - h.points[Joint.indexMCP.rawValue].x) * f.aspect
                let dy = h.points[Joint.indexTip.rawValue].y - h.points[Joint.indexMCP.rawValue].y
                return hypot(dx, dy) / ft.handScale
            }()
            if let ft = traceFeat {
                traceLines.append(String(format: "%.2f %@ %.0f %.0f %.2f %.2f %.2f %.2f %.3f 1", t, mode, cursor.x, cursor.y,
                                         ft.curlIndex, im, ft.pinchIndex, ft.pinchMiddle, ft.handScale))
            } else {
                traceLines.append(String(format: "%.2f %@ %.0f %.0f - - - - - 0", t, mode, cursor.x, cursor.y))
            }
        }
        curMin = Point(x: min(curMin.x, cursor.x), y: min(curMin.y, cursor.y))
        curMax = Point(x: max(curMax.x, cursor.x), y: max(curMax.y, cursor.y))
        if mode != prevMode { timeline.append(String(format: "t=%.2f kip %@->%@", t, prevMode, mode)); prevMode = mode }
    }
    let end = engine.reset()
    for a in end { if let e = Tani.olay(a) { timeline.append(String(format: "t=%.2f ", prevTime - t0) + "(reset) " + e) } }

    func f1(_ v: Double) -> String { String(format: "%.3f", v) }
    func pct(_ a: Int) -> String { String(format: "%.1f%%", 100 * Double(a) / Double(frames.count)) }
    func med(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted(); return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
    func range(_ v: [Double]) -> String {
        v.isEmpty ? "yok" : "en küçük \(f1(v.min()!)) · ortanca \(f1(med(v))) · en büyük \(f1(v.max()!))"
    }

    let dur = prevTime - t0
    print(String(format: "Süre: %.2f sn", dur))
    if !dts.isEmpty {
        let avg = Double(dts.count) / dts.reduce(0, +)
        print(String(format: "Kare aralığı: ortalama %.1f fps · en kötü %.1f fps (en uzun aralık %.1f ms)", avg, 1 / dts.max()!, dts.max()! * 1000))
    }
    print("El görülen kare: \(handSeen) (\(pct(handSeen))) · geçerli el: \(validSeen) (\(pct(validSeen)))")
    print("El ölçeği (geçerli kareler): \(range(scales))")
    print("Pinch işaret: \(range(pinchI))")
    print("Pinch orta: \(range(pinchM))")
    print("Kıvrım ortancası: işaret \(f1(med(curls[0]))) · orta \(f1(med(curls[1]))) · yüzük \(f1(med(curls[2]))) · serçe \(f1(med(curls[3])))")
    print("Kip süreleri (birincil el):")
    for (m, s) in modeTime.sorted(by: { $0.value > $1.value }) { print(String(format: "  %@: %.2f sn", m, s)) }
    print("Bileşik ölçek ardışık karede >1.3 kat sıçrama: \(scaleJumps) (ham, hız sınırı öncesi: \(rawJumps))")
    if validSeen > 0 {
        print(String(format: "İşaret özelliği ölçülen kare (geçerli kareler içinde): dokunma sinyali %d/%d (%.1f%%) · işaret düzlüğü %d/%d (%.1f%%)",
                     tapMeasuredN, validSeen, 100 * Double(tapMeasuredN) / Double(validSeen),
                     curlMeasuredN, validSeen, 100 * Double(curlMeasuredN) / Double(validSeen)))
    }
    // Durağan titreme: avuç hızı (±0.15 sn penceresinden) < 0.05 kadraj/sn olan karelerdeki imleç adımları.
    var stillSteps: [Double] = []
    var pi0 = 0, pi1 = 0
    for ss in stepSamples {
        while pi0 < palmSamples.count - 1, palmSamples[pi0 + 1].t < ss.t - 0.15 { pi0 += 1 }
        pi1 = max(pi1, pi0)
        while pi1 < palmSamples.count - 1, palmSamples[pi1].t < ss.t + 0.15 { pi1 += 1 }
        let a = palmSamples[pi0], b = palmSamples[pi1]
        guard b.t - a.t >= 0.2 else { continue }
        if hypot(b.p.x - a.p.x, b.p.y - a.p.y) / (b.t - a.t) < 0.05 { stillSteps.append(ss.step) }
    }
    if stillSteps.isEmpty { print("Durağan imleç adımı (avuç hızı < 0.05 kadraj/sn): kare yok") }
    else {
        let r = (stillSteps.reduce(0) { $0 + $1 * $1 } / Double(stillSteps.count)).squareRoot()
        print(String(format: "Durağan imleç adımı (avuç hızı < 0.05 kadraj/sn): n=%d · RMS %.2f pt · tepe %.2f pt", stillSteps.count, r, stillSteps.max()!))
    }
    print("moveTo eylemi: \(moves)")
    if !steps.isEmpty {
        let rms = (steps.reduce(0) { $0 + $1 * $1 } / Double(steps.count)).squareRoot()
        print(String(format: "  adım (pt): ortanca %.2f · en büyük %.2f · RMS %.2f", med(steps), steps.max()!, rms))
    }
    if curMin.x.isFinite {
        print(String(format: "İmleç x: en küçük %.0f · en büyük %.0f · y: en küçük %.0f · en büyük %.0f", curMin.x, curMax.x, curMin.y, curMax.y))
    }
    if !traceLines.isEmpty {
        print("İz (t kip imlecX imlecY ci im pi pm olcek gecerli):")
        for l in traceLines { print("  " + l) }
    }
    print("Olaylar (\(timeline.count)):")
    for l in timeline.prefix(300) { print("  " + l) }
    if timeline.count > 300 { print("  … \(timeline.count - 300) satır daha") }
    return 0
}
