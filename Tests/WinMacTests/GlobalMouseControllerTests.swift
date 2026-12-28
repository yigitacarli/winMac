import XCTest
@testable import WinMac

@MainActor
private final class MouseServiceFixture: MousePropertyIO {
    let id: UInt64
    let identity = NSObject()
    var available = true
    let original: [MouseProperty: NSNumber]
    var values: [MouseProperty: NSNumber]
    var rejected: Set<MouseProperty> = []
    var unreadable: Set<MouseProperty> = []
    var writes: [(UInt64, MouseProperty, NSNumber)] = []

    init(_ id: UInt64, resolution: Int32 = 400, acceleration: Int32 = 1) {
        self.id = id
        original = [.resolution: NSNumber(value: resolution * 65_536), .linear: 0,
                    .mouseAcceleration: NSNumber(value: acceleration * 65_536), .pointerAcceleration: 6]
        values = original
    }
    func read(_ service: UInt64, _ key: MouseProperty) -> NSNumber? {
        guard id == service, !unreadable.contains(key) else { return nil }
        return values[key]
    }
    func write(_ service: UInt64, _ key: MouseProperty, _ value: NSNumber) -> Bool {
        writes.append((service, key, value))
        guard id == service, available, !rejected.contains(key) else { return false }
        values[key] = value
        return true
    }
    var service: LiveMouseService {
        LiveMouseService(id: id, identity: identity, accelerationType: "HIDMouseAcceleration", io: self)
    }
}

@MainActor
final class GlobalMouseControllerTests: XCTestCase {
    private let global = GlobalMousePreferences(speed: 0.5, trackingSpeed: 1.5, acceleration: 0.7, disableAcceleration: true)
    private func inventory(_ mice: [MouseServiceFixture], present: Set<UInt64>? = nil,
                           selected: Set<UInt64>? = nil) -> LiveMouseInventory {
        let ids = selected ?? Set(mice.map(\.id))
        let selection: MouseDeviceSelection = ids.isEmpty ? .none
            : ids.count == 1 ? .selected(ids.first!) : .multiple(ids)
        return LiveMouseInventory(selection: selection, presentIDs: present ?? Set(mice.map(\.id)),
                                  services: Dictionary(uniqueKeysWithValues: mice.map { ($0.id, $0.service) }))
    }

    func testGlobalPreferencesApplyToTwoDifferentBaselinesAndRestoreIndependently() async {
        let a = MouseServiceFixture(1, resolution: 400, acceleration: 1)
        let b = MouseServiceFixture(2, resolution: 800, acceleration: 2)
        let controller = GlobalMouseController()
        let state = inventory([a, b])
        XCTAssertEqual(controller.reconcile(inventory: state, preferences: global).applied, 2)
        for mouse in [a, b] {
            XCTAssertEqual(mouse.values[.mouseAcceleration], NSNumber(value: Int32(1.5 * 65_536)))
            XCTAssertEqual(mouse.values[.linear], 1)
        }
        XCTAssertEqual(a.values[.resolution], a.original[.resolution])
        XCTAssertEqual(b.values[.resolution], b.original[.resolution])
        XCTAssertFalse(controller.reconcile(inventory: state, preferences: nil).hasProblem)
        XCTAssertEqual(a.values, a.original)
        XCTAssertEqual(b.values, b.original)
        XCTAssertTrue(controller.retainedServiceIDs.isEmpty)
    }

    func testFailureOnOneMouseDoesNotPreventOther() async {
        let a = MouseServiceFixture(1)
        let b = MouseServiceFixture(2)
        a.rejected.insert(.linear)
        let controller = GlobalMouseController()
        let summary = controller.reconcile(inventory: inventory([a, b]), preferences: global)
        XCTAssertEqual(summary.failed, 1)
        XCTAssertEqual(summary.applied, 1)
        XCTAssertEqual(a.values, a.original)
        XCTAssertNotEqual(b.values, b.original)
        XCTAssertEqual(controller.retainedServiceIDs, [2])
        XCTAssertEqual(controller.serviceResults, [1: .failed, 2: .applied])
    }

