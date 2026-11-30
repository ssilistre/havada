import XCTest
import Foundation
@testable import HavadaCore

/// Bileksiz el ölçümü: bilek güvensiz/bozuk, el yandan dönük ya da ters olsa da ölçek, avuç çapası, parmak durumu
/// ve dokunma sinyali çalışır. Fırlatma varsayılan kapalıdır.
extension GestureEngineTests {
    /// Her karede bilek güveni `conf`, konumu ±`amp` (kadraj) rastgele sıçrar.
    func junkWrist(_ f: [HandFrame], seed: UInt64 = 7, amp: Double = 0.2, conf: Double = 0.1) -> [HandFrame] {
        var rng = SplitMix64(seed: seed)
        var out = f
        for i in out.indices {
            for h in out[i].hands.indices {
                out[i].hands[h].confidences[Joint.wrist.rawValue] = conf
                out[i].hands[h].points[Joint.wrist.rawValue].x += (rng.uniform() * 2 - 1) * amp
                out[i].hands[h].points[Joint.wrist.rawValue].y += (rng.uniform() * 2 - 1) * amp
            }
        }
        return out
    }

    /// Tüm eklemleri avuç merkezi çevresinde dönüştürür (`f(t)`: x ölçeği; yatay sıkıştırma = el yandan dönüyor).
    func squeezeX(_ f: [HandFrame], factor: (Double) -> Double) -> [HandFrame] {
        var out = f
        for i in out.indices {
            let k = factor(out[i].time)
            for h in out[i].hands.indices {
                let pts = out[i].hands[h].points
                let cx = [Joint.indexMCP, .middleMCP, .ringMCP, .littleMCP].map { pts[$0.rawValue].x }.reduce(0, +) / 4
                for j in pts.indices { out[i].hands[h].points[j].x = cx + (pts[j].x - cx) * k }
            }
        }
        return out
    }

    /// 180° döndürülmüş el (parmaklar aşağı): avuç merkezi çevresinde x ve y yansıtılır.
    func rotate180(_ f: [HandFrame]) -> [HandFrame] {
        var out = f
        for i in out.indices {
            for h in out[i].hands.indices {
                let pts = out[i].hands[h].points
                let m = [Joint.indexMCP, .middleMCP, .ringMCP, .littleMCP].map { pts[$0.rawValue] }
                let cx = m.map(\.x).reduce(0, +) / 4, cy = m.map(\.y).reduce(0, +) / 4
                for j in pts.indices {
                    out[i].hands[h].points[j].x = cx - (pts[j].x - cx)
                    out[i].hands[h].points[j].y = cy - (pts[j].y - cy)
                }
            }
        }
        return out
    }

    /// Motorun yaptığı gibi izle birlikte (`previous`) hesaplanan özellikler.
    func trackFeatures(_ f: [HandFrame], config: Config = Config()) -> [HandFeatures] {
        var prev: HandFeatures?
        var out = [HandFeatures]()
        for fr in f {
            guard let h = fr.hands.first else { continue }
            let ft = HandFeatures(h, aspect: fr.aspect, config: config, previous: prev, time: fr.time)
            if ft.isValid { prev = ft }
            out.append(ft)
        }
        return out
    }

    // MARK: Bilek güvensiz / bozuk

