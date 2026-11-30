import XCTest
@testable import HavadaCore

final class HandFeaturesTests: XCTestCase {
    let cfg = Config()
    func feat(_ pose: SyntheticHand.Pose, scale: Double = 0.18, aspect: Double = 16.0 / 9.0,
              center: Point = Point(x: 0.5, y: 0.5), chirality: Chirality = .right) -> HandFeatures {
        HandFeatures(SyntheticHand.observation(center: center, scale: scale, pose: pose, aspect: aspect, chirality: chirality),
                     aspect: aspect, config: cfg)
    }

    func testHandScaleAndPalmCenterMatchConstruction() {
        for aspect in [4.0 / 3, 16.0 / 9] {
            let f = feat(.openPalm, scale: 0.2, aspect: aspect, center: Point(x: 0.4, y: 0.6))
            XCTAssertEqual(f.handScale, 0.2, accuracy: 1e-9)
            XCTAssertEqual(f.palmCenter.x, 0.4, accuracy: 1e-9)
            XCTAssertEqual(f.palmCenter.y, 0.6, accuracy: 1e-9)
            XCTAssertTrue(f.isValid)
        }
    }

    func testPinchOpenAboveExitClosedBelowEnter() {
        for aspect in [4.0 / 3, 16.0 / 9] {
            for scale in [0.1, 0.18, 0.3] {
                let o = feat(.indexPinch(0), scale: scale, aspect: aspect)
                let c = feat(.indexPinch(1), scale: scale, aspect: aspect)
                XCTAssertGreaterThan(o.pinchIndex, cfg.pinchExit)
                XCTAssertLessThan(c.pinchIndex, cfg.pinchEnter)
                let om = feat(.middlePinch(0), scale: scale, aspect: aspect)
                let cm = feat(.middlePinch(1), scale: scale, aspect: aspect)
                XCTAssertGreaterThan(om.pinchMiddle, cfg.pinchExit)
                XCTAssertLessThan(cm.pinchMiddle, cfg.pinchEnter)
                // ayrışma: işaret pinch'i kapalıyken orta pinch açık ve tersi
                XCTAssertGreaterThan(c.pinchMiddle, cfg.pinchExit)
                XCTAssertGreaterThan(cm.pinchIndex, cfg.pinchExit)
            }
        }
        print("FEATURES pinch açık=\(feat(.indexPinch(0)).pinchIndex) kapalı=\(feat(.indexPinch(1)).pinchIndex) (enter \(cfg.pinchEnter), exit \(cfg.pinchExit))")
    }

    func testFistOpenPalmPointingSeparate() {
        for aspect in [4.0 / 3, 16.0 / 9] {
            for scale in [0.1, 0.18, 0.3] {
                for ch in [Chirality.right, .left] {
                    let fist = feat(.fist, scale: scale, aspect: aspect, chirality: ch)
                    let open = feat(.openPalm, scale: scale, aspect: aspect, chirality: ch)
                    let point = feat(.pointing, scale: scale, aspect: aspect, chirality: ch)
                    XCTAssertTrue(fist.isFist); XCTAssertFalse(fist.isOpenPalm)
                    XCTAssertTrue(open.isOpenPalm); XCTAssertFalse(open.isFist)
                    XCTAssertFalse(point.isFist); XCTAssertFalse(point.isOpenPalm)
                    XCTAssertGreaterThan(point.curlIndex, cfg.extendThreshold)
                    XCTAssertLessThan(point.curlMiddle, cfg.curlThreshold)
                    XCTAssertLessThan(point.curlRing, cfg.curlThreshold)
                    XCTAssertLessThan(point.curlLittle, cfg.curlThreshold)
                }
            }
        }
        let f = feat(.fist), o = feat(.openPalm), p = feat(.pointing)
        print("FEATURES curl yumruk=\([f.curlIndex, f.curlMiddle, f.curlRing, f.curlLittle].map { ($0 * 100).rounded() / 100 }) açık=\([o.curlIndex, o.curlMiddle, o.curlRing, o.curlLittle].map { ($0 * 100).rounded() / 100 }) işaret=\([p.curlIndex, p.curlMiddle, p.curlRing, p.curlLittle].map { ($0 * 100).rounded() / 100 })")
    }

