import XCTest
@testable import WinMac

final class AutoQuitSafetyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 100)
    private let config = AutoQuitConfiguration(enabled: true, trusted: true, exclusions: [], delay: 2)
    private let app = AutoQuitApplication(identity: .init(pid: 42, launchDate: Date(timeIntervalSince1970: 1)),
        bundleID: "example.editor", name: "Editor", bundlePath: "/Applications/Editor.app")

    func testOnlyEnabledTrustedVisibleWindowlessNonExcludedAppCanTerminate() {
        XCTAssertTrue(AutoQuitSafety.isEligible(app, ownPID: 5, config: config, now: now))
        XCTAssertTrue(AutoQuitSafety.mayTerminate(.empty))
        for observation in [AutoQuitWindowObservation.unknown, .blocked, .observed([.init(token: AnyHashable(1))]), .observed([])] {
            XCTAssertFalse(AutoQuitSafety.mayTerminate(observation))
        }
        var changed = config
        changed.enabled = false
        XCTAssertFalse(AutoQuitSafety.isEligible(app, ownPID: 5, config: changed, now: now))
        changed = config; changed.trusted = false
        XCTAssertFalse(AutoQuitSafety.isEligible(app, ownPID: 5, config: changed, now: now))
        changed = config; changed.exclusions = ["EXAMPLE.EDITOR"]
        XCTAssertFalse(AutoQuitSafety.isEligible(app, ownPID: 5, config: changed, now: now))
        XCTAssertFalse(AutoQuitSafety.isEligible(app, ownPID: app.identity.pid, config: config, now: now))
        for mutate in [
            { (app: inout AutoQuitApplication) in app.regular = false },
            { (app: inout AutoQuitApplication) in app.finishedLaunching = false },
            { (app: inout AutoQuitApplication) in app.terminated = true },
            { (app: inout AutoQuitApplication) in app.hidden = true },
            { (app: inout AutoQuitApplication) in app.bundleID = nil },
            { (app: inout AutoQuitApplication) in app.bundlePath = nil },
            { (app: inout AutoQuitApplication) in app.bundlePath = "/System/Library/CoreServices/Helper.app" }
        ] {
            var changedApp = app
            mutate(&changedApp)
            XCTAssertFalse(AutoQuitSafety.isEligible(changedApp, ownPID: 5, config: config, now: now))
        }
        XCTAssertFalse(AutoQuitSafety.isEligible(app, ownPID: 5, config: config, now: Date(timeIntervalSince1970: 3)))
    }

    func testAllExistingProtectedBundleIDsAndNamesRemainExcluded() {
        for bundleID in AutoQuitSafety.legacyProtectedBundleIDs {
            var protected = app
            protected.bundleID = bundleID.uppercased()
            XCTAssertFalse(AutoQuitSafety.isEligible(protected, ownPID: 5, config: config, now: now), bundleID)
        }
        for name in ["Riot Client", "League", "Steam", "EpicGames", "Battle.net", "JetBrains", "Xcode", "VMware", "Parallels", "VirtualBox"] {
            var protected = app
            protected.name = name
            XCTAssertFalse(AutoQuitSafety.isEligible(protected, ownPID: 5, config: config, now: now), name)
        }
    }

    func testDelayPreferenceBoundsOnlyTimerValue() {
        for (raw, result) in [(0.0, 0.1), (-1, 0.1), (2, 2), (Double.infinity, 2), (1e20, 3600)] {
            var changed = config
            changed.delay = raw
            XCTAssertEqual(changed.confirmationDelay, result)
            XCTAssertEqual(changed.delay, raw)
        }
    }

    func testRealWindowRequiresStandardRoleNotModalMinimizedUnknownOrZeroSize() {
        func armable(owner: Int32 = 42, role: String? = "AXWindow", subrole: String? = "AXStandardWindow",
                     minimized: Bool? = false, modal: Bool? = false, attachedDialog: Bool? = false,
                     size: CGSize? = CGSize(width: 800, height: 600)) -> Bool {
            AutoQuitSafety.isRealWindow(owner: owner, expected: 42, role: role, subrole: subrole,
                                         minimized: minimized, modal: modal, attachedDialog: attachedDialog, size: size)
        }
        XCTAssertTrue(armable())
        XCTAssertFalse(armable(owner: 99))
        XCTAssertFalse(armable(role: "AXSheet"))
        XCTAssertFalse(armable(subrole: "AXDialog"))
        XCTAssertFalse(armable(subrole: "AXSystemDialog"))
        XCTAssertFalse(armable(subrole: nil))
        XCTAssertFalse(armable(minimized: true))
        XCTAssertFalse(armable(minimized: nil))
        XCTAssertFalse(armable(modal: true))
        XCTAssertFalse(armable(modal: nil))
        XCTAssertFalse(armable(attachedDialog: true))
        XCTAssertFalse(armable(attachedDialog: nil))
        XCTAssertFalse(armable(size: nil))
        XCTAssertFalse(armable(size: .zero))
    }

    func testFullScreenAndUnknownAttributesProtectWithoutArming() {
        func classify(_ fullScreen: Bool?, modal: Bool? = false,
                      minimized: Bool? = false) -> AutoQuitSafety.WindowClassification {
            AutoQuitSafety.classifyWindow(owner: 42, expected: 42, role: "AXWindow", subrole: "AXStandardWindow",
                minimized: minimized, modal: modal, attachedDialog: false, fullScreen: fullScreen,
                size: CGSize(width: 800, height: 600))
        }
        XCTAssertEqual(classify(false), .real)
        XCTAssertEqual(classify(true), .protected)
        XCTAssertEqual(classify(nil), .unknown)
        XCTAssertEqual(classify(nil, modal: true), .protected)
        XCTAssertEqual(classify(nil, minimized: true), .protected)
    }

    func testAttachedChildRoleClassifierBlocksSheetsAndDialogs() {
        XCTAssertEqual(AutoQuitSafety.hasAttachedDialog(roles: ["AXToolbar", "AXGroup"]), false)
        XCTAssertEqual(AutoQuitSafety.hasAttachedDialog(roles: []), false)
        for role in ["AXSheet", "AXWindow", "AXDialog"] {
            XCTAssertEqual(AutoQuitSafety.hasAttachedDialog(roles: ["AXGroup", role]), true)
        }
        XCTAssertNil(AutoQuitSafety.hasAttachedDialog(roles: nil))
    }
}
