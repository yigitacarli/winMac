import XCTest
@testable import WinMac

final class AutoQuitWindowEnrollmentTests: XCTestCase {
    private let first = AutoQuitWindowID(token: AnyHashable(1))
    private let second = AutoQuitWindowID(token: AnyHashable(2))

    private final class Transport {
        var appWatch = false
        var windows = Set<AutoQuitWindowID>()
        var inventory: AutoQuitWindowInventory<Int> = .real([:])
        var canAttach = true, canRegister = true, budget = true
        var calls: [String] = []

        func inspect() -> AutoQuitWindowObservation {
            AutoQuitWindowEnrollment.inspect(
                ensureApplicationWatch: {
                    self.calls.append("watch")
                    if self.canAttach { self.appWatch = true }
                    return self.canAttach
                },
                resetWatch: {
                    self.calls.append("reset"); self.appWatch = false; self.windows = []
                },
                registeredWindows: { self.windows },
                inventory: {
                    self.calls.append("inventory")
                    XCTAssertTrue(self.appWatch, "Creation watcher must precede even an empty AX inventory")
                    return self.inventory
                },
                register: { id, _ in
                    self.calls.append("register")
                    if self.canRegister { self.windows.insert(id) }
                    return self.canRegister
                },
                withinBudget: { self.budget })
        }
    }

    func testInitiallyEmptyAppIsWatchedWithoutPositiveEvidence() {
        let transport = Transport()
        XCTAssertEqual(transport.inspect(), .empty)
        XCTAssertEqual(transport.calls, ["watch", "inventory"])
        XCTAssertTrue(transport.appWatch)
        XCTAssertTrue(transport.windows.isEmpty)
        // Immediate created-event probe: both list and the direct live
        // created element are represented as a confirmed positive inventory.
        transport.inventory = .real([first: 1])
        XCTAssertEqual(transport.inspect(), .observed([first]))
        XCTAssertEqual(transport.windows, [first])
        // Destroy callback consumed the registered identity before recheck.
        transport.windows.remove(first)
        transport.inventory = .real([:])
        XCTAssertEqual(transport.inspect(), .empty)
        XCTAssertTrue(transport.appWatch)
    }

    func testEmptyWithoutDestroyRebuildsAppWatchAndNeverClaimsDefiniteZero() {
        let transport = Transport()
        transport.inventory = .real([first: 1])
        XCTAssertEqual(transport.inspect(), .observed([first]))
        transport.inventory = .real([:])
        XCTAssertEqual(transport.inspect(), .unknown)
        XCTAssertTrue(transport.appWatch)
        XCTAssertTrue(transport.windows.isEmpty)
        XCTAssertEqual(transport.inspect(), .empty)
    }

    func testProtectedWindowKeepsCreationWatcherButDiscardsOldWindowRegistration() {
        let transport = Transport()
        transport.inventory = .real([first: 1])
        XCTAssertEqual(transport.inspect(), .observed([first]))
        transport.inventory = .protected
        XCTAssertEqual(transport.inspect(), .blocked)
        XCTAssertTrue(transport.appWatch)
        XCTAssertTrue(transport.windows.isEmpty)
        transport.inventory = .real([second: 2])
        XCTAssertEqual(transport.inspect(), .observed([second]))
    }

    func testApplicationOrWindowObserverFailureNeverArms() {
        let transport = Transport()
        transport.canAttach = false
        XCTAssertEqual(transport.inspect(), .unknown)
        XCTAssertFalse(transport.appWatch)
        XCTAssertFalse(transport.calls.contains("inventory"))
        transport.canAttach = true
        transport.canRegister = false
        transport.inventory = .real([first: 1])
        XCTAssertEqual(transport.inspect(), .unknown)
        XCTAssertTrue(transport.appWatch)
        XCTAssertTrue(transport.windows.isEmpty)
    }

    func testUnknownInventoryOrBudgetLossTearsDownSafely() {
        let transport = Transport()
        transport.inventory = .unknown
        XCTAssertEqual(transport.inspect(), .unknown)
        XCTAssertFalse(transport.appWatch)
        transport.inventory = .real([first: 1])
        transport.budget = false
        XCTAssertEqual(transport.inspect(), .unknown)
        XCTAssertFalse(transport.appWatch)
        XCTAssertTrue(transport.windows.isEmpty)
    }

    func testMissingOldWindowRebuildsAndRegistersCurrentInventoryOnly() {
        let transport = Transport()
        transport.inventory = .real([first: 1])
        XCTAssertEqual(transport.inspect(), .observed([first]))
        transport.inventory = .real([second: 2])
        XCTAssertEqual(transport.inspect(), .observed([second]))
        XCTAssertEqual(transport.windows, [second])
        XCTAssertTrue(transport.appWatch)
    }
}
