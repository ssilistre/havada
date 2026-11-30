import XCTest
import Foundation
@testable import HavadaCore

/// Sentetik iz → HandFeatures → PointerMapper hattı. Ekran 2560×1440 pt; gürültü SD 0.0025.
final class PointerMapperTests: XCTestCase {
    static let screen = Rect(x: 0, y: 0, width: 2560, height: 1440)
    static let start = Point(x: 1280, y: 720)
    static let aspect = 16.0 / 9.0
    /// Varsayılan test Config'i (ayar taraması için değiştirilebilir).
    nonisolated(unsafe) static var tc = Config()

    struct Trace {
        var t: [Double] = []
        var cursor: [Point] = []
        var filtered: [Point] = []   // aspect düzeltmeli kamera uzayı
        var maxJump: Double {
            var m = 0.0
            for i in 1..<max(cursor.count, 1) { m = max(m, hypot(cursor[i].x - cursor[i - 1].x, cursor[i].y - cursor[i - 1].y)) }
            return m
        }
        func at(_ time: Double) -> Point { cursor[t.firstIndex { $0 >= time - 1e-9 } ?? cursor.count - 1] }
    }

    func run(_ frames: [HandFrame], config: Config = PointerMapperTests.tc, roundCursor: Bool = false, resetBefore: Set<Int> = []) -> Trace {
        var m = PointerMapper(config: config)
        var cur = Self.start
        var tr = Trace()
        for (i, f) in frames.enumerated() {
            if resetBefore.contains(i) { m.reset() }
            let ft = HandFeatures(f.hands[0], aspect: f.aspect, config: config)
            cur = m.update(palm: ft.palmCenter, handScale: ft.handScale, aspect: f.aspect, time: f.time,
                           context: PointerContext(cursor: cur, screen: Self.screen))
            if roundCursor { cur = Point(x: cur.x.rounded(), y: cur.y.rounded()) }
            tr.t.append(f.time); tr.cursor.append(cur); tr.filtered.append(m.filteredPalm)
        }
        return tr
    }

    /// Hold(hold sn) → hareket(units el birimi, dur sn, min-jerk ya da doğrusal) → hold. units.y aşağı pozitif.
    func reach(units: Point, dur: Double, hold: Double = 0.6, tail: Double? = nil, scale: Double = 0.18, fps: Double, noise: Double = 0.0025,
               seed: UInt64 = 1, dropRate: Double = 0, linear: Bool = false, aspect: Double = aspect) -> [HandFrame] {
        let c0 = Point(x: 0.4, y: 0.5)
        func prof(_ t: Double) -> Double { let u = (t - hold) / dur; return linear ? min(max(u, 0), 1) : SyntheticHand.minJerk(u) }
        return SyntheticHand.trajectory(
            duration: hold + dur + (tail ?? hold), fps: fps, aspect: aspect,
            center: { t in Point(x: c0.x + units.x * scale / aspect * prof(t), y: c0.y + units.y * scale * prof(t)) },
            scale: { _ in scale }, noiseSD: noise, dropRate: dropRate, seed: seed)
    }

    func dist(_ a: Point, _ b: Point) -> Double { hypot(a.x - b.x, a.y - b.y) }

    // 1. Durağan el: (RMS 2B yarıçap, tepe-tepe) en kötü değer, 30 ve 60 fps, 5 tohum.
    func stationary(noise: Double, config: Config = PointerMapperTests.tc) -> (rms: Double, pp: Double) {
        var worstRMS = 0.0, worstPP = 0.0
        for fps in [30.0, 60.0] {
            for seed in 1...5 {
                let fr = SyntheticHand.trajectory(duration: 5, fps: fps, center: { _ in Point(x: 0.5, y: 0.5) },
                                                  scale: { _ in 0.18 }, noiseSD: noise, seed: UInt64(seed))
                let tr = run(fr, config: config)
                let n = Double(tr.cursor.count)
                let mx = tr.cursor.map(\.x).reduce(0, +) / n, my = tr.cursor.map(\.y).reduce(0, +) / n
                let rms = (tr.cursor.map { pow($0.x - mx, 2) + pow($0.y - my, 2) }.reduce(0, +) / n).squareRoot()
                let pp = max(tr.cursor.map(\.x).max()! - tr.cursor.map(\.x).min()!, tr.cursor.map(\.y).max()! - tr.cursor.map(\.y).min()!)
                worstRMS = max(worstRMS, rms); worstPP = max(worstPP, pp)
            }
        }
        return (worstRMS, worstPP)
    }

