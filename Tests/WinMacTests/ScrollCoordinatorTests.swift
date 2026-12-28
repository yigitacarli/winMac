import XCTest
@testable import WinMac

final class ScrollCoordinatorTests: XCTestCase {
    private let configuration = ScrollCoordinator.Configuration(enabled: true, speed: 1, inverted: false, duration: 1)
    private let context = ScrollCoordinator.Context(serviceID: 1, targetApplication: "example.app")
    private func eligibility(source: UInt64? = 1) -> ScrollEligibility {
        ScrollEligibility(sourceServiceID: source, selection: .selected(1), hasModifiers: false,
                          hasPhase: false, hasMomentum: false, generatedByWinMac: false)
    }
    func testOnlyProvenSourceIsConsumed() {
        var coordinator = ScrollCoordinator()
        XCTAssertEqual(coordinator.input(delta: 10, eligibility: eligibility(source: nil), context: context,
                                         configuration: configuration, now: 0), .passThrough)
        XCTAssertEqual(coordinator.input(delta: 10, eligibility: eligibility(), context: context,
                                         configuration: configuration, now: 0), .consumed)
        let sum = (1...360).reduce(0) { $0 + coordinator.advance(now: Double($1)/120, context: context, enabled: true) }
        XCTAssertGreaterThan(sum, 0)
    }
    func testTargetOrPermissionChangeCancelsPendingMovement() {
        var coordinator = ScrollCoordinator()
        XCTAssertEqual(coordinator.input(delta: 10, eligibility: eligibility(), context: context,
                                         configuration: configuration, now: 0), .consumed)
        let other = ScrollCoordinator.Context(serviceID: 1, targetApplication: "other.app")
        XCTAssertEqual(coordinator.advance(now: 1, context: other, enabled: true), 0)
        XCTAssertEqual(coordinator.input(delta: 10, eligibility: eligibility(), context: context,
                                         configuration: configuration, now: 2), .consumed)
        XCTAssertEqual(coordinator.advance(now: 3, context: context, enabled: false), 0)
    }
    func testUnprocessableInputPassesThrough() {
        var coordinator = ScrollCoordinator()
        var bad = configuration
        bad.speed = .nan
        XCTAssertEqual(coordinator.input(delta: 10, eligibility: eligibility(), context: context,
                                         configuration: bad, now: 0), .passThrough)
    }

    func testGeneratedOutputDoesNotCancelRemainingMotion() {
        var coordinator = ScrollCoordinator()
        XCTAssertEqual(coordinator.input(delta: 10, eligibility: eligibility(), context: context,
                                         configuration: configuration, now: 0), .consumed)
        let generated = ScrollEligibility(sourceServiceID: nil, selection: .selected(1),
            hasModifiers: false, hasPhase: false, hasMomentum: false, generatedByWinMac: true)
        XCTAssertEqual(coordinator.input(delta: 1, eligibility: generated, context: nil,
                                         configuration: configuration, now: 0.1), .passThrough)
        let sum = (1...360).reduce(0) { $0 + coordinator.advance(now: Double($1)/120, context: context, enabled: true) }
        XCTAssertGreaterThan(sum, 0)
    }

    func testFractionSurvivesBetweenCompletedMotionsOnSameTarget() {
        var coordinator = ScrollCoordinator()
        var slow = configuration
        slow.speed = 0.25
        var total = 0
        for index in 0..<12 {
            let start = Double(index) * 3
            XCTAssertEqual(coordinator.input(delta: 8, eligibility: eligibility(), context: context,
                                             configuration: slow, now: start), .consumed)
            for frame in 1...360 {
                total += coordinator.advance(now: start + Double(frame)/120, context: context, enabled: true)
            }
        }
        XCTAssertGreaterThan(total, 0)
    }
}
