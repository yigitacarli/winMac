import Carbon
import CoreGraphics
import XCTest
@testable import WinMac

/// Logical shortcut proof for native read-only system layout tables and
/// isolated fake layouts. No input source selection or real event posting.
@MainActor
final class KeyboardLayoutTests: XCTestCase {
    private func source(_ id: String) throws -> TISInputSource {
        let list = try XCTUnwrap(TISCreateInputSourceList(
            [kTISPropertyInputSourceType: kTISTypeKeyboardLayout] as CFDictionary, true)?.takeRetainedValue() as? [TISInputSource])
        return try XCTUnwrap(list.first { KeyboardLayoutResolver.property($0, kTISPropertyInputSourceID) as String? == id })
    }

    func testAppleUSAndTurkishQOnANSIISOJIS() throws {
        for id in ["com.apple.keylayout.US", "com.apple.keylayout.ABC", "com.apple.keylayout.Turkish-QWERTY",
                   "com.apple.keylayout.Turkish-QWERTY-PC"] {
            let source = try source(id)
            for type: UInt32 in [40, 41, 42] {
                let table = try XCTUnwrap(KeyboardLayoutResolver.snapshot(source: source, keyboardType: type))
                XCTAssertEqual(table.matches, KeyboardLayoutSnapshot.ansiFixture.matches)
            }
        }
    }

    func testAppleTurkishFMovesSevenLogicalLettersAcrossANSIISOJIS() throws {
        for (id, x): (String, CGKeyCode) in [("com.apple.keylayout.Turkish-Standard", 42), ("com.apple.keylayout.Turkish", 27)] {
            let source = try source(id)
            let expected: [CGKeyCode: String] = [9: "C", 8: "V", x: "X", 45: "Z", 3: "A", 46: "S", 12: "F"]
            for type: UInt32 in [40, 41, 42] {
                let table = try XCTUnwrap(KeyboardLayoutResolver.snapshot(source: source, keyboardType: type))
                XCTAssertEqual(table.matches.count, 7)
                for (key, letter) in expected {
                    XCTAssertEqual(table.matches[key], .init(letter: letter, commandKey: key))
                }
            }
        }
    }

    func testAppleDvorakAndCommandQWERTYUseSeparateDestinationKeyCodes() throws {
        let input: [CGKeyCode: String] = [0: "A", 11: "X", 16: "F", 34: "C", 41: "S", 44: "Z", 47: "V"]
        for id in ["com.apple.keylayout.Dvorak", "com.apple.keylayout.DVORAK-QWERTYCMD"] {
            let source = try source(id)
            for type: UInt32 in [40, 41, 42] {
                let table = try XCTUnwrap(KeyboardLayoutResolver.snapshot(source: source, keyboardType: type))
                XCTAssertEqual(table.matches.count, 7)
                for (key, letter) in input {
                    let ansi = KeyboardRemapPolicy.mappings.first { $0.letter == letter }!.keyCode
                    XCTAssertEqual(table.matches[key], .init(letter: letter, commandKey: id.hasSuffix("QWERTYCMD") ? ansi : key))
                }
            }
        }
    }

    func testUnknownDeadNonASCIIAndAmbiguousSourcesOrDestinationsAreRaw() throws {
        let input: [CGKeyCode: String] = [8:"c", 9:"c", 10:"v", 11:"x", 12:"é", 13:"a", 14:"s", 15:"c\u{301}", 16:"z"]
        let command: [CGKeyCode: String] = [8:"c", 9:"v", 10:"v", 11:"x", 12:"f", 13:"A", 14:"s", 15:"z"]
        let snapshot = KeyboardLayoutSnapshot.build(sourceID: "fake", keyboardType: 40) { key, cmd in
            cmd ? command[key] : input[key]
        }
        XCTAssertNil(snapshot.matches[8])
        XCTAssertNil(snapshot.matches[9])
        XCTAssertNil(snapshot.matches[10])
        XCTAssertNil(snapshot.matches[12])
        XCTAssertNil(snapshot.matches[15])
        XCTAssertEqual(snapshot.matches[11], .init(letter: "X", commandKey: 11))
        XCTAssertEqual(snapshot.matches[13], .init(letter: "A", commandKey: 13))
        XCTAssertEqual(snapshot.matches[16], .init(letter: "Z", commandKey: 15))
        let fixture = try KeyboardTestFixture()
        fixture.layout = snapshot
        for key: CGKeyCode in [8,9,10,12,15] {
            XCTAssertEqual(try fixture.route(key: key, flags: .maskControl).flags, .maskControl)
        }
        fixture.layout = nil
        XCTAssertEqual(try fixture.route(key: 11, flags: .maskControl).flags, .maskControl)
    }

