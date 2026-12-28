import CoreGraphics
import Foundation
import XCTest
@testable import WinMac

final class ScrollHIDSenderTests: XCTestCase {
    func testMissingHIDEventAndZeroSenderStayUnknown() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        event.flags = []
        var senderCalled = false
        XCTAssertNil(ScrollHIDSender.resolve(event, copy: { _ in nil }, sender: { _ in senderCalled = true; return 42 }))
        XCTAssertFalse(senderCalled)
        XCTAssertNil(ScrollHIDSender.resolve(event, copy: { _ in NSObject() }, sender: { _ in 0 }))
        XCTAssertEqual(ScrollHIDSender.resolve(event, copy: { _ in NSObject() }, sender: { _ in 42 }), 42)
    }

    func testSyntheticEventDoesNotClaimAHardwareSender() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        event.flags = []
        XCTAssertNil(ScrollHIDSender.senderID(for: event))
    }
}
