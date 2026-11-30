import XCTest
@testable import HavadaCore

final class ScreenMathTests: XCTestCase {
    // Solda negatif orijinli ekran, sağda ana ekran; üstte ana ekranın üstüne taşan bir boşluk var.
    let left = Rect(x: -1920, y: 100, width: 1920, height: 1080)
    let main = Rect(x: 0, y: 0, width: 2560, height: 1440)
    var screens: [Rect] { [main, left] }

    func testContainsIsHalfOpen() {
        XCTAssertTrue(main.contains(Point(x: 0, y: 0)))
        XCTAssertTrue(main.contains(Point(x: 2559.9, y: 1439.9)))
        XCTAssertFalse(main.contains(Point(x: 2560, y: 10)))
        XCTAssertFalse(main.contains(Point(x: 10, y: 1440)))
        XCTAssertFalse(main.contains(Point(x: -0.1, y: 10)))
    }

    func testInsidePointUnchanged() {
        let p = Point(x: -500, y: 600)
        XCTAssertEqual(ScreenMath.clamp(p, to: screens), p)
        XCTAssertEqual(ScreenMath.rect(containingOrNearest: p, in: screens), left)
    }

    func testGapPointPullsIntoNearest() {
        // Sol ekranın üstündeki boşluk (y < 100, x < 0): en yakın sol ekran.
        let c = ScreenMath.clamp(Point(x: -500, y: 40), to: screens)
        XCTAssertEqual(c, Point(x: -500, y: 100))
        XCTAssertEqual(ScreenMath.rect(containingOrNearest: Point(x: -500, y: 40), in: screens), left)
    }

    func testFarOutsideAndCorners() {
        let c = ScreenMath.clamp(Point(x: 9000, y: 9000), to: screens)
        XCTAssertTrue(main.contains(c))
        XCTAssertEqual(c.x, (2560.0).nextDown)
        XCTAssertEqual(c.y, (1440.0).nextDown)
        let d = ScreenMath.clamp(Point(x: -9000, y: -9000), to: screens)
        XCTAssertTrue(left.contains(d) || main.contains(d))
        XCTAssertEqual(d, Point(x: -1920, y: 100))
    }

    func testEmptyScreenListIsIdentity() {
        let p = Point(x: 5, y: 5)
        XCTAssertEqual(ScreenMath.clamp(p, to: []), p)
        XCTAssertNil(ScreenMath.rect(containingOrNearest: p, in: []))
    }
}
