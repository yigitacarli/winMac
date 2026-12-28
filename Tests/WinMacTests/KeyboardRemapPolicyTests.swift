import XCTest
import CoreGraphics
@testable import WinMac

/// Only synthetic events and a disposable preference collection; no live
/// keyboard input, real application query, notification or system posting.
final class KeyboardRemapPolicyTests: XCTestCase {
    func testKeyUpMatchesMappedDown() throws {
        let fixture = try KeyboardTestFixture()
        let down = try fixture.route(key: 8, flags: .maskControl)
        let up = try fixture.route(key: 8, flags: .maskControl, down: false)
        XCTAssertEqual(down.flags, .maskCommand)
        XCTAssertEqual(up.flags, .maskCommand)
    }

    func testExactlySevenMappingsAndActualTapMaskIncludesDownAndUp() throws {
        let fixture = try KeyboardTestFixture()
        let expected: [(CGKeyCode, String, String)] = [
            (8, "C", "Kopyala"), (9, "V", "Yapıştır"), (7, "X", "Kes"), (6, "Z", "Geri al"),
            (0, "A", "Tümünü seç"), (1, "S", "Kaydet"), (3, "F", "Bul")
        ]
        XCTAssertEqual(KeyboardRemapPolicy.mappings.map(\.keyCode), expected.map(\.0))
        XCTAssertEqual(KeyboardRemapPolicy.mappings.map(\.letter), expected.map(\.1))
        XCTAssertEqual(KeyboardRemapPolicy.mappings.map(\.label), expected.map { L10n.text($0.2) })
        XCTAssertEqual(KeyboardRemapPolicy.targetKeys.count, 7)
        for (key, _, _) in expected {
            let before = try fixture.event(key: key, flags: .maskControl)
            let after = fixture.route(before)
            XCTAssertTrue(after === before)
            XCTAssertEqual(after.flags, .maskCommand)
            XCTAssertEqual(after.getIntegerValueField(.keyboardEventKeycode), Int64(key))
            XCTAssertEqual(after.type, .keyDown)
            let noControlRepeat = try fixture.event(key: key, flags: [], repeatEvent: true)
            XCTAssertEqual(fixture.route(noControlRepeat).flags, [])
            let release = try fixture.event(key: key, flags: [], down: false)
            let result = fixture.route(release)
            XCTAssertTrue(result === release)
            XCTAssertEqual(result.flags, .maskCommand)
            XCTAssertEqual(result.getIntegerValueField(.keyboardEventKeycode), Int64(key))
            XCTAssertEqual(result.type, .keyUp)
        }
        let expectedTypes: [CGEventType] = [.keyDown, .keyUp, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        let expectedMask = expectedTypes.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        XCTAssertEqual(EventTapManager.observedEventMask, expectedMask)
    }

    func testAllUnlistedPhysicalKeysPassDownRepeatAndUpEvenWithLegacyOptionsEnabled() throws {
        let fixture = try KeyboardTestFixture()
        for key in CGKeyCode(0)...127 where !KeyboardRemapPolicy.targetKeys.contains(key) {
            for (down, repeatEvent) in [(true, false), (true, true), (false, false)] {
                let event = try fixture.event(key: key, flags: .maskControl, down: down, repeatEvent: repeatEvent)
                let result = fixture.route(event)
                XCTAssertTrue(event === result)
                XCTAssertEqual(result.flags, .maskControl)
                XCTAssertEqual(result.getIntegerValueField(.keyboardEventKeycode), Int64(key))
            }
        }
    }

    func testExtraModifiersAndNativeCommandPassOnAllSevenKeys() throws {
        let fixture = try KeyboardTestFixture()
        let cases: [CGEventFlags] = [
            [], .maskCommand, .maskAlternate, .maskShift,
            [.maskControl, .maskCommand], [.maskControl, .maskAlternate], [.maskControl, .maskShift],
            [.maskControl, .maskSecondaryFn], [.maskControl, .maskHelp],
            [.maskControl, .maskNumericPad], [.maskCommand, .maskShift], [.maskCommand, .maskAlternate],
            CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x20)
        ]
        for key in KeyboardRemapPolicy.targetKeys {
            for flags in cases {
                XCTAssertEqual(try fixture.route(key: key, flags: flags).flags, flags)
                XCTAssertEqual(try fixture.route(key: key, flags: flags, repeatEvent: true).flags, flags)
                XCTAssertEqual(try fixture.route(key: key, flags: flags, down: false).flags, flags)
            }
        }
    }

