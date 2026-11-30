import XCTest
@testable import HavadaCore

final class ScrollMomentumTests: XCTestCase {
    private func total(vx: Double, vy: Double, dt: Double) -> (dx: Double, dy: Double, steps: Int) {
        var m = ScrollMomentum(vx: vx, vy: vy, friction: 3.5, stopSpeed: 25)
        var sx = 0.0, sy = 0.0, n = 0
        while let d = m.step(dt: dt), n < 100_000 { sx += d.dx; sy += d.dy; n += 1 }
        return (sx, sy, n)
    }

    /// Toplam yol ≈ v/friction (±%10), sonlu adımda biter; 60 ve 120 Hz aynı sonucu verir.
    func testTotalDistanceMatchesVelocityOverFriction() {
        for dt in [1.0 / 60, 1.0 / 120] {
            let r = total(vx: 2000, vy: -1000, dt: dt)
            print("MOMENTUM dt=\(dt) dx=\(r.dx) (beklenen \(2000 / 3.5)) dy=\(r.dy) adım=\(r.steps)")
            XCTAssertEqual(r.dx, 2000 / 3.5, accuracy: 2000 / 3.5 * 0.10)
            XCTAssertEqual(r.dy, -1000 / 3.5, accuracy: 1000 / 3.5 * 0.10)
            XCTAssertLessThan(r.steps, 100_000)
            XCTAssertGreaterThan(r.steps, 10)
        }
    }

    func testBelowStopSpeedReturnsNilImmediately() {
        var m = ScrollMomentum(vx: 10, vy: 5, friction: 3.5, stopSpeed: 25)
        XCTAssertNil(m.step(dt: 1.0 / 60))
    }
}
