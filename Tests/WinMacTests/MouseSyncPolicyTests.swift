import XCTest
@testable import WinMac

final class MouseSyncPolicyTests: XCTestCase {
    func testUnavailableMonitoringNeverInvokesDeviceWrite() {
        var writes = 0
        var restored: MousePointerStatus?
        MouseSyncPolicy.sync(enabled: true, monitoring: false,
                             deactivate: { restored = $0 }, apply: { writes += 1 })
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(restored, .monitorUnavailable)
    }

    func testEnabledMonitoredDeviceCanApplyAndDisabledRestores() {
        var writes = 0
        var restored: MousePointerStatus?
        MouseSyncPolicy.sync(enabled: true, monitoring: true,
                             deactivate: { restored = $0 }, apply: { writes += 1 })
        XCTAssertEqual(writes, 1)
        MouseSyncPolicy.sync(enabled: false, monitoring: true,
                             deactivate: { restored = $0 }, apply: { writes += 1 })
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(restored, .disabled)
    }
}