    func testCapsLockDoesNotBlockControlShortcutsAndKeepsLatchedState() throws {
        let fixture = try KeyboardTestFixture()
        let lock = CGEventFlags(rawValue: CGEventFlags.maskAlphaShift.rawValue | 0x80)
        let input = lock.union(.maskControl).union(CGEventFlags(rawValue: 0x1))
        let expected = lock.union(.maskCommand).union(CGEventFlags(rawValue: 0x8))
        XCTAssertTrue(KeyboardRemapPolicy.needsLayoutLookup(enabled: true, hasHeld: false,
            type: .keyDown, flags: input, repeatEvent: false, marker: 0))
        for key in KeyboardRemapPolicy.targetKeys {
            XCTAssertEqual(try fixture.route(key: key, flags: input).flags, expected)
            XCTAssertEqual(try fixture.route(key: key, flags: input, repeatEvent: true).flags, expected)
            XCTAssertEqual(try fixture.route(key: key, flags: lock, down: false).flags, expected)
        }
        let extraShift = input.union(.maskShift)
        XCTAssertEqual(try fixture.route(key: 8, flags: extraShift).flags, extraShift)
        XCTAssertEqual(try fixture.route(key: 8, flags: lock).flags, lock)
    }

    func testRemovedSystemAndEditingShortcutsNeverConsume() throws {
        let fixture = try KeyboardTestFixture()
        let cases: [(CGKeyCode, CGEventFlags)] = [
            (37, [.maskCommand, .maskAlternate]), // old screen lock
            (14, .maskAlternate), (2, .maskAlternate), // old Finder and desktop
            (53, [.maskControl, .maskShift]), // old task manager
            (1, [.maskCommand, .maskShift]), // screenshot combination
            (16, .maskControl), (6, [.maskControl, .maskShift]), (17, [.maskControl, .maskShift]),
            (51, .maskControl), (117, .maskControl), (123, .maskControl), (124, .maskControl),
            (123, [.maskControl, .maskAlternate]), (124, [.maskControl, .maskAlternate]),
            (126, [.maskControl, .maskAlternate]), (125, [.maskControl, .maskAlternate]),
            (48, .maskAlternate), (9, .maskAlternate)
        ]
        for (key, flags) in cases {
            for down in [true, false] {
                let original = try fixture.event(key: key, flags: flags, down: down)
                let result = fixture.route(original)
                XCTAssertTrue(result === original)
                XCTAssertEqual(result.flags, flags)
                XCTAssertEqual(result.getIntegerValueField(.keyboardEventKeycode), Int64(key))
            }
        }
    }

