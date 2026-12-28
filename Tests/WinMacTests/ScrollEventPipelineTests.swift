import XCTest
import CoreGraphics
@testable import WinMac

final class ScrollEventPipelineTests: XCTestCase {
    func testHIDSenderTakesPrecedenceOverUnverifiedEventField() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        var pipeline = ScrollEventPipeline(eventSender: { _ in 99 })
        XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                      targetApplication: "test.process", configuration: config, now: 0), .passThrough)
        pipeline = ScrollEventPipeline(eventSender: { _ in nil })
        XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                      targetApplication: "test.process", configuration: config, now: 0), .passThrough)
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 99)
        pipeline = ScrollEventPipeline(eventSender: { _ in 42 })
        XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                      targetApplication: "test.process", configuration: config, now: 0), .consumed)
    }
    func testFailedOutputCreationRetriesWithoutLosingDistance() throws {
        var shouldFail = true
        var pipeline = ScrollEventPipeline(makeEvent: { delta in
            shouldFail ? nil : ScrollEventFactory.make(verticalDelta: delta)
        }, eventSender: syntheticScrollSender)
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                      targetApplication: "example.app", configuration: config, now: 0), .consumed)
        for frame in 1...12 {
            XCTAssertNil(pipeline.advance(now: Double(frame)/120, selection: .selected(42), targetApplication: "example.app", enabled: true))
        }
        XCTAssertTrue(pipeline.isActive)
        shouldFail = false
        let output = try XCTUnwrap(pipeline.advance(now: 0.11, selection: .selected(42), targetApplication: "example.app", enabled: true))
        XCTAssertGreaterThan(ScrollEventSnapshot(output)!.verticalDelta, 0)
        for frame in 14...360 { _ = pipeline.advance(now: Double(frame)/120, selection: .selected(42), targetApplication: "example.app", enabled: true) }
        XCTAssertFalse(pipeline.isActive)
    }

    func testFailedOutputIsDiscardedOnTargetChange() throws {
        var shouldFail = true
        var pipeline = ScrollEventPipeline(makeEvent: { delta in
            shouldFail ? nil : ScrollEventFactory.make(verticalDelta: delta)
        }, eventSender: syntheticScrollSender)
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                      targetApplication: "first.app", configuration: config, now: 0), .consumed)
        XCTAssertNil(pipeline.advance(now: 1, selection: .selected(42), targetApplication: "first.app", enabled: true))
        shouldFail = false
        XCTAssertNil(pipeline.advance(now: 2, selection: .selected(42), targetApplication: "second.app", enabled: true))
        XCTAssertFalse(pipeline.isActive)
    }

    func testReversalDiscardsFailedOutput() throws {
        var shouldFail = true
        var pipeline = ScrollEventPipeline(makeEvent: { delta in
            shouldFail ? nil : ScrollEventFactory.make(verticalDelta: delta)
        }, eventSender: syntheticScrollSender)
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 1)
        XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                      targetApplication: "example.app", configuration: config, now: 0), .consumed)
        for frame in 1...60 { XCTAssertNil(pipeline.advance(now: Double(frame)/120, selection: .selected(42), targetApplication: "example.app", enabled: true)) }
        let reversed = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: -4, wheel2: 0, wheel3: 0))
        reversed.flags = []
        reversed.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        XCTAssertEqual(pipeline.input(reversed, selection: .selected(42),
                                      targetApplication: "example.app", configuration: config, now: 0.6), .consumed)
        shouldFail = false
        var expectedMotion = ScrollMotion()
        XCTAssertTrue(expectedMotion.add(20, speed: 1, inverted: false, duration: 1, now: 0))
        // The pipeline freezes the first failed integer emission; it must
        // not post that already-failed output after a new physical input.
        for frame in 1...60 {
            if expectedMotion.advance(to: Double(frame)/120) != 0 { break }
        }
        XCTAssertTrue(expectedMotion.add(-4, speed: 1, inverted: false, duration: 1, now: 0.6))
        var total: Int64 = 0
        for frame in 73...432 {
            let expected = expectedMotion.advance(to: Double(frame)/120)
            let actual = pipeline.advance(now: Double(frame)/120, selection: .selected(42), targetApplication: "example.app", enabled: true)
            XCTAssertEqual(actual.map { Int(ScrollEventSnapshot($0)!.verticalDelta) } ?? 0, expected)
            total += Int64(expected)
        }
        XCTAssertNotEqual(total, 0)
    }
    func testUnverifiedSourcePassesThrough() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel,
                                          wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        var pipeline = ScrollEventPipeline(eventSender: syntheticScrollSender)
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        XCTAssertEqual(pipeline.input(event, selection: .selected(1),
                                      targetApplication: "example.app", configuration: config, now: 0), .passThrough)
        XCTAssertNil(pipeline.advance(now: 1, selection: .selected(1), targetApplication: "example.app", enabled: true))
    }

    func testVerifiedSourceProducesMarkedOutputWithoutPostingIt() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel,
                                          wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        let senderField = try XCTUnwrap(CGEventField(rawValue: 87))
        event.setIntegerValueField(senderField, value: 42)
        var pipeline = ScrollEventPipeline(eventSender: syntheticScrollSender)
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                      targetApplication: "example.app", configuration: config, now: 0), .consumed)
        let events = (1...360).compactMap { pipeline.advance(now: Double($0)/120, selection: .selected(42), targetApplication: "example.app", enabled: true) }
        let result = try XCTUnwrap(events.first)
        let snapshot = try XCTUnwrap(ScrollEventSnapshot(result))
        XCTAssertTrue(snapshot.generatedByWinMac)
        XCTAssertGreaterThan(snapshot.verticalDelta, 0)
    }

    func testProtectedInputAndTargetChangesCancelPendingOutput() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel,
                                          wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        let senderField = try XCTUnwrap(CGEventField(rawValue: 87))
        event.setIntegerValueField(senderField, value: 42)
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        var pipeline = ScrollEventPipeline(eventSender: syntheticScrollSender)
        XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                      targetApplication: "first.app", configuration: config, now: 0), .consumed)
        XCTAssertNil(pipeline.advance(now: 1, selection: .selected(42), targetApplication: "second.app", enabled: true))
        XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                      targetApplication: "first.app", configuration: config, now: 2), .consumed)
        event.flags = .maskShift
        XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                      targetApplication: "first.app", configuration: config, now: 2.1), .passThrough)
        XCTAssertNil(pipeline.advance(now: 3, selection: .selected(42), targetApplication: "first.app", enabled: true))
    }

    func testHorizontalInputPassesThrough() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel,
                                          wheelCount: 2, wheel1: 20, wheel2: 5, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        var pipeline = ScrollEventPipeline(eventSender: syntheticScrollSender)
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                      targetApplication: "example.app", configuration: config, now: 0), .passThrough)
    }

    func testFractionalHorizontalInputPassesThrough() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel,
                                          wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
        event.flags = []
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 87)), value: 42)
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        for axis in [CGEventField.scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis3] {
            var pipeline = ScrollEventPipeline(eventSender: syntheticScrollSender)
            event.setDoubleValueField(axis, value: 0.5)
            XCTAssertEqual(pipeline.input(event, selection: .selected(42),
                                          targetApplication: "example.app", configuration: config, now: 0), .passThrough)
            XCTAssertNil(pipeline.advance(now: 1, selection: .selected(42), targetApplication: "example.app", enabled: true))
            event.setDoubleValueField(axis, value: 0)
        }
    }

    func testPhaseMomentumAndExplicitForeignTargetPassThroughWithoutMutation() throws {
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 2, inverted: true, duration: 0.2)
        for field in [CGEventField.scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase, .eventTargetUnixProcessID] {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .pixel, wheelCount: 1, wheel1: 20, wheel2: 0, wheel3: 0))
            event.flags = []
            event.setIntegerValueField(field, value: 999)
            let stored = event.getIntegerValueField(field)
            XCTAssertNotEqual(stored, 0)
            var pipeline = ScrollEventPipeline(eventSender: { _ in 42 })
            XCTAssertEqual(pipeline.input(event, selection: .selected(42), targetApplication: "pid:123", configuration: config, now: 0), .passThrough)
            XCTAssertEqual(event.getIntegerValueField(field), stored)
            XCTAssertEqual(ScrollEventSnapshot(event)?.verticalDelta, 20)
            XCTAssertFalse(pipeline.isActive)
        }
    }

    func testGeneratedOutputNeverLooksUpHIDSender() throws {
        var calls = 0
        var pipeline = ScrollEventPipeline(eventSender: { _ in calls += 1; return 42 })
        let generated = try XCTUnwrap(ScrollEventFactory.make(verticalDelta: 10))
        let config = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 0.2)
        XCTAssertEqual(pipeline.input(generated, selection: .selected(42), targetApplication: "example.app", configuration: config, now: 0), .passThrough)
        XCTAssertEqual(calls, 0)
    }

}
