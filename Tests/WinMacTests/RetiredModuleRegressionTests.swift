import XCTest
import CoreGraphics
@testable import WinMac

final class RetiredModuleRegressionTests: XCTestCase {
    private func withPreferences(_ body: (UserDefaults, String) throws -> Void) throws {
        let suite = "winmac.tests.retired.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.setPersistentDomain([
            "altTabEnabled": true, "switcherShortcut": "optionTab", "switcherStyle": "list",
            "clipboardHistoryEnabled": true, "maxClipboardItems": 100,
            "didMigrateToMenuBarOnly_v18": true,
            "mousePointerEnabled": true, "mousePointerDisableAccel": false, "mousePointerSpeed": 1.25,
            "aeroSnapEnabled": false, "snapShortcutsEnabled": false, "snapWindowGaps": 7.0,
            "swiftQuitEnabled": true, "swiftQuitExcludedApps": ["example.keep"],
            "ctrlToCmdRemapEnabled": true, "excludedAppsForCtrl": ["example.terminal"]
        ], forName: suite)
        try body(defaults, suite)
    }

    func testRetiredShortcutsPassThroughWithoutPostingInput() throws {
        try withPreferences { defaults, _ in
            for (keyCode, flags): (CGKeyCode, CGEventFlags) in [
                (48, .maskAlternate), (48, [.maskAlternate, .maskShift]), (9, .maskAlternate)
            ] {
                let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true))
                event.flags = flags
                let inputFlags = event.flags
                let result = try XCTUnwrap(EventTapManager.routeKeyEvent(
                    event, defaults: defaults, target: KeyboardTestFixture.editor, trusted: true, layout: .ansiFixture, mapper: CtrlToCmdMapper()))
                XCTAssertTrue(result === event)
                XCTAssertEqual(result.flags, inputFlags)
                XCTAssertEqual(result.getIntegerValueField(.keyboardEventKeycode), Int64(keyCode))
            }

            defaults.set("ctrlTab", forKey: "switcherShortcut")
            let tab = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 48, keyDown: true))
            tab.flags = .maskControl
            let ctrlTab = try XCTUnwrap(EventTapManager.routeKeyEvent(
                tab, defaults: defaults, target: KeyboardTestFixture.editor, trusted: true, layout: .ansiFixture, mapper: CtrlToCmdMapper()))
            XCTAssertTrue(ctrlTab === tab)
            XCTAssertEqual(ctrlTab.flags, .maskControl)
        }
    }

    func testCopyAndPasteRemainKeyboardRemaps() throws {
        try withPreferences { defaults, _ in
            for keyCode: CGKeyCode in [8, 9] {
                let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true))
                event.flags = .maskControl
                let result = try XCTUnwrap(EventTapManager.routeKeyEvent(
                    event, defaults: defaults, target: KeyboardTestFixture.editor, trusted: true, layout: .ansiFixture, mapper: CtrlToCmdMapper()))
                XCTAssertEqual(result.flags, .maskCommand)
                XCTAssertEqual(result.getIntegerValueField(.keyboardEventKeycode), Int64(keyCode))
            }
        }
    }

    @MainActor
    func testLoadingExistingInstallationPreservesAllStoredPreferences() throws {
        try withPreferences { defaults, suite in
            let before = try XCTUnwrap(defaults.persistentDomain(forName: suite)) as NSDictionary
            let settings = AppSettings(defaults: defaults)
            XCTAssertTrue(settings.mousePointerEnabled)
            XCTAssertFalse(settings.mousePointerDisableAccel)
            XCTAssertEqual(settings.mousePointerSpeed, 1.25)
            XCTAssertFalse(settings.aeroSnapEnabled)
            XCTAssertFalse(settings.snapShortcutsEnabled)
            XCTAssertEqual(settings.snapWindowGaps, 7)
            XCTAssertTrue(settings.swiftQuitEnabled)
            XCTAssertEqual(settings.swiftQuitExcludedApps, ["example.keep"])
            XCTAssertTrue(settings.ctrlToCmdRemapEnabled)
            XCTAssertEqual(settings.excludedAppsForCtrl, ["example.terminal"])
            var after = try XCTUnwrap(defaults.persistentDomain(forName: suite))
            XCTAssertNotNil(after.removeValue(forKey: MouseSpeedPreferences.key))
            XCTAssertEqual(after as NSDictionary, before)
        }
    }
}
