import XCTest
import Foundation
@testable import HavadaCore

final class CursorGlideTests: XCTestCase {
    /// 120 Hz, tau 0.018: hedefin %95'ine < 70 ms, aşma yok, oturunca nil.
    func testReaches95PercentUnder70msWithoutOvershootThenSettles() {
        var g = CursorGlide(position: Point(x: 100, y: 100), tau: 0.018)
        g.setTarget(Point(x: 1100, y: 600))
        let dt = 1.0 / 120
        var t = 0.0
        var t95: Double?
        var prev = g.position
        var settledAt: Double?
        for _ in 0..<240 {
            guard let p = g.step(dt: dt) else { settledAt = t; break }
            t += dt
            XCTAssertLessThanOrEqual(p.x, 1100 + 1e-9)
            XCTAssertLessThanOrEqual(p.y, 600 + 1e-9)
            XCTAssertGreaterThanOrEqual(p.x, prev.x)   // tek yönlü yaklaşma
            prev = p
            if t95 == nil, (p.x - 100) >= 0.95 * 1000 { t95 = t }
        }
        print("GLIDE t95=\(t95 ?? -1) s, oturma=\(settledAt ?? -1) s")
        XCTAssertNotNil(t95)
        XCTAssertLessThan(t95 ?? 1, 0.070)
        // Üstel yaklaşma: t95 = -tau*ln(0.05) ≈ 54 ms; anında oturma (taslak) kabul edilmez.
        XCTAssertEqual(t95 ?? 0, -0.018 * log(0.05), accuracy: 0.008)
        XCTAssertNotNil(settledAt, "oturup nil dönmeli")
        XCTAssertEqual(g.position, Point(x: 1100, y: 600))
        XCTAssertNil(g.step(dt: dt))
    }

    func testIdleReturnsNilAndSnapMoves() {
        var g = CursorGlide(position: Point(x: 5, y: 5), tau: 0.018)
        XCTAssertNil(g.step(dt: 0.008))
        g.snap(to: Point(x: 50, y: 60))
        XCTAssertEqual(g.position, Point(x: 50, y: 60))
        XCTAssertNil(g.step(dt: 0.008))
    }
}
