import XCTest
import CoreGraphics
@testable import WinMac

@MainActor
final class ScrollRuntimeTests: XCTestCase {
    private func drain(_ runtime: ScrollRuntime, start: Double, set: (Double) -> Void, seconds: Double = 3) {
        for frame in 1...Int(seconds * 120) {
            set(start + Double(frame) / 120)
            runtime.tick()
        }
    }

    private func singleDistance(_ input: Double, speed: Double = 1, duration: Double = 0.2,
                                inverted: Bool = false) -> Int64 {
        var motion = ScrollMotion()
        XCTAssertTrue(motion.add(input, speed: speed, inverted: inverted, duration: duration, now: 0))
        return (1...360).reduce(0) { total, frame in
            total + Int64(motion.advance(to: Double(frame) / 120))
        }
    }

    private func sum(_ events: [CGEvent]) -> Int64 {
        events.reduce(0) { $0 + (ScrollEventSnapshot($1)?.verticalDelta ?? 0) }
    }

    func testLiveSelectionAloneDoesNotAuthorizeTransformation() throws {
        var cache = ScrollSelectionCache()
        let ticket = cache.invalidate()
        XCTAssertTrue(cache.update(.selected(42), for: ticket))
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        var delivered = 0
        let runtime = ScrollRuntime(eventSender: { _ in nil }, environment: {
            .init(selection: cache.selection, targetApplication: "pid:123", configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { 1 }, deliver: { _ in delivered += 1 })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 10, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        XCTAssertEqual(runtime.handle(event), .passThrough)
        runtime.tick()
        XCTAssertEqual(delivered, 0)
    }
    func testGeneratedEventPreservesMotionWhenContextIsUnchanged() throws {
        var now: TimeInterval = 0
        var delivered: [Int64] = []
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: syntheticScrollSender, environment: {
            .init(selection: .selected(42), targetApplication: "first.process", configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, deliver: { delivered.append(ScrollEventSnapshot($0)?.verticalDelta ?? 0) })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        XCTAssertEqual(runtime.handle(event), .consumed)
        XCTAssertEqual(runtime.handle(try XCTUnwrap(ScrollEventFactory.make(verticalDelta: 1))), .passThrough)
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertEqual(delivered.reduce(0,+), singleDistance(20))
    }
    func testGeneratedEventCannotPreserveMotionAcrossObservedContextLoss() throws {
        var now: TimeInterval = 0
        var verified: UInt64? = 42
        var target = "first.process"
        var delivered = 0
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: syntheticScrollSender, environment: {
            .init(selection: verified.map { .selected($0) } ?? .unavailable, targetApplication: target, configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, deliver: { _ in delivered += 1 })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        let generated = try XCTUnwrap(ScrollEventFactory.make(verticalDelta: 1))
        XCTAssertEqual(runtime.handle(event), .consumed)
        verified = nil
        XCTAssertEqual(runtime.handle(generated), .passThrough)
        verified = 42
        now = 1
        runtime.tick()
        XCTAssertEqual(delivered, 0)
        XCTAssertEqual(runtime.handle(event), .consumed)
        target = "second.process"
        XCTAssertEqual(runtime.handle(generated), .passThrough)
        target = "first.process"
        now = 2
        runtime.tick()
        XCTAssertEqual(delivered, 0)
    }
    func testOutputFailureStatusRemainsVisibleUntilRuntimeRestart() throws {
        let status = ScrollOutputStatus()
        var now: TimeInterval = 0
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: syntheticScrollSender, environment: {
            .init(selection: .selected(42), targetApplication: "pid:123", configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, makeEvent: { _ in nil }, onOutputFailure: { status.markFailed() },
           onRestart: { status.reset() }, deliver: { _ in })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 10, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        XCTAssertEqual(runtime.handle(event), .consumed)
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertEqual(status.state, .outputFailure)
        runtime.stop()
        XCTAssertEqual(status.state, .outputFailure)
        runtime.restart()
        XCTAssertEqual(status.state, .unavailable)
    }
    func testPersistentOutputFailurePassesRawInputAndRecoversWithoutRestart() throws {
        var now: TimeInterval = 0
        var attempts = 0
        var failed = 0
        var canCreate = false
        var delivered = 0
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: syntheticScrollSender, environment: {
            .init(selection: .selected(42), targetApplication: "pid:123", configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, makeEvent: { delta in
            attempts += 1
            return canCreate ? ScrollEventFactory.make(verticalDelta: delta) : nil
        }, onOutputFailure: { failed += 1 }, deliver: { _ in delivered += 1 })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 10, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        XCTAssertEqual(runtime.handle(event), .consumed)
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertEqual(attempts, 3)
        XCTAssertEqual(failed, 1)
        XCTAssertEqual(delivered, 0)
        XCTAssertEqual(runtime.handle(event), .passThrough)
        XCTAssertEqual(attempts, 4)
        canCreate = true
        XCTAssertEqual(runtime.handle(event), .consumed)
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertGreaterThan(delivered, 0)
    }
    func testSuccessfulOutputResetsFailureCount() throws {
        var now: TimeInterval = 0
        var shouldFail = true
        var failureReports = 0, attempts = 0, delivered = 0
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: syntheticScrollSender, environment: {
            .init(selection: .selected(42), targetApplication: "pid:123", configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, makeEvent: { delta in
            attempts += 1
            return shouldFail ? nil : ScrollEventFactory.make(verticalDelta: delta)
        }, onOutputFailure: { failureReports += 1 }, deliver: { _ in delivered += 1 })
        defer { runtime.stop() }
        let event = try wheelNotch(at: .zero)
        // Inject verified sender even though the event is synthetic.
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        XCTAssertEqual(runtime.handle(event), .consumed)
        func reach(_ count: Int) {
            for _ in 0..<120 where attempts < count {
                now += 1.0/120
                runtime.tick()
            }
            XCTAssertEqual(attempts, count)
        }
        reach(2)
        shouldFail = false; reach(3)
        XCTAssertEqual(delivered, 1)
        shouldFail = true; reach(5)
        XCTAssertEqual(failureReports, 0)
        shouldFail = false; reach(6)
        XCTAssertEqual(delivered, 2)
        XCTAssertEqual(failureReports, 0)
    }
    func testConfiguredEnvironmentRequiresFeatureAndPermission() {
        for (featureEnabled, trusted) in [(false, false), (false, true), (true, false), (true, true)] {
            let state = ScrollRuntime.Environment.configured(selection: .selected(42),
                targetApplication: "pid:123", preferences: ScrollPreferences(),
                featureEnabled: featureEnabled, accessibilityTrusted: trusted)
            XCTAssertEqual(state.configuration.enabled, featureEnabled && trusted)
        }
    }
    func testEnvironmentUsesPreferencesAndCancelsOnPermissionLoss() throws {
        var now: TimeInterval = 0
        var trusted = true
        var output: [Int64] = []
        let preferences = ScrollPreferences(speed: 2, inverted: true, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: syntheticScrollSender, environment: {
            .configured(selection: .selected(42), targetApplication: "pid:123",
                        preferences: preferences, featureEnabled: true, accessibilityTrusted: trusted, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, deliver: { output.append(ScrollEventSnapshot($0)?.verticalDelta ?? 0) })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 10, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        XCTAssertEqual(runtime.handle(event), .consumed)
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertEqual(output.reduce(0,+), singleDistance(10, speed: 2, inverted: true))
        XCTAssertEqual(runtime.handle(event), .consumed)
        trusted = false
        now += 1.0/120
        runtime.tick()
        XCTAssertEqual(output.reduce(0,+), singleDistance(10, speed: 2, inverted: true))
        XCTAssertEqual(runtime.handle(event), .passThrough)
    }
    func testDisabledGeneratedEventClearsPendingFraction() throws {
        var config = ScrollCoordinator.Configuration(enabled: true, speed: 0.25, inverted: false, duration: 0.2)
        var now: TimeInterval = 0
        var delivered = 0
        let runtime = ScrollRuntime(eventSender: syntheticScrollSender, environment: {
            .init(selection: .selected(42), targetApplication: "example.app", configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, deliver: { _ in delivered += 1 })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        XCTAssertEqual(runtime.handle(event), .consumed)
        config.enabled = false
        let generated = try XCTUnwrap(ScrollEventFactory.make(verticalDelta: 1))
        XCTAssertEqual(runtime.handle(generated), .passThrough)
        config.enabled = true
        for _ in 0..<3 { XCTAssertEqual(runtime.handle(event), .consumed) }
        now = 1
        runtime.tick()
        XCTAssertEqual(delivered, 0)
    }
    func testChangingDirectionCancelsPendingOutput() throws {
        var now: TimeInterval = 0
        var config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        var delivered = 0
        let runtime = ScrollRuntime(eventSender: syntheticScrollSender, environment: {
            .init(selection: .selected(42), targetApplication: "example.app", configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, deliver: { _ in delivered += 1 })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        XCTAssertEqual(runtime.handle(event), .consumed)
        config.inverted = true
        now = 1
        runtime.tick()
        XCTAssertEqual(delivered, 0)
    }
    func testTimerDeliversAndFinishesWithoutPostingEvents() async throws {
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.05)
        var deliveredDistance: Int64 = 0
        let runtime = ScrollRuntime(eventSender: syntheticScrollSender, environment: {
            .init(selection: .selected(42), targetApplication: "example.app", configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, deliver: { event in
            deliveredDistance += ScrollEventSnapshot(event)?.verticalDelta ?? 0
        })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel,
                                          wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        XCTAssertEqual(runtime.handle(event), .consumed)
        try await Task.sleep(for: .milliseconds(1800))
        XCTAssertGreaterThan(deliveredDistance, 0)
        let settled = deliveredDistance
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(deliveredDistance, settled)
    }

    func testTickDeliversOnlyToUnchangedTargetAndStopCancels() async throws {
        var now: TimeInterval = 0
        var target = "first.app"
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        var delivered: [CGEvent] = []
        let runtime = ScrollRuntime(eventSender: syntheticScrollSender, environment: {
            .init(selection: .selected(42), targetApplication: target, configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, deliver: { delivered.append($0) })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel,
                                          wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        XCTAssertEqual(runtime.handle(event), .consumed)
        target = "second.app"
        now = 1
        runtime.tick()
        XCTAssertTrue(delivered.isEmpty)
        target = "first.app"
        XCTAssertEqual(runtime.handle(event), .consumed)
        drain(runtime, start: now, set: { now = $0 })
        let settled = sum(delivered)
        XCTAssertEqual(settled, singleDistance(20))
        XCTAssertEqual(runtime.handle(event), .consumed)
        runtime.stop()
        now += 1.0/120
        runtime.tick()
        XCTAssertEqual(sum(delivered), settled)
    }

    func testZeroSmoothingDeliversImmediatelyAndFailurePassesRawInput() throws {
        var lookups = 0
        var output: [Int64] = []
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 2, inverted: true, duration: 0)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "example.app", configuration: config, cursorLocation: .zero)
        }, targetAt: { _, _ in lookups += 1; return nil }, routeClock: { 0 }, clock: { 1 }, makeEvent: { _ in XCTFail("Native path must not create output"); return nil },
           deliver: { output.append(ScrollEventSnapshot($0)!.verticalDelta) })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState),
            units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        let nextEvent = try XCTUnwrap(event.copy())
        XCTAssertEqual(runtime.handle(event), .passThrough)
        XCTAssertTrue(output.isEmpty)
        XCTAssertEqual(ScrollEventSnapshot(event)?.verticalDelta, -20)
        XCTAssertEqual(runtime.handle(nextEvent), .passThrough)
        XCTAssertEqual(ScrollEventSnapshot(nextEvent)?.verticalDelta, -20)
        runtime.tick()
        XCTAssertTrue(output.isEmpty)
        XCTAssertEqual(lookups, 0)
    }

    func testOrdinaryCursorMovementPreservesOneWheelNotch() throws {
        for shift in [0.0, 1, 2, 75, 400] {
            var now = 0.0
            var location = CGPoint(x: 100, y: 100)
            var total: Int64 = 0
            var lastLocation: CGPoint?
            let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
            let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
                .init(selection: .selected(42), targetApplication: "example.app", configuration: config, cursorLocation: location)
            }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, deliver: {
                total += ScrollEventSnapshot($0)!.verticalDelta
                lastLocation = $0.location
            })
            defer { runtime.stop() }
            let event = try wheelNotch(at: location)
            XCTAssertEqual(runtime.handle(event), .consumed)
            location.x += shift
            drain(runtime, start: now, set: { now = $0 })
            XCTAssertEqual(total, singleDistance(36), "shift=\(shift)")
            XCTAssertEqual(lastLocation, location)
        }
    }

    private func wheelNotch(at location: CGPoint) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState),
            units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        event.location = location
        return event
    }

    func testRapidInputsWhileCursorMovesAcrossSameScrollRegionPreserveTotal() throws {
        var now = 0.0
        var cursor = CGPoint(x: 100, y: 100)
        var output: [CGEvent] = []
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "example.app", configuration: config, cursorLocation: cursor)
        }, targetAt: { _, app in app.map { .init(application: $0, windowID: 8, scrollRegion: 3) } },
           routeClock: { 0 }, clock: { now }, deliver: { output.append($0) })
        defer { runtime.stop() }
        for step in 0..<10 {
            now = Double(step) / 120
            let event = try wheelNotch(at: cursor)
            // Cursor has advanced since capture, but remains in the same pane.
            cursor.x += 5
            cursor.y += 3
            XCTAssertEqual(runtime.handle(event), .consumed)
            runtime.tick()
        }
        cursor.x += 100
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertGreaterThan(sum(output), singleDistance(36) * 5)
        XCTAssertEqual(output.last?.location, cursor)
    }

    func testNewInputInDifferentWindowDropsOnlyPriorQueuedMotion() throws {
        var now = 0.0
        var cursor = CGPoint(x: 100, y: 100)
        var output: [Int64] = []
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "example.app", configuration: config, cursorLocation: cursor)
        }, targetAt: { point, app in app.map { .init(application: $0, windowID: point.x < 150 ? 1 : 2) } },
           routeClock: { 0 }, clock: { now }, deliver: { output.append(ScrollEventSnapshot($0)!.verticalDelta) })
        defer { runtime.stop() }
        XCTAssertEqual(runtime.handle(try wheelNotch(at: cursor)), .consumed)
        cursor.x = 151
        now = 0.005
        XCTAssertEqual(runtime.handle(try wheelNotch(at: cursor)), .consumed)
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertEqual(output.reduce(0,+), singleDistance(36))
    }

    func testCrossingScrollRegionWithinSameWindowCancelsOldMotion() throws {
        var now = 0.0
        var cursor = CGPoint(x: 100, y: 100)
        var output: [Int64] = []
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "example.app", configuration: config, cursorLocation: cursor)
        }, targetAt: { point, app in app.map { .init(application: $0, windowID: 7, scrollRegion: point.x < 150 ? 1 : 2) } },
           routeClock: { 0 }, clock: { now }, deliver: { output.append(ScrollEventSnapshot($0)!.verticalDelta) })
        defer { runtime.stop() }
        XCTAssertEqual(runtime.handle(try wheelNotch(at: cursor)), .consumed)
        cursor.x = 151
        now = 0.005
        runtime.tick() // even before output is due
        cursor.x = 100
        now = 1
        runtime.tick()
        XCTAssertTrue(output.isEmpty)
        XCTAssertEqual(runtime.handle(try wheelNotch(at: cursor)), .consumed)
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertEqual(output.reduce(0,+), singleDistance(36))
    }

    func testTargetLossAndOtherApplicationCannotReceiveQueuedInput() throws {
        var now = 0.0
        let cursor = CGPoint(x: 100, y: 100)
        var target: ScrollTarget? = .init(application: "pid:123", windowID: 7)
        var frontmost = "pid:123"
        var output: [Int64] = []
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: frontmost, configuration: config, cursorLocation: cursor)
        }, targetAt: { _, _ in target }, routeClock: { 0 }, clock: { now }, deliver: { output.append(ScrollEventSnapshot($0)!.verticalDelta) })
        defer { runtime.stop() }
        let event = try wheelNotch(at: cursor)
        XCTAssertEqual(runtime.handle(event), .consumed)
        target = nil
        now = 1
        runtime.tick()
        XCTAssertTrue(output.isEmpty)
        XCTAssertEqual(runtime.handle(event), .passThrough)
        target = .init(application: "pid:456", windowID: 7)
        XCTAssertEqual(runtime.handle(event), .passThrough)
        frontmost = "pid:456"
        XCTAssertEqual(runtime.handle(event), .consumed)
        target = .init(application: "pid:123", windowID: 7)
        frontmost = "pid:123"
        now = 2
        runtime.tick()
        XCTAssertTrue(output.isEmpty)
    }

    func testWindowReplacementAtSamePointDuringOutputCreationIsRejected() throws {
        var now = 0.0
        let cursor = CGPoint(x: 100, y: 100)
        var window: CGWindowID = 1
        var delivered = 0
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "example.app", configuration: config, cursorLocation: cursor)
        }, targetAt: { _, app in app.map { .init(application: $0, windowID: window) } },
           routeClock: { 0 }, clock: { now }, makeEvent: { delta in
            window = 2
            return ScrollEventFactory.make(verticalDelta: delta)
        }, deliver: { _ in delivered += 1 })
        defer { runtime.stop() }
        XCTAssertEqual(runtime.handle(try wheelNotch(at: cursor)), .consumed)
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertEqual(delivered, 0)
    }

    func testCursorCrossingToAnotherWindowCancelsPendingOutputAndStaleInputPassesRaw() throws {
        var now = 0.0
        var location = CGPoint(x: 100, y: 100)
        var output: [CGEvent] = []
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "example.app", configuration: config, cursorLocation: location)
        }, targetAt: { point, application in
            application.map { .init(application: $0, windowID: point.x < 150 ? 1 : 2) }
        }, routeClock: { 0 }, clock: { now }, deliver: { output.append($0) })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 10, wheel2: 0, wheel3: 0))
        event.flags = []
        event.location = location
        XCTAssertEqual(runtime.handle(event), .consumed)
        now = 1
        location = CGPoint(x: 200, y: 200)
        runtime.tick()
        XCTAssertTrue(output.isEmpty)
        XCTAssertEqual(runtime.handle(event), .passThrough)
        event.location = location
        XCTAssertEqual(runtime.handle(event), .consumed)
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertGreaterThan(sum(output), 0)
        XCTAssertEqual(output.first?.location, location)
    }

    func testMultipleMiceAndUnknownSourceCannotCarryOldMotion() throws {
        var sender: UInt64? = 42
        var selection: MouseDeviceSelection = .multiple([42, 43])
        var now = 0.0
        var delivered = [Int64]()
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in sender }, environment: {
            .init(selection: selection, targetApplication: "example.app", configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, deliver: { delivered.append(ScrollEventSnapshot($0)!.verticalDelta) })
        defer { runtime.stop() }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState),
            units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        XCTAssertEqual(runtime.handle(event), .consumed)
        sender = 43
        XCTAssertEqual(runtime.handle(event), .consumed)
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertEqual(delivered.reduce(0,+), singleDistance(36))
        sender = 42
        XCTAssertEqual(runtime.handle(event), .consumed)
        selection = .selected(43)
        now += 1.0/120
        runtime.tick()
        XCTAssertEqual(delivered.reduce(0,+), singleDistance(36))
        XCTAssertEqual(runtime.handle(event), .passThrough)
        sender = nil
        XCTAssertEqual(runtime.handle(event), .passThrough)
    }

    func testSourceCapabilityAndRecoveryStatusDoNotClaimPhysicalSuccess() {
        var sourceAvailable = true
        let status = ScrollOutputStatus(senderAvailable: { sourceAvailable })
        XCTAssertFalse(status.controlsAvailable)
        status.setTapActive(true)
        XCTAssertFalse(status.controlsAvailable)
        status.setSelection(.multiple([42,43]))
        XCTAssertTrue(status.controlsAvailable)
        XCTAssertEqual(status.state, .ready)
        status.setRouteLimited(true)
        XCTAssertTrue(status.routeLimited)
        XCTAssertTrue(status.controlsAvailable)
        XCTAssertEqual(status.state, .ready)
        status.markFailed()
        XCTAssertEqual(status.state, .outputFailure)
        status.reset()
        XCTAssertFalse(status.routeLimited)
        XCTAssertEqual(status.state, .ready)
        status.setRouteLimited(true)
        status.setTapActive(false)
        XCTAssertFalse(status.routeLimited)
        status.setTapActive(true)
        sourceAvailable = false
        status.setSelection(.selected(42))
        XCTAssertFalse(status.controlsAvailable)
        XCTAssertEqual(status.state, .unavailable)
    }


    func testTenDenseSyntheticWheelNotchesMatchUpstreamAdapterAcrossSoftnessValues() throws {
        for duration in [0.05, 0.2, 0.8] {
            for inverted in [false, true] {
                var now = 0.0
                var total: Int64 = 0
                var expectedMotion = ScrollMotion(), expected: Int64 = 0
                let configuration = ScrollCoordinator.Configuration(enabled: true, speed: 1.5, inverted: inverted, duration: duration)
                let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
                    .init(selection: .multiple([42,43]), targetApplication: "test.process", configuration: configuration, cursorLocation: .zero)
                }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, deliver: { total += ScrollEventSnapshot($0)!.verticalDelta })
                defer { runtime.stop() }
                for step in 0..<10 {
                    now = Double(step) / 120
                    let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState),
                        units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
                    event.flags = []
                    XCTAssertEqual(runtime.handle(event), .consumed)
                    XCTAssertTrue(expectedMotion.add(36, speed: 1.5, inverted: inverted, duration: duration, now: now))
                    expected += Int64(expectedMotion.advance(to: now))
                    runtime.tick()
                }
                XCTAssertNotEqual(total, 0)
                let start = now
                for frame in 1...360 {
                    now = start + Double(frame)/120
                    expected += Int64(expectedMotion.advance(to: now))
                    runtime.tick()
                }
                XCTAssertEqual(total, expected)
                let settled = total
                XCTAssertGreaterThan(abs(settled), 100)
                XCTAssertEqual(settled.signum(), inverted ? -1 : 1)
                drain(runtime, start: now, set: { now = $0 })
                XCTAssertEqual(total, settled)
            }
        }
    }

    func testVerifiedNativeWheelReversesWhenSmoothingTargetCannotBeProven() throws {
        var target: String? = nil
        var now = 0.0
        var config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: true, duration: 0.2)
        var source: UInt64? = 42
        var delivered: [Int64] = []
        var hidOriginal: [Int64] = []
        var hidApplied = 0
        let runtime = ScrollRuntime(eventSender: { _ in source }, environment: {
            .init(selection: .selected(42), targetApplication: target, configuration: config, cursorLocation: .zero)
        }, targetAt: syntheticScrollTarget, routeClock: { 0 }, clock: { now }, prepareHIDReversal: { event, id in
            XCTAssertEqual(id, 42)
            hidOriginal.append(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
            return { hidApplied += 1 }
        }, deliver: { delivered.append(ScrollEventSnapshot($0)!.verticalDelta) })
        defer { runtime.stop() }
        func notch() throws -> CGEvent {
            let e = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState),
                units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
            e.flags = []
            e.location = .zero
            return e
        }
        let raw = try notch()
        let originalPoint = raw.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        let originalFixed = raw.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let originalLocation = raw.location
        XCTAssertEqual(runtime.handle(raw), .passThrough)
        XCTAssertEqual(raw.getIntegerValueField(.scrollWheelEventDeltaAxis1), -1)
        XCTAssertEqual(raw.getDoubleValueField(.scrollWheelEventPointDeltaAxis1), -originalPoint)
        XCTAssertEqual(raw.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), -originalFixed)
        XCTAssertEqual(raw.location, originalLocation)
        XCTAssertEqual(hidOriginal, [1])
        XCTAssertEqual(hidApplied, 1)
        now = 1
        runtime.tick()
        XCTAssertTrue(delivered.isEmpty)
        // When target becomes known, normal smoothed output reverses once,
        // without mutating the consumed physical event or double-negation.
        target = "pid:123"
        let smooth = try notch()
        XCTAssertEqual(runtime.handle(smooth), .consumed)
        XCTAssertEqual(smooth.getIntegerValueField(.scrollWheelEventDeltaAxis1), 1)
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertEqual(delivered.reduce(0,+), singleDistance(36, inverted: true))
        XCTAssertEqual(hidApplied, 1)
        // Unknown/different sender, modifier, horizontal/phase/momentum,
        // generated output or disabled/inversion-off never mutate raw.
        target = nil
        source = nil
        let unknown = try notch()
        XCTAssertEqual(runtime.handle(unknown), .passThrough)
        XCTAssertEqual(unknown.getIntegerValueField(.scrollWheelEventDeltaAxis1), 1)
        source = 99
        let other = try notch()
        XCTAssertEqual(runtime.handle(other), .passThrough)
        XCTAssertEqual(other.getIntegerValueField(.scrollWheelEventDeltaAxis1), 1)
        source = 42
        for field in [CGEventField.scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase, .scrollWheelEventDeltaAxis2] {
            let protected = try notch()
            protected.setIntegerValueField(field, value: 1)
            XCTAssertEqual(runtime.handle(protected), .passThrough)
            XCTAssertEqual(protected.getIntegerValueField(.scrollWheelEventDeltaAxis1), 1)
        }
        let modified = try notch(); modified.flags = .maskControl
        XCTAssertEqual(runtime.handle(modified), .passThrough)
        XCTAssertEqual(modified.getIntegerValueField(.scrollWheelEventDeltaAxis1), 1)
        let generated = try XCTUnwrap(ScrollEventFactory.make(verticalDelta: 12))
        XCTAssertEqual(runtime.handle(generated), .passThrough)
        XCTAssertEqual(ScrollEventSnapshot(generated)?.verticalDelta, 12)
        config.enabled = false
        let disabled = try notch()
        XCTAssertEqual(runtime.handle(disabled), .passThrough)
        XCTAssertEqual(disabled.getIntegerValueField(.scrollWheelEventDeltaAxis1), 1)
        config.enabled = true; config.inverted = false
        let normal = try notch()
        XCTAssertEqual(runtime.handle(normal), .passThrough)
        XCTAssertEqual(normal.getIntegerValueField(.scrollWheelEventDeltaAxis1), 1)
        XCTAssertEqual(hidApplied, 1)
    }

    func testRawDirectionPreservesUnrepresentableQuartzExtremesAndNativeDestination() throws {
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: true, duration: 0.2)
        let pipeline = ScrollEventPipeline(eventSender: { _ in 42 })
        let fields: [(CGEventField, Double)] = [
            (.scrollWheelEventDeltaAxis1, Double(Int16.min)),
            (.scrollWheelEventFixedPtDeltaAxis1, -32768),
            (.scrollWheelEventPointDeltaAxis1, Double(Int32.min))
        ]
        for (field, value) in fields {
            let e = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState),
                units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
            e.flags = []
            if field == .scrollWheelEventDeltaAxis1 { e.setIntegerValueField(field, value: Int64(value)) }
            else { e.setDoubleValueField(field, value: value) }
            let original = [CGEventField.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1].map { e.getDoubleValueField($0) }
            XCTAssertFalse(pipeline.reverseRawIfEligible(e, selection: .selected(42), configuration: config,
                prepareHIDReversal: { _, _ in { XCTFail("Invalid raw fields must not mutate HID") } }))
            XCTAssertEqual([CGEventField.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1].map { e.getDoubleValueField($0) }, original)
        }

        var synthesized = 0
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "pid:123", configuration: config, cursorLocation: nil)
        }, targetAt: { _, _ in XCTFail("No cursor cannot verify a synthetic target"); return nil },
           prepareHIDReversal: { _, _ in nil }, deliver: { _ in synthesized += 1 })
        defer { runtime.stop() }
        let foreign = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState),
            units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
        foreign.flags = []
        foreign.setIntegerValueField(.eventTargetUnixProcessID, value: 999)
        XCTAssertEqual(runtime.handle(foreign), .passThrough)
        XCTAssertEqual(foreign.getIntegerValueField(.eventTargetUnixProcessID), 999)
        XCTAssertEqual(foreign.getIntegerValueField(.scrollWheelEventDeltaAxis1), -1)
        XCTAssertEqual(synthesized, 0)
    }

    func test120HzUpstreamMotionStillRevalidatesTarget() throws {
        XCTAssertEqual(ScrollRuntime.tickInterval, 1.0 / 120)
        var now = 0.0
        var total: Int64 = 0
        var lookups = 0
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "pid:123", configuration: config, cursorLocation: .zero)
        }, targetAt: { p, app in lookups += 1; return syntheticScrollTarget(p, app) },
           routeClock: { 0 }, clock: { now }, deliver: { total += ScrollEventSnapshot($0)!.verticalDelta })
        defer { runtime.stop() }
        let e = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState),
            units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0)); e.flags = []; e.location = .zero
        XCTAssertEqual(runtime.handle(e), .consumed)
        for frame in 1...12 { now = Double(frame) / 120; runtime.tick() }
        XCTAssertGreaterThan(total, 0)
        XCTAssertLessThan(total, singleDistance(36))
        XCTAssertEqual(lookups, 13, "Every scheduled output/no-output tick still revalidates the target")
    }

    func testNativeSpeedCrossingUnityPreservesOriginalDiscreteAndContinuousChannels() throws {
        for units in [CGScrollEventUnit.line,.pixel] {
            for sign in [1,-1] {
                var distances=[Double]()
                for speed in [0.95,1.0,1.05] {
                    let event=try XCTUnwrap(CGEvent(scrollWheelEvent2Source:CGEventSource(stateID:.privateState),
                        units:units,wheelCount:1,wheel1:Int32(sign)*(units == .line ? 1:20),wheel2:0,wheel3:0))
                    event.flags=[]
                    let originalLine=event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
                    let originalPoint=event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
                    let originalFixed=event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
                    let originalMode=event.getIntegerValueField(.scrollWheelEventIsContinuous)
                    for inverted in [false,true] {
                        let copy=try XCTUnwrap(event.copy())
                        let factor=speed*(inverted ? -1:1)
                        let config=ScrollCoordinator.Configuration(enabled:true,speed:speed,inverted:inverted,duration:0)
                        var hid=[Double]()
                        let runtime=ScrollRuntime(eventSender:{_ in 42},environment:{
                            .init(selection:.selected(42),targetApplication:nil,configuration:config)
                        },targetAt:{_,_ in XCTFail("native route must not resolve AX");return nil},
                            prepareHIDReversal:{_,_ in {hid.append(-1)}},
                            prepareHIDScale:{_,_,value in {hid.append(value)}},
                            deliver:{_ in XCTFail("native route must not synthesize")})
                        defer {runtime.stop()}
                        XCTAssertEqual(runtime.handle(copy),.passThrough)
                        let line=Double(originalLine)*factor
                        let expectedLine=line == 0 ? 0 : Int64((line<0 ? -1:1)*max(1,abs(line).rounded()))
                        XCTAssertEqual(copy.getIntegerValueField(.scrollWheelEventDeltaAxis1),expectedLine)
                        XCTAssertEqual(copy.getDoubleValueField(.scrollWheelEventPointDeltaAxis1),Double(Int64(originalPoint*factor)),accuracy:1)
                        XCTAssertEqual(copy.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),originalFixed*factor,accuracy:0.00004)
                        XCTAssertEqual(copy.getIntegerValueField(.scrollWheelEventIsContinuous),originalMode)
                        XCTAssertEqual(hid,speed == 1 && !inverted ? []:[factor])
                        if !inverted { distances.append(abs(copy.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))) }
                    }
                }
                XCTAssertLessThanOrEqual(distances[0],distances[1])
                XCTAssertLessThanOrEqual(distances[1],distances[2])
                XCTAssertLessThanOrEqual(distances[2]-distances[0],3)
            }
        }
    }

    func testNativeSpeedScalesVerifiedHIDAndQuartzOnceWithoutTargetLookup() throws {
        for speed in [0.5, 2.0] {
            for inverted in [false, true] {
                let config = ScrollCoordinator.Configuration(enabled: true, speed: speed, inverted: inverted, duration: 0)
                var prepared: [Double] = [], applied: [Double] = []
                let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
                    .init(selection: .selected(42), targetApplication: nil, configuration: config)
                }, targetAt: { _, _ in XCTFail("Native path does not query"); return nil },
                prepareHIDScale: { event, sender, factor in
                    XCTAssertEqual(sender, 42)
                    XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis1), 1)
                    prepared.append(factor)
                    return { applied.append(factor) }
                }, deliver: { _ in XCTFail("No synthetic native output") })
                defer { runtime.stop() }
                let event = try wheelNotch(at: .zero)
                let factor = speed * (inverted ? -1 : 1)
                XCTAssertEqual(runtime.handle(event), .passThrough)
                XCTAssertEqual(ScrollEventSnapshot(event)?.verticalDelta, Int64(10 * factor))
                XCTAssertEqual(prepared, [factor])
                XCTAssertEqual(applied, [factor])
            }
        }
    }

    func testSmoothedUnknownRouteRetainsNativeSpeedAndDirectionWithoutRetargeting() throws {
        for speed in [0.5, 2.0] {
            for inverted in [false, true] {
                for target in [nil, "pid:123"] as [String?] {
                    let config = ScrollCoordinator.Configuration(enabled: true, speed: speed, inverted: inverted, duration: 0.2)
                    var applied: [Double] = []
                    var sender: UInt64? = 42
                    let runtime = ScrollRuntime(eventSender: { _ in sender }, environment: {
                        .init(selection: .selected(42), targetApplication: target,
                              configuration: config, cursorLocation: .zero)
                    }, targetAt: { _, _ in nil }, prepareHIDScale: { _, id, factor in
                        XCTAssertEqual(id,42); return { applied.append(factor) }
                    }, deliver: { _ in XCTFail("Unverified route must not synthesize") })
                    defer { runtime.stop() }
                    let event = try wheelNotch(at: .init(x:31,y:42))
                    event.setIntegerValueField(.eventTargetUnixProcessID,value:999)
                    let location = event.location
                    let factor = speed * (inverted ? -1 : 1)
                    XCTAssertEqual(runtime.handle(event),.passThrough)
                    XCTAssertEqual(ScrollEventSnapshot(event)?.verticalDelta,Int64(10 * factor))
                    XCTAssertEqual(event.getIntegerValueField(.eventTargetUnixProcessID),999)
                    XCTAssertEqual(event.location,location)
                    XCTAssertEqual(applied,[factor])
                    runtime.tick()
                    sender = nil
                    let unknown = try wheelNotch(at:.zero)
                    let originalDelta = ScrollEventSnapshot(unknown)?.verticalDelta
                    XCTAssertEqual(runtime.handle(unknown),.passThrough)
                    XCTAssertEqual(ScrollEventSnapshot(unknown)?.verticalDelta,originalDelta)
                    XCTAssertEqual(applied,[factor])
                }
            }
        }
    }

    func testNativePreparedMutationRejectedAfterGenerationInvalidation() throws {
        for duration in [0.0, 0.2] {
            let snapshot = ScrollThreadSnapshot()
            let config = ScrollCoordinator.Configuration(enabled: true, speed: 2, inverted: true, duration: duration)
            snapshot.publish(selection: .selected(42), application: nil, configuration: config)
            let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
                let value = snapshot.read()
                return .init(selection: value.selection, targetApplication: value.application,
                             configuration: value.configuration, revision: value.revision)
            }, targetAt: { _, _ in nil }, prepareHIDScale: { _, _, _ in
                snapshot.invalidate()
                return { XCTFail("Stale HID write") }
            }, performCurrent: snapshot.ifCurrent, deliver: { _ in XCTFail("No synthetic native output") })
            let event = try wheelNotch(at: .zero)
            XCTAssertEqual(runtime.handle(event), .passThrough)
            XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis1), 1)
            runtime.stop()
        }
    }


    func testPointerMovesDuringAXLookupRevalidatesBeforeOutput() throws {
        var now = 0.0, cursor = CGPoint.zero
        var moveOnQuery = false
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "pid:1", configuration: config, cursorLocation: cursor)
        }, targetAt: { point, _ in
            if moveOnQuery { cursor = CGPoint(x: 200, y: 0); moveOnQuery = false }
            return .init(application: "pid:1", windowID: point.x < 100 ? 1 : 2)
        }, routeClock: { 0 }, clock: { now }, deliver: { _ in XCTFail("Old route must not receive scroll") })
        defer { runtime.stop() }
        XCTAssertEqual(runtime.handle(try wheelNotch(at: .zero)), .consumed)
        moveOnQuery = true
        drain(runtime, start: now, set: { now = $0 })
    }

    func testContinuousPointerMovementDuringBothQueriesKeepsSameVerifiedRoute() throws {
        var now = 0.0, cursor = CGPoint.zero, total: Int64 = 0
        var movement = false, finalChecks = 0
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "pid:1", configuration: config, cursorLocation: cursor)
        }, targetAt: { _, _ in
            if movement { cursor.x += 1 }
            return .init(application: "pid:1", windowID: 1, scrollRegion: 1)
        }, windowStillMatches: { _, _ in finalChecks += 1; return true },
        routeClock: { 0 }, clock: { now }, deliver: { event in
            total += ScrollEventSnapshot(event)!.verticalDelta
            XCTAssertLessThan(event.location.x, cursor.x, "Use the fully verified point, not an unverified later position")
        })
        defer { runtime.stop() }
        XCTAssertEqual(runtime.handle(try wheelNotch(at: .zero)), .consumed)
        movement = true
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertEqual(total, singleDistance(36))
        XCTAssertGreaterThan(finalChecks, 0)
    }

    func testSameWindowRegionCrossingDuringSecondQueryCancelsFollowingTick() throws {
        var now = 0.0, cursor = CGPoint.zero
        var output: [CGEvent] = [], remainingMoves = 0
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        let runtime = ScrollRuntime(eventSender: { _ in 42 }, environment: {
            .init(selection: .selected(42), targetApplication: "pid:1", configuration: config, cursorLocation: cursor)
        }, targetAt: { point, _ in
            if remainingMoves > 0 {
                cursor.x = remainingMoves == 2 ? 10 : 200
                remainingMoves -= 1
            }
            return .init(application: "pid:1", windowID: 1, scrollRegion: point.x < 100 ? 1 : 2)
        }, windowStillMatches: { _, _ in true },
        routeClock: { 0 }, clock: { now }, deliver: { output.append($0) })
        defer { runtime.stop() }
        XCTAssertEqual(runtime.handle(try wheelNotch(at: .zero)), .consumed)
        for frame in 1...5 { now = Double(frame)/120; runtime.tick() }
        XCTAssertFalse(output.isEmpty)
        let before = output.count
        remainingMoves = 2
        now = 6.0/120
        runtime.tick()
        XCTAssertEqual(cursor.x, 200)
        // At most one output, and its event location is the last fully
        // verified A point, not the unverified B coordinate.
        XCTAssertLessThanOrEqual(output.count - before, 1)
        for event in output.dropFirst(before) { XCTAssertEqual(event.location.x, 10) }
        let after = output.count
        drain(runtime, start: now, set: { now = $0 })
        XCTAssertEqual(output.count, after, "Now-observed distinct AX region cancels pending motion")
    }

}
