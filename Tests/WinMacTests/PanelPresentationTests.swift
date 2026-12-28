import AppKit
import XCTest
@testable import WinMac

final class PanelPresentationTests: XCTestCase {
    func testSeparateTapAvailabilityDoesNotMisreportOtherFeatures() {
        let input = PanelStatus(trusted: true, paused: false, scroll: .ready,
                                scrollControlsAvailable: true, eventTapActive: true, scrollTapActive: false)
        XCTAssertEqual(input.inputAvailability, .available)
        XCTAssertFalse(input.scrollDirectionAvailable)
        XCTAssertFalse(input.needsRuntimeRecovery(.init(keyboard: true)))
        let mouse = PanelStatus(trusted: true, paused: false, scroll: .ready,
                                scrollControlsAvailable: true, eventTapActive: false, scrollTapActive: true)
        XCTAssertTrue(mouse.scrollDirectionAvailable)
        XCTAssertEqual(mouse.inputAvailability, .inactive)
    }

    func testPermissionPauseAndIndependentRuntimeStates() {
        let ready = PanelStatus(trusted: true, paused: false, mouse: .applied(2),
                                scroll: .ready, scrollControlsAvailable: true)
        XCTAssertEqual(ready.baseAvailability, .available)
        XCTAssertTrue(ready.cursorControlsAvailable)
        XCTAssertTrue(ready.scrollSettingsAvailable)
        XCTAssertEqual(ready.autoQuitAvailability, .available)

        let denied = PanelStatus(trusted: false, paused: true, mouse: .applied(2),
                                 scroll: .ready, scrollControlsAvailable: true)
        XCTAssertEqual(denied.baseAvailability, .permissionRequired)
        XCTAssertFalse(denied.cursorControlsAvailable)
        XCTAssertFalse(denied.scrollSettingsAvailable)
        let paused = PanelStatus(trusted: true, paused: true, mouse: .applied(2),
                                 scroll: .ready, scrollControlsAvailable: true)
        XCTAssertEqual(paused.baseAvailability, .paused)
        XCTAssertFalse(paused.cursorControlsAvailable)
        XCTAssertFalse(paused.scrollSettingsAvailable)

        let unsupportedPointer = PanelStatus(trusted: true, paused: false, mouse: .unsupported,
                                             scroll: .ready, scrollControlsAvailable: true)
        XCTAssertFalse(unsupportedPointer.cursorControlsAvailable)
        XCTAssertTrue(unsupportedPointer.cursorModeEditable)
        XCTAssertTrue(unsupportedPointer.scrollSettingsAvailable)
        let failedScroll = PanelStatus(trusted: true, paused: false, mouse: .applied(1),
                                       scroll: .outputFailure, scrollControlsAvailable: true)
        XCTAssertTrue(failedScroll.cursorControlsAvailable)
        XCTAssertFalse(failedScroll.scrollSettingsAvailable)
        XCTAssertTrue(failedScroll.scrollDirectionAvailable, "Direction is independent of synthetic output failure")
        XCTAssertTrue(failedScroll.scrollSpeedAvailable, "Native speed fallback is independent of synthetic output failure")
        let inactive = PanelStatus(trusted: true, paused: false, mouse: .disabled,
                                   scroll: .unavailable, eventTapActive: false, scrollTapActive: false, hotKeysActive: false, autoQuitActive: false)
        XCTAssertEqual(inactive.inputAvailability, .inactive)
        XCTAssertEqual(inactive.autoQuitAvailability, .inactive)
        XCTAssertFalse(inactive.cursorControlsAvailable)
        XCTAssertFalse(inactive.scrollSettingsAvailable)
        XCTAssertTrue(inactive.snapSettingsEditable)
        XCTAssertTrue(inactive.exclusionSettingsEditable)
        XCTAssertFalse(paused.cursorModeEditable)
        XCTAssertFalse(paused.snapSettingsEditable)
        XCTAssertFalse(denied.exclusionSettingsEditable)
        XCTAssertTrue(inactive.needsRuntimeRecovery(.init(keyboard: true)))
        XCTAssertTrue(inactive.needsRuntimeRecovery(.init(snapShortcuts: true)))
        XCTAssertTrue(inactive.needsRuntimeRecovery(.init(autoQuit: true)))
        XCTAssertFalse(inactive.needsRuntimeRecovery(.init()))
        XCTAssertFalse(unsupportedPointer.needsRuntimeRecovery(.init(mouse: true)))
        XCTAssertFalse(paused.needsRuntimeRecovery(.init(mouse: true)))
        XCTAssertFalse(PanelStatus(trusted: true, paused: false, mouse: .noDevice)
            .needsRuntimeRecovery(.init(mouse: true)))
    }

