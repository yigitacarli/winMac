import XCTest
@testable import WinMac

final class MousePointerPlanTests: XCTestCase {
    private let original: [MouseProperty: NSNumber] = [
        .resolution: NSNumber(value: 400 * 65_536), .linear: 0,
        .mouseAcceleration: 123, .pointerAcceleration: 456
    ]

    func testLinearModeUsesActiveTrackingFieldAndDoesNotTouchResolution() throws {
        for value in [0.0, 20, 40] {
            let plan = try XCTUnwrap(MousePointerPlan.make(original: original, accelerationType: "HIDMouseAcceleration",
                    speed: 0.5, trackingSpeed: value, acceleration: 0.7, disableAcceleration: true))
            XCTAssertEqual(plan.mode, .linearTracking)
            XCTAssertEqual(plan.target, [.linear: 1, .mouseAcceleration: LinearMousePointerMath.fixed(value)])
            XCTAssertEqual(plan.refreshAcceleration, .mouseAcceleration)
        }
    }

    func testLinearBooleanPropertyKeepsTypeAndWorksWithUnreadableUnrelatedFields() throws {
        let fields: [MouseProperty: NSNumber] = [.linear: false, .pointerAcceleration: 456]
        let plan = try XCTUnwrap(MousePointerPlan.make(original: fields, accelerationType: "HIDPointerAcceleration",
            speed: 0.5, trackingSpeed: 2, acceleration: 0.5, disableAcceleration: true))
        XCTAssertEqual(plan.target.count, 2)
        XCTAssertEqual(plan.target[.linear], true)
        XCTAssertEqual(plan.target[.linear]?.objCType.pointee, fields[.linear]?.objCType.pointee)
        XCTAssertEqual(plan.target[.pointerAcceleration], LinearMousePointerMath.fixed(2))
    }

    func testMissingLinearUsesReversibleMinusOneAndMarksTrackingLimitation() throws {
        let fields: [MouseProperty: NSNumber] = [.mouseAcceleration: 123]
        let plan = try XCTUnwrap(MousePointerPlan.make(original: fields, accelerationType: "HIDMouseAcceleration",
            speed: 1, trackingSpeed: 40, acceleration: 0.7, disableAcceleration: true))
        XCTAssertEqual(plan.mode, .unacceleratedFallback)
        XCTAssertEqual(plan.target, [.mouseAcceleration: -65_536])
        XCTAssertNil(MousePointerPlan.make(original: [:], accelerationType: "HIDMouseAcceleration",
            speed: 1, trackingSpeed: 40, acceleration: 0.7, disableAcceleration: true))
    }

    func testAcceleratedUsesUpstreamReciprocalResolutionEndpointsAndMidpoint() throws {
        let cases: [(Double, Double)] = [(0, 1200), (0.5, 2400.0 / 31.0), (1, 40)]
        for (speed, expected) in cases {
            let plan = try XCTUnwrap(MousePointerPlan.make(original: original, accelerationType: "HIDPointerAcceleration",
                    speed: speed, trackingSpeed: 1, acceleration: 0.5, disableAcceleration: false))
            XCTAssertEqual(plan.mode, .accelerated)
            XCTAssertEqual(plan.target[.linear], 0)
            XCTAssertEqual(plan.target[.resolution]!.doubleValue / 65_536, expected, accuracy: 1 / 65_536.0)
            XCTAssertEqual(plan.target[.pointerAcceleration], 32_768)
            XCTAssertNil(plan.target[.mouseAcceleration])
            XCTAssertEqual(LinearMousePointerMath.pointerSpeed(fromPointerResolution: expected), speed, accuracy: 1e-9)
        }
    }

    func testAcceleratedWithoutLinearDoesNotWriteMissingPropertyAndClampsValues() throws {
        let fields = original.filter { $0.key != .linear && $0.key != .pointerAcceleration }
        let plan = try XCTUnwrap(MousePointerPlan.make(original: fields, accelerationType: nil,
            speed: 1.7, trackingSpeed: 1, acceleration: 60, disableAcceleration: false))
        XCTAssertNil(plan.target[.linear])
        XCTAssertEqual(plan.target[.resolution], LinearMousePointerMath.fixed(40))
        XCTAssertEqual(plan.target[.mouseAcceleration], LinearMousePointerMath.fixed(40))
    }

    func testMissingAccelerationTypeFollowsUpstreamReadablePointerThenMouse() throws {
        let plan = try XCTUnwrap(MousePointerPlan.make(original: original, accelerationType: nil,
            speed: 1, trackingSpeed: 1, acceleration: 0.5, disableAcceleration: false))
        XCTAssertEqual(plan.refreshAcceleration, .pointerAcceleration)
        XCTAssertNil(plan.target[.mouseAcceleration])
        let onlyMouse = original.filter { $0.key != .pointerAcceleration }
        let mouse = try XCTUnwrap(MousePointerPlan.make(original: onlyMouse, accelerationType: nil,
            speed: 1, trackingSpeed: 1, acceleration: 0.5, disableAcceleration: false))
        XCTAssertEqual(mouse.refreshAcceleration, .mouseAcceleration)
    }

    func testRejectsInvalidOrUnavailableRequiredFields() {
        XCTAssertNil(MousePointerPlan.make(original: original, accelerationType: "unknown", speed: 1,
            trackingSpeed: 1, acceleration: 1, disableAcceleration: true))
        XCTAssertNil(MousePointerPlan.make(original: original, accelerationType: "HIDMouseAcceleration", speed: .nan,
            trackingSpeed: 1, acceleration: 1, disableAcceleration: true))
        XCTAssertNil(MousePointerPlan.make(original: [.mouseAcceleration: 123], accelerationType: "HIDMouseAcceleration",
            speed: 1, trackingSpeed: 1, acceleration: 1, disableAcceleration: false))
    }
}
