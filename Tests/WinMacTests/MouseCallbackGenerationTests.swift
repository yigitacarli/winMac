import XCTest
@testable import WinMac

final class MouseCallbackGenerationTests: XCTestCase {
    func testInvalidationRejectsCallbacksFromEarlierLifecycle() {
        var generation = MouseCallbackGeneration()
        let beforeStop = generation.current
        generation.invalidate()
        let afterRestart = generation.current
        XCTAssertFalse(generation.isCurrent(beforeStop))
        XCTAssertTrue(generation.isCurrent(afterRestart))
        generation.invalidate()
        XCTAssertFalse(generation.isCurrent(afterRestart))
    }

    func testNotificationCapturedBeforeRestartCannotScheduleAfterRestart() {
        var generation = MouseCallbackGeneration()
        let received = generation.current
        generation.invalidate()
        var scheduled = 0
        if generation.isCurrent(received) { scheduled += 1 }
        XCTAssertEqual(scheduled, 0)
        XCTAssertTrue(generation.isCurrent(generation.current))
    }
}
