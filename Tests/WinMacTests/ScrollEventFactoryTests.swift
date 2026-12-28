import XCTest
@testable import WinMac

final class ScrollEventFactoryTests: XCTestCase {
    func testOutputIsMarkedAndPreservesDirectionAndDistance() throws {
        for delta in [-120, 120] {
            let event = try XCTUnwrap(ScrollEventFactory.make(verticalDelta: delta))
            let snapshot = try XCTUnwrap(ScrollEventSnapshot(event))
            XCTAssertTrue(snapshot.generatedByWinMac)
            XCTAssertEqual(snapshot.verticalDelta, Int64(delta))
            XCTAssertFalse(snapshot.hasOtherAxes)
            XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), Double(delta))
            XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1), Double(delta))
            let native = try XCTUnwrap(NSEvent(cgEvent: event))
            XCTAssertEqual(native.scrollingDeltaY, CGFloat(delta), accuracy: 0.001)
        }
        XCTAssertNil(ScrollEventFactory.make(verticalDelta: 0))
        XCTAssertNil(ScrollEventFactory.make(verticalDelta: Int.max))
        XCTAssertNil(ScrollEventFactory.make(verticalDelta: 32768))
        XCTAssertNil(ScrollEventFactory.make(verticalDelta: -32768))
    }
}
