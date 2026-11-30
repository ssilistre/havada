import XCTest
@testable import HavadaCore

final class OneEuroFilterTests: XCTestCase {
    func testFirstSampleIsPassedThroughAndResetRestarts() {
        var f = OneEuroFilter(minCutoff: 1, beta: 0, dCutoff: 1)
        XCTAssertEqual(f.filter(5, time: 10), 5)
        f.filter(6, time: 10.033)
        f.reset()
        XCTAssertEqual(f.filter(100, time: 20), 100)
    }

    /// Durağan gürültü: çıkış SD'si girişten çok küçük.
    func testAttenuatesStationaryNoise() {
        var rng = SplitMix64(seed: 7)
        var f = OneEuroFilter(minCutoff: 1, beta: 0, dCutoff: 1)
        var inSq = 0.0, outSq = 0.0
        let n = 3000
        for i in 0..<n {
            let x = rng.gaussian() * 0.01
            let y = f.filter(x, time: Double(i) / 30)
            inSq += x * x; outSq += y * y
        }
        let ratio = (outSq / inSq).squareRoot()
        print("ONEEURO gürültü oranı (çıkış/giriş SD) = \(ratio)")
        XCTAssertLessThan(ratio, 0.4)
    }

    /// Hızlı harekette beta kesimi yükseltir: rampada gecikme beta=0'a göre belirgin azalır.
    func testBetaReducesLagOnFastRamp() {
        func lag(beta: Double) -> Double {
            var f = OneEuroFilter(minCutoff: 1, beta: beta, dCutoff: 1)
            var y = 0.0
            for i in 0...120 { y = f.filter(Double(i) / 30 * 5, time: Double(i) / 30) } // 5 birim/sn, 4 sn
            return (4.0 * 5 - y) / 5   // sn cinsinden gecikme
        }
        let l0 = lag(beta: 0), l1 = lag(beta: 1)
        print("ONEEURO rampa gecikmesi beta0=\(l0) beta1=\(l1) sn")
        XCTAssertLessThan(l1, l0 / 2)
    }

    /// Gerçek dt: düzensiz zaman damgalarında (kare düşürme) aynı sinyal aynı çıkışa yakınsar.
    func testUsesRealTimestampsNotFixedRate() {
        var a = OneEuroFilter(minCutoff: 1, beta: 0, dCutoff: 1)
        var b = OneEuroFilter(minCutoff: 1, beta: 0, dCutoff: 1)
        a.filter(0, time: 0); b.filter(0, time: 0)
        var ya = 0.0
        for i in 1...60 { ya = a.filter(1, time: Double(i) / 60) }      // 1 sn, 60 Hz
        var yb = 0.0
        for i in 1...10 { yb = b.filter(1, time: Double(i) / 10) }      // 1 sn, 10 Hz
        XCTAssertEqual(ya, yb, accuracy: 0.12)
        XCTAssertEqual(a.filter(1, time: 1.0), a.value) // dt=0: durum değişmez
    }

    func testPoint2DSharesCutoffAndTracks() {
        var f = OneEuroFilter2D(minCutoff: 1, beta: 0.5, dCutoff: 1)
        var p = Point.zero
        for i in 0...90 { p = f.filter(Point(x: Double(i) / 30, y: 0), time: Double(i) / 30) }
        XCTAssertEqual(p.x, 3, accuracy: 0.3)
        XCTAssertEqual(p.y, 0, accuracy: 1e-9)
        XCTAssertEqual(f.derivative.x, 1, accuracy: 0.1)
    }
}