    func testStationaryExpectedNoise() {      // 1a: SD 0.001
        let r = stationary(noise: 0.001)
        print("ÖLÇÜ-1a durağan SD0.001: RMS=\(r.rms) pt, tepe-tepe=\(r.pp) pt")
        XCTAssertLessThan(r.rms, 1.5); XCTAssertLessThan(r.pp, 6)
    }

    func testStationaryPessimisticNoise() {   // 1b: SD 0.0025
        let r = stationary(noise: 0.0025)
        print("ÖLÇÜ-1b durağan SD0.0025: RMS=\(r.rms) pt, tepe-tepe=\(r.pp) pt")
        // Çapa bileksiz (4 MCP, 5 eklem yerine): ortak olmayan gürültü payı 1/5 → 1/4, tepe-tepe 14 → 14.4 pt (ölçüm).
        // Gerçek çapa titremesi (K1 5–14 sn, K2 durağan pencereler; MCP merkezi, kare farkı SD/√2, normalize): x 0.0008–0.0010,
        // y 0.0014–0.0019; buradaki sentetik 4 MCP merkezi: 0.0025·√(0.5+0.125) = 0.0020 (iki eksen). Test gerçekten kötümser: eşik 15.
        XCTAssertLessThan(r.rms, 4); XCTAssertLessThan(r.pp, 15)
    }

    // 2. Hızlı uzanma
    func testFastReachCoversDistanceWithLowLag() {
        for fps in [30.0, 60.0] {
            let fr = reach(units: Point(x: 2, y: 0), dur: 0.3, fps: fps)
            let tr = run(fr)
            var path = 0.0
            for i in 1..<tr.cursor.count { path += dist(tr.cursor[i], tr.cursor[i - 1]) }
            // gecikme: filtrelenmiş konum ≈ gerçek(t − L) en küçük kareler
            let hold = 0.6, dur = 0.3, scale = 0.18
            func truth(_ t: Double) -> Double { 0.4 * Self.aspect + 2 * scale * SyntheticHand.minJerk((t - hold) / dur) }
            var bestL = 0.0, bestErr = Double.infinity
            for ms in 0...120 {
                let L = Double(ms) / 1000
                var e = 0.0
                for (i, t) in tr.t.enumerated() where t > hold - 0.1 && t < hold + dur + 0.4 { e += pow(tr.filtered[i].x - truth(t - L), 2) }
                if e < bestErr { bestErr = e; bestL = L }
            }
            print("ÖLÇÜ-2 hızlı uzanma fps=\(Int(fps)): yol=\(path) pt, net=\(tr.cursor.last!.x - Self.start.x) pt, gecikme=\(bestL * 1000) ms")
            // Gerçek kullanıcı kaydı (35 sn) 2 el birimi/sn hareketlerde gainFast 1600'ün imleci ekran kenarına yapıştırdığını gösterdi;
            // gainFast 900'de yol ≈1800 pt (sınırda), alt sınır ölçülenin makul payla altında.
            XCTAssertGreaterThanOrEqual(path, 1500)
            XCTAssertLessThan(bestL, 0.040)
        }
    }

