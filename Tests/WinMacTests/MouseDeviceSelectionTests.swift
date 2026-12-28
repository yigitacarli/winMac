import XCTest
@testable import WinMac

final class MouseDeviceSelectionTests: XCTestCase {
    private func candidate(_ id: UInt64?, transport: String? = "USB", mouse: Bool = true,
                           touchpad: Bool = false, builtIn: Bool = false, page: Int? = 1,
                           usage: Int? = 2) -> MouseDeviceCandidate {
        MouseDeviceCandidate(registryID: id, transport: transport, conformsToMouse: mouse,
                             conformsToTouchpad: touchpad, isBuiltIn: builtIn,
                             primaryUsagePage: page, primaryUsage: usage)
    }

    func testEmptyInventory() {
        XCTAssertEqual(MouseDeviceSelection.choose([]), .none)
    }

    func testAllConfirmedUSBAndBluetoothMiceAreSelected() {
        XCTAssertEqual(MouseDeviceSelection.choose([candidate(12)]), .selected(12))
        XCTAssertEqual(MouseDeviceSelection.choose([candidate(12), candidate(13, transport: "Bluetooth"),
                                                     candidate(14, transport: "Bluetooth Low Energy")]),
                       .multiple([12, 13, 14]))
    }

    func testTrackpadInternalAndUnknownNeverBecomeWritable() {
        XCTAssertEqual(MouseDeviceSelection.choose([
            candidate(1, touchpad: true), candidate(2, builtIn: true)
        ]), .none)
        XCTAssertEqual(MouseDeviceSelection.choose([
            candidate(3, transport: nil), candidate(4, mouse: false), candidate(5, usage: 1),
            candidate(6, transport: "SPI"), candidate(7, page: nil), candidate(nil)
        ]), .ambiguous)
    }

    func testUnknownDoesNotBlockVerifiedMouse() {
        XCTAssertEqual(MouseDeviceSelection.choose([candidate(12), candidate(nil),
                                                     candidate(1, touchpad: true),
                                                     candidate(2, mouse: false)]), .selected(12))
    }

    func testDuplicateIDsAreNotWritableButOtherServicesRemainEligible() {
        XCTAssertEqual(MouseDeviceSelection.choose([candidate(12), candidate(12)]), .ambiguous)
        XCTAssertEqual(MouseDeviceSelection.choose([candidate(12), candidate(12), candidate(13)]), .selected(13))
    }

    func testSelectionContainsOnlyIndependentlyConfirmedServices() {
        let result = MouseDeviceSelection.choose([candidate(12), candidate(15), candidate(13, touchpad: true)])
        XCTAssertTrue(result.contains(12))
        XCTAssertTrue(result.contains(15))
        XCTAssertFalse(result.contains(13))
        XCTAssertFalse(MouseDeviceSelection.unavailable.contains(12))
    }
}