    func testFeaturesAreScaleAndAspectInvariant() {
        let a = feat(.indexPinch(0.5), scale: 0.12, aspect: 4.0 / 3)
        let b = feat(.indexPinch(0.5), scale: 0.30, aspect: 16.0 / 9)
        XCTAssertEqual(a.pinchIndex, b.pinchIndex, accuracy: 1e-9)
        XCTAssertEqual(a.curlMiddle, b.curlMiddle, accuracy: 1e-9)
    }

    func testValidityAndEdge() {
        var obs = SyntheticHand.observation(center: Point(x: 0.5, y: 0.5), scale: 0.18, pose: .openPalm, aspect: 1.777)
        // Düşük güvenli parmak ucu (örtülü) eli geçersiz yapmaz; yalnız o özellik "ölçülmedi" olur. Geçerlilik 4 MCP'ye bağlı.
        obs.confidences[Joint.indexTip.rawValue] = 0.1
        let occluded = HandFeatures(obs, aspect: 1.777, config: cfg)
        XCTAssertTrue(occluded.isValid); XCTAssertFalse(occluded.indexCurlMeasured)
        obs.confidences[Joint.indexTip.rawValue] = 0.9
        obs.confidences[Joint.indexDIP.rawValue] = 0.0   // ana eklem değil
        XCTAssertTrue(HandFeatures(obs, aspect: 1.777, config: cfg).isValid)
        obs.confidences[Joint.indexMCP.rawValue] = 0.1   // MCP güvensiz: imleç çapası yok
        XCTAssertFalse(HandFeatures(obs, aspect: 1.777, config: cfg).isValid)
        obs.confidences[Joint.indexMCP.rawValue] = 0.9
        XCTAssertFalse(feat(.openPalm, center: Point(x: 0.5, y: 0.5)).nearEdge)
        XCTAssertTrue(feat(.openPalm, center: Point(x: 0.03, y: 0.5)).nearEdge)
        XCTAssertTrue(feat(.openPalm, center: Point(x: 0.5, y: 0.97)).nearEdge)
        // bozuk girdi çökmez
        let bad = HandObservation(chirality: .unknown, points: [], confidences: [])
        XCTAssertFalse(HandFeatures(bad, aspect: 1.777, config: cfg).isValid)
    }

    func testTinyHandIsInvalid() {
        let min = cfg.minHandScale
        XCTAssertFalse(feat(.openPalm, scale: min * 0.4).isValid)
        XCTAssertTrue(feat(.openPalm, scale: min * 1.5).isValid)
    }

    /// Gürültülü karelerde bile pinch/yumruk sınıflaması bozulmaz (SD 0.0025).
    func testPoseSeparationSurvivesNoise() {
        var rng = SplitMix64(seed: 11)
        var wrong = 0
        for _ in 0..<500 {
            let o = SyntheticHand.addNoise(SyntheticHand.observation(center: Point(x: 0.5, y: 0.5), scale: 0.18, pose: .indexPinch(0), aspect: 1.777), sd: 0.0025, rng: &rng)
            let c = SyntheticHand.addNoise(SyntheticHand.observation(center: Point(x: 0.5, y: 0.5), scale: 0.18, pose: .indexPinch(1), aspect: 1.777), sd: 0.0025, rng: &rng)
            if HandFeatures(o, aspect: 1.777, config: cfg).pinchIndex <= cfg.pinchExit { wrong += 1 }
            if HandFeatures(c, aspect: 1.777, config: cfg).pinchIndex >= cfg.pinchEnter { wrong += 1 }
        }
        print("FEATURES gürültülü pinch yanlış sınıf: \(wrong)/1000")
        XCTAssertEqual(wrong, 0)
    }

    // MARK: Sağlam geçerlilik (güvensiz parmak ucu / bilek)

    func obs(_ pose: SyntheticHand.Pose, scale: Double = 0.18) -> HandObservation {
        SyntheticHand.observation(center: Point(x: 0.5, y: 0.5), scale: scale, pose: pose, aspect: 16.0 / 9.0)
    }
    func features(_ o: HandObservation, previous: HandFeatures? = nil, time: Double = 0) -> HandFeatures {
        HandFeatures(o, aspect: 16.0 / 9.0, config: cfg, previous: previous, time: time)
    }

