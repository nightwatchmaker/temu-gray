import XCTest
@testable import AvatarCore

final class SmokeTests: XCTestCase {
    func testVersionIsExposed() {
        XCTAssertEqual(AvatarCoreInfo.version, "0.1.0")
    }
}
