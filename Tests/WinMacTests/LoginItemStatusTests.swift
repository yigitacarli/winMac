import XCTest
import ServiceManagement
@testable import WinMac

final class LoginItemStatusTests: XCTestCase {
    func testStatusDistinguishesPreferenceFromSystemState() {
        XCTAssertEqual(LoginItemStatus.message(.enabled, requested: true), L10n.text("Sistemde etkin"))
        XCTAssertEqual(LoginItemStatus.message(.enabled, requested: false), L10n.text("Tercih kapalı, ancak sistemde etkin"))
        XCTAssertEqual(LoginItemStatus.message(.notRegistered, requested: true), L10n.text("Sistemde kayıtlı değil"))
        XCTAssertEqual(LoginItemStatus.message(.requiresApproval, requested: true), L10n.text("Sistem ayarlarında onay bekliyor"))
    }
}
