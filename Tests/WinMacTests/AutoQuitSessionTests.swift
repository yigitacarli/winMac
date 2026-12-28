import XCTest
@testable import WinMac

final class AutoQuitSessionTests: XCTestCase {
    private let identity = AutoQuitProcessIdentity(pid: 3, launchDate: Date(timeIntervalSince1970: 1))
    private let first = AutoQuitWindowID(token: AnyHashable(1))
    private let second = AutoQuitWindowID(token: AnyHashable(2))

    func testResetForDisableOrPermissionLossClearsHistoryAndPending() throws {
        var session = AutoQuitSession()
        session.observe(identity, .observed([first]))
        let token = try XCTUnwrap(session.destroyed(identity, window: first))
        session.reset()
        XCTAssertFalse(session.claim(identity, token: token))
        XCTAssertNil(session.destroyed(identity, window: first))
        session.observe(identity, .observed([first]))
        XCTAssertNotNil(session.destroyed(identity, window: first))
    }

    func testCompletedNormalQuitRequestMustNotReuseOldWindowEvidence() throws {
        var session = AutoQuitSession()
        session.observe(identity, .observed([first]))
        let token = try XCTUnwrap(session.destroyed(identity, window: first))
        XCTAssertTrue(session.claim(identity, token: token))
        session.observe(identity, .empty)
        XCTAssertNil(session.destroyed(identity, window: first))
        XCTAssertFalse(session.claim(identity, token: token))
        session.observe(identity, .observed([second]))
        XCTAssertNotNil(session.destroyed(identity, window: second))
    }

    func testTwoToOneThenZeroRequiresActualDestroyNotifications() throws {
        var session = AutoQuitSession()
        session.observe(identity, .observed([first, second]))
        XCTAssertNil(session.destroyed(identity, window: first))
        XCTAssertNil(session.destroyed(identity, window: first))
        let token = try XCTUnwrap(session.destroyed(identity, window: second))
        session.observe(identity, .empty)
        XCTAssertTrue(session.claim(identity, token: token))
    }

    func testZeroUnknownOrBlockedNeverArms() {
        for observation in [AutoQuitWindowObservation.unknown, .blocked, .empty, .observed([])] {
            var session = AutoQuitSession()
            session.observe(identity, .observed([first]))
            session.observe(identity, observation)
            session.observe(identity, .empty)
            XCTAssertNil(session.destroyed(identity, window: first))
        }
    }

    func testOldIdentityInvalidationDoesNotCancelNewPIDReuseRequest() throws {
        let new = AutoQuitProcessIdentity(pid: identity.pid, launchDate: Date(timeIntervalSince1970: 10))
        var session = AutoQuitSession()
        session.observe(identity, .observed([first]))
        let old = try XCTUnwrap(session.destroyed(identity, window: first))
        session.observe(new, .observed([second]))
        let token = try XCTUnwrap(session.destroyed(new, window: second))
        session.invalidate(identity)
        XCTAssertFalse(session.claim(identity, token: old))
        XCTAssertTrue(session.claim(new, token: token))
    }
}
