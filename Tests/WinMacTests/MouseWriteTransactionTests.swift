import XCTest
@testable import WinMac

private final class FakeMouseIO: MousePropertyIO {
    var available = true
    var values: [UInt64: [MouseProperty: NSNumber]] = [:]
    var unreadable: Set<MouseProperty> = []
    var rejected: Set<MouseProperty> = []
    var mismatch: Set<MouseProperty> = []
    var writes: [(UInt64, MouseProperty, NSNumber)] = []
    func read(_ service: UInt64, _ key: MouseProperty) -> NSNumber? {
        unreadable.contains(key) ? nil : values[service]?[key]
    }
    func write(_ service: UInt64, _ key: MouseProperty, _ value: NSNumber) -> Bool {
        writes.append((service, key, value))
        if rejected.contains(key) { return false }
        values[service]?[key] = mismatch.contains(key) ? NSNumber(value: value.int32Value + 1) : value
        return true
    }
}

@MainActor
final class MouseWriteTransactionTests: XCTestCase {
    private let original: [MouseProperty: NSNumber] = [.resolution: 400, .linear: 0, .mouseAcceleration: 5, .pointerAcceleration: 6]
    private let target: [MouseProperty: NSNumber] = [.resolution: 200, .linear: 1, .mouseAcceleration: -1, .pointerAcceleration: -1]
    private func fixture() -> FakeMouseIO {
        let io = FakeMouseIO()
        io.values = [1: original, 2: original]
        return io
    }
    func testMissingAPIAndReadFailureNeverWrite() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        io.available = false
        XCTAssertEqual(tx.apply(service: 1, io: io, target: target), .unsupported)
        io.available = true
        io.unreadable.insert(.pointerAcceleration)
        XCTAssertEqual(tx.apply(service: 1, io: io, target: target), .unsupported)
        XCTAssertTrue(io.writes.isEmpty)
    }
    func testApplyAndRestoreAllFieldsOnSameService() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        XCTAssertEqual(tx.apply(service: 1, io: io, target: target), .applied)
        XCTAssertEqual(io.values[1], target)
        XCTAssertEqual(tx.restore(service: 1, io: io), .restored)
        XCTAssertEqual(io.values[1], original)
        XCTAssertEqual(io.values[2], original)
    }
    func testPartialWriteFailureRollsBack() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        io.rejected.insert(.mouseAcceleration)
        XCTAssertEqual(tx.apply(service: 1, io: io, target: target), .failed)
        XCTAssertEqual(io.values[1], original)
        XCTAssertEqual(io.values[2], original)
    }
    func testReadbackMismatchIsNotSuccess() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        io.mismatch.insert(.mouseAcceleration)
        XCTAssertEqual(tx.apply(service: 1, io: io, target: target), .rollbackFailed)
        XCTAssertEqual(io.values[1]?[.resolution], original[.resolution])
        XCTAssertEqual(io.values[1]?[.linear], original[.linear])
        XCTAssertEqual(io.values[2], original)
    }

    func testRestoreNeverUsesOneServiceBaselineForAnother() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        XCTAssertEqual(tx.apply(service: 1, io: io, target: target), .applied)
        let writesBefore = io.writes.count
        XCTAssertEqual(tx.restore(service: 2, io: io), .restored)
        XCTAssertEqual(io.writes.count, writesBefore)
        XCTAssertEqual(io.values[2], original)
        XCTAssertEqual(tx.restore(service: 1, io: io), .restored)
    }
    func testRestoreFailureIsReported() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        XCTAssertEqual(tx.apply(service: 1, io: io, target: target), .applied)
        io.rejected.insert(.linear)
        XCTAssertEqual(tx.restore(service: 1, io: io), .rollbackFailed)
    }

    func testRepeatedUpdatesRestoreOriginalValues() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        XCTAssertEqual(tx.apply(service: 1, io: io, target: target), .applied)
        var adjusted = target
        adjusted[.resolution] = 300
        XCTAssertEqual(tx.apply(service: 1, io: io, target: adjusted), .applied)
        XCTAssertEqual(tx.restore(service: 1, io: io), .restored)
        XCTAssertEqual(io.values[1], original)
    }

    func testExternalChangeIsNotOverwrittenByRestore() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        XCTAssertEqual(tx.apply(service: 1, io: io, target: target), .applied)
        io.values[1]?[.linear] = 9
        XCTAssertEqual(tx.restore(service: 1, io: io), .rollbackFailed)
        XCTAssertEqual(io.values[1]?[.linear], 9)
        XCTAssertEqual(io.values[1]?[.resolution], original[.resolution])
        XCTAssertEqual(io.values[2], original)
    }

    func testPartialReadableBaselineAllowsOnlyRequestedFields() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        io.unreadable = [.resolution, .pointerAcceleration]
        let partial: [MouseProperty: NSNumber] = [.linear: 1, .mouseAcceleration: 50]
        XCTAssertEqual(tx.apply(service: 1, io: io, target: partial), .applied)
        XCTAssertEqual(Set(io.writes.map { $0.1 }), [.linear, .mouseAcceleration])
        XCTAssertEqual(tx.restore(service: 1, io: io), .restored)
        XCTAssertEqual(io.values[1], original)
    }

    func testFallbackMinusOneRestoresWithoutOtherFields() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        io.unreadable = [.resolution, .linear, .pointerAcceleration]
        let fallback: [MouseProperty: NSNumber] = [.mouseAcceleration: -65_536]
        XCTAssertEqual(tx.apply(service: 1, io: io, target: fallback), .applied)
        XCTAssertEqual(io.writes.map { $0.1 }, [.mouseAcceleration])
        XCTAssertEqual(tx.restore(service: 1, io: io), .restored)
        XCTAssertEqual(io.values[1], original)
    }

    func testResolutionChangeRewritesActiveAccelerationEvenIfItAlreadyMatches() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        let accelerated: [MouseProperty: NSNumber] = [.linear: 0, .resolution: 200, .mouseAcceleration: 5]
        XCTAssertEqual(tx.apply(service: 1, io: io, target: accelerated, refreshAcceleration: .mouseAcceleration), .applied)
        XCTAssertEqual(io.writes.map { $0.1 }, [.resolution, .mouseAcceleration])
        XCTAssertEqual(tx.restore(service: 1, io: io), .restored)
        XCTAssertEqual(io.writes.map { $0.1 }, [.resolution, .mouseAcceleration, .resolution, .mouseAcceleration])
        XCTAssertEqual(io.values[1], original)
    }

    func testSwitchingAcceleratedToLinearRestoresObsoleteResolutionThenMode() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        let accelerated: [MouseProperty: NSNumber] = [.linear: 0, .resolution: 200, .mouseAcceleration: 50]
        XCTAssertEqual(tx.apply(service: 1, io: io, target: accelerated, refreshAcceleration: .mouseAcceleration), .applied)
        let linear: [MouseProperty: NSNumber] = [.linear: 1, .mouseAcceleration: 50]
        io.writes.removeAll()
        XCTAssertEqual(tx.apply(service: 1, io: io, target: linear, refreshAcceleration: .mouseAcceleration), .applied)
        XCTAssertEqual(io.values[1]?[.resolution], original[.resolution])
        XCTAssertEqual(io.writes.map { $0.1 }, [.linear, .resolution, .mouseAcceleration])
        XCTAssertEqual(tx.restore(service: 1, io: io), .restored)
        XCTAssertEqual(io.values[1], original)
    }

    func testMissingRequiredBaselinePreventsAnyWrites() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        io.unreadable = [.mouseAcceleration]
        let required: [MouseProperty: NSNumber] = [.linear: 1, .mouseAcceleration: -65_536]
        XCTAssertEqual(tx.apply(service: 1, io: io, target: required), .unsupported)
        XCTAssertTrue(io.writes.isEmpty)
    }

    func testResolutionRefreshFailureDoesNotClaimSuccessfulApplication() async {
        let io = fixture()
        let tx = MouseWriteTransaction()
        io.rejected.insert(.mouseAcceleration)
        let accelerated: [MouseProperty: NSNumber] = [.resolution: 300, .mouseAcceleration: 5]
        XCTAssertEqual(tx.apply(service: 1, io: io, target: accelerated, refreshAcceleration: .mouseAcceleration), .rollbackFailed)
        XCTAssertEqual(io.values[1]?[.resolution], original[.resolution])
    }

}
