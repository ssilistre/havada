import XCTest
import Foundation
@testable import HavadaCore

/// Sentetik el yörüngeleri → GestureEngine → eylem akışı. Ekran 2560×1440, 30/60 fps, gürültüsüz ve SD 0.0025 (3 tohum).
final class GestureEngineTests: XCTestCase {
    typealias Mix = SyntheticHand.Mix
    typealias Spec = SyntheticHand.Spec
    static let aspect = 16.0 / 9.0
    static let scale = 0.18

    struct Case { var fps: Double; var noise: Double; var seed: UInt64
        var desc: String { "fps\(Int(fps)) gürültü\(noise) tohum\(seed)" } }
    static let cases: [Case] = [Case(fps: 30, noise: 0, seed: 1), Case(fps: 60, noise: 0, seed: 1)]
        + [30.0, 60.0].flatMap { f in [UInt64(1), 2, 3].map { Case(fps: f, noise: 0.0025, seed: $0) } }

    func each(_ body: (Case) -> Void) { for c in Self.cases { body(c) } }

    let base = Point(x: 0.4, y: 0.5)
    func off(_ b: Point, _ ux: Double, _ uy: Double) -> Point {
        Point(x: b.x + ux * Self.scale / Self.aspect, y: b.y + uy * Self.scale)
    }
    func ramp(_ t: Double, _ t0: Double, _ dur: Double) -> Double { min(max((t - t0) / dur, 0), 1) }
    /// Kapanma tc'de başlar (dc sn), to'da açılmaya başlar (do sn).
    func k(_ t: Double, _ tc: Double, _ dc: Double, _ to: Double, _ dO: Double) -> Double {
        ramp(t, tc, dc) - ramp(t, to, dO)
    }
    func frames(_ c: Case, _ dur: Double, _ hands: [Spec]) -> [HandFrame] {
        SyntheticHand.frames(duration: dur, fps: c.fps, noiseSD: c.noise, seed: c.seed, hands: hands)
    }
    func one(_ c: Case, _ dur: Double, center: @escaping (Double) -> Point, pose: @escaping (Double) -> Mix) -> [HandFrame] {
        frames(c, dur, [Spec(center: center, pose: pose)])
    }
    func run(_ f: [HandFrame]) -> EngineRun { EngineHarness.run(f) }
    /// Kısa işaret pinch'inin tıkladığı eski davranış (`pinchTapClicks = true`).
    func runPinchClicks(_ f: [HandFrame]) -> EngineRun {
        var cfg = Config(); cfg.pinchTapClicks = true
        return EngineHarness.run(f, config: cfg)
    }
    /// 0→1→0 yamuk (dokunma dibi): `t0`'da iner, `hold` sn dipte kalır, geri çıkar.
    func trap(_ t: Double, _ t0: Double, up: Double = 0.05, hold: Double = 0.05, down: Double = 0.05) -> Double {
        ramp(t, t0, up) - ramp(t, t0 + up + hold, down)
    }
    /// Karelerdeki eklem güvenini [from, to) aralığında düşürür.
    func lowConf(_ f: [HandFrame], _ joints: [Joint], from: Double, to: Double, conf: Double = 0.1) -> [HandFrame] {
        var out = f
        for i in out.indices where out[i].time >= from - 1e-9 && out[i].time < to - 1e-9 {
            for h in out[i].hands.indices { for j in joints { out[i].hands[h].confidences[j.rawValue] = conf } }
        }
        return out
    }
    func dist(_ a: Point, _ b: Point) -> Double { hypot(a.x - b.x, a.y - b.y) }
    func mouseEvents(_ r: EngineRun) -> [Action] {
        r.actions.filter { switch $0 { case .mouseDown, .mouseUp: return true; default: return false } }
    }
    /// moveTo ve windowMove hariç eylemler.
    func discrete(_ r: EngineRun) -> [Action] {
        r.nonMove.filter { if case .windowMove = $0 { return false }; if case .scrollChanged = $0 { return false }
            if case .zoomChanged = $0 { return false }; return true }
    }
    func clean(_ r: EngineRun, _ c: Case, line: UInt = #line) {
        XCTAssertEqual(EngineHarness.violations(r.actions), [], c.desc, line: line)
    }
    func median(_ a: [Double]) -> Double { a.isEmpty ? .nan : a.sorted()[a.count / 2] }
    func report(_ name: String, _ v: [Double]) {
        print("MEASURE \(name): n=\(v.count) ortanca=\(String(format: "%.3f", median(v))) enKötü=\(String(format: "%.3f", v.max() ?? 0))")
    }

    // MARK: 2. Devreye girmeden 0 eylem

    func testNoActionsBeforeEngage() {
        each { c in
            let t = 4.0
            // Yumruk, kapalı işaret pinch'i, 0.30 sn açık avuç sonra yumruk (engageHold 0.35), hareketli yumruk→kapalı pinch.
            // (İşaret pozu artık devreye girer: `testEngagesWithPointingPoseWithoutOpenPalm`.)
            let poses: [(Double) -> Mix] = [
                { _ in Mix(.fist) }, { _ in Mix(.indexPinch(1)) },
                { $0 < 0.30 ? Mix(.openPalm) : Mix(.fist) },
                { $0 < 0.30 ? Mix(.openPalm) : Mix(from: .fist, to: .indexPinch(1), self.ramp($0, 1.0, 0.2)) },
            ]
            for (i, p) in poses.enumerated() {
                let f = one(c, t, center: { self.off(self.base, 1.5 * sin($0 * 2), 0.8 * cos($0 * 1.3)) }, pose: p)
                let r = run(f)
                XCTAssertEqual(r.actions, [], "poz \(i) \(c.desc)")
            }
        }
    }

    func testEngagesAfterHoldAndShowsProgress() {
        let c = Self.cases[0]
        let f = one(c, 2, center: { _ in self.base }, pose: { _ in Mix(.openPalm) })
        let r = run(f)
        let firstMove = r.events.first { if case .moveTo = $0.action { return true }; return false }
        XCTAssertNotNil(firstMove)
        XCTAssertEqual(firstMove?.t ?? 0, 0.35, accuracy: 0.05)
        let e = GestureEngine()
        var prog = [Double]()
        for fr in f where fr.time < 0.35 {
            let o = e.process(fr, context: PointerContext(cursor: EngineHarness.start, screen: EngineHarness.screen))
            XCTAssertEqual(o.hud.hands[0].mode, .engaging)
            prog.append(o.hud.hands[0].engageProgress)
        }
        XCTAssertEqual(prog, prog.sorted()); XCTAssertGreaterThan(prog.last ?? 0, 0.8)
    }

    // MARK: 3. Tıklama

    func clickFrames(_ c: Case, drift: Double = 0.03, tc: Double = 1.5, dc: Double = 0.2, to: Double = 1.9, dO: Double = 0.15,
                     middle: Bool = false, dur: Double = 2.8) -> [HandFrame] {
        one(c, dur,
            center: { self.off(self.base, drift * self.ramp($0, tc, dc), 0) },
            pose: { let kk = self.k($0, tc, dc, to, dO); return Mix(middle ? .middlePinch(kk) : .indexPinch(kk)) })
    }

    func testClickIsExactAndDoesNotDrift() {
        var errs = [Double]()
        each { c in
            let r = runPinchClicks(clickFrames(c))
            clean(r, c)
            XCTAssertEqual(r.nonMove.count, 3, c.desc)
            guard case .warpTo(let a)? = r.nonMove.first else { return XCTFail("warp yok \(c.desc)") }
            XCTAssertEqual(r.nonMove, [.warpTo(a), .mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], c.desc)
            let e = dist(a, r.cursorAt(1.45))
            errs.append(e)
            XCTAssertLessThanOrEqual(e, 3, "tıklama kayması \(c.desc)")
        }
        report("tıklama kayması pt (pinch sırasında 0.03 el birimi kayma)", errs)
    }

