import XCTest
@testable import WinMac

final class AutoQuitPendingTokensTests: XCTestCase {
    func testCancelledAndReplacedWorkCannotClaimNewRequest() {
        var pending = AutoQuitPendingTokens()
        let old = UUID(), replacement = UUID()
        pending.insert(pid: 10, token: old)
        pending.cancel(pid: 10)
        pending.insert(pid: 10, token: replacement)
        XCTAssertFalse(pending.claim(pid: 10, token: old))
        XCTAssertTrue(pending.claim(pid: 10, token: replacement))
        XCTAssertFalse(pending.claim(pid: 10, token: replacement))
    }

    func testCancelAllInvalidatesEveryRequest() {
        var pending = AutoQuitPendingTokens()
        let first = UUID(), second = UUID()
        pending.insert(pid: 1, token: first)
        pending.insert(pid: 2, token: second)
        pending.cancelAll()
        XCTAssertFalse(pending.claim(pid: 1, token: first))
        XCTAssertFalse(pending.claim(pid: 2, token: second))
    }
}
