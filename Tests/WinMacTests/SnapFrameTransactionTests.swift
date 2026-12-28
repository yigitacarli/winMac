import XCTest
@testable import WinMac

final class SnapFrameTransactionTests: XCTestCase {
    let before = CGRect(x: 100, y: 100, width: 400, height: 300)
    let target = CGRect(x: 1300, y: 100, width: 600, height: 700)

    func testAcrossDisplayRetriesOneImmediateSequenceWhenFirstFinalSizeClamped() {
        var frame = before, sizes = 0
        var operations: [String] = []
        XCTAssertTrue(SnapFrameTransaction.apply(before: before, target: target,
            adjustSizeFirst: true, acrossDisplays: true, authorized: { true }, read: { frame },
            setPosition: { point in operations.append("position"); frame.origin = point; return true },
            setSize: { size in
                operations.append("size"); sizes += 1
                frame.size = sizes <= 2 ? CGSize(width: size.width, height: 500) : size
                return true
            }, retryAllowed: { $0.minX == self.target.minX }))
        XCTAssertEqual(frame, target)
        XCTAssertEqual(operations, ["size", "position", "size", "size", "position", "size"])
    }

    func testPersistentConstraintRollsBackAndNeverClaimsSuccess() {
        var frame = before, attempts = 0
        XCTAssertFalse(SnapFrameTransaction.apply(before: before, target: target,
            adjustSizeFirst: true, acrossDisplays: true, authorized: { true }, read: { frame },
            setPosition: { frame.origin = $0; attempts += 1; return true },
            setSize: { size in frame.size = size == self.target.size ? CGSize(width: 500,height: 500) : size; return true },
            retryAllowed: { $0.minX == self.target.minX }))
        XCTAssertEqual(frame, before)
        XCTAssertEqual(attempts, 3, "Initial + one retry + rollback")
    }

    func testSameDisplayConstraintNoCrossDisplayRetryAndRollback() {
        var frame = before, positions = 0, retries = 0
        XCTAssertFalse(SnapFrameTransaction.apply(before: before, target: target,
            adjustSizeFirst: true, acrossDisplays: false, authorized: { true }, read: { frame },
            setPosition: { frame.origin = $0; positions += 1; return true },
            setSize: { frame.size = $0 == self.target.size ? .init(width: 500, height: 500) : $0; return true },
            retryAllowed: { _ in retries += 1; return true }))
        XCTAssertEqual(positions, 2)
        XCTAssertEqual(retries, 0)
        XCTAssertEqual(frame, before)
    }

    func testPermissionFocusOrScreenLossAbortsWithoutFurtherWrite() {
        var frame = before, allowed = true, writes = 0
        XCTAssertFalse(SnapFrameTransaction.apply(before: before, target: target,
            adjustSizeFirst: true, acrossDisplays: true, authorized: { allowed }, read: { frame },
            setPosition: { _ in XCTFail("Must not move after authorization loss"); return false },
            setSize: { frame.size = $0; writes += 1; allowed = false; return true },
            retryAllowed: { _ in XCTFail("Must not retry"); return true }))
        XCTAssertEqual(writes, 1)
    }

    func testExternallyChangedCheckpointNeverRetriedOrRolledBack() {
        var frame = before, reads = 0, writes = 0
        let external = CGRect(x: 222, y: 333, width: 444, height: 555)
        XCTAssertFalse(SnapFrameTransaction.apply(before: before, target: target,
            adjustSizeFirst: true, acrossDisplays: true, authorized: { true }, read: {
                reads += 1
                if reads == 3 { frame = external }
                return frame
            }, setPosition: { _ in XCTFail("External move must not be overwritten"); return false },
            setSize: { frame.size = $0; writes += 1; return true },
            retryAllowed: { _ in XCTFail("External move must not be retried"); return true }))
        XCTAssertEqual(frame, external)
        XCTAssertEqual(writes, 1)
    }

    func testUnsnapSkipsInitialSizeSetterLikeRectangle() {
        var frame = before, operations: [String] = []
        XCTAssertTrue(SnapFrameTransaction.apply(before: before, target: target,
            adjustSizeFirst: false, acrossDisplays: false, authorized: { true }, read: { frame },
            setPosition: { operations.append("position"); frame.origin = $0; return true },
            setSize: { operations.append("size"); frame.size = $0; return true },
            retryAllowed: { _ in false }))
        XCTAssertEqual(operations, ["position", "size"])
        XCTAssertEqual(frame, target)
    }
    func testExternalOriginChangeDuringSizeSetterIsNeverOwnedForRollback() {
        var frame = before, writes = 0
        let external = CGRect(x: 777, y: 888, width: 600, height: 700)
        XCTAssertFalse(SnapFrameTransaction.apply(before: before, target: target,
            adjustSizeFirst: true, acrossDisplays: true, authorized: { true }, read: { frame },
            setPosition: { _ in XCTFail("Ambiguous frame must not be moved or rolled back"); return false },
            setSize: { _ in frame = external; writes += 1; return true },
            retryAllowed: { _ in XCTFail("Ambiguous frame must not be retried"); return true }))
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(frame, external)
    }

    func testExternalResizeDuringPositionSetterIsNeverOwnedForRollback() {
        var frame = before, writes = 0
        let external = CGRect(x: target.minX, y: target.minY, width: 1800, height: 1700)
        XCTAssertFalse(SnapFrameTransaction.apply(before: before, target: target,
            adjustSizeFirst: false, acrossDisplays: true, authorized: { true }, read: { frame },
            setPosition: { _ in frame = external; writes += 1; return true },
            setSize: { _ in XCTFail("External resize must not be overwritten"); return false },
            retryAllowed: { _ in XCTFail("Growth is not a display clamp"); return true }))
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(frame, external)
    }

    func testVerifiedCrossDisplayPositionClampMayRecoverFinalSize() {
        let large = CGRect(x: 100, y: 100, width: 900, height: 900)
        var frame = large, sizeCalls = 0
        XCTAssertTrue(SnapFrameTransaction.apply(before: large, target: target,
            adjustSizeFirst: true, acrossDisplays: true, destinationLimit: CGSize(width: 700, height: 750),
            authorized: { true }, read: { frame },
            setPosition: { frame.origin = $0; frame.size = CGSize(width: 700, height: 750); return true },
            setSize: { size in sizeCalls += 1; if sizeCalls > 1 { frame.size = size }; return true },
            retryAllowed: { $0.origin == self.target.origin }))
        XCTAssertEqual(frame, target)
    }

    func testUnexpectedTinyShrinkAtDestinationIsNotOwned() {
        let large = CGRect(x: 100, y: 100, width: 900, height: 900)
        var frame = large, writes = 0
        let external = CGRect(origin: target.origin, size: CGSize(width: 50, height: 50))
        XCTAssertFalse(SnapFrameTransaction.apply(before: large, target: target,
            adjustSizeFirst: false, acrossDisplays: true, destinationLimit: CGSize(width: 700, height: 750),
            authorized: { true }, read: { frame },
            setPosition: { _ in frame = external; writes += 1; return true },
            setSize: { _ in XCTFail("Unexpected tiny resize must never be overwritten"); return false },
            retryAllowed: { _ in XCTFail("Outside known screen clamp"); return true }))
        XCTAssertEqual(frame, external)
        XCTAssertEqual(writes, 1)
    }
}
