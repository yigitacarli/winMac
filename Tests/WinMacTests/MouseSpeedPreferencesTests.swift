import XCTest
@testable import WinMac

final class MouseSpeedPreferencesTests: XCTestCase {
    private func suite() throws -> (UserDefaults, String) {
        let name = "winmac.tests.speed.\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: name)), name)
    }

    func testLegacyMultiplierIsConvertedOnceAndPreserved() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(2.0, forKey: MouseSpeedPreferences.legacyKey)
        let migrated = MouseSpeedPreferences.load(from: defaults)
        XCTAssertEqual(migrated.tracking, 2)
        XCTAssertEqual(LinearMousePointerMath.pointerResolution(fromPointerSpeed: migrated.accelerated), 200, accuracy: 1e-9)
        XCTAssertEqual(defaults.double(forKey: MouseSpeedPreferences.legacyKey), 2)
        XCTAssertEqual(defaults.dictionary(forKey: MouseSpeedPreferences.key)?["version"] as? Int, 2)
        let chosen = MouseSpeedPreferences(accelerated: 0.6, tracking: 5.5)
        chosen.save(to: defaults)
        defaults.set(1.5, forKey: MouseSpeedPreferences.legacyKey)
        XCTAssertEqual(MouseSpeedPreferences.load(from: defaults), chosen)
        XCTAssertEqual(defaults.double(forKey: MouseSpeedPreferences.legacyKey), 1.5)
    }

    func testFreshPreferencesDoNotWriteOnLoad() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let loaded = MouseSpeedPreferences.load(from: defaults)
        XCTAssertNil(defaults.object(forKey: MouseSpeedPreferences.key))
        XCTAssertEqual(loaded.tracking, 1)
        XCTAssertEqual(LinearMousePointerMath.pointerResolution(fromPointerSpeed: loaded.accelerated), 400, accuracy: 1e-9)
        XCTAssertNil(defaults.object(forKey: MouseSpeedPreferences.legacyKey))
    }

    func testBoundsAndUnknownVersionPreserved() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(99, forKey: MouseSpeedPreferences.legacyKey)
        let migrated = MouseSpeedPreferences.load(from: defaults)
        XCTAssertEqual(migrated.accelerated, 1)
        XCTAssertEqual(migrated.tracking, 3)
        defaults.set(["version": 3, "sentinel": "keep"], forKey: MouseSpeedPreferences.key)
        MouseSpeedPreferences(accelerated: 0.2, tracking: 3).save(to: defaults)
        XCTAssertEqual(defaults.dictionary(forKey: MouseSpeedPreferences.key)?["sentinel"] as? String, "keep")
        XCTAssertEqual(defaults.double(forKey: MouseSpeedPreferences.legacyKey), 99)
    }
}