    func testTurkishFTerminalAndCustomPasteOnlyFollowSemanticVNotAnsiCode() throws {
        let actual = try source("com.apple.keylayout.Turkish-Standard")
        let snapshot = try XCTUnwrap(KeyboardLayoutResolver.snapshot(source: actual, keyboardType: 40))
        let fixture = try KeyboardTestFixture()
        fixture.layout = snapshot
        fixture.defaults.set(["CUSTOM.TOOL"], forKey: "excludedAppsForCtrl")
        for bundle in ["com.apple.Terminal", "custom.tool", "com.microsoft.VSCode"] {
            fixture.target = .init(pid: 43, launchDate: Date(timeIntervalSince1970: 1), bundleID: bundle)
            XCTAssertEqual(try fixture.route(key: 9, flags: .maskControl).flags, .maskControl, "Logical C is native")
            let paste: CGEventFlags = .maskCommand
            XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, paste, "Logical V only")
            XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, down: false).flags, paste)
        }
    }

    func testDifferentCommandKeyPairsExactlyAndMarkedReplayDoesNotEraseHeldPress() throws {
        let fixture = try KeyboardTestFixture()
        fixture.layout = try XCTUnwrap(KeyboardLayoutResolver.snapshot(source: source("com.apple.keylayout.DVORAK-QWERTYCMD"), keyboardType: 40))
        let down = try fixture.route(key: 34, flags: .maskControl)
        XCTAssertEqual(down.flags, .maskCommand)
        XCTAssertEqual(down.getIntegerValueField(.keyboardEventKeycode), 8)
        XCTAssertEqual(down.getIntegerValueField(.eventSourceUserData), CtrlToCmdMapper.convertedEventMarker)
        XCTAssertTrue(fixture.route(down) === down)
        XCTAssertTrue(fixture.mapper.hasPendingRelease)
        let repeatEvent = try fixture.route(key: 34, flags: .maskControl, repeatEvent: true)
        XCTAssertEqual(repeatEvent.getIntegerValueField(.keyboardEventKeycode), 8)
        XCTAssertEqual(repeatEvent.flags, .maskCommand)
        let release = try fixture.route(key: 34, flags: [], down: false)
        XCTAssertEqual(release.getIntegerValueField(.keyboardEventKeycode), 8)
        XCTAssertEqual(release.flags, .maskCommand)
        XCTAssertFalse(fixture.mapper.hasPendingRelease)
        let ansiPhysical = try fixture.route(key: 8, flags: .maskControl)
        XCTAssertEqual(ansiPhysical.flags, .maskControl)
        XCTAssertEqual(ansiPhysical.getIntegerValueField(.keyboardEventKeycode), 8)
        XCTAssertEqual(ansiPhysical.getIntegerValueField(.eventSourceUserData), 0)
    }

    func testLayoutOrHardwareTypeChangeAndUnknownSourceClearHeldMapping() throws {
        let fixture = try KeyboardTestFixture()
        let initial = fixture.layout
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        fixture.layout = try XCTUnwrap(KeyboardLayoutResolver.snapshot(source: source("com.apple.keylayout.Turkish-Standard"), keyboardType: 41))
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskControl)
        fixture.layout = initial
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, down: false).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        fixture.layout = nil
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskControl)
        fixture.layout = initial
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, down: false).flags, .maskControl)
    }

    func testSecureInputForeignMetadataAndOtherTargetClearOldEvidence() throws {
        let fixture = try KeyboardTestFixture()
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        fixture.secureInput = true
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskControl)
        fixture.secureInput = false
        XCTAssertEqual(try fixture.route(key: 8, flags: [], down: false).flags, [])
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        let foreign = try fixture.event(key: 8, flags: .maskControl)
        foreign.setIntegerValueField(.eventSourceUserData, value: 99)
        XCTAssertEqual(fixture.route(foreign).flags, .maskControl)
        XCTAssertEqual(foreign.getIntegerValueField(.eventSourceUserData), 99)
        XCTAssertEqual(try fixture.route(key: 8, flags: [], down: false).flags, [])
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        fixture.target = .init(pid: 77, launchDate: Date(timeIntervalSince1970: 1), bundleID: "other")
        XCTAssertEqual(try fixture.route(key: 12, flags: .maskControl).flags, .maskControl)
        fixture.target = KeyboardTestFixture.editor
        XCTAssertEqual(try fixture.route(key: 8, flags: [], down: false).flags, [])
    }

    func testFinalRoutingRaceRestoresOriginalPhysicalKeyFlagsAndMarker() throws {
        let fixture = try KeyboardTestFixture()
        fixture.layout = try XCTUnwrap(KeyboardLayoutResolver.snapshot(source: source("com.apple.keylayout.DVORAK-QWERTYCMD"), keyboardType: 40))
        let event = try fixture.event(key: 34, flags: .maskControl)
        let routed = EventTapManager.routeKeyEvent(event, defaults: fixture.defaults, target: fixture.target,
            trusted: true, layout: fixture.layout, mapper: fixture.mapper, stillCurrent: { false })
        XCTAssertTrue(routed === event)
        XCTAssertEqual(routed.flags, .maskControl)
        XCTAssertEqual(routed.getIntegerValueField(.keyboardEventKeycode), 34)
        XCTAssertEqual(routed.getIntegerValueField(.eventSourceUserData), 0)
        XCTAssertFalse(fixture.mapper.hasPendingRelease)
        XCTAssertEqual(try fixture.route(key: 34, flags: [], down: false).flags, [])
    }
    func testPreferenceOrExclusionChangeDuringFinalValidationRestoresUntouchedEvent() throws {
        for change in 0..<2 {
            let fixture = try KeyboardTestFixture()
            let event = try fixture.event(key: 8, flags: .maskControl)
            let routed = EventTapManager.routeKeyEvent(event, defaults: fixture.defaults, target: fixture.target,
                trusted: true, layout: fixture.layout, mapper: fixture.mapper, stillCurrent: {
                    if change == 0 { fixture.defaults.set(false, forKey: "ctrlToCmdRemapEnabled") }
                    else { fixture.defaults.set(["example.editor"], forKey: "excludedAppsForCtrl") }
                    return true
                })
            XCTAssertEqual(routed.flags, .maskControl)
            XCTAssertEqual(routed.getIntegerValueField(.keyboardEventKeycode), 8)
            XCTAssertEqual(routed.getIntegerValueField(.eventSourceUserData), 0)
            XCTAssertFalse(fixture.mapper.hasPendingRelease)
        }
    }

    func testSameInputSourceWithChangedHardwareSnapshotInvalidatesHeldKey() throws {
        let fixture = try KeyboardTestFixture()
        let ansi = KeyboardLayoutSnapshot.ansiFixture
        let iso = KeyboardLayoutSnapshot(sourceID: ansi.sourceID, keyboardType: 41, matches: ansi.matches)
        fixture.layout = ansi
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl).flags, .maskCommand)
        fixture.layout = iso
        XCTAssertEqual(try fixture.route(key: 8, flags: .maskControl, repeatEvent: true).flags, .maskControl)
        XCTAssertEqual(try fixture.route(key: 8, flags: [], down: false).flags, [])
    }

    func testOrdinaryTypingAndOrphanEventsDoNotNeedLayoutLookup() {
        func needs(_ flags: CGEventFlags, held: Bool = false, enabled: Bool = true,
                   type: CGEventType = .keyDown, repeatEvent: Bool = false, marker: Int64 = 0) -> Bool {
            KeyboardRemapPolicy.needsLayoutLookup(enabled: enabled, hasHeld: held,
                type: type, flags: flags, repeatEvent: repeatEvent, marker: marker)
        }
        for flags: CGEventFlags in [[], .maskCommand, .maskShift, [.maskControl,.maskShift],
                                   [.maskControl,.maskAlternate], .maskAlphaShift] {
            XCTAssertFalse(needs(flags))
            XCTAssertTrue(needs(flags, held: true))
        }
        XCTAssertTrue(needs(.maskControl))
        XCTAssertTrue(needs([.maskControl, .maskAlphaShift])) // latched CapsLock is not a chord modifier
        XCTAssertFalse(needs(.maskControl, repeatEvent: true))
        XCTAssertFalse(needs(.maskControl, type: .keyUp))
        XCTAssertFalse(needs(.maskControl, enabled: false))
        XCTAssertFalse(needs(.maskControl, marker: 99))
        XCTAssertTrue(needs([], held: true, enabled: false, type: .keyUp))
    }

}