    // 3a. Yavaş hassas hareket: 1 sn'de 0.1 birim, sonra dur.
    func testSlowPrecisionMotionSettlesQuickly() {
        let expected = Self.tc.gainSlow * 0.1
        for fps in [30.0, 60.0] {
            for seed in 1...3 {
                let tr = run(reach(units: Point(x: 0.1, y: 0), dur: 1.0, hold: 0.6, tail: 2.0, fps: fps, noise: 0.001, seed: UInt64(seed), linear: true))
                let final = tr.cursor.last!.x - tr.at(0.6).x
                let at025 = tr.at(1.6 + 0.25).x - tr.at(0.6).x
                print("ÖLÇÜ-3a yavaş fps=\(Int(fps)) seed=\(seed): son=\(final) pt (hedef \(expected) ±%25), +0.25 sn'de son konumun %\(at025 / final * 100)")
                XCTAssertEqual(final, expected, accuracy: expected * 0.25)
                XCTAssertGreaterThanOrEqual(at025, 0.9 * final)
            }
        }
    }

    /// Sabit hızlı harekette çıktının girdiye zaman gecikmesi (sn): imleç yolu (kararlı bölgede) doğrusal
    /// uydurulur; girdi t0=hold'da başladığı için gecikme L = (sıfır kesişimi) − hold. Kazançtan bağımsız.
    func motionLag(speed v: Double, fps: Double, seed: UInt64, noise: Double = 0.001) -> Double {
        let hold = 0.6
        let tr = run(reach(units: Point(x: v * 8, y: 0), dur: 8, hold: hold, tail: 0, fps: fps, noise: noise, seed: seed, linear: true))
        var xs = [Double](), ys = [Double]()
        for (i, t) in tr.t.enumerated() where t >= hold + 1.5 && t <= hold + 8 { xs.append(t); ys.append(tr.cursor[i].x - Self.start.x) }
        let n = Double(xs.count), mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0
        for i in xs.indices { sxy += (xs[i] - mx) * (ys[i] - my); sxx += (xs[i] - mx) * (xs[i] - mx) }
        let k = sxy / sxx
        return (mx - my / k) - hold
    }

    /// 8 tohumun ortalaması (tek koşunun regresyon belirsizliği ±40 ms; ortalama ±15 ms).
    func meanLag(speed v: Double, fps: Double) -> Double {
        (1...8).map { motionLag(speed: v, fps: fps, seed: UInt64($0)) }.reduce(0, +) / 8
    }

    // 3b. Sabit hızlı hareket gecikmesi: 0.1 birim/sn < 120 ms, 0.5 birim/sn < 60 ms.
    func testConstantSpeedTimeLag() {
        for (v, limit) in [(0.1, 0.120), (0.5, 0.060)] {
            for fps in [30.0, 60.0] {
                let l = meanLag(speed: v, fps: fps)
                print("ÖLÇÜ-3b hız=\(v) birim/sn fps=\(Int(fps)): gecikme(8 tohum ort.)=\(l * 1000) ms (sınır \(limit * 1000))")
                XCTAssertLessThan(l, limit)
            }
        }
    }

    // 3c. Yavaş harekette tekdüze yol: geri adımlar toplamı ilerlemenin %10'unu geçmez (30 fps, SD 0.001).
    func testSlowMotionPathIsMonotone() {
        for seed in 1...5 {
            let tr = run(reach(units: Point(x: 0.1, y: 0), dur: 1.0, hold: 0.6, tail: 1.0, fps: 30, noise: 0.001, seed: UInt64(seed), linear: true))
            var back = 0.0
            for i in 1..<tr.cursor.count { back += max(tr.cursor[i - 1].x - tr.cursor[i].x, 0) }
            let progress = tr.cursor.last!.x - Self.start.x
            print("ÖLÇÜ-3c seed=\(seed): geri adım toplamı=\(back) pt, ilerleme=\(progress) pt (%\(back / progress * 100))")
            XCTAssertLessThan(back, 0.10 * progress)
        }
    }