    /// Bilek güveni 0.1 ve konumu her karede ±0.2 sıçrarken: ölçek sabit (±%10), imleç sıçramaz, işaret pozu devreye girer.
    func testJunkWristKeepsScaleCursorAndEngage() {
        each { c in
            let f = junkWrist(one(c, 5, center: { self.off(self.base, 0.3 * sin($0), 0.2 * cos($0 * 0.7)) }, pose: { _ in Mix(.pointing) }))
            for ft in trackFeatures(f).dropFirst(3) {
                XCTAssertTrue(ft.isValid, c.desc)
                XCTAssertEqual(ft.handScale, Self.scale, accuracy: 0.1 * Self.scale, c.desc)
            }
            let r = run(f)
            clean(r, c)
            XCTAssertEqual(EngineHarness.violations(r.actions, maxJump: 60), [], c.desc)
            XCTAssertEqual(r.nonMove, [], c.desc)
            for (t, m) in r.modes where t >= 0.6 { XCTAssertEqual(m, [.pointing], "t=\(t) \(c.desc)") }
            // El durağanken imleç adımı sınırlı: bilek sıçraması imleci oynatmaz (bilek ayrıldığında adımlar temiz elle aynı).
            func maxStep(_ f: [HandFrame]) -> Double {
                var m = 0.0, prev: Point?
                for (t, p) in run(f).cursor where t >= 1.0 { if let q = prev { m = max(m, self.dist(p, q)) }; prev = p }
                return m
            }
            let steady = one(c, 5, center: { _ in self.base }, pose: { _ in Mix(.pointing) })
            XCTAssertLessThanOrEqual(maxStep(junkWrist(steady)), maxStep(steady) * 1.15 + 0.5, "durağan el imleç adımı \(c.desc)")
        }
    }

    /// Bilek bozukken dokunuş (hızlı dip + dönüş) tek sol tık verir.
    func testTapClicksWithJunkWrist() {
        each { c in
            let t0 = 1.6
            let f = junkWrist(one(c, 3, center: { _ in self.base }, pose: { Mix(.pointingDip(self.trap($0, t0))) }))
            let r = run(f)
            clean(r, c)
            guard case .warpTo(let a)? = r.nonMove.first else { return XCTFail("tık yok \(c.desc)") }
            XCTAssertEqual(r.nonMove, [.warpTo(a), .mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], c.desc)
        }
    }