    func testClickWithLargeFastDrift() {
        var errs = [Double]()
        each { c in
            // Pinch 0.12 sn'de kapanırken avuç 0.08 el birimi kayar (sınır koşulundan sert).
            let r = runPinchClicks(clickFrames(c, drift: 0.08, dc: 0.12, to: 1.8, dO: 0.1))
            clean(r, c)
            XCTAssertEqual(r.nonMove.count, 3, c.desc)
            if case .warpTo(let a)? = r.nonMove.first { errs.append(dist(a, r.cursorAt(1.45))) }
        }
        report("tıklama kayması pt (0.08 birim / 0.12 sn kayma)", errs)
        XCTAssertLessThanOrEqual(errs.max() ?? 0, 3)
    }

    func testClickWithoutDriftAndFastPinch() {
        var errs = [Double]()
        each { c in
            let r = runPinchClicks(clickFrames(c, drift: 0, dc: 0.12, to: 1.8, dO: 0.1))
            clean(r, c)
            XCTAssertEqual(r.nonMove.count, 3, c.desc)
            if case .warpTo(let a)? = r.nonMove.first { errs.append(dist(a, r.cursorAt(1.45))) }
        }
        report("tıklama kayması pt (kayma yok, hızlı pinch)", errs)
        XCTAssertLessThanOrEqual(errs.max() ?? 0, 3)
    }

    func testNoClickWithoutPinch() {
        each { c in
            let f = one(c, 6, center: { self.off(self.base, 0.5 * sin($0), 0.3 * cos($0 * 0.7)) }, pose: { _ in Mix(.openPalm) })
            XCTAssertEqual(discrete(run(f)), [], c.desc)
        }
    }

    // MARK: 4. Çift tıklama

