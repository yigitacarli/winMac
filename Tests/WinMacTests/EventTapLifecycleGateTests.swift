import XCTest
@testable import WinMac

final class EventTapLifecycleGateTests: XCTestCase {
    func testDelayedStartAndStopCannotOverrideNewerRequests() {
        let gate = EventTapLifecycleGate()
        let oldStart = gate.requestRunning(true)
        let stop = gate.requestRunning(false)
        XCTAssertFalse(gate.isCurrent(oldStart))
        XCTAssertTrue(gate.isCurrent(stop))
        let restart = gate.requestRunning(true)
        XCTAssertFalse(gate.isCurrent(stop))
        XCTAssertFalse(gate.isCurrent(oldStart))
        XCTAssertTrue(gate.isCurrent(restart))
    }

    func testRepeatedStartRequestsRemainValidUntilStop() {
        let gate = EventTapLifecycleGate()
        let first = gate.requestRunning(true)
        let second = gate.requestRunning(true)
        XCTAssertTrue(gate.isCurrent(first))
        XCTAssertTrue(gate.isCurrent(second))
        _ = gate.requestRunning(false)
        XCTAssertFalse(gate.isCurrent(first))
        XCTAssertFalse(gate.isCurrent(second))
    }
}