    func testTerminalAndCustomExclusionsKeepUnknownCopyNativeButIDEPasteWorks() throws {
        let fixture = try KeyboardTestFixture()
        // Explicit legacy list is preserved; known terminal safety is not
        // disabled even by an empty/custom stored list.
        fixture.defaults.set(["custom.tool"], forKey: "excludedAppsForCtrl")
        for bundleID in KeyboardRemapPolicy.defaultTerminalIDs + ["CUSTOM.TOOL"] {
            fixture.target = .init(pid: 43, launchDate: Date(timeIntervalSince1970: 10), bundleID: bundleID)
            for key in KeyboardRemapPolicy.targetKeys {
                let flags: CGEventFlags = key == 9 ? .maskCommand : .maskControl
                XCTAssertEqual(try fixture.route(key: key, flags: .maskControl).flags, flags)
                XCTAssertEqual(try fixture.route(key: key, flags: .maskControl, down: false).flags, flags)
                XCTAssertEqual(try fixture.route(key: key, flags: [.maskControl, .maskShift]).flags, [.maskControl, .maskShift])
                XCTAssertEqual(try fixture.route(key: key, flags: [.maskControl, .maskShift], down: false).flags, [.maskControl, .maskShift])
            }
        }
        fixture.defaults.set(["custom.tool", "com.jetbrains.idea"], forKey: "excludedAppsForCtrl")
        for bundleID in ["com.apple.dt.Xcode", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders",
                         "com.cursor.Cursor", "com.google.antigravity", "com.jetbrains.idea",
                         "com.jetbrains.pycharm", "COM.JETBRAINS.CLION", "com.sublimetext.4", "dev.zed.Zed"] {
            fixture.target = .init(pid: 44, launchDate: Date(timeIntervalSince1970: 11), bundleID: bundleID)
            for key in KeyboardRemapPolicy.targetKeys {
                let flags: CGEventFlags = key == 9 ? .maskCommand : .maskControl
                XCTAssertEqual(try fixture.route(key: key, flags: .maskControl).flags, flags)
                XCTAssertEqual(try fixture.route(key: key, flags: .maskControl, down: false).flags, flags)
            }
        }
    }

