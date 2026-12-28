import CoreGraphics
import XCTest
@testable import WinMac

/// Exercise the new production snapshot/runtime boundary rather than the
/// retired main-thread notification bridge.
@MainActor
final class ScrollEventBridgeTests: XCTestCase {
    private func verifyInvalidation(_ change: (ScrollThreadSnapshot, ScrollCoordinator.Configuration) -> Void) throws {
        let snapshot = ScrollThreadSnapshot()
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        snapshot.publish(selection: .selected(42), application: "pid:1", configuration: config)
        var now = 0.0, total = 0
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            let state = snapshot.read()
            return .init(selection: state.selection, targetApplication: state.application,
                         configuration: state.configuration, cursorLocation: .zero, revision: state.revision)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, performCurrent: snapshot.ifCurrent,
           deliver: { total += Int(ScrollEventSnapshot($0)!.verticalDelta) })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .line,
                                          wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        event.flags = []; event.location = .zero
        XCTAssertEqual(runtime.handle(event), .consumed)
        change(snapshot, config)
        snapshot.publish(selection: .selected(42), application: "pid:1", configuration: config)
        for frame in 1...360 { now = Double(frame)/120; runtime.tick() }
        XCTAssertEqual(total, 0)
        XCTAssertEqual(runtime.handle(event), .consumed)
        for frame in 361...720 { now = Double(frame)/120; runtime.tick() }
        XCTAssertGreaterThan(total, 0)
    }

    func testDeviceChangesCancelBeforeSameServiceReturns() throws {
        try verifyInvalidation { snapshot, config in
            snapshot.publish(selection: .unavailable, application: "pid:1", configuration: config, force: true)
        }
    }

    func testApplicationSwitchCancelsEvenWhenOriginalTargetReturnsBeforeTick() throws {
        try verifyInvalidation { snapshot, config in
            snapshot.publish(selection: .selected(42), application: "pid:2", configuration: config)
        }
    }

    func testSettingsChangeThenRestoreCancelsPreviousGeneration() throws {
        try verifyInvalidation { snapshot, config in
            var changed = config; changed.inverted = true
            snapshot.publish(selection: .selected(42), application: "pid:1", configuration: changed)
        }
    }

    func testStopThenRestartRejectsOldMotion() throws {
        try verifyInvalidation { snapshot, _ in snapshot.invalidate() }
    }
}
