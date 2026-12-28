import XCTest
@testable import WinMac

final class ScrollEligibilityTests: XCTestCase {
    private func eligible(source: UInt64? = 1, selection: MouseDeviceSelection = .selected(1),
                          modifiers: Bool = false, phase: Bool = false,
                          momentum: Bool = false, generated: Bool = false) -> Bool {
        ScrollEligibility(sourceServiceID: source, selection: selection, hasModifiers: modifiers,
                          hasPhase: phase, hasMomentum: momentum, generatedByWinMac: generated).mayTransform
    }

    func testRequiresMatchingKnownSource() {
        XCTAssertTrue(eligible())
        XCTAssertFalse(eligible(source: nil))
        XCTAssertFalse(eligible(source: 2))
        XCTAssertFalse(eligible(selection: .ambiguous))
        XCTAssertFalse(eligible(selection: .none))
        XCTAssertFalse(eligible(selection: .unavailable))
    }

    func testProtectedEventsPassThrough() {
        XCTAssertFalse(eligible(modifiers: true))
        XCTAssertFalse(eligible(phase: true))
        XCTAssertFalse(eligible(momentum: true))
        XCTAssertFalse(eligible(generated: true))
        let horizontal = ScrollEligibility(sourceServiceID: 1, selection: .selected(1), hasModifiers: false,
                                           hasPhase: false, hasMomentum: false, generatedByWinMac: false,
                                           hasOtherAxes: true)
        XCTAssertFalse(horizontal.mayTransform)
    }
}