    // 4. Ölçek bağımsızlığı
    func testSamePhysicalMotionAtDifferentHandScales() {
        for (units, dur) in [(Point(x: 1, y: 0.5), 0.5), (Point(x: 0.3, y: 0), 1.0)] {
            var d: [Double] = []
            for s in [0.12, 0.30] {
                let tr = run(reach(units: units, dur: dur, tail: 2.0, scale: s, fps: 30))
                d.append(dist(tr.cursor.last!, Self.start))
            }
            let rel = abs(d[0] - d[1]) / max(d[0], d[1])
            print("ÖLÇÜ-4 ölçek 0.12 → \(d[0]) pt, 0.30 → \(d[1]) pt, fark %\(rel * 100) (hareket \(units.x),\(units.y) el birimi / \(dur) sn)")
            XCTAssertLessThan(rel, 0.15)
        }
    }

    // 5. Kare hızı bağımsızlığı
    func testSameTrajectoryAt30And60Fps() {
        for (units, dur) in [(Point(x: 1, y: 0.5), 0.5), (Point(x: 2, y: 0), 0.3), (Point(x: 0.3, y: 0), 1.0)] {
            let a = run(reach(units: units, dur: dur, tail: 2.0, fps: 30)).cursor.last!
            let b = run(reach(units: units, dur: dur, tail: 2.0, fps: 60)).cursor.last!
            let da = dist(a, Self.start), db = dist(b, Self.start)
            let rel = abs(da - db) / max(da, db)
            print("ÖLÇÜ-5 30fps=\(da) pt, 60fps=\(db) pt, fark %\(rel * 100) (hareket \(units.x),\(units.y) / \(dur) sn)")
            XCTAssertLessThan(rel, 0.15)
        }
    }

    // 6. Reset / yeniden giriş
    func testNoJumpOnResetAndReappearance() {
        let cfg = Config()
        // (a) açık reset: reset sonrası ilk örnekte imleç tam context.cursor
        var m = PointerMapper(config: cfg)
        let ctx = PointerContext(cursor: Point(x: 700, y: 400), screen: Self.screen)
        var out = m.update(palm: Point(x: 0.3, y: 0.3), handScale: 0.18, aspect: Self.aspect, time: 1, context: ctx)
        XCTAssertEqual(out, ctx.cursor)
        for i in 1...20 { _ = m.update(palm: Point(x: 0.3, y: 0.3), handScale: 0.18, aspect: Self.aspect, time: 1 + Double(i) / 30, context: ctx) }
        m.reset()
        out = m.update(palm: Point(x: 0.8, y: 0.7), handScale: 0.18, aspect: Self.aspect, time: 2, context: ctx)
        XCTAssertEqual(dist(out, ctx.cursor), 0)
        XCTAssertEqual(m.velocity, .zero); XCTAssertEqual(m.delta, .zero)
        // sonraki kareler (warm-up) de oynamaz
        for i in 1...5 {
            out = m.update(palm: Point(x: 0.8, y: 0.7), handScale: 0.18, aspect: Self.aspect, time: 2 + Double(i) / 30, context: ctx)
            XCTAssertEqual(dist(out, ctx.cursor), 0)
        }
        // (b) reset çağrılmadan boşluk + başka yerde yeniden belirme (otomatik)
        var m2 = PointerMapper(config: cfg)
        for i in 0...30 { _ = m2.update(palm: Point(x: 0.2, y: 0.2), handScale: 0.18, aspect: Self.aspect, time: Double(i) / 30, context: ctx) }
        out = m2.update(palm: Point(x: 0.85, y: 0.8), handScale: 0.18, aspect: Self.aspect, time: 3.0, context: ctx)
        print("ÖLÇÜ-6 yeniden belirme sıçraması = \(dist(out, ctx.cursor)) pt")
        XCTAssertEqual(dist(out, ctx.cursor), 0)
        // (c) gürültülü iz içinde açık reset
        let fr = reach(units: .zero, dur: 0.1, fps: 30)
        let tr = run(fr, resetBefore: [15])
        XCTAssertEqual(dist(tr.cursor[15], tr.cursor[14]), 0)
    }

