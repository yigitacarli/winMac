import XCTest
import CoreGraphics
@testable import WinMac

final class ScrollEventSnapshotTests: XCTestCase {
    func testSyntheticEventFieldsAreReadWithoutChangingEvent() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel,
                                          wheelCount: 1, wheel1: 12, wheel2: 0, wheel3: 0))
        event.flags = []
        event.flags = .maskShift
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 1)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2)
        event.setIntegerValueField(.eventSourceUserData, value: ScrollEventSnapshot.generatedMarker)
        let snapshot = try XCTUnwrap(ScrollEventSnapshot(event))
        XCTAssertTrue(snapshot.hasModifiers)
        XCTAssertTrue(snapshot.hasPhase)
        XCTAssertTrue(snapshot.hasMomentum)
        XCTAssertTrue(snapshot.generatedByWinMac)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventScrollPhase), 1)
        XCTAssertEqual(event.getIntegerValueField(.eventSourceUserData), ScrollEventSnapshot.generatedMarker)
    }

    func testNonScrollEventsAreIgnored() throws {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        XCTAssertNil(ScrollEventSnapshot(event))
    }
}