    func testTerminalSelectionCopyAndAntigravityPasteWithoutHijackingShell() throws {
        let fixture = try KeyboardTestFixture()
        fixture.target = .init(pid: 43, launchDate: Date(timeIntervalSince1970: 10), bundleID: "com.apple.Terminal")
        fixture.focus = .classify(role: "AXTextArea", subrole: nil, rangeLength: 8)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        XCTAssertEqual(fixture.focusReads, 1)
        fixture.focus = .classify(role: "AXTextArea", subrole: nil, rangeLength: 0)
        let repeatEvent = try fixture.event(key: 8, flags: .maskControl, repeatEvent: true)
        var suppressed = false
        _ = EventTapManager.routeKeyEvent(repeatEvent, defaults: fixture.defaults, target: fixture.target,
            trusted: true, layout: fixture.layout, mapper: fixture.mapper,
            focusLookup: { _ in fixture.focus }, suppressRepeat: { suppressed = true })
        XCTAssertTrue(suppressed, "Never leak an accepted selected-copy held repeat as SIGINT")
        XCTAssertEqual(try fixture.route(key: 8, flags: [], down: false).flags, .maskCommand)
        XCTAssertEqual(fixture.focusReads, 1) // same held press release; no remote read
        for selection in [KeyboardFocusEvidence.Selection.empty, .unknown] {
            fixture.focus = .init(kind: .ambiguous, selection: selection, element: nil)
            XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskControl)
            XCTAssertEqual(try fixture.route(key: 8, flags: [], down: false).flags, [])
        }
        fixture.focus = .classify(role: "AXTextArea", subrole: nil, rangeLength: 10)
        for key in KeyboardRemapPolicy.targetKeys where key != 8 && key != 9 {
            XCTAssertEqual(try fixture.route(key: key, flags: .maskControl).flags, .maskControl)
        }
        let reads = fixture.focusReads
        XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl).flags, .maskCommand)
        XCTAssertEqual(fixture.focusReads, reads)
        fixture.target = .init(pid: 44, launchDate: Date(timeIntervalSince1970: 11), bundleID: "com.google.antigravity")
        fixture.focus = .unknown
        XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl).flags, .maskCommand)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskControl)
        fixture.focus = .classify(role: "AXTextArea", subrole: nil, rangeLength: 4)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        XCTAssertEqual(try fixture.route(key: 0, flags: .maskControl).flags, .maskControl)
        // Electron hidden terminal input can also be AXTextField.
        fixture.focus = .classify(role: "AXTextField", subrole: nil, rangeLength: 0)
        XCTAssertEqual(try fixture.route(key: 0, flags: .maskControl).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl).flags, .maskCommand)
        fixture.focus = .classify(role: "AXTextField", subrole: "AXSearchField", rangeLength: 0)
        for key in KeyboardRemapPolicy.targetKeys {
            XCTAssertEqual(try fixture.route(key: key, flags: .maskControl).flags, .maskCommand)
            XCTAssertEqual(try fixture.route(key: key, flags: [], down: false).flags, .maskCommand)
        }
        fixture.focus = .classify(role: "AXTextField", subrole: "AXSecureTextField", rangeLength: 5)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskControl)
        fixture.secureInput = true
        XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl).flags, .maskControl)
    }

    func testDisabledAndUnknownTargetNeverMapOrphanRepeatsOrReleases() throws {
        let fixture = try KeyboardTestFixture()
        fixture.defaults.set(false, forKey: "ctrlToCmdRemapEnabled")
        for target: KeyboardTarget? in [KeyboardTestFixture.editor, .init(pid: 43, launchDate: Date(timeIntervalSince1970: 1), bundleID: "com.apple.Terminal"), nil] {
            fixture.target = target
            XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl).flags, .maskControl)
            XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl, down: false).flags, .maskControl)
        }
        fixture.defaults.set(true, forKey: "ctrlToCmdRemapEnabled")
        fixture.target = nil
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskControl)
        fixture.target = KeyboardTestFixture.editor
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, down: false).flags, .maskControl)
        XCTAssertNil(KeyboardTarget.make(pid: 0, launchDate: Date(), bundleID: "example.editor"))
        XCTAssertNil(KeyboardTarget.make(pid: 42, launchDate: nil, bundleID: "example.editor"))
        XCTAssertNil(KeyboardTarget.make(pid: 42, launchDate: Date(), bundleID: nil))
    }

    func testRepeatAndReleaseFollowInitialMappedPressAndControlReleaseOrder() throws {
        let fixture = try KeyboardTestFixture()
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskCommand)
        XCTAssertEqual(try fixture.route(key: 8, flags: [], repeatEvent: true).flags, [])
        XCTAssertEqual(try fixture.route(key: 8, flags: [], down: false).flags, .maskCommand)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, down: false).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskControl)
    }

    func testIndependentHeldMappingForMultipleKeysAndNewNonrepeatDown() throws {
        let fixture = try KeyboardTestFixture()
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl).flags, .maskCommand)
        XCTAssertEqual(try fixture.route(key: 8, flags: [], down: false).flags, .maskCommand)
        XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl, repeatEvent: true).flags, .maskCommand)
        // A new physical nonrepeat down replaces stale evidence if a release
        // was lost while the event tap was unavailable.
        XCTAssertEqual(try fixture.route(key: 9, flags: []).flags, [])
        XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl, down: false).flags, .maskControl)
    }

    func testPassedInitialPressCannotBecomeMappedBySubsequentControl() throws {
        let fixture = try KeyboardTestFixture()
        XCTAssertEqual(try fixture.route(key: 8, flags: []).flags, [])
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, down: false).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: [.maskControl, .maskShift]).flags, [.maskControl, .maskShift])
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, down: false).flags, .maskControl)
    }

    func testExtraModifierDuringHeldRepeatDoesNotCreateNewCommand() throws {
        let fixture = try KeyboardTestFixture()
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        XCTAssertEqual(try fixture.route(key: 8, flags: [.maskControl, .maskShift], repeatEvent: true).flags, [.maskControl, .maskShift])
        XCTAssertEqual(try fixture.route(key: 8, flags: [.maskControl, .maskAlternate], repeatEvent: true).flags, [.maskControl, .maskAlternate])
        // A release can finish its existing mapped chord; no new down occurs.
        XCTAssertEqual(try fixture.route(key: 8, flags: [.maskControl, .maskShift], down: false).flags, [.maskCommand, .maskShift])
    }

    func testSelectedTerminalCopyDisableSuppressesHeldRepeatAndPairsRelease() throws {
        let fixture=try KeyboardTestFixture()
        fixture.target = .init(pid:43,launchDate:Date(timeIntervalSince1970:10),bundleID:"com.apple.Terminal")
        fixture.focus = .classify(role:"AXTextArea",subrole:nil,rangeLength:8)
        XCTAssertEqual(try fixture.route(key:8,flags:.maskControl).flags,.maskCommand)
        fixture.defaults.set(false,forKey:"ctrlToCmdRemapEnabled")
        fixture.mapper.featureToggled(enabled:false)
        fixture.focus = .classify(role:"AXTextArea",subrole:nil,rangeLength:0)
        for enabled in [false,true] {
            fixture.defaults.set(enabled,forKey:"ctrlToCmdRemapEnabled")
            fixture.mapper.featureToggled(enabled:enabled)
            let repeatEvent=try fixture.event(key:8,flags:.maskControl,repeatEvent:true)
            var suppressed=false
            _=EventTapManager.routeKeyEvent(repeatEvent,defaults:fixture.defaults,target:fixture.target,
                trusted:true,layout:fixture.layout,mapper:fixture.mapper,
                focusLookup:{_ in XCTFail("No extra remote AX repeat");return .unknown},
                suppressRepeat:{suppressed=true})
            XCTAssertTrue(suppressed,"Owned terminal copy repeat must not become SIGINT during drain")
        }
        XCTAssertEqual(try fixture.route(key:8,flags:[],down:false).flags,.maskCommand)
        XCTAssertFalse(fixture.mapper.hasPendingRelease)
        XCTAssertEqual(try fixture.route(key:8,flags:.maskControl).flags,.maskControl,
            "New no-selection terminal Ctrl+C stays native")
    }

    func testFinalContextRecheckRejectsLayoutOrPermissionChangeInsideRemoteFocusQuery() throws {
        let fixture=try KeyboardTestFixture()
        let target=fixture.target
        let focus=KeyboardFocusEvidence.classify(role:"AXTextArea",subrole:nil,rangeLength:8)
        var current:KeyboardLayoutSnapshot?=fixture.layout
        var trusted=true
        XCTAssertFalse(EventTapManager.revalidateKeyboardContext(expectedTarget:target,expectedLayout:fixture.layout,
            expectedFocus:focus,currentTarget:{target},currentLayout:{current},
            currentFocus:{_ in current=nil;return focus},canDeliver:{trusted}))
        current=fixture.layout
        XCTAssertFalse(EventTapManager.revalidateKeyboardContext(expectedTarget:target,expectedLayout:fixture.layout,
            expectedFocus:focus,currentTarget:{target},currentLayout:{current},
            currentFocus:{_ in trusted=false;return focus},canDeliver:{trusted}))
        trusted=true
        XCTAssertTrue(EventTapManager.revalidateKeyboardContext(expectedTarget:target,expectedLayout:fixture.layout,
            expectedFocus:focus,currentTarget:{target},currentLayout:{current},
            currentFocus:{_ in focus},canDeliver:{trusted}))
    }

    func testToggleOffDrainsMappedReleaseButNeverNewOrOldRepeats() throws {
        let fixture = try KeyboardTestFixture()
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        fixture.defaults.set(false, forKey: "ctrlToCmdRemapEnabled")
        fixture.mapper.featureToggled(enabled: false)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl).flags, .maskControl)
        fixture.defaults.set(true, forKey: "ctrlToCmdRemapEnabled")
        fixture.mapper.featureToggled(enabled: true)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl, repeatEvent: true).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: [], down: false).flags, .maskCommand)
        XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl, down: false).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
    }

    func testFocusIdentityPermissionAndResetCancelHeldMappingsWithoutPosting() throws {
        let fixture = try KeyboardTestFixture()
        for reason in 0..<5 {
            fixture.target = KeyboardTestFixture.editor
            fixture.trusted = true
            fixture.mapper.reset()
            XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
            switch reason {
            case 0: fixture.target = .init(pid: 99, launchDate: Date(timeIntervalSince1970: 10), bundleID: "example.editor")
            case 1: fixture.target = .init(pid: 42, launchDate: Date(timeIntervalSince1970: 99), bundleID: "example.editor")
            case 2: fixture.target = nil
            case 3: fixture.trusted = false
            default: fixture.mapper.reset()
            }
            XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskControl)
            fixture.target = KeyboardTestFixture.editor
            fixture.trusted = true
            XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, down: false).flags, .maskControl)
        }
    }

    func testExplicitOtherRecipientAndExclusionEditDoNotCarryHeldMapping() throws {
        let fixture = try KeyboardTestFixture()
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        let mismatched = try fixture.event(key: 8, flags: .maskControl, repeatEvent: true)
        mismatched.setIntegerValueField(.eventTargetUnixProcessID, value: 99)
        XCTAssertEqual(fixture.route(mismatched).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, down: false).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        fixture.defaults.set(["example.editor"], forKey: "excludedAppsForCtrl")
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, down: false).flags, .maskControl)
    }

    func testOnlyDeviceSideControlBitsConvertAndNonModifierFlagsSurvive() throws {
        let fixture = try KeyboardTestFixture()
        let control = CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x2000 | CGEventFlags.maskNonCoalesced.rawValue)
        let wanted = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x10 | CGEventFlags.maskNonCoalesced.rawValue)
        XCTAssertEqual(try fixture.route(key: 8, flags: control).flags, wanted)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskNonCoalesced, down: false).flags, wanted)
    }
}