    /// El ters (parmaklar aşağı) ve bilek bozukken dokunuş tık verir: sinyal yönden bağımsızdır.
    func testTapClicksWithHandUpsideDown() {
        each { c in
            let base = self.one(c, 3, center: { _ in self.base }, pose: { Mix(.pointingDip(self.trap($0, 1.6))) })
            for (name, f) in [("ters", self.rotate180(base)), ("ters+bilek bozuk", self.junkWrist(self.rotate180(base)))] {
                let r = run(f)
                clean(r, c)
                XCTAssertEqual(mouseEvents(r), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], "\(name) \(c.desc)")
            }
        }
    }

    /// Bilek bozukken yumruk pencereyi tutar ve açılınca bırakır (parmak durumu bilekten bağımsız).
    func testFistGrabsAndReleasesWithJunkWrist() {
        each { c in
            let r = run(junkWrist(fistHands(c, vel: Point(x: 1.0, y: 0), release: 3.0, relDur: 0.3)))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [], c.desc)
            XCTAssertEqual(count(r, isGrab), 1, "tutma \(c.desc)")
            XCTAssertEqual(count(r, isRelease), 1, "bırakma \(c.desc)")
        }
    }

    /// Avuç çapası yalnız 4 MCP merkezidir: bilek (güvenli ama yanlış yerde) çapayı oynatmaz.
    func testPalmAnchorIgnoresWrist() {
        let a = 16.0 / 9.0
        let obs = SyntheticHand.observation(center: base, scale: Self.scale, pose: .openPalm, aspect: a)
        var moved = obs
        moved.points[Joint.wrist.rawValue].x += 0.2; moved.points[Joint.wrist.rawValue].y += 0.2
        let f0 = HandFeatures(obs, aspect: a, config: Config()), f1 = HandFeatures(moved, aspect: a, config: Config())
        XCTAssertEqual(f0.palmCenter.x, base.x, accuracy: 1e-9)
        XCTAssertEqual(f0.palmCenter.y, base.y, accuracy: 1e-9)
        XCTAssertEqual(f1.palmCenter.x, f0.palmCenter.x, accuracy: 1e-9)
        XCTAssertEqual(f1.palmCenter.y, f0.palmCenter.y, accuracy: 1e-9)
    }

    // MARK: Bileşik ölçek

    /// El yandan dönerken (MCP kırık çizgisi %30'a iner, bilek güvenli) ölçek ±%15 içinde kalır.
    func testSidewaysTurnKeepsScale() {
        each { c in
            let f = squeezeX(one(c, 4, center: { _ in self.base }, pose: { _ in Mix(.openPalm) }),
                             factor: { 1 - 0.7 * SyntheticHand.minJerk(self.ramp($0, 1.0, 1.5)) })
            for ft in trackFeatures(f) {
                XCTAssertEqual(ft.handScale, Self.scale, accuracy: 0.15 * Self.scale, c.desc)
            }
        }
    }

    /// Yandan dönerken bilek güveni sürekli açılıp kapansa da ölçek ardışık karede 1.3 katı aşmaz, ±%20 içinde kalır.
    func testScaleDoesNotJumpWhenMembersComeAndGo() {
        each { c in
            var f = squeezeX(one(c, 4, center: { _ in self.base }, pose: { _ in Mix(.openPalm) }),
                             factor: { 1 - 0.7 * SyntheticHand.minJerk(self.ramp($0, 1.0, 1.5)) })
            for i in f.indices where (i / 5) % 2 == 0 {
                f[i].hands[0].confidences[Joint.wrist.rawValue] = 0.1
                f[i].hands[0].points[Joint.wrist.rawValue].y += 0.2
            }
            var prev = 0.0
            // Üyeler (bilek / MCP çizgisi / parmak zinciri) birbirinden ≈%14'e kadar ayrışır (zincir katsayısı · orta parmak 0.96): ±%20.
            for ft in trackFeatures(f) {
                XCTAssertEqual(ft.handScale, Self.scale, accuracy: 0.2 * Self.scale, c.desc)
                if prev > 0 { XCTAssertLessThan(max(ft.handScale / prev, prev / ft.handScale), 1.3, c.desc) }
                prev = ft.handScale
            }
        }
    }

    // MARK: Fırlatma

    /// Varsayılanda yumruk açılırken hızlı hareket komut üretmez; `throwEnabled` ile komutlu.
    func testThrowIsOffByDefault() {
        XCTAssertFalse(Config().throwEnabled)
        each { c in
            let f = fistHands(c, vel: Point(x: 0, y: -5), release: 2.6, relDur: 0.15)
            let off = run(f)
            clean(off, c)
            let relOff = off.actions.compactMap { a -> WindowCommand?? in if case .windowRelease(let x) = a { return .some(x) }; return nil }
            XCTAssertEqual(relOff.count, 1, c.desc)
            XCTAssertNil(relOff.first ?? nil, "kapalıyken komut yok \(c.desc)")
            var cfg = Config(); cfg.throwEnabled = true
            let on = EngineHarness.run(f, config: cfg)
            clean(on, c)
            let relOn = on.actions.compactMap { a -> WindowCommand?? in if case .windowRelease(let x) = a { return .some(x) }; return nil }
            XCTAssertEqual(relOn.first ?? nil, cfg.throwUp, "açıkken komutlu \(c.desc)")
        }
    }

    /// Tutarken el hızla kenara gidip kaybolursa (uçlar güvensizleşir, sonra el yok) fırlatma açıkken bile komut çıkmaz.
    func testLeavingFrameWhileGrabbingMakesNoCommand() {
        each { c in
            let f0 = one(c, 4,
                center: { self.off(self.base, 4.0 * max($0 - 1.9, 0), 0) },
                pose: { Mix(from: .openPalm, to: .fist, self.ramp($0, 1.5, 0.2)) })
            let tips: [Joint] = [.thumbTip, .indexTip, .middleTip, .ringTip, .littleTip]
            let f = lowConf(f0, tips, from: 3.0, to: 3.4).filter { $0.time < 3.4 }
            for enabled in [false, true] {
                var cfg = Config(); cfg.throwEnabled = enabled
                let r = EngineHarness.run(f, config: cfg)
                clean(r, c)
                let rel = r.actions.compactMap { a -> WindowCommand?? in if case .windowRelease(let x) = a { return .some(x) }; return nil }
                XCTAssertEqual(rel.count, 1, "throw=\(enabled) \(c.desc)")
                XCTAssertNil(rel.first ?? nil, "throw=\(enabled) kadrajdan çıkış komut üretmez \(c.desc)")
            }
        }
    }
}