    func testDoubleClickAndIntervalExpiry() {
        each { c in
            func twoClicks(_ tc2: Double) -> [HandFrame] {
                one(c, tc2 + 1.2, center: { _ in self.base }, pose: {
                    Mix(.indexPinch(self.k($0, 1.5, 0.12, 1.7, 0.1) + self.k($0, tc2, 0.12, tc2 + 0.2, 0.1))) })
            }
            let fast = runPinchClicks(twoClicks(1.85)); clean(fast, c)
            XCTAssertEqual(mouseEvents(fast), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1),
                                               .mouseDown(.left, clickCount: 2), .mouseUp(.left, clickCount: 2)], c.desc)
            let slow = runPinchClicks(twoClicks(2.5)); clean(slow, c)
            XCTAssertEqual(mouseEvents(slow), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1),
                                               .mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], c.desc)
        }
    }

    // MARK: 5. Sürükleme

    func testDragPressesAtAnchorAndReleasesOnce() {
        each { c in
            let r = run(one(c, 3.4,
                center: { self.off(self.base, 1.0 * SyntheticHand.minJerk(self.ramp($0, 1.9, 0.5)), 0) },
                pose: { Mix(.indexPinch(self.k($0, 1.5, 0.12, 2.9, 0.1))) }))
            clean(r, c)
            XCTAssertEqual(discrete(r).count, 3, c.desc)
            guard case .warpTo(let a)? = discrete(r).first else { return XCTFail("warp yok \(c.desc)") }
            XCTAssertEqual(discrete(r), [.warpTo(a), .mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], c.desc)
            XCTAssertLessThanOrEqual(dist(a, r.cursorAt(1.45)), 3, c.desc)
            guard let iDown = r.events.firstIndex(where: { if case .mouseDown = $0.action { return true }; return false }) else { return XCTFail("down yok \(c.desc)") }
            guard let iUp = r.events.firstIndex(where: { if case .mouseUp = $0.action { return true }; return false }), iUp > iDown else { return XCTFail("up yok \(c.desc)") }
            let moves = r.events[iDown..<iUp].filter { if case .moveTo = $0.action { return true }; return false }
            XCTAssertGreaterThan(moves.count, 5, c.desc)
            XCTAssertGreaterThan(r.cursorAt(2.8).x - a.x, 150, c.desc)
        }
    }

    func testPressHoldStartsDragAtAnchor() {
        each { c in
            let r = run(one(c, 3.4, center: { _ in self.base }, pose: { Mix(.indexPinch(self.k($0, 1.5, 0.12, 2.8, 0.1))) }))
            clean(r, c)
            XCTAssertEqual(discrete(r).count, 3, c.desc)
            guard let down = r.events.first(where: { if case .mouseDown = $0.action { return true }; return false }) else { return XCTFail("down yok \(c.desc)") }
            XCTAssertEqual(down.t, 2.2, accuracy: 0.25, c.desc)   // onay ≈1.7 + pressHold 0.5
            if case .warpTo(let a)? = discrete(r).first { XCTAssertLessThanOrEqual(dist(a, r.cursorAt(1.45)), 3, c.desc) }
        }
    }

    // MARK: 6. Sağ tık ve kaydırma

    func testRightClick() {
        each { c in
            let r = run(clickFrames(c, drift: 0.0, middle: true))
            clean(r, c)
            guard case .warpTo(let a)? = r.nonMove.first else { return XCTFail("warp yok \(c.desc)") }
            XCTAssertEqual(r.nonMove, [.warpTo(a), .mouseDown(.right, clickCount: 1), .mouseUp(.right, clickCount: 1)], c.desc)
            XCTAssertLessThanOrEqual(dist(a, r.cursorAt(1.45)), 3, c.desc)
        }
    }

    func testScrollDirectionVelocityAndNoPointerMotion() {
        var ratios = [Double](), sums = [Double]()
        each { c in
            // Orta pinch 1.5'te kapanır; el 1.8'den itibaren (0.8 el birimi/sn) sağ-aşağı gider; 2.6'da pinch açılır.
            let r = run(one(c, 3.4,
                center: { self.off(self.base, 0.4 * max($0 - 1.8, 0), 0.8 * max($0 - 1.8, 0)) },
                pose: { Mix(.middlePinch(self.k($0, 1.5, 0.12, 2.6, 0.1))) }))
            clean(r, c)
            let ev = r.events
            guard let b = ev.firstIndex(where: { $0.action == .scrollBegan }),
                  let e = ev.firstIndex(where: { if case .scrollEnded = $0.action { return true }; return false }) else {
                return XCTFail("kaydırma yok \(c.desc)")
            }
            XCTAssertEqual(discrete(r).filter { if case .mouseDown = $0 { return true }; return false }.count, 0, c.desc)
            var sx = 0.0, sy = 0.0
            for x in ev[b...e] {
                switch x.action {
                case .moveTo: XCTFail("kaydırırken moveTo \(c.desc)")
                case .scrollChanged(let dx, let dy): sx += dx; sy += dy
                default: break
                }
            }
            XCTAssertGreaterThan(sx, 0, c.desc); XCTAssertGreaterThan(sy, 0, "el aşağı → dy>0 \(c.desc)")
            guard case .scrollEnded(let vx, let vy) = ev[e].action else { return }
            XCTAssertGreaterThan(vy, 0, c.desc); XCTAssertGreaterThan(vx, 0, c.desc)
            let expectV = 0.8 * 900.0
            ratios.append(vy / expectV)
            XCTAssertEqual(vy / expectV, 1, accuracy: 0.3, "bırakma hızı \(c.desc)")
            // Toplam kaydırma: scrollBegan'den scrollEnded'a el yer değiştirmesi × scrollGain (kare başlangıç gecikmesi payı ±25%).
            let moved = 0.8 * (ev[e].t - ev[b].t) * 900.0
            sums.append(sy / moved)
            XCTAssertEqual(sy / moved, 1, accuracy: 0.25, "toplam kaydırma \(c.desc)")
        }
        report("kaydırma bırakma hızı / beklenen", ratios); report("kaydırma toplamı / beklenen", sums)
    }

    // MARK: 7. İki el zoom

    func zoomHands(_ c: Case, endB: Double = 0.2) -> [Spec] {
        let a = Spec(center: { _ in Point(x: 0.3, y: 0.4) },
                     pose: { Mix(.indexPinch(self.k($0, 1.5, 0.15, 2.8, 0.1))) })
        let b = Spec(center: { Point(x: 0.6 + endB * SyntheticHand.minJerk(self.ramp($0, 1.9, 0.5)), y: 0.4) },
                     pose: { Mix(.indexPinch(self.k($0, 1.5, 0.15, 3.1, 0.1))) })
        return [a, b]
    }

    func testTwoHandZoom() {
        var ratios = [Double]()
        each { c in
            let r = run(frames(c, 3.8, zoomHands(c)))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [], "zoomda fare olayı \(c.desc)")
            XCTAssertEqual(r.actions.filter { $0 == .zoomBegan }.count, 1, c.desc)
            XCTAssertEqual(r.actions.filter { $0 == .zoomEnded }.count, 1, c.desc)
            // Zoom dışında ayrık eylem yok: yalnız zoomBegan/zoomEnded (kaydırma, pencere, warp, fare olayı çıkmaz).
            XCTAssertEqual(discrete(r), [.zoomBegan, .zoomEnded], c.desc)
            let sum = r.actions.reduce(0.0) { if case .zoomChanged(let m) = $1 { return $0 + m }; return $0 }
            let expect = log((0.3 + 0.2) / 0.3)
            ratios.append(sum / expect)
            XCTAssertEqual(sum / expect, 1, accuracy: 0.15, "zoom toplamı \(c.desc)")
            // Zoom sırasında imleç oynamaz.
            guard let zb = r.events.first(where: { $0.action == .zoomBegan })?.t, let ze = r.events.first(where: { $0.action == .zoomEnded })?.t else { return XCTFail("zoom yok \(c.desc)") }
            XCTAssertEqual(r.events(from: zb, to: ze).filter { if case .moveTo = $0 { return true }; return false }.count, 0, c.desc)
        }
        report("zoom toplamı / beklenen", ratios)
    }

    func testZoomIn_and_ZoomOutSign() {
        let c = Self.cases[0]
        let r = run(frames(c, 3.8, zoomHands(c, endB: -0.15)))
        let sum = r.actions.reduce(0.0) { if case .zoomChanged(let m) = $1 { return $0 + m }; return $0 }
        XCTAssertEqual(sum, log(0.15 / 0.3), accuracy: abs(log(0.15 / 0.3)) * 0.15)
        XCTAssertEqual(mouseEvents(r), [])
    }

    // MARK: 8. Yumruk / pencere tutma

    func fistHands(_ c: Case, vel: Point = .zero, release: Double = 3.0, relDur: Double = 0.3, closeDur: Double = 0.2) -> [HandFrame] {
        one(c, release + 1.0,
            center: {
                // vel: el birimi/sn; hareket 1.9'dan itibaren, bırakma bitene dek.
                let s = max(min($0, release + relDur) - 1.9, 0)
                return self.off(self.base, vel.x * s, vel.y * s)
            },
            pose: { Mix(from: .openPalm, to: .fist, self.ramp($0, 1.5, closeDur) - self.ramp($0, release, relDur)) })
    }

    func testFistGrabMoveSlowRelease() {
        each { c in
            let r = run(one(c, 4.0,
                center: { self.off(self.base, 1.0 * SyntheticHand.minJerk(self.ramp($0, 1.9, 0.5)), 0) },
                pose: { Mix(from: .openPalm, to: .fist, self.ramp($0, 1.5, 0.2) - self.ramp($0, 3.0, 0.3)) }))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [], "yumruk geçişinde tıklama \(c.desc)")
            let d = discrete(r)
            guard case .windowGrab(let g)? = d.first else { return XCTFail("grab yok \(c.desc)") }
            XCTAssertEqual(d, [.windowGrab(at: g), .windowRelease(nil)], c.desc)
            var dx = 0.0, dy = 0.0
            for a in r.actions { if case .windowMove(let x, let y) = a { dx += x; dy += y } }
            guard let rel = r.events.first(where: { if case .windowRelease = $0.action { return true }; return false }) else { return XCTFail("release yok \(c.desc)") }
            let lastCursor = r.cursorAt(rel.t)
            XCTAssertEqual(dx, lastCursor.x - g.x, accuracy: 1, c.desc)
            XCTAssertEqual(dy, lastCursor.y - g.y, accuracy: 1, c.desc)
            XCTAssertGreaterThan(dx, 100, c.desc)
        }
    }

    func testFistThrowDirections() {
        let dirs: [(String, Point, WindowCommand)] = [
            ("yukarı", Point(x: 0, y: -5), Config().throwUp), ("aşağı", Point(x: 0, y: 5), Config().throwDown),
            ("sağa", Point(x: 5, y: 0), Config().throwSide), ("sola", Point(x: -5, y: 0), Config().throwSide)]
        for (name, v, cmd) in dirs {
            each { c in
                let f = fistHands(c, vel: v, release: 2.6, relDur: 0.15)
                var cfg = Config(); cfg.throwEnabled = true   // fırlatma varsayılan kapalı; yönler açıkken sınanır
                let r = EngineHarness.run(f, config: cfg)
                clean(r, c)
                XCTAssertEqual(mouseEvents(r), [], "\(name) \(c.desc)")
                let rel = r.actions.compactMap { a -> WindowCommand?? in if case .windowRelease(let x) = a { return .some(x) }; return nil }
                XCTAssertEqual(rel.count, 1, "\(name) \(c.desc)")
                XCTAssertEqual(rel.first ?? nil, cmd, "fırlatma \(name) \(c.desc)")
            }
        }
    }

    func testFastTransitionsProduceNoClicks() {
        each { c in
            let r = run(fistHands(c, release: 2.5, relDur: 0.08, closeDur: 0.08))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [], c.desc)
        }
    }

    // MARK: 9. Kopma

    func dragFrames(_ c: Case, gap: (Double, Double), poseAfter: ((Double) -> Mix)? = nil, dur: Double = 4.5) -> [HandFrame] {
        let present: (Double) -> Bool = { $0 < gap.0 || $0 >= gap.1 }
        let spec = Spec(
            center: { self.off(self.base, 0.3 * max($0 - 1.9, 0), 0) },
            pose: { t in
                if let p = poseAfter, t >= gap.1 { return p(t) }
                return Mix(.indexPinch(self.k(t, 1.5, 0.12, 3.6, 0.1)))
            }, present: present)
        return frames(c, dur, [spec])
    }

    func testShortDropoutKeepsDrag() {
        each { c in
            for empty in [true, false] {
                var f = dragFrames(c, gap: (2.4, 2.6))
                if !empty { f = f.filter { !($0.time >= 2.4 && $0.time < 2.6) } }   // kare hiç gelmiyor
                let r = run(f)
                clean(r, c)
                XCTAssertEqual(r.events(from: 2.4, to: 2.6), [], "kopmada eylem \(c.desc)")
                XCTAssertEqual(mouseEvents(r).count, 2, c.desc)
                guard let up = r.events.first(where: { if case .mouseUp = $0.action { return true }; return false }) else { return XCTFail("up yok \(c.desc)") }
                XCTAssertGreaterThan(up.t, 3.5, "sürükleme sürmeli \(c.desc)")
            }
        }
    }

    func testLongDropoutReleasesExactlyOnce() {
        each { c in
            for empty in [true, false] {
                var f = dragFrames(c, gap: (2.4, 2.9))
                if !empty { f = f.filter { !($0.time >= 2.4 && $0.time < 2.9) } }
                let r = run(f)
                clean(r, c)
                XCTAssertEqual(mouseEvents(r), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], c.desc)
                guard let up = r.events.first(where: { if case .mouseUp = $0.action { return true }; return false }) else { return XCTFail("up yok \(c.desc)") }
                XCTAssertLessThan(up.t, 3.0, c.desc)
            }
        }
    }

    func testDisengageNeedsEngagePoseAgain() {
        each { c in
            // 1.5 sn kopma (>disengageAfter): dönüşte yumruk → 0 eylem; sonra işaret pozu (açık avuçsuz) tutulunca imleç sürer.
            let gap = (2.4, 3.9)
            let f = dragFrames(c, gap: gap, poseAfter: { $0 < 5.4 ? Mix(.fist) : Mix(.pointing) }, dur: 7.0)
            let r = run(f)
            clean(r, c)
            XCTAssertEqual(r.events(from: gap.1, to: 5.4), [], "yumrukla devreye girme \(c.desc)")
            // İşaret pozu 5.4'ten itibaren; engageHold sonrası moveTo gelmeli (el 0.3 birim/sn sağa gidiyor).
            let moves = r.events(from: 5.4, to: 7.0).filter { if case .moveTo = $0 { return true }; return false }
            XCTAssertGreaterThan(moves.count, 5, c.desc)
            XCTAssertEqual(r.events(from: 5.4, to: 5.7), [], "engageHold dolmadan hareket \(c.desc)")
        }
    }

    func testReacquireWithinDisengageContinuesPointingWithoutPalm() {
        each { c in
            let gap = (2.4, 2.9)   // 0.5 sn: dropoutGrace aşıldı, disengageAfter dolmadı
            let f = dragFrames(c, gap: gap, poseAfter: { _ in Mix(.pointing) }, dur: 5.0)
            let r = run(f)
            clean(r, c)
            let moves = r.events(from: gap.1, to: 5.0).filter { if case .moveTo = $0 { return true }; return false }
            XCTAssertGreaterThan(moves.count, 5, "avuç tutmadan pointing \(c.desc)")
        }
    }

    // MARK: 10. reset()

    func testResetClosesWhateverIsOpen() {
        let c = Self.cases[1]
        // sürükleme (basılı tutma)
        var e = GestureEngine()
        _ = EngineHarness.run(one(c, 4, center: { _ in self.base }, pose: { Mix(.indexPinch(self.k($0, 1.5, 0.12, 3.5, 0.1))) }),
                              finish: false, stopAfter: 2.6, engine: e)
        XCTAssertEqual(e.reset(), [.mouseUp(.left, clickCount: 1)]); XCTAssertEqual(e.reset(), [])
        // kaydırma
        e = GestureEngine()
        _ = EngineHarness.run(one(c, 4,
            center: { self.off(self.base, 0, 0.8 * max($0 - 1.8, 0)) },
            pose: { Mix(.middlePinch(self.k($0, 1.5, 0.12, 3.5, 0.1))) }), finish: false, stopAfter: 2.4, engine: e)
        XCTAssertEqual(e.reset(), [.scrollEnded(vx: 0, vy: 0)]); XCTAssertEqual(e.reset(), [])
        // zoom
        e = GestureEngine()
        _ = EngineHarness.run(frames(c, 3.8, zoomHands(c)), finish: false, stopAfter: 2.3, engine: e)
        XCTAssertEqual(e.reset(), [.zoomEnded]); XCTAssertEqual(e.reset(), [])
        // pencere tutma
        e = GestureEngine()
        _ = EngineHarness.run(fistHands(c), finish: false, stopAfter: 2.4, engine: e)
        XCTAssertEqual(e.reset(), [.windowRelease(nil)]); XCTAssertEqual(e.reset(), [])
        // karar öncesi pinch: olay yok
        e = GestureEngine()
        _ = EngineHarness.run(clickFrames(c), finish: false, stopAfter: 1.8, engine: e)
        XCTAssertEqual(e.reset(), []); XCTAssertEqual(e.reset(), [])
    }

    func testResetThenNeedsEngageAgain() {
        let c = Self.cases[0]
        let e = GestureEngine()
        let f = one(c, 3, center: { _ in self.base }, pose: { _ in Mix(.openPalm) })
        _ = EngineHarness.run(f, finish: false, stopAfter: 1.0, engine: e)
        _ = e.reset()
        let o = e.process(HandFrame(time: 1.1, aspect: Self.aspect, hands: f[0].hands),
                          context: PointerContext(cursor: EngineHarness.start, screen: EngineHarness.screen))
        XCTAssertEqual(o.actions, [])
        XCTAssertEqual(o.hud.hands[0].mode, .engaging)
    }

    // MARK: 11. Yanlış tetikleme

    func testSixtySecondsOfOpenPalmWanderingIsSilent() {
        for fps in [30.0, 60.0] {
            for seed in [UInt64(1), 2, 3] {
                var rng = SplitMix64(seed: seed + 100)
                let ph = (0..<4).map { _ in rng.uniform() * 6.28 }
                let c = Case(fps: fps, noise: 0.0025, seed: seed)
                let f = one(c, 60, center: { t in
                    Point(x: 0.5 + 0.12 * sin(0.31 * t + ph[0]) + 0.05 * sin(0.77 * t + ph[1]),
                          y: 0.5 + 0.10 * sin(0.23 * t + ph[2]) + 0.04 * sin(0.61 * t + ph[3]))
                }, pose: { _ in Mix(.openPalm) })
                let r = run(f)
                clean(r, c)
                XCTAssertEqual(r.nonMove, [], c.desc)
                XCTAssertGreaterThan(r.actions.count, 1000, c.desc)
            }
        }
    }

    /// `indexPinch(k)` için pinchIndex'in verilen değeri aldığı k (ikili arama, gürültüsüz).
    func kFor(pinch target: Double) -> Double {
        var lo = 0.0, hi = 1.0
        for _ in 0..<50 {
            let mid = (lo + hi) / 2
            let o = SyntheticHand.observation(center: base, scale: Self.scale, pose: .indexPinch(mid), aspect: Self.aspect)
            let d = HandFeatures(o, aspect: Self.aspect, config: Config()).pinchIndex
            if d > target { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }

    func testPinchOscillatingAroundThresholdsClicksAtMostOnce() {
        let cfg = Config()
        let kEnter = kFor(pinch: cfg.pinchEnter), kExit = kFor(pinch: cfg.pinchExit)
        for (name, k0, startOpen) in [("enter", kEnter, true), ("exit", kExit, false)] {
            each { c in
                let f = one(c, 6, center: { _ in self.base }, pose: { t in
                    if t < 1.2 { return Mix(.openPalm) }
                    if startOpen { return Mix(.indexPinch((k0 + 0.04 * sin(t * 2 * .pi * 3.1)) * self.ramp(t, 1.2, 0.2))) }
                    // tam kapalı başla (onaylı pinch), sonra eşiğe in ve çevresinde salın
                    let m = 1 - (1 - k0) * self.ramp(t, 2.0, 0.3)
                    return Mix(.indexPinch(t < 2.0 ? self.ramp(t, 1.2, 0.2) : m + 0.05 * sin(t * 2 * .pi * 3.1) * self.ramp(t, 2.3, 0.1)))
                })
                let r = run(f)
                clean(r, c)
                let downs = mouseEvents(r).filter { if case .mouseDown = $0 { return true }; return false }.count
                XCTAssertLessThanOrEqual(downs, 1, "\(name) \(c.desc)")
            }
        }
    }

    // MARK: 12. Bağımsız inceleme düzeltmeleri

    func count(_ r: EngineRun, _ pred: (Action) -> Bool) -> Int { r.actions.filter(pred).count }
    func moveCount(_ r: EngineRun, from: Double = 0, to: Double = .infinity) -> Int {
        r.events(from: from, to: to).filter { if case .moveTo = $0 { return true }; return false }.count
    }
    func isGrab(_ a: Action) -> Bool { if case .windowGrab = a { return true }; return false }
    func isRelease(_ a: Action) -> Bool { if case .windowRelease = a { return true }; return false }
    func scrollSum(_ r: EngineRun) -> Point {
        r.actions.reduce(Point.zero) { if case .scrollChanged(let dx, let dy) = $1 { return Point(x: $0.x + dx, y: $0.y + dy) }; return $0 }
    }

    /// B1: iki el çaprazlanırken birincil el kimliği takas olmaz; sürükleme kesintisiz.
    func testCrossingHandsKeepPrimaryDrag() {
        // Gürültüsüz izler (30 ve 60 fps): kesişme anında iki avuç gürültü SD'sinden yakın; sabit hız öngörüsü yalnız temiz izde ayırır.
        for c in Self.cases.prefix(2) {
            let a = Spec(center: { Point(x: 0.35 + 0.3 * self.ramp($0, 2.0, 1.5), y: 0.5) },
                         pose: { Mix(.indexPinch(self.k($0, 1.5, 0.12, 4.0, 0.1))) })
            let b = Spec(center: { Point(x: 0.65 - 0.3 * self.ramp($0, 2.0, 1.5), y: 0.504) }, pose: { _ in Mix(.openPalm) })
            let r = run(frames(c, 4.6, [a, b]))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], c.desc)
            guard let up = r.events.first(where: { if case .mouseUp = $0.action { return true }; return false }) else { return XCTFail("up yok \(c.desc)") }
            XCTAssertGreaterThan(up.t, 3.9, "sürükleme kesilmemeli \(c.desc)")
            XCTAssertGreaterThan(r.cursorAt(3.9).x - r.cursorAt(2.3).x, 150, "sürükleme sürmeli \(c.desc)")
        }
    }

    /// B1/B2: birincil el kaybolup uzakta el belirince tuş bırakılır, yeni el devreden çıkmadan imleç oynatmaz.
    func testFarHandAppearingDoesNotInheritPrimary() {
        each { c in
            for (name, pose) in [("işaret", Mix(.pointing)), ("açık avuç", Mix(.openPalm))] {
                let a = Spec(center: { self.off(self.base, 0.3 * max($0 - 1.9, 0), 0) },
                             pose: { Mix(.indexPinch(self.k($0, 1.5, 0.12, 3.6, 0.1))) }, present: { $0 < 2.4 })
                let b = Spec(center: { _ in Point(x: 0.8, y: 0.3) }, pose: { _ in pose }, present: { $0 >= 2.5 })
                let r = run(frames(c, 5.0, [a, b]))
                clean(r, c)
                XCTAssertEqual(mouseEvents(r), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], "\(name) \(c.desc)")
                guard let up = r.events.first(where: { if case .mouseUp = $0.action { return true }; return false }) else { return XCTFail("up yok \(c.desc)") }
                XCTAssertLessThan(up.t, 2.8, "\(name) \(c.desc)")
                // Yeni el, eski birincil devreden çıkana (kayıp 2.4 + disengageAfter 0.8 = 3.2) kadar imleci oynatmaz;
                // devreye girme pozu (açık avuç ya da işaret) hazırsa hemen ardından devralır.
                XCTAssertEqual(moveCount(r, from: 2.5, to: 3.1), 0, "\(name) \(c.desc)")
                XCTAssertGreaterThan(moveCount(r, from: 3.3), 5, "\(name) \(c.desc)")
            }
        }
    }

    /// B3: yinelenen ve geri giden zaman damgası kaydırma toplamını değiştirmez.
    func testDuplicateAndBackwardTimestampsDoNotChangeScrollSum() {
        each { c in
            let base = frames(c, 3.4, [Spec(
                center: { self.off(self.base, 0.4 * max($0 - 1.8, 0), 0.8 * max($0 - 1.8, 0)) },
                pose: { Mix(.middlePinch(self.k($0, 1.5, 0.12, 2.6, 0.1))) })])
            var dup = [HandFrame](), back = [HandFrame]()
            for (i, f) in base.enumerated() {
                dup += [f, f]
                back.append(f)
                if i > 0 { back.append(base[i - 1]) }
            }
            let ref = scrollSum(run(base)).y
            XCTAssertGreaterThan(ref, 200, c.desc)
            let rd = run(dup), rb = run(back)
            clean(rd, c); clean(rb, c)
            XCTAssertEqual(scrollSum(rd).y / ref, 1, accuracy: 0.1, "yinelenen \(c.desc)")
            XCTAssertEqual(scrollSum(rb).y / ref, 1, accuracy: 0.1, "geri giden \(c.desc)")
        }
    }

    /// B4: yüzük + serçe kıvrıkken işaret pinch'i tıklar (`pinchTapClicks = true`).
    func testIndexPinchWithRingAndLittleCurledClicks() {
        each { c in
            let r = runPinchClicks(one(c, 2.8, center: { _ in self.base }, pose: { t in
                let pinch = self.k(t, 1.5, 0.12, 1.9, 0.1)
                return Mix(.indexPinchRL(pinch: pinch, ringLittle: self.ramp(t, 1.0, 0.2)))
            }))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], c.desc)
        }
    }

    /// B5: pinch'ten yumruğa geçerken el hareket etse de fare tuşu basılmaz, pencere tutulur.
    func testPinchToFistWhileMovingGrabsWithoutMouseDown() {
        each { c in
            let r = run(one(c, 3.0,
                // El, yüzük/serçe eşiğin altına inince (≈1.87) hareket eder: sürükleme kararı yumruk ihtimaline denk gelir.
                center: { self.off(self.base, 2.0 * max($0 - 1.9, 0), 0) },
                pose: { t in
                    t < 1.7 ? Mix(.indexPinch(self.ramp(t, 1.5, 0.12))) : Mix(from: .indexPinch(1), to: .fist, self.ramp(t, 1.7, 0.25))
                }))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [], c.desc)
            XCTAssertEqual(count(r, isGrab), 1, c.desc)
        }
    }

    /// B6: tutma sırasında tek karelik gürültülü açılma pencereyi bırakmaz; gerçek açılma bir kez bırakır.
    func testSingleNoisyOpenFrameDoesNotReleaseWindow() {
        each { c in
            let r = run(one(c, 4.2, center: { _ in self.base }, pose: { t in
                if abs(t - 2.5) < 1e-6 { return Mix(.openPalm) }
                return Mix(from: .openPalm, to: .fist, self.ramp(t, 1.5, 0.2) - self.ramp(t, 3.2, 0.3))
            }))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [], c.desc)
            XCTAssertEqual(count(r, isGrab), 1, c.desc)
            XCTAssertEqual(count(r, isRelease), 1, c.desc)
            guard let rel = r.events.first(where: { isRelease($0.action) }) else { return XCTFail("release yok \(c.desc)") }
            XCTAssertGreaterThan(rel.t, 3.2, c.desc)
        }
    }

    /// B6: onay beklerken de pencere hareketi sürer; fırlatma hızı onay öncesi pencereden ölçülür
    /// (el açılırken durursa bile tepe hız kaybolmaz).
    func testThrowSpeedSurvivesReleaseConfirmDelay() {
        each { c in
            var cfg = Config(); cfg.throwEnabled = true   // fırlatma varsayılan kapalı
            let r = EngineHarness.run(one(c, 4.0,
                center: { self.off(self.base, 5.0 * (max(min($0, 2.6) - 1.9, 0)), 0) },
                pose: { Mix(from: .openPalm, to: .fist, self.ramp($0, 1.5, 0.2) - self.ramp($0, 2.6, 0.15)) }), config: cfg)
            clean(r, c)
            let rel = r.actions.compactMap { a -> WindowCommand?? in if case .windowRelease(let x) = a { return .some(x) }; return nil }
            XCTAssertEqual(rel.count, 1, c.desc)
            XCTAssertEqual(rel.first ?? nil, cfg.throwSide, c.desc)
        }
    }

    /// B7: ölçeği `minHandScale` altındaki (çok uzak / hatalı) el hiçbir eylem üretmez.
    func testTinyHandProducesNoActions() {
        each { c in
            let tiny = Config().minHandScale * 0.4
            let f = frames(c, 4, [Spec(center: { self.off(self.base, 1.5 * sin($0 * 2), 0.8 * cos($0 * 1.3)) }, scale: { _ in tiny })])
            XCTAssertEqual(run(f).actions, [], c.desc)
        }
    }

    /// B8: iz budanınca HUD doğru eli gösterir (eski indeksle kayma yok).
    func testHudStaysCorrectWhenStaleTrackIsPruned() {
        each { c in
            let x = Spec(center: { _ in Point(x: 0.2, y: 0.5) }, present: { $0 < 0.2 })
            let a = Spec(center: { _ in Point(x: 0.7, y: 0.5) }, present: { $0 >= 0.1 })
            let r = run(frames(c, 1.2, [x, a]))
            for (t, m) in r.modes where t >= 0.25 { XCTAssertNotEqual(m.first, .idle, "t=\(t) \(c.desc)") }
            XCTAssertGreaterThan(moveCount(r), 5, c.desc)
        }
    }

    /// B11: pinch sırasında tek kare kaybolan/geçersiz el köprülenir (karar öncesi pinch ve sürükleme).
    func testSingleLostFrameDuringPinchIsBridged() {
        each { c in
            for lostAt in [1.7, 2.8] {   // 1.7: basılı karar öncesi, 2.8: sürükleme
                let spec = Spec(center: { self.off(self.base, 0.3 * max($0 - 2.2, 0), 0) },
                                pose: { Mix(.indexPinch(self.k($0, 1.5, 0.12, 3.3, 0.1))) }, present: { abs($0 - lostAt) > 1e-6 })
                let lost = run(frames(c, 4.0, [spec]))
                clean(lost, c)
                let ref = run(frames(c, 4.0, [Spec(center: spec.center, pose: spec.pose)]))
                XCTAssertEqual(mouseEvents(lost), mouseEvents(ref), "kayıp \(lostAt) \(c.desc)")
                // Aynı kare düşük güvenle (geçersiz el) gelirse de aynı.
                var inv = frames(c, 4.0, [Spec(center: spec.center, pose: spec.pose)])
                for i in inv.indices where abs(inv[i].time - lostAt) < 1e-6 {
                    for h in inv[i].hands.indices { inv[i].hands[h].confidences = Array(repeating: 0, count: 21) }
                }
                let ri = run(inv)
                clean(ri, c)
                XCTAssertEqual(mouseEvents(ri), mouseEvents(ref), "geçersiz \(lostAt) \(c.desc)")
            }
        }
    }

    /// B10: pencere, yumruk kapanırken kayan imleçte değil, kapanma başlamadan önceki konumda tutulur.
    func testGrabUsesPositionBeforeFistClosing() {
        each { c in
            let r = run(one(c, 3.0, center: { self.off(self.base, 2.0 * max($0 - 1.5, 0), 0) },
                            pose: { Mix(from: .openPalm, to: .fist, self.ramp($0, 1.5, 0.3)) }))
            clean(r, c)
            guard let gi = r.events.first(where: { isGrab($0.action) }), case .windowGrab(let g) = gi.action else { return XCTFail("grab yok \(c.desc)") }
            XCTAssertGreaterThan(r.cursorAt(gi.t).x - g.x, 40, "kapanırken kayan konum kullanılmamalı \(c.desc)")
        }
    }

    /// Kusur A: yüzük+serçe uzun süredir kıvrıkken (fistLikeSince eski) yumruk, hareketin başındaki değil yumruk öncesi son konumda tutar.
    func testGrabWithRingLittleAlreadyCurledUsesRecentPosition() {
        each { c in
            let r = run(one(c, 5.0,
                center: { self.off(self.base, 3.0 * SyntheticHand.minJerk(self.ramp($0, 2.2, 0.8)), 0) },
                pose: { t in
                    if t < 0.6 { return Mix(.openPalm) }
                    if t < 3.8 { return Mix(.indexPinchRL(pinch: 0, ringLittle: self.ramp(t, 0.6, 0.1))) }
                    return Mix(from: .indexPinchRL(pinch: 0, ringLittle: 1), to: .fist, self.ramp(t, 3.8, 0.2))
                }))
            clean(r, c)
            guard let gi = r.events.first(where: { isGrab($0.action) }), case .windowGrab(let g) = gi.action else { return XCTFail("grab yok \(c.desc)") }
            XCTAssertGreaterThan(r.cursorAt(3.7).x - r.cursorAt(2.0).x, 300, "imleç belirgin gitmeli \(c.desc)")
            XCTAssertLessThan(dist(g, r.cursorAt(3.7)), 40, "yumruk öncesi son konum \(c.desc)")
        }
    }

    /// Kusur B: 1e-5 sn aralıklı iki kare öngörü hızını şişirip birincil eli reddettirmez.
    func testNearlyIdenticalTimestampsKeepPrimaryTrack() {
        each { c in
            var f = one(c, 3.0, center: { self.off(self.base, 0.5 * $0, 0) }, pose: { _ in Mix(.openPalm) })
            guard let i = f.firstIndex(where: { $0.time >= 1.2 }) else { return XCTFail("kare yok") }
            var extra = f[i]
            extra.time += 1e-5
            for h in extra.hands.indices { for j in extra.hands[h].points.indices { extra.hands[h].points[j].x += 0.002 } }
            f.insert(extra, at: i + 1)
            let r = run(f)
            clean(r, c)
            XCTAssertGreaterThan(moveCount(r, from: 1.6, to: 3.0), 20, "birincil el kaybolmamalı \(c.desc)")
        }
    }

    // MARK: 13. Gerçek el pozu: işaret parmağı, dokunma = tık, sağlam geçerlilik

    func isLeftDown(_ a: Action) -> Bool { if case .mouseDown(.left, _) = a { return true }; return false }
    func isDown(_ a: Action) -> Bool { if case .mouseDown = a { return true }; return false }
    func isUp(_ a: Action) -> Bool { if case .mouseUp = a { return true }; return false }

    /// Açık avuç olmadan, işaret pozuyla devreye girer (engageHold ≈ 0.35 sn).
    func testEngagesWithPointingPoseWithoutOpenPalm() {
        each { c in
            let r = run(one(c, 2, center: { _ in self.base }, pose: { _ in Mix(.pointing) }))
            guard let first = r.events.first(where: { if case .moveTo = $0.action { return true }; return false }) else {
                return XCTFail("devreye girmedi \(c.desc)")
            }
            XCTAssertEqual(first.t, 0.35, accuracy: 0.05, c.desc)
            XCTAssertEqual(r.nonMove, [], c.desc)
        }
    }

    /// İşaret pozunda dokunuş (hızlı dip + dönüş) = tek sol tık, dönüş anında, dip öncesi imleç konumunda.
    func testPointingTapIsSingleClick() {
        each { c in
            let t0 = 1.6
            let r = run(one(c, 3, center: { _ in self.base }, pose: { Mix(.pointingDip(self.trap($0, t0))) }))
            clean(r, c)
            guard case .warpTo(let a)? = r.nonMove.first else { return XCTFail("tık yok \(c.desc)") }
            XCTAssertEqual(r.nonMove, [.warpTo(a), .mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], c.desc)
            guard let down = r.events.first(where: { self.isDown($0.action) }) else { return XCTFail("down yok \(c.desc)") }
            XCTAssertEqual(down.t, t0 + 0.15, accuracy: 0.12, "tık dönüş anında \(c.desc)")
            XCTAssertLessThanOrEqual(dist(a, r.cursorAt(t0 - 0.05)), 6, "dip öncesi konum (gürültülü imleç ±birkaç pt) \(c.desc)")
        }
    }

    /// İki hızlı dokunuş (0.25 sn arayla) çift tık; yavaş ikinci dokunuş tek tık.
    func testTwoFastTapsAreDoubleClick() {
        each { c in
            func taps(_ t2: Double) -> [HandFrame] {
                one(c, t2 + 1.2, center: { _ in self.base }, pose: { Mix(.pointingDip(self.trap($0, 1.6) + self.trap($0, t2))) })
            }
            let fast = run(taps(1.85)); clean(fast, c)
            XCTAssertEqual(mouseEvents(fast), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1),
                                               .mouseDown(.left, clickCount: 2), .mouseUp(.left, clickCount: 2)], c.desc)
            let slow = run(taps(2.6)); clean(slow, c)
            XCTAssertEqual(mouseEvents(slow), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1),
                                               .mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], c.desc)
        }
    }

    /// Yavaş taban kayması (dip değil) ve dönmeyen dip (parmak kıvrılıp kaldı) tık üretmez.
    func testSlowDriftAndNonReturningDipMakeNoClick() {
        each { c in
            let slow = run(one(c, 4, center: { _ in self.base }, pose: { t in
                Mix(.pointingDip(self.ramp(t, 1.5, 0.8) - self.ramp(t, 2.6, 0.8))) }))
            clean(slow, c)
            XCTAssertEqual(mouseEvents(slow), [], "yavaş kayma \(c.desc)")
            let stuck = run(one(c, 4, center: { _ in self.base }, pose: { t in
                Mix(.pointingDip(self.ramp(t, 1.6, 0.05) - self.ramp(t, 2.8, 0.6))) }))   // 1.2 sn dipte
            clean(stuck, c)
            XCTAssertEqual(mouseEvents(stuck), [], "dönmeyen dip \(c.desc)")
            XCTAssertGreaterThan(moveCount(stuck, from: 3.6), 5, "dip bitince imleç akmalı \(c.desc)")
        }
    }

    /// El hızlı hareket ederken parmak oynaması dokunma sayılmaz; işaret ucu güvensizken de sayılmaz.
    func testTapIgnoredWhileMovingOrWithUnreliableIndexTip() {
        each { c in
            let moving = run(one(c, 3, center: { self.off(self.base, 2.0 * max($0 - 1.0, 0), 0) },
                                 pose: { Mix(.pointingDip(self.trap($0, 1.6) + self.trap($0, 1.9) + self.trap($0, 2.2))) }))
            clean(moving, c)
            XCTAssertEqual(mouseEvents(moving), [], "hareket halinde \(c.desc)")
            XCTAssertGreaterThan(moveCount(moving, from: 1.5, to: 2.5), 15, c.desc)
            let still = one(c, 3, center: { _ in self.base }, pose: { Mix(.pointingDip(self.trap($0, 1.6))) })
            let blind = run(lowConf(still, [.indexTip], from: 1.5, to: 2.0))
            clean(blind, c)
            XCTAssertEqual(mouseEvents(blind), [], "işaret ucu güvensiz \(c.desc)")
        }
    }

    /// Rahat el (pinch ≈ 0.25 / 0.25, parmaklar açık) 5 sn hiçbir olay üretmez (imleç hariç).
    func testRelaxedHandIsSilentForFiveSeconds() {
        each { c in
            let r = run(one(c, 5, center: { self.off(self.base, 0.3 * sin($0), 0.2 * cos($0 * 0.7)) }, pose: { _ in Mix(.relaxed) }))
            clean(r, c)
            XCTAssertEqual(r.nonMove, [], c.desc)
            XCTAssertGreaterThan(moveCount(r), 100, "el devrede olmalı \(c.desc)")
        }
    }

    /// İşaret pozunda pinch-tut-sürükle: pencere tutma (yumruk) olmaz, fare tuşu dengeli.
    func testPointingPosePinchDragNeverGrabsWindow() {
        each { c in
            let r = run(one(c, 4,
                center: { self.off(self.base, 0.8 * SyntheticHand.minJerk(self.ramp($0, 2.2, 0.6)), 0) },
                pose: { Mix(.pointingPinch(self.k($0, 1.5, 0.12, 3.2, 0.1))) }))
            clean(r, c)
            XCTAssertEqual(count(r, isGrab), 0, c.desc)
            XCTAssertEqual(count(r, isRelease), 0, c.desc)
            XCTAssertEqual(mouseEvents(r), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], c.desc)
        }
    }

    /// Kısa işaret pinch'i varsayılanda tıklamaz (yalnız sürükleme başlatır); karar öncesi bırakma olaysızdır.
    func testShortIndexPinchDoesNotClickByDefault() {
        each { c in
            let r = run(clickFrames(c))
            clean(r, c)
            XCTAssertEqual(r.nonMove, [], c.desc)
            XCTAssertFalse(Config().pinchTapClicks)
        }
    }

    /// Kıvrık parmak uçları (örtülü, düşük güven) elin geçerliliğini bozmaz; imleç akar, olay yok.
    func testOccludedFingertipsKeepHandValidAndCursorFlowing() {
        each { c in
            let f = one(c, 4, center: { self.off(self.base, 0.5 * $0, 0) }, pose: { _ in Mix(.pointing) })
            let r = EngineHarness.run(lowConf(f, [.thumbTip, .middleTip, .ringTip, .littleTip], from: 1.0, to: 3.5))
            clean(r, c)
            XCTAssertEqual(r.nonMove, [], c.desc)
            XCTAssertGreaterThan(moveCount(r, from: 1.2, to: 3.4), Int(2.1 * c.fps * 0.9), "her karede imleç \(c.desc)")
            for (t, m) in r.modes where t >= 0.5 && t < 3.5 { XCTAssertEqual(m, [.pointing], "t=\(t) \(c.desc)") }
        }
    }

    /// Bilek güvensiz (ve konumu bozuk) olsa da el geçerli kalır, imleç sıçramaz.
    func testLowConfidenceWristDoesNotJumpCursor() {
        each { c in
            var f = one(c, 4, center: { self.off(self.base, 0.5 * $0, 0) }, pose: { _ in Mix(.pointing) })
            for i in f.indices where f[i].time >= 1.5 && f[i].time < 2.5 {
                f[i].hands[0].confidences[Joint.wrist.rawValue] = 0.1
                f[i].hands[0].points[Joint.wrist.rawValue].y += 0.25   // bozuk bilek konumu
            }
            let r = run(f)
            clean(r, c)
            XCTAssertEqual(EngineHarness.violations(r.actions, maxJump: 40), [], c.desc)
            XCTAssertEqual(r.nonMove, [], c.desc)
            XCTAssertGreaterThan(moveCount(r, from: 1.6, to: 2.4), Int(0.8 * c.fps * 0.9), "bilek kaybında imleç akmalı \(c.desc)")
        }
    }

    // MARK: 14. İnceleme düzeltmeleri (istenmeyen tık yolları)

    /// Eklemin (güvensiz) konumunu başka eklemin konumuna taşır (bozuk ham okuma).
    func moveJoint(_ f: [HandFrame], _ j: Joint, to target: Joint, from: Double, to end: Double) -> [HandFrame] {
        var out = f
        for i in out.indices where out[i].time >= from - 1e-9 && out[i].time < end - 1e-9 {
            for h in out[i].hands.indices { out[i].hands[h].points[j.rawValue] = out[i].hands[h].points[target.rawValue] }
        }
        return out
    }
    func isScroll(_ a: Action) -> Bool { if case .scrollBegan = a { return true }; return false }
    func isRightDown(_ a: Action) -> Bool { if case .mouseDown(.right, _) = a { return true }; return false }

    /// B1a: ilk karede güvensiz (örtülü) orta/yüzük/serçe uçları ham okunmaz; ham konumları başparmağa değse bile sağ tık/kaydırma çıkmaz.
    func testOccludedTipsTouchingThumbAtEntryProduceNoEvents() {
        each { c in
            var f = one(c, 3.5, center: { self.off(self.base, 0.3 * $0, 0) }, pose: { _ in Mix(.pointing) })
            for j in [Joint.middleTip, .ringTip, .littleTip] { f = moveJoint(f, j, to: .thumbTip, from: 0, to: 9) }
            let r = run(lowConf(f, [.middleTip, .ringTip, .littleTip], from: 0, to: 9))
            clean(r, c)
            XCTAssertEqual(r.nonMove, [], "olay çıkmamalı \(c.desc)")
            XCTAssertGreaterThan(moveCount(r, from: 0.6, to: 3.4), Int(2.8 * c.fps * 0.9), "devreye girip imleç akmalı \(c.desc)")
        }
    }

    /// B1b/c: pinch kapalı (0.05) ya da bant içi (0.15) kadraja giren el devreye girmez; pinch açılınca girer ve olay çıkmaz.
    func testHandEnteringWithClosedPinchDoesNotEngageUntilOpened() {
        let cfg = Config()
        let kBand = kFor(pinch: 0.15), kClosed = kFor(pinch: 0.05)
        XCTAssertGreaterThan(0.15, cfg.pinchEnter); XCTAssertLessThan(0.15, cfg.pinchExit)
        each { c in
            for (name, kk) in [("kapalı 0.05", kClosed), ("bant 0.15", kBand)] {
                let r = run(one(c, 4, center: { _ in self.base }, pose: { t in Mix(.indexPinch(kk * (1 - self.ramp(t, 2.0, 0.3)))) }))
                clean(r, c)
                XCTAssertEqual(moveCount(r, from: 0, to: 2.1), 0, "\(name) devreye girmemeli \(c.desc)")
                XCTAssertGreaterThan(moveCount(r, from: 2.8), 5, "\(name) açılınca girmeli \(c.desc)")
                XCTAssertEqual(r.nonMove, [], "\(name) olay yok \(c.desc)")
            }
        }
    }

    /// B2: sürükleme bitince işaret 1.1 → 2.0 → 1.6 gevşemesi (dip + dönüş) tık üretmez; bloktan sonra gerçek dokunuş tıklar.
    func testRelaxAfterDragEndMakesNoClickButLaterTapDoes() {
        each { c in
            let r = run(one(c, 5, center: { _ in self.base }, pose: { t in
                if t < 3.0 { return Mix(.pointingPinch(self.k(t, 1.5, 0.12, 99, 0.1))) }
                if t < 3.15 { return Mix(from: .pointingPinch(1), to: .pointingDip(-0.6), self.ramp(t, 3.0, 0.15)) }
                let x = -0.6 + 1.6 * self.ramp(t, 3.2, 0.1) - 1.0 * self.ramp(t, 3.3, 0.1)
                return Mix(.pointingDip(x + self.trap(t, 4.2)))
            }))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1),
                                            .mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], c.desc)
            guard let last = r.events.last(where: { self.isDown($0.action) }) else { return XCTFail("tık yok \(c.desc)") }
            XCTAssertGreaterThan(last.t, 4.2, "ikinci tık gerçek dokunuş \(c.desc)")
        }
    }

    /// B2: yumruk açılıp gevşeyince (aşım + düşüş) tık üretmez.
    func testRelaxAfterFistReleaseMakesNoClick() {
        each { c in
            let r = run(one(c, 5, center: { _ in self.base }, pose: { t in
                if t < 3.0 { return Mix(from: .openPalm, to: .fist, self.ramp(t, 1.5, 0.2)) }
                if t < 3.12 { return Mix(from: .fist, to: .pointingDip(-0.6), self.ramp(t, 3.0, 0.12)) }
                return Mix(.pointingDip(-0.6 + 1.6 * self.ramp(t, 3.25, 0.1) - 1.0 * self.ramp(t, 3.35, 0.1)))
            }))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [], c.desc)
            XCTAssertEqual(count(r, isRelease), 1, c.desc)
        }
    }

    /// B4: orta pinch basılıyken başparmak ucu 1 sn güvensiz → sağ tık/fare olayı yok; sol pinch sürüklemede dengeli down/up.
    func testUnmeasuredThumbIsNotAReleaseTap() {
        each { c in
            let mid = one(c, 4.5, center: { _ in self.base }, pose: { Mix(.middlePinch(self.k($0, 1.5, 0.12, 3.5, 0.1))) })
            let rm = run(lowConf(mid, [.thumbTip], from: 2.0, to: 3.0))
            clean(rm, c)
            XCTAssertEqual(mouseEvents(rm), [], "orta pinch \(c.desc)")
            XCTAssertEqual(count(rm, isScroll), 0, c.desc)
            let idx = one(c, 4.5, center: { _ in self.base }, pose: { Mix(.indexPinch(self.k($0, 1.5, 0.12, 3.5, 0.1))) })
            let ri = run(lowConf(idx, [.thumbTip], from: 2.0, to: 3.0))
            clean(ri, c)
            XCTAssertEqual(mouseEvents(ri), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1)], "sol pinch \(c.desc)")
        }
    }

    /// B5: kapanma adayı ölçülmüş kareyle başlayıp uç güveni düşerse onay tutulan değerle tamamlanmaz (pinch kapanmaz).
    func testPinchConfirmNeedsMeasuredFeature() {
        each { c in
            let f = one(c, 3, center: { _ in self.base }, pose: { Mix(.indexPinch(self.k($0, 1.5, 0.12, 99, 0.1))) })
            guard let first = f.first(where: { fr in
                HandFeatures(fr.hands[0], aspect: fr.aspect, config: Config()).pinchIndex < Config().pinchEnter })
            else { return XCTFail("pinch yok \(c.desc)") }
            let r = run(lowConf(f, [.thumbTip], from: first.time + 0.5 / c.fps, to: 9))
            clean(r, c)
            XCTAssertEqual(r.nonMove, [], c.desc)
            for (t, m) in r.modes { XCTAssertNotEqual(m.first, .pressing, "t=\(t) \(c.desc)") }
        }
    }

    /// B6: hızlı hareket sırasında parmak oynaması imleci dondurmaz (kesintisiz moveTo) ve tık üretmez.
    func testFastMotionDipDoesNotFreezeCursor() {
        each { c in
            let r = run(one(c, 3, center: { self.off(self.base, 2.0 * max($0 - 1.0, 0), 0) },
                            pose: { Mix(.pointingDip(self.trap($0, 1.6) + self.trap($0, 1.9) + self.trap($0, 2.2))) }))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [], c.desc)
            let ts = r.events.filter { if case .moveTo = $0.action { return true }; return false }.map(\.t).filter { $0 >= 1.5 && $0 <= 2.6 }
            let gap = zip(ts.dropFirst(), ts).map { $0 - $1 }.max() ?? 99
            XCTAssertLessThanOrEqual(gap, 2.01 / c.fps, "imleç donmamalı \(c.desc)")
        }
    }

    /// B8: pencere tutarken dört uç 1 sn güvensizse (nötr değer) tutma sürer; uçlar görünür ve el açılınca bırakılır.
    func testGrabSurvivesUnmeasuredTipsAndReleasesWhenVisibleOpen() {
        each { c in
            let f = one(c, 5, center: { _ in self.base }, pose: { Mix(from: .openPalm, to: .fist, self.ramp($0, 1.5, 0.2) - self.ramp($0, 3.8, 0.3)) })
            let r = run(lowConf(f, [.indexTip, .middleTip, .ringTip, .littleTip], from: 2.2, to: 3.4))
            clean(r, c)
            XCTAssertEqual(count(r, isGrab), 1, c.desc)
            guard let rel = r.events.first(where: { isRelease($0.action) }) else { return XCTFail("release yok \(c.desc)") }
            XCTAssertGreaterThan(rel.t, 3.8, "güvensiz uçlar bırakma sayılmamalı \(c.desc)")
        }
    }

    /// Ek: 0.2 sn arayla iki dokunuş = clickCount 1 sonra 2.
    func testTwoTapsTwoTenthsApartAreDoubleClick() {
        each { c in
            let r = run(one(c, 3.2, center: { _ in self.base }, pose: {
                Mix(.pointingDip(self.trap($0, 1.6, up: 0.05, hold: 0.03, down: 0.05) + self.trap($0, 1.8, up: 0.05, hold: 0.03, down: 0.05))) }))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [.mouseDown(.left, clickCount: 1), .mouseUp(.left, clickCount: 1),
                                            .mouseDown(.left, clickCount: 2), .mouseUp(.left, clickCount: 2)], c.desc)
        }
    }

    /// Ek: ikincil el dokunursa tık yok (yalnız birincil el dokunması sayılır).
    func testSecondaryHandTapMakesNoClick() {
        each { c in
            let a = Spec(center: { _ in Point(x: 0.3, y: 0.5) }, pose: { _ in Mix(.pointing) })
            let b = Spec(center: { _ in Point(x: 0.7, y: 0.5) }, pose: { Mix(.pointingDip(self.trap($0, 1.6) + self.trap($0, 2.0))) })
            let r = run(frames(c, 3, [a, b]))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [], c.desc)
        }
    }

    /// Ek: `featureHoldMax` dolup işaret kıvrımı nötre düştüğü anda (ve sonrasında) tık yok.
    func testIndexCurlGoingNeutralAfterHoldMakesNoClick() {
        each { c in
            let f = one(c, 3.5, center: { _ in self.base }, pose: { _ in Mix(.pointing) })
            let r = run(lowConf(f, [.indexTip], from: 1.5, to: 2.6))
            clean(r, c)
            XCTAssertEqual(mouseEvents(r), [], c.desc)
        }
    }
}
