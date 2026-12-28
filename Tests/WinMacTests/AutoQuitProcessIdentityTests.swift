import XCTest
@testable import WinMac

final class AutoQuitProcessIdentityTests: XCTestCase {
    func testReusedPIDDoesNotInheritOldProcessWindowHistory() throws {
        let first = try XCTUnwrap(AutoQuitProcessIdentity.make(pid: 42, launchDate: Date(timeIntervalSince1970: 1)))
        let second = try XCTUnwrap(AutoQuitProcessIdentity.make(pid: 42, launchDate: Date(timeIntervalSince1970: 2)))
        XCTAssertFalse(Set([first]).contains(second))
        XCTAssertNil(AutoQuitProcessIdentity.make(pid: 42, launchDate: nil))
        XCTAssertNil(AutoQuitProcessIdentity.make(pid: 0, launchDate: Date()))
    }
}
