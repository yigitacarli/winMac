import XCTest
import CoreGraphics
@testable import WinMac

@MainActor
final class ScrollEventThreadTests: XCTestCase {
    func testGenerationRejectsABAAndStopAndAllowsNewState() {
        let snapshot = ScrollThreadSnapshot()
        let enabled = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        snapshot.publish(selection: .selected(42), application: "pid:1", configuration: enabled)
        let original = snapshot.read().revision
        XCTAssertTrue(snapshot.ifCurrent(original) {})
        snapshot.publish(selection: .selected(42), application: "pid:2", configuration: enabled)
        snapshot.publish(selection: .selected(42), application: "pid:1", configuration: enabled)
        XCTAssertFalse(snapshot.ifCurrent(original) { XCTFail("Old route must never post") })
        let current = snapshot.read().revision
        XCTAssertTrue(snapshot.ifCurrent(current) {})
        snapshot.invalidate()
        XCTAssertFalse(snapshot.ifCurrent(current) { XCTFail("Stopped route must never post") })
    }

    func testActualOwnerRunLoopRestartsAndStopsWithoutSystemTap() {
        let owner = ScrollEventThread(installSystemTap: false, status: { _, _ in }, failure: { _, _ in })
        for _ in 0..<5 {
            XCTAssertTrue(owner.start())
            let done = DispatchSemaphore(value: 0)
            XCTAssertTrue(owner.performOnOwner {
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(Thread.current.name, "com.winmac.scroll-event-thread")
                let timer = Timer(timeInterval: 0.001, repeats: false) { _ in
                    XCTAssertFalse(Thread.isMainThread)
                    done.signal()
                }
                RunLoop.current.add(timer, forMode: .common)
            })
            XCTAssertEqual(done.wait(timeout: .now() + 2), .success)
            owner.stop()
            XCTAssertFalse(owner.performOnOwner { XCTFail("Stopped owner must reject work") })
        }
    }

    func testGenerationChangeDuringTargetValidationDoesNotConsumeOrPost() throws {
        var revision: UInt64 = 1
        var now = 0.0
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "pid:1", configuration: config,
                  cursorLocation: .zero, revision: revision)
        }, targetAt: { _, _ in
            revision += 1
            return .init(application: "pid:1", windowID: 7)
        }, routeClock: { 0 }, clock: { now }, deliver: { _ in XCTFail("Stale route") })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState),
                                          units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        event.flags = []; event.location = .zero
        XCTAssertEqual(runtime.handle(event), .passThrough)
        for frame in 1...120 { now = Double(frame)/120; runtime.tick() }
    }
}