final class KeyboardTestFixture {
    static let editor = KeyboardTarget(pid: 42, launchDate: Date(timeIntervalSince1970: 1), bundleID: "example.editor")
    let mapper = CtrlToCmdMapper()
    let defaults: UserDefaults
    let suite: String
    var target: KeyboardTarget? = editor
    var trusted = true
    var layout: KeyboardLayoutSnapshot? = .ansiFixture
    var secureInput = false
    var focus: KeyboardFocusEvidence = .unknown
    var focusReads = 0

    init() throws {
        suite = "winmac.k1.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.setPersistentDomain([
            "ctrlToCmdRemapEnabled": true, "ctrlBackspaceWordDelete": true, "ctrlArrowWordJump": true,
            "winLToLockEnabled": true, "ctrlShiftEscTaskManager": true, "winEToFileExplorer": true,
            "winDToShowDesktop": true, "clipboardHistoryEnabled": true, "altTabEnabled": true
        ], forName: suite)
    }
    deinit { defaults.removePersistentDomain(forName: suite) }

    func event(key: CGKeyCode, flags: CGEventFlags, down: Bool = true, repeatEvent: Bool = false) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: key, keyDown: down))
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: repeatEvent ? 1 : 0)
        event.setIntegerValueField(.eventTargetUnixProcessID, value: 0)
        return event
    }

    func route(_ event: CGEvent) -> CGEvent {
        EventTapManager.routeKeyEvent(event, defaults: defaults, target: target, trusted: trusted, layout: layout, secureInput: secureInput, mapper: mapper,
            focusLookup: { _ in self.focusReads += 1; return self.focus })
    }

    func route(key: CGKeyCode, flags: CGEventFlags, down: Bool = true, repeatEvent: Bool = false) throws -> CGEvent {
        route(try event(key: key, flags: flags, down: down, repeatEvent: repeatEvent))
    }
}