    func testTypedRestoreAndLimitedStatusesDoNotDependOnText() {
        XCTAssertTrue(MousePointerStatus.restoreFailed.hasRestoreFailure)
        let partial = MousePointerStatus.partial(applied: 2, unsupported: 1, failed: 1,
                                                 restoreFailed: 1, trackingLimited: 1)
        XCTAssertTrue(partial.hasRestoreFailure)
        XCTAssertTrue(partial.cursorControlsAvailable)
        XCTAssertFalse(partial.trackingSpeedUnavailable)
        XCTAssertNotNil(partial.panelIssue)
        XCTAssertFalse(MousePointerStatus.error.hasRestoreFailure)
        XCTAssertFalse(MousePointerStatus.noDevice.cursorControlsAvailable)
        XCTAssertNotEqual(MousePointerStatus.noDevice.panelIssue, MousePointerStatus.unsupported.panelIssue)
        XCTAssertNil(MousePointerStatus.applied(1).panelIssue)
        XCTAssertTrue(MousePointerStatus.limited(applied: 1, trackingLimited: 1).trackingSpeedUnavailable)
        XCTAssertTrue(MousePointerStatus.limited(applied: 1, trackingLimited: 1).cursorControlsAvailable)
    }

    func testValuesRetainNativeScaleAndBothLocalizedUnits() {
        L10n.$languageOverride.withValue(.tr) {
            XCTAssertEqual(PanelValueFormat.number.formatted(40), "40,00")
            XCTAssertEqual(PanelValueFormat.number.formatted(0.37), "0,37")
            XCTAssertEqual(PanelValueFormat.multiplier.formatted(1), "1,00×")
            XCTAssertEqual(PanelValueFormat.multiplier.accessibilityValue(1), "1,00 kat")
            XCTAssertEqual(PanelValueFormat.seconds.formatted(0.2), "0,20 sn")
            XCTAssertEqual(PanelValueFormat.seconds.accessibilityValue(0.2), "0,20 saniye")
            XCTAssertEqual(PanelValueFormat.seconds.formatted(0), "Anında")
            XCTAssertEqual(PanelValueFormat.seconds.accessibilityValue(0), "0 saniye, anında")
        }
        L10n.$languageOverride.withValue(.en) {
            XCTAssertEqual(PanelValueFormat.number.formatted(40), "40.00")
            XCTAssertEqual(PanelValueFormat.number.formatted(0.37), "0.37")
            XCTAssertEqual(PanelValueFormat.multiplier.formatted(1), "1.00×")
            XCTAssertEqual(PanelValueFormat.multiplier.accessibilityValue(1), "1.00 times")
            XCTAssertEqual(PanelValueFormat.seconds.formatted(0.2), "0.20 s")
            XCTAssertEqual(PanelValueFormat.seconds.accessibilityValue(0.2), "0.20 seconds")
            XCTAssertEqual(PanelValueFormat.seconds.formatted(0), "Instant")
            XCTAssertEqual(PanelValueFormat.seconds.accessibilityValue(0), "0 seconds, instant")
        }
    }

    func testSliderStepsPreserveBoundsAndStoredQuantization() {
        XCTAssertEqual(PanelSliderValue.quantized(1.024, range: 0...40, step: 0.05), 1, accuracy: 0.000001)
        XCTAssertEqual(PanelSliderValue.quantized(1.026, range: 0...40, step: 0.05), 1.05, accuracy: 0.000001)
        XCTAssertEqual(PanelSliderValue.quantized(0.376, range: 0...1, step: 0.01), 0.38, accuracy: 0.000001)
        XCTAssertEqual(PanelSliderValue.quantized(0.29, range: 0.25...3, step: 0.05), 0.30, accuracy: 0.000001)
        XCTAssertEqual(PanelSliderValue.quantized(-1, range: 0...1, step: 0.05), 0, accuracy: 0.000001)
        XCTAssertEqual(PanelSliderValue.quantized(100, range: 0...40, step: 0.05), 40, accuracy: 0.000001)
    }