    /// Düşük güvenli parmak ucunun özelliği son bilinen değerde tutulur (bozuk konum etkilemez), süre dolunca nötre düşer.
    func testOccludedFingertipHoldsLastValueThenGoesNeutral() {
        let good = features(obs(.pointing), time: 1.0)
        var bad = obs(.pointing)
        bad.confidences[Joint.ringTip.rawValue] = 0.1
        bad.points[Joint.ringTip.rawValue] = Point(x: 0.9, y: 0.1)   // bozuk konum
        let held = features(bad, previous: good, time: 1.1)
        XCTAssertEqual(held.curlRing, good.curlRing, accuracy: 1e-12)
        XCTAssertTrue(held.isValid)
        XCTAssertEqual(held.isFist, good.isFist)
        let expired = features(bad, previous: held, time: 1.0 + cfg.featureHoldMax + 0.1)
        XCTAssertEqual(expired.curlRing, (cfg.curlThreshold + cfg.extendThreshold) / 2, accuracy: 1e-12)
        // Başparmak ucu güvensiz: pinch tutulur (yeni pinch başlatmaz).
        var thumb = obs(.pointing)
        thumb.confidences[Joint.thumbTip.rawValue] = 0.1
        thumb.points[Joint.thumbTip.rawValue] = thumb.points[Joint.indexTip.rawValue]   // bozuk: pinch gibi görünür
        XCTAssertEqual(features(thumb, previous: good, time: 1.1).pinchIndex, good.pinchIndex, accuracy: 1e-12)
    }

    /// Bilek güvensizken ölçek son iyi değerden alınır ve avuç çapası sıçramaz.
    func testLowConfidenceWristKeepsScaleAndPalmCenter() {
        let good = features(obs(.pointing), time: 1.0)
        var bad = obs(.pointing)
        bad.confidences[Joint.wrist.rawValue] = 0.1
        bad.points[Joint.wrist.rawValue].y += 0.3   // bozuk bilek
        let f = features(bad, previous: good, time: 1.2)
        XCTAssertTrue(f.isValid)
        // Bileşik ölçek bilekten bağımsız: bilek yokken MCP çizgisi tahmini (≈%0.2 fark) devreye girer, ölçek sıçramaz.
        XCTAssertEqual(f.handScale, good.handScale, accuracy: 0.02 * good.handScale)
        XCTAssertEqual(f.palmCenter.x, good.palmCenter.x, accuracy: 1e-9)
        XCTAssertEqual(f.palmCenter.y, good.palmCenter.y, accuracy: 1e-9)
        XCTAssertEqual(f.curlIndex, good.curlIndex, accuracy: 1e-12)
        XCTAssertTrue(f.indexCurlMeasured, "düzlük bilekten bağımsız ölçülür")
    }

    /// MCP güveni geçerlilik eşiğinde titreyince el kesilmez (zaten geçerliyse `keepJointConfidence`'a kadar sürer).
    func testValidityHysteresisOnMcpConfidence() {
        let good = features(obs(.pointing), time: 1.0)
        var o = obs(.pointing)
        o.confidences[Joint.indexMCP.rawValue] = (cfg.minJointConfidence + cfg.keepJointConfidence) / 2
        XCTAssertFalse(features(o).isValid, "yeni el eşik altında geçersiz")
        XCTAssertTrue(features(o, previous: good, time: 1.1).isValid, "geçerli el sürer")
        o.confidences[Joint.indexMCP.rawValue] = cfg.keepJointConfidence * 0.5
        XCTAssertFalse(features(o, previous: good, time: 1.1).isValid)
    }

    /// Devreye girme pozu: açık avuç ve işaret pozu evet; yumruk ve kapalı pinch hayır.
    func testEngagePoseNeedsExtendedIndexAndOpenPinch() {
        XCTAssertTrue(feat(.openPalm).isEngagePose)
        XCTAssertTrue(feat(.pointing).isEngagePose)
        XCTAssertTrue(feat(.relaxed).isEngagePose)
        XCTAssertFalse(feat(.fist).isEngagePose)
        XCTAssertFalse(feat(.indexPinch(1)).isEngagePose)
        XCTAssertFalse(feat(.pointingPinch(1)).isEngagePose)
        let r = feat(.relaxed)
        XCTAssertGreaterThan(r.pinchIndex, cfg.pinchExit); XCTAssertGreaterThan(r.pinchMiddle, cfg.pinchExit)
        let p = feat(.pointingPinch(1))
        XCTAssertLessThan(p.pinchIndex, cfg.pinchEnter); XCTAssertLessThan(p.curlIndex, cfg.curlThreshold)
        print("FEATURES rahat el pinch=\(r.pinchIndex),\(r.pinchMiddle) işaret-pinch curl=\(p.curlIndex)")
    }
}
