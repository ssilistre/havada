import XCTest
@testable import HavadaCore

final class ContractTests: XCTestCase {
    func testJointOrderMatchesTwentyOneLandmarks() {
        XCTAssertEqual(Joint.allCases.count, 21)
        XCTAssertEqual(Joint.wrist.rawValue, 0)
        XCTAssertEqual(Joint.indexTip.rawValue, 8)
        XCTAssertEqual(Joint.littleTip.rawValue, 20)
    }
}
