import XCTest
@testable import WinMac

/// Same configuration, same timestamps and same raw input as the unmodified
/// upstream engine. The only difference is the documented unit conversion
/// and integer carry, not a normalized fixed-distance impulse.
final class ScrollMotionTests: XCTestCase {
    private func trace(_ inputs: [Int: Double], duration: Double = 0.2,
                       speed: Double = 1, inverted: Bool = false) -> (Int, Int) {
        let reference = SmoothedScrollingEngine(smoothed: .init(vertical: ScrollTuning.configuration(duration: duration)))
        var motion = ScrollMotion()
        var carry = 0.0, lastDirection: FloatingPointSign?
        var total = 0, last = 0
        for index in 0...720 {
            let now = Double(index) / 120
            if let input = inputs[index] {
                XCTAssertTrue(motion.add(input, speed: speed, inverted: inverted, duration: duration, now: now))
                let signed = inverted ? -input : input
                if signed.sign != lastDirection { carry = 0 }
                lastDirection = signed.sign
                reference.feed(deltaX: 0, deltaY: signed, timestamp: now, inputKind: .wheel)
            }
            guard index > 0 else { continue }
            if reference.isRunning, let e = reference.advance(to: now) {
                carry += e.deltaY * ScrollTuning.outputUnits * speed
            }
            let expected = Int(carry.rounded(.towardZero))
            carry -= Double(expected)
            let value = motion.advance(to: now)
            XCTAssertEqual(value, expected, "frame \(index)")
            total += value
            if value != 0 { last = index }
        }
        XCTAssertFalse(motion.isActive)
        return (total, last)
    }

    func testDefaultSingleNotchCalibratedWithoutChangingUpstreamShape() {
        let config = ScrollTuning.configuration(duration: 0.2)
        XCTAssertEqual(config, Scheme.Scrolling.Smoothed.Preset.easeInOut.defaultConfiguration)
        let result = trace([0: 36])
        XCTAssertTrue((32...36).contains(result.0), "\(result)")
        XCTAssertGreaterThan(result.1, 24)
    }

    func testDenseSlowAndReverseTracesMatchReference() {
        let dense = trace(Dictionary(uniqueKeysWithValues: (0..<10).map { ($0 * 3, 36.0) }))
        let slow = trace(Dictionary(uniqueKeysWithValues: (0..<10).map { ($0 * 18, 36.0) }))
        XCTAssertGreaterThan(dense.0, slow.0)
        let reverse = trace([0: 36, 3: 36, 6: -36, 9: -36])
        XCTAssertLessThan(reverse.0, 0)
        XCTAssertEqual(trace([0: 36, 3: 36, 6: -36, 9: -36], inverted: true).0, -reverse.0)
    }

    func testSpeedAndSoftnessMappingMatchReference() {
        let slow = trace([0: 36], speed: 0.25)
        let fast = trace([0: 36], speed: 3)
        XCTAssertGreaterThan(fast.0, slow.0)
        let low = trace([0: 36], duration: 0.05)
        let high = trace([0: 36], duration: 1)
        XCTAssertGreaterThan(high.1, low.1)
    }

    func testCancelAndInvalidTimeClearOrPreserveExpectedState() {
        var motion = ScrollMotion()
        XCTAssertTrue(motion.add(36, speed: 1, inverted: false, duration: 0.2, now: 1))
        XCTAssertFalse(motion.add(36, speed: .nan, inverted: false, duration: 0.2, now: 1))
        XCTAssertFalse(motion.add(36, speed: 1, inverted: false, duration: 0.2, now: 0))
        XCTAssertEqual(motion.advance(to: 0.5), 0)
        XCTAssertTrue(motion.isActive)
        motion.cancel()
        XCTAssertFalse(motion.isActive)
        XCTAssertFalse(motion.hasFraction)
        XCTAssertEqual(motion.advance(to: 2), 0)
    }

    func testZeroSoftnessIsNotASecondEngine() {
        var motion = ScrollMotion()
        XCTAssertFalse(motion.add(36, speed: 1, inverted: false, duration: 0, now: 0))
        XCTAssertFalse(motion.isActive)
    }
}