    func testExclusionsUsePermanentPolicyAndCaseInsensitiveStorage() {
        let music = PanelAppInfo(id: "COM.Apple.Music", name: "Müzik", availability:.installed)
        let byName = PanelAppInfo(id: "example.vm", name: "Parallels", runtimeName: "Parallels", availability:.running)
        let custom = PanelAppInfo(id: "example.Editor", name: "Editor", availability:.installed)
        let fallback = PanelAppInfo(id: "example.unknown", name: nil)
        let system = PanelAppInfo(id:"com.apple.finder",name:"Finder")
        let service = PanelAppInfo(id:"example.system",name:"System",systemPath:true)
        for app in [music, byName, custom, fallback, system] {
            XCTAssertEqual(app.permanentlyProtected,AutoQuitSafety.isSystemProtected(app.id))
        }
        XCTAssertFalse(music.permanentlyProtected)
        XCTAssertFalse(byName.permanentlyProtected)
        XCTAssertFalse(custom.permanentlyProtected)
        XCTAssertTrue(system.permanentlyProtected)
        XCTAssertTrue(service.permanentlyProtected)
        XCTAssertEqual(fallback.displayName, fallback.id)
        XCTAssertEqual(music.accessibilityName, "Müzik, COM.Apple.Music")
        let saved = ["com.apple.Music", "example.editor", "EXAMPLE.EDITOR", "example.other"]
        XCTAssertEqual(PanelExclusionPolicy.uniqueIDs(saved), ["com.apple.Music", "example.editor", "example.other"])
        XCTAssertFalse(PanelExclusionPolicy.canAdd(custom, to: saved))
        XCTAssertTrue(PanelExclusionPolicy.canAdd(music, to: []))
        XCTAssertTrue(PanelExclusionPolicy.canAdd(byName, to: []))
        XCTAssertFalse(PanelExclusionPolicy.canAdd(system, to: []))
        XCTAssertFalse(PanelExclusionPolicy.canAdd(fallback, to: saved))
        XCTAssertEqual(PanelExclusionPolicy.rejection(fallback,to:saved),.unavailable)
        XCTAssertEqual(PanelExclusionPolicy.rejection(custom, to: saved), .alreadyExcluded)
        XCTAssertEqual(PanelExclusionPolicy.rejection(music, to: saved), .alreadyExcluded)
        XCTAssertEqual(PanelExclusionPolicy.rejection(system, to: saved), .permanentlyProtected)
        let duplicateName = PanelAppInfo(id: "example.editor2", name: "Editor", availability:.installed)
        XCTAssertEqual(PanelExclusionPolicy.menuLabel(custom, among: [custom, duplicateName]), "Editor · example.Editor")
        XCTAssertEqual(PanelExclusionPolicy.menuLabel(custom, among: [custom]), "Editor")
        XCTAssertTrue(PanelExclusionPolicy.hasDuplicateName(custom, among: [custom, duplicateName]))
        XCTAssertEqual(PanelExclusionPolicy.removing(custom, from: [custom.id, duplicateName.id]), [duplicateName.id])
        XCTAssertEqual(PanelExclusionPolicy.removing(music, from: saved), ["example.editor","EXAMPLE.EDITOR","example.other"])
        XCTAssertEqual(PanelExclusionPolicy.removing(custom, from: saved), ["com.apple.Music", "example.other"])
    }


    @MainActor func testVisibleExclusionsOnlyUseVerifiedInventoryAndPreservePolicy() {
        let saved = ["net.battle.net","ru.keepcoder.Telegram","example.manual","example.installed"]
        var available: [String:PanelAppInfo] = [
            "example.installed": .init(id:"example.installed",name:"Installed",availability:.installed),
            "com.apple.terminal": .init(id:"com.apple.terminal",name:nil,availability:.installed),
            "example.virtual": .init(id:"example.virtual",name:"Parallels",runtimeName:"Parallels",availability:.running)
        ]
        let catalog=PanelAppCatalog(lookup:{ id in
            available[id.lowercased()] ?? .init(id:id,name:nil)
        },running:{ available.values.filter{$0.availability == .running} })
        let policy=AutoQuitProtectionPolicy.legacy
        func visible() -> [String] {
            catalog.rows(PanelExclusionPolicy.effectiveIDs(saved:saved,protection:policy,running:catalog.running())).map(\.id)
        }
        XCTAssertEqual(Set(visible()),Set(["example.installed","com.apple.terminal","example.virtual"]))
        XCTAssertTrue(AutoQuitSafety.isExcluded(bundleID:"net.battle.net",name:"",exclusions:Set(saved),protection:policy))
        XCTAssertTrue(AutoQuitSafety.isExcluded(bundleID:"ru.keepcoder.Telegram",name:"",exclusions:Set(saved),protection:policy))
        XCTAssertTrue(AutoQuitSafety.isExcluded(bundleID:"example.manual",name:"",exclusions:Set(saved),protection:policy))
        // Later installation / launch shows the still-protected app; removal from
        // inventory hides it again without mutating saved settings or protection.
        available["net.battle.net"] = .init(id:"net.battle.net",name:"Battle.net",availability:.installed)
        XCTAssertTrue(visible().contains("net.battle.net"))
        available.removeValue(forKey:"net.battle.net")
        XCTAssertFalse(visible().contains("net.battle.net"))
        XCTAssertEqual(PanelExclusionPolicy.rejection(.init(id:"example.manual",name:nil),to:saved),.alreadyExcluded)
    }

