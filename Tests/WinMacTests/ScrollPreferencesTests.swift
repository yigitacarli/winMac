import XCTest
@testable import WinMac

final class ScrollPreferencesTests: XCTestCase {
    func testPersistenceAndPointerPreferenceIsolation() throws {
        let domain = "WinMacTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(0.75, forKey: "mousePointerSpeed")
        let preferences = ScrollPreferences(speed: 1.5, inverted: true, duration: 0.4)
        preferences.save(to: defaults)
        XCTAssertEqual(ScrollPreferences.load(from: defaults), preferences)
        XCTAssertEqual(defaults.double(forKey: "mousePointerSpeed"), 0.75)
    }

    func testInvalidValuesFallBackWithoutChangingStoredValues() throws {
        let domain = "WinMacTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(-1.0, forKey: "scrollSpeed")
        defaults.set(2.0, forKey: "scrollDuration")
        XCTAssertEqual(ScrollPreferences.load(from: defaults), ScrollPreferences())
        XCTAssertEqual(defaults.double(forKey: "scrollSpeed"), -1)
    }

    func testZeroSmoothingPersistsWithoutChangingOtherPreferences() throws {
        let name = "WinMacTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(2.5, forKey: "mousePointerSpeed")
        let settings = ScrollPreferences(speed: 1.25, inverted: true, duration: 0)
        settings.save(to: defaults)
        XCTAssertEqual(ScrollPreferences.load(from: defaults), settings)
        XCTAssertEqual(defaults.double(forKey: "mousePointerSpeed"), 2.5)
    }

}