    func testReadonlyUnclassifiedAndUnreadableDoNotWrite() async {
        let a = MouseServiceFixture(1)
        let b = MouseServiceFixture(2)
        let c = MouseServiceFixture(3)
        let d = MouseServiceFixture(4)
        a.available = false
        b.unreadable.insert(.mouseAcceleration)
        let controller = GlobalMouseController()
        let state = inventory([a,b,c,d], selected: [1,2,4]) // c is not a confirmed mouse
        let result = controller.reconcile(inventory: state, preferences: global)
        XCTAssertEqual(result.unsupported, 2)
        XCTAssertEqual(result.applied, 1)
        XCTAssertTrue(a.writes.isEmpty)
        XCTAssertTrue(b.writes.isEmpty)
        XCTAssertTrue(c.writes.isEmpty)
    }

    func testDetachAndReusedIDNeverInheritPreviousMouseBaseline() async {
        let a = MouseServiceFixture(1, acceleration: 1)
        let b = MouseServiceFixture(2, acceleration: 2)
        let c = MouseServiceFixture(1, acceleration: 3)
        let controller = GlobalMouseController()
        _ = controller.reconcile(inventory: inventory([a, b]), preferences: global)
        _ = controller.reconcile(inventory: inventory([b]), preferences: global)
        XCTAssertEqual(controller.retainedServiceIDs, [2])
        XCTAssertEqual(controller.reconcile(inventory: inventory([b, c]), preferences: global).applied, 2)
        _ = controller.reconcile(inventory: inventory([b, c]), preferences: nil)
        XCTAssertEqual(c.values, c.original)
        XCTAssertEqual(b.values, b.original)
        XCTAssertNotEqual(c.original, a.original)
    }

    func testAbsentScanAndUnexpectedIdentityCannotTransferBaseline() async {
        let a = MouseServiceFixture(1)
        let other = MouseServiceFixture(1, acceleration: 4)
        let controller = GlobalMouseController()
        _ = controller.reconcile(inventory: inventory([a]), preferences: global)
        let writes = a.writes.count
        XCTAssertEqual(controller.reconcile(inventory: nil, preferences: nil).restoreFailed, 1)
        XCTAssertEqual(a.writes.count, writes)
        XCTAssertEqual(controller.reconcile(inventory: inventory([other]), preferences: global).restoreFailed, 1)
        XCTAssertTrue(other.writes.isEmpty)
        XCTAssertEqual(controller.retainedServiceIDs, [1])
        _ = controller.reconcile(inventory: inventory([a]), preferences: nil)
        XCTAssertEqual(a.values, a.original)
    }

    func testPreviouslyWritableMouseNowUnclassifiedIsNeverWritten() async {
        let a = MouseServiceFixture(1)
        let b = MouseServiceFixture(2)
        let controller = GlobalMouseController()
        _ = controller.reconcile(inventory: inventory([a, b]), preferences: global)
        let writes = a.writes.count
        let state = inventory([a,b], selected: [2])
        XCTAssertEqual(controller.reconcile(inventory: state, preferences: nil).restoreFailed, 1)
        XCTAssertEqual(a.writes.count, writes)
        XCTAssertEqual(b.values, b.original)
    }

    func testWakeResyncWithSameLiveServiceDoesNotReplaceOriginal() async {
        let a = MouseServiceFixture(1)
        let b = MouseServiceFixture(2, resolution: 850)
        let controller = GlobalMouseController()
        _ = controller.reconcile(inventory: inventory([a,b]), preferences: global)
        let adjusted = GlobalMousePreferences(speed: 0.7, trackingSpeed: 2.25, acceleration: 0.5, disableAcceleration: true)
        XCTAssertEqual(controller.reconcile(inventory: inventory([a,b]), preferences: adjusted).applied, 2)
        XCTAssertEqual(a.values[.mouseAcceleration], NSNumber(value: Int32(2.25 * 65_536)))
        XCTAssertEqual(b.values[.mouseAcceleration], NSNumber(value: Int32(2.25 * 65_536)))
        _ = controller.reconcile(inventory: inventory([a,b]), preferences: nil)
        XCTAssertEqual(a.values, a.original)
        XCTAssertEqual(b.values, b.original)
    }