    func testDormantVerifiedDynamicLegacyDefaultIsVisibleAndCannotBeAddedTwice() {
        let app=PanelAppInfo(id:"com.vmware.syntheticfixture",name:"Generated VMware fixture",availability:.installed)
        let absent=PanelAppInfo(id:"com.vmware.absentfixture",name:nil)
        let policy=AutoQuitProtectionPolicy.legacy
        XCTAssertTrue(policy.isDefaultProtected(bundleID:app.id,name:""))
        let ids=PanelExclusionPolicy.effectiveIDs(saved:[],protection:policy,running:[],verifiedCandidates:[app,absent])
        XCTAssertTrue(ids.contains(app.id))
        XCTAssertFalse(ids.contains(absent.id))
        XCTAssertEqual(PanelExclusionPolicy.rejection(app,to:[],protection:policy),.alreadyExcluded)
        XCTAssertEqual(PanelExclusionPolicy.rejection(absent,to:[],protection:policy),.unavailable)
        XCTAssertTrue(PanelExclusionPolicy.canAdd(app,to:[],protection:.fresh))
        var changed=policy
        XCTAssertTrue(changed.removeProtection(bundleID:app.id,at:Date(timeIntervalSince1970:20)))
        XCTAssertFalse(PanelExclusionPolicy.effectiveIDs(saved:[],protection:changed,running:[],verifiedCandidates:[app]).contains(app.id))
        XCTAssertTrue(PanelExclusionPolicy.canAdd(app,to:[],protection:changed))
        let byName=PanelAppInfo(id:"example.virtual",name:"Parallels",availability:.installed)
        let missing=PanelAppInfo(id:"example.missing",name:"Parallels",availability:.unavailable)
        XCTAssertTrue(policy.isDefaultProtected(bundleID:byName.id,name:byName.protectionMatchName))
        XCTAssertTrue(PanelExclusionPolicy.effectiveIDs(saved:[],protection:policy,running:[],verifiedCandidates:[byName,missing]).contains(byName.id))
        XCTAssertFalse(PanelExclusionPolicy.effectiveIDs(saved:[],protection:policy,running:[],verifiedCandidates:[byName,missing]).contains(missing.id))
        XCTAssertEqual(PanelExclusionPolicy.rejection(byName,to:[],protection:policy),.alreadyExcluded)
        XCTAssertTrue(changed.removeProtection(bundleID:byName.id,at:Date(timeIntervalSince1970:20)))
        XCTAssertTrue(PanelExclusionPolicy.canAdd(byName,to:[],protection:changed))
    }

    @MainActor func testInstalledMetadataRequiresExactExistingAppBundle() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("WinMacInventory-\(UUID())",isDirectory:true)
        let url=folder.appendingPathComponent("Fixture.app",isDirectory:true)
        let contents=url.appendingPathComponent("Contents",isDirectory:true)
        try FileManager.default.createDirectory(at:contents,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let data=try PropertyListSerialization.data(fromPropertyList:["CFBundleIdentifier":"example.verified","CFBundlePackageType":"APPL","CFBundleName":"Fixture"],format:.xml,options:0)
        try data.write(to:contents.appendingPathComponent("Info.plist"))
        XCTAssertNotNil(PanelAppCatalog.verifiedBundle(at:url,matching:"EXAMPLE.VERIFIED"))
        XCTAssertNil(PanelAppCatalog.verifiedBundle(at:url,matching:"example.other"))
        try FileManager.default.removeItem(at:url)
        XCTAssertNil(PanelAppCatalog.verifiedBundle(at:url,matching:"example.verified"))
    }

    @MainActor
    func testArrowMovementUsesFocusedTabAndWrapsIndependentlyOfSavedSelection() {
        let selection = PanelSelection()
        selection.tab = .mouse
        // Tab navigation can focus General while Mouse is still selected.
        XCTAssertEqual(selection.move(from: .general, offset: 1), .mouse)
        selection.tab = .mouse
        XCTAssertEqual(selection.move(from: .snap, offset: 1), .autoQuit)
        XCTAssertEqual(selection.tab, .autoQuit)
        XCTAssertEqual(selection.move(from: .mouse, offset: -1), .general)
        let revision = selection.focusRevision
        selection.requestSelectedTabFocus()
        XCTAssertEqual(selection.tab, .general)
        XCTAssertEqual(selection.focusRevision, revision + 1)
    }
}