    // 7. Kare başına sıçrama
    func testPerFrameCursorJumpBounded() {
        var worst = 0.0
        for fps in [30.0, 60.0] {
            for (drop, seed) in [(0.0, UInt64(1)), (0.0, 2), (0.1, 3), (0.1, 4)] {
                let tr = run(reach(units: Point(x: 2, y: 0.4), dur: 0.3, fps: fps, seed: seed, dropRate: drop))
                worst = max(worst, tr.maxJump)
                print("ÖLÇÜ-7 fps=\(Int(fps)) düşürme=\(drop) seed=\(seed): en büyük kare sıçraması=\(tr.maxJump) pt")
                XCTAssertLessThan(tr.maxJump, 400)
            }
        }
        // durağan gürültüde de sıçrama yok
        let st = run(SyntheticHand.trajectory(duration: 3, fps: 30, center: { _ in Point(x: 0.5, y: 0.5) }, scale: { _ in 0.18 }, noiseSD: 0.0025, seed: 9))
        print("ÖLÇÜ-7 durağan en büyük kare sıçraması=\(st.maxJump) pt; hızlı en kötü=\(worst)")
        XCTAssertLessThan(st.maxJump, 20)   // backlash çıkışı: tek adımda en çok ~r + gürültü
    }

    // Alt piksel birikimi: kabuk imleci tam sayıya yuvarlasa da hareket kaybolmaz.
    func testSubpixelAccumulationSurvivesRoundedCursor() {
        let fr = reach(units: Point(x: 0.1, y: 0), dur: 1.0, fps: 60, noise: 0, linear: true)
        let exact = run(fr).cursor.last!.x - Self.start.x
        let rounded = run(fr, roundCursor: true).cursor.last!.x - Self.start.x
        print("ÖLÇÜ-alt piksel: tam=\(exact) yuvarlanmış=\(rounded)")
        XCTAssertEqual(rounded, exact, accuracy: 1.5)
    }

    // Eksen yönü: x sağa, y aşağı; velocity/delta işaretleri
    func testVelocityAndDeltaAxes() {
        var m = PointerMapper(config: Config())
        let ctx = PointerContext(cursor: Self.start, screen: Self.screen)
        for i in 0..<30 {
            let t = Double(i) / 30
            _ = m.update(palm: Point(x: 0.3 + 0.1 * t, y: 0.3 + 0.1 * t), handScale: 0.18, aspect: Self.aspect, time: t, context: ctx)
        }
        XCTAssertGreaterThan(m.velocity.x, 0); XCTAssertGreaterThan(m.velocity.y, 0)
        XCTAssertGreaterThan(m.delta.x, 0); XCTAssertGreaterThan(m.delta.y, 0)
        // hız el birimi/sn: x 0.1*aspect/0.18 = 0.99, y 0.1/0.18 = 0.56
        XCTAssertEqual(m.velocity.x, 0.1 * Self.aspect / 0.18, accuracy: 0.15)
        XCTAssertEqual(m.velocity.y, 0.1 / 0.18, accuracy: 0.1)
    }

    // B3: yinelenen/geri giden zaman damgası eski delta/velocity'yi yeniden saydırmaz.
    func testDuplicateTimestampZeroesDeltaAndVelocity() {
        var m = PointerMapper(config: Config())
        let ctx = PointerContext(cursor: Self.start, screen: Self.screen)
        for i in 0..<30 {
            let t = Double(i) / 30
            _ = m.update(palm: Point(x: 0.3 + 0.1 * t, y: 0.3), handScale: 0.18, aspect: Self.aspect, time: t, context: ctx)
        }
        XCTAssertGreaterThan(m.delta.x, 0)
        for dupTime in [29.0 / 30, 28.0 / 30] {   // aynı ve geri giden damga
            _ = m.update(palm: Point(x: 0.4, y: 0.3), handScale: 0.18, aspect: Self.aspect, time: dupTime, context: ctx)
            XCTAssertEqual(m.delta, .zero)
            XCTAssertEqual(m.velocity, .zero)
        }
    }