    func testMixedLinearAndFallbackDevicesReportOnlyActualTrackingSupport() async {
        let a = MouseServiceFixture(1)
        let b = MouseServiceFixture(2)
        b.unreadable.formUnion([.linear, .pointerAcceleration, .resolution])
        let controller = GlobalMouseController()
        let state = inventory([a,b])
        let summary = controller.reconcile(inventory: state, preferences: global)
        XCTAssertEqual(summary.applied, 2)
        XCTAssertEqual(summary.trackingLimited, 1)
        XCTAssertEqual(b.writes.map { $0.1 }, [.mouseAcceleration])
        XCTAssertEqual(b.values[.mouseAcceleration], -65_536)
        XCTAssertFalse(MousePointerStatus.limited(applied: 2, trackingLimited: 1).trackingSpeedUnavailable)
        XCTAssertTrue(MousePointerStatus.limited(applied: 1, trackingLimited: 1).trackingSpeedUnavailable)
        XCTAssertFalse(controller.reconcile(inventory: state, preferences: nil).hasProblem)
        XCTAssertEqual(a.values, a.original)
        XCTAssertEqual(b.values, b.original)
    }

    func testFailedDisableRestoreMustCompleteBeforeNewOverride() async {
        let mouse = MouseServiceFixture(1)
        let controller = GlobalMouseController()
        let state = inventory([mouse])
        XCTAssertEqual(controller.reconcile(inventory: state, preferences: global).applied, 1)
        mouse.rejected.insert(.linear)
        XCTAssertEqual(controller.reconcile(inventory: state, preferences: nil).restoreFailed, 1)
        let adjusted = GlobalMousePreferences(speed: 0.5, trackingSpeed: 2.5, acceleration: 0.7, disableAcceleration: true)
        let before = mouse.writes.count
        let result = controller.reconcile(inventory: state, preferences: adjusted)
        XCTAssertEqual(result.restoreFailed, 1); XCTAssertEqual(result.applied, 0)
        XCTAssertFalse(mouse.writes.dropFirst(before).contains { $0.1 == .mouseAcceleration && $0.2 == 163_840 })
        mouse.rejected.remove(.linear)
        XCTAssertEqual(controller.reconcile(inventory: state, preferences: adjusted).applied, 1)
        XCTAssertEqual(mouse.values[.mouseAcceleration], 163_840)
        XCTAssertFalse(controller.reconcile(inventory: state, preferences: nil).hasProblem)
        XCTAssertEqual(mouse.values, mouse.original)
    }
    func testDisabledRetryRestoresOnlyOwnedBaselineAfterTransientFailure() async {
        let mouse = MouseServiceFixture(1)
        let unrelated = MouseServiceFixture(2)
        let controller = GlobalMouseController()
        XCTAssertEqual(controller.reconcile(inventory:inventory([mouse]), preferences:global).applied,1)
        mouse.rejected.insert(.linear)
        XCTAssertEqual(controller.reconcile(inventory:inventory([mouse,unrelated]), preferences:nil).restoreFailed,1)
        mouse.rejected.remove(.linear)
        XCTAssertFalse(controller.reconcile(inventory:inventory([mouse,unrelated]), preferences:nil).hasProblem)
        XCTAssertEqual(mouse.values,mouse.original)
        XCTAssertTrue(unrelated.writes.isEmpty)
        XCTAssertTrue(controller.retainedServiceIDs.isEmpty)
    }
}