    // Mutlak kip: orta bölge ekranın tamamına eşlenir, kenarda kırpılır, titreme küçük.
    func testAbsoluteModeMapsZoneToScreen() {
        var cfg = Config(); cfg.pointerMode = .absolute
        func last(_ c: Point) -> Point {
            run(SyntheticHand.trajectory(duration: 1.5, fps: 30, center: { _ in c }, scale: { _ in 0.18 }, noiseSD: 0.0025, seed: 3), config: cfg).cursor.last!
        }
        let mid = last(Point(x: 0.5, y: 0.5))
        XCTAssertEqual(mid.x, 1280, accuracy: 15); XCTAssertEqual(mid.y, 720, accuracy: 15)
        let tl = last(Point(x: 0.2, y: 0.2))     // zone 0.6 → 0.2..0.8
        XCTAssertEqual(tl.x, 0, accuracy: 15); XCTAssertEqual(tl.y, 0, accuracy: 15)
        let out = last(Point(x: 0.05, y: 0.95))
        XCTAssertEqual(out.x, 0, accuracy: 1e-6); XCTAssertEqual(out.y, 1440, accuracy: 1e-6)
        let tr = run(SyntheticHand.trajectory(duration: 5, fps: 30, center: { _ in Point(x: 0.5, y: 0.5) }, scale: { _ in 0.18 }, noiseSD: 0.0025, seed: 4), config: cfg)
        let xs = tr.cursor.dropFirst(30).map(\.x)
        print("ÖLÇÜ-mutlak durağan tepe-tepe x=\(xs.max()! - xs.min()!) pt")
    }

    // İleri tahmin: duruşta taşma yapmaz.
    func testPredictionDoesNotOvershootOnStop() {
        var cfg = Config(); cfg.prediction = 0.03
        let tr = run(reach(units: Point(x: 2, y: 0), dur: 0.3, fps: 30), config: cfg)
        let final = tr.cursor.last!.x
        let peak = tr.cursor.map(\.x).max()!
        print("ÖLÇÜ-tahmin: son=\(final) tepe=\(peak) pt (taşma \(peak - final) pt)")
        // Taşma, tahminin eklediği öncüle (tepe imleç hızı × prediction) göre sınırlanır: kazançtan bağımsız.
        // (Eski sınır "yer değiştirmenin %3'ü" kazanca bağlıydı: taşma gainFast 1600/900/450'de 35/99/62 pt, yani kazançla
        // tekdüze değil; kaynağı süzülmüş hızın duruştan sonra sönmesi ve o anki sigmoid kazancıdır.)
        let xs = tr.cursor.map(\.x)
        let peakStep = zip(xs.dropFirst(), xs).map { $0 - $1 }.max()!
        let lead = peakStep * 30 * cfg.prediction
        XCTAssertLessThan(peak - final, 0.5 * lead)
    }

    // Kullanıcı hız ayarı: aynı iz, pointerSpeed 0.5 → imleç yolu ≈ yarı (±%10); mutlak kip etkilenmez.
    func testPointerSpeedScalesRelativePath() {
        func net(_ speed: Double, mode: PointerMode = .relative) -> Double {
            var cfg = Config(); cfg.pointerSpeed = speed; cfg.pointerMode = mode
            let tr = run(reach(units: Point(x: 2, y: 0), dur: 0.3, fps: 30), config: cfg)
            return tr.cursor.last!.x - Self.start.x
        }
        let full = net(1.0), half = net(0.5)
        print("ÖLÇÜ-hız: normal=\(full) pt yarı=\(half) pt oran=\(half / full)")
        XCTAssertEqual(half / full, 0.5, accuracy: 0.05)
        XCTAssertEqual(net(0.5, mode: .absolute), net(1.0, mode: .absolute), accuracy: 1e-6)
    }
}
