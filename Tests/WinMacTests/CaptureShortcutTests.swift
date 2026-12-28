import XCTest
import AppKit
import Carbon
@testable import WinMac

final class CaptureShortcutTests: XCTestCase {
    private let triple = UInt32(controlKey | optionKey | shiftKey)
    private var old: CaptureShortcut { .init(keyCode: 1, modifiers: triple, keyLabel: "S") }
    private var next: CaptureShortcut { .init(keyCode: 3, modifiers: triple, keyLabel: "F") }

    func testNativePhysicalChordAcceptsAllKeysAndModifiers() {
        for code:UInt32 in [0,8,9,25,39,42,50,53,100,105,123,124,126,93,94,95,255] {
            for mods:UInt32 in [0,UInt32(cmdKey),UInt32(controlKey),UInt32(optionKey),UInt32(shiftKey),triple] {
                XCTAssertTrue(CaptureShortcut(keyCode:code,modifiers:mods,keyLabel:"Key").isValid)
            }
        }
        XCTAssertFalse(CaptureShortcut(keyCode:1,modifiers:triple|0x80000000,keyLabel:"S").isValid)
        XCTAssertFalse(CaptureShortcut(keyCode:0x10000,modifiers:triple,keyLabel:"Key").isValid)
        XCTAssertTrue(CaptureShortcut(keyCode:8,modifiers:0,keyLabel:"C").needsBareConfirmation)
        XCTAssertFalse(CaptureShortcut(keyCode:8,modifiers:UInt32(controlKey),keyLabel:"C").needsBareConfirmation)
    }

    @MainActor func testFreshPreferenceAbsentAndExplicitRoundTrip() throws {
        let name = "WinMac.HotKey.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertNil(settings.screenCaptureShortcut)
        XCTAssertNil(defaults.object(forKey: CaptureShortcut.preferenceKey))
        settings.screenCaptureShortcut = old
        XCTAssertEqual(AppSettings(defaults: defaults).screenCaptureShortcut, old)
        let data=try XCTUnwrap(defaults.data(forKey:CaptureShortcut.preferenceKey))
        let json=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        XCTAssertEqual(Set(json.keys),Set(["keyCode","modifiers"]))
        settings.screenCaptureShortcut = nil
        XCTAssertNil(defaults.object(forKey: CaptureShortcut.preferenceKey))
        XCTAssertEqual(Set((defaults.persistentDomain(forName: name) ?? [:]).keys), [AutoQuitProtectionPolicy.key])
    }

    func testCaptureRegistrationNoDefaultConflictPauseRepeatAndStale() {
        var calls: [UInt32] = [], releases: [UInt32] = []
        var conflict = false
        let owner = CaptureShortcutRegistration<UInt32>(register: { chord, id in
            calls.append(id)
            return conflict ? .failure(.registration(-9876)) : .success(id)
        }, release: { releases.append($0); return true })
        XCTAssertNil(owner.sync(nil, allowed: true)); XCTAssertTrue(calls.isEmpty)
        XCTAssertNil(owner.sync(old, allowed: false)); XCTAssertTrue(calls.isEmpty)
        XCTAssertNil(owner.sync(old, allowed: true)); XCTAssertTrue(owner.active)
        let first = calls.last!
        XCTAssertTrue(owner.receive(id: first, pressed: true)); XCTAssertFalse(owner.receive(id: first, pressed: true))
        XCTAssertFalse(owner.receive(id: first, pressed: false)); XCTAssertTrue(owner.receive(id: first, pressed: true))
        XCTAssertNil(owner.sync(old, allowed: true)); XCTAssertEqual(calls.count, 1)
        XCTAssertNil(owner.sync(old, allowed: false)); XCTAssertEqual(releases, [first]); XCTAssertFalse(owner.receive(id: first, pressed: true))
        conflict = true; XCTAssertEqual(owner.sync(next, allowed: true), .registration(-9876)); XCTAssertFalse(owner.active)
        conflict = false; XCTAssertNil(owner.sync(old, allowed: true)); XCTAssertTrue(owner.active)
        XCTAssertFalse(owner.receive(id: first, pressed: true)); XCTAssertTrue(owner.receive(id: calls.last!, pressed: true))
    }

    func testEditorLeaseSuspendsArbitraryChordThenResumesWithHeldReleaseGate() {
        var registered=[UInt32](),released=[UInt32]()
        let owner=CaptureShortcutRegistration<UInt32>(register:{_,id in registered.append(id);return .success(id)},
            release:{id in released.append(id);return true})
        let chord=CaptureShortcut(keyCode:8,modifiers:UInt32(cmdKey),keyLabel:"C")
        XCTAssertNil(owner.sync(chord,allowed:true))
        let first=registered[0]
        XCTAssertTrue(owner.receive(id:first,pressed:true))
        // Global lease must be absent through selection/editor, allowing
        // the local explicit Cmd+C or other arbitrary configured chord.
        XCTAssertNil(owner.sync(chord,allowed:false))
        XCTAssertEqual(released,[first]);XCTAssertFalse(owner.active)
        XCTAssertFalse(owner.receive(id:first,pressed:true))
        // The manager waits while the configured key remains down;
        // the lease really remains absent, no Carbon release assumption.
        XCTAssertNil(owner.sync(chord,allowed:false))
        XCTAssertNil(owner.activeChord)
        XCTAssertFalse(owner.isCurrent(id:first))
        XCTAssertNil(owner.sync(chord,allowed:true))
        let resumed=registered[1]
        XCTAssertNotEqual(first,resumed)
        XCTAssertFalse(owner.isCurrent(id:first))
        XCTAssertTrue(owner.isCurrent(id:resumed))
        XCTAssertFalse(owner.receive(id:first,pressed:true))
        XCTAssertTrue(owner.receive(id:resumed,pressed:true))
        XCTAssertFalse(owner.receive(id:resumed,pressed:true))
        XCTAssertFalse(owner.receive(id:resumed,pressed:false))
        XCTAssertTrue(owner.receive(id:resumed,pressed:true))
    }

    func testReleaseFailureRetainsOwnershipButCannotDispatch() {
        var releaseOK = false, registrations = 0
        let owner = CaptureShortcutRegistration<UInt32>(register: { _, id in registrations += 1; return .success(id) }, release: { _ in releaseOK })
        XCTAssertNil(owner.sync(old, allowed: true)); XCTAssertTrue(owner.active)
        XCTAssertEqual(owner.sync(next, allowed: true), .release); XCTAssertFalse(owner.active)
        XCTAssertFalse(owner.receive(id: 1, pressed: true)); XCTAssertEqual(registrations, 1)
        releaseOK = true
        XCTAssertNil(owner.sync(next, allowed: true)); XCTAssertEqual(registrations, 2)
        XCTAssertFalse(owner.receive(id: 1, pressed: true)); XCTAssertTrue(owner.receive(id: 2, pressed: true))
    }

    @MainActor func testRecorderIntentionalLocalEventAndSecureInput() throws {
        let down = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [.control,.option,.shift], timestamp: 0, windowNumber: 0, context: nil,
            characters: "S", charactersIgnoringModifiers: "S", isARepeat: false, keyCode: 1))
        let up = try XCTUnwrap(NSEvent.keyEvent(with: .keyUp, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "S", charactersIgnoringModifiers: "S", isARepeat: false, keyCode: 1))
        XCTAssertEqual(CaptureShortcut.recorded(down, secureInput: false), old)
        XCTAssertNil(CaptureShortcut.recorded(down, secureInput: true))
        XCTAssertNil(CaptureShortcut.recorded(up, secureInput: false))
        // Local synthetic event objects only; no event is posted.
    }

    @MainActor func testActualLocalRecorderAcceptsNativeChordsWithoutPolicyBlacklist() throws {
        _ = NSApplication.shared
        let cases: [(UInt16, NSEvent.ModifierFlags, String, String?)] = [
            (1,[.control,.shift],"S","⌃⇧S"),
            (38,[.command],"J","⌘J"),
            (19,[.control],"2","⌃2"),
            (8,[.command],"C","⌘C"),
            (8,[.control],"C","⌃C"),
            (25,[.command,.shift],"(","⇧⌘9"),
            (105,[],"","F13"),
            (100,[.option],"","⌥F8"),
            (100,[.control],"","⌃F8"),
            (20,[.command,.shift],"#","⇧⌘#"),
            (1,[],"s","S"),
            (10,[.control],"\"","⌃\""),
            (42,[.command],",","⌘,"),
            (53,[.control],"","⌃Esc"),
            (123,[.option],"","⌥←")
        ]
        for (code, flags, characters, expected) in cases {
            let window = NSWindow(contentRect: CGRect(x:0,y:0,width:300,height:100),
                styleMask:[.titled],backing:.buffered,defer:true)
            window.isReleasedWhenClosed = false
            let recorder = CaptureShortcutRecorder.RecorderView(frame:CGRect(x:0,y:0,width:200,height:28))
            window.contentView=recorder
            XCTAssertTrue(window.makeFirstResponder(recorder))
            var accepted:[CaptureShortcut]=[]; var invalid=0
            recorder.accept={accepted.append($0)};recorder.invalid={_ in invalid += 1}
            let plain = code == 25 ? "9" : characters
            let down=try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                timestamp:0,windowNumber:window.windowNumber,context:nil,characters:characters,
                charactersIgnoringModifiers:plain,isARepeat:false,keyCode:code))
            let up=try XCTUnwrap(NSEvent.keyEvent(with:.keyUp,location:.zero,modifierFlags:[],
                timestamp:0,windowNumber:window.windowNumber,context:nil,characters:characters,
                charactersIgnoringModifiers:plain,isARepeat:false,keyCode:code))
            XCTAssertTrue(recorder.performKeyEquivalent(with:down))
            XCTAssertTrue(accepted.isEmpty,"Must not assign on down")
            recorder.keyUp(with:up)
            XCTAssertEqual(accepted.first?.keyCode,UInt32(code))
            XCTAssertEqual(accepted.first?.modifiers,CaptureShortcut.carbonModifiers(down.cgEvent?.flags ?? []))
            if code != 25 && code != 20 && code != 10 && code != 42 { XCTAssertEqual(accepted.first?.title,expected) }
            if code == 10 || code == 42 {
                let native = down.characters(byApplyingModifiers:[]) ?? characters
                XCTAssertEqual(accepted.first?.keyLabel,native.uppercased())
            }
            XCTAssertEqual(invalid,0)
            XCTAssertFalse(window.isVisible)
            window.close()
        }
    }

    @MainActor func testTurkishQPCActualQuoteUsesNativeCodeAndPrintableLabel() throws {
        let list = try XCTUnwrap(TISCreateInputSourceList(
            [kTISPropertyInputSourceType:kTISTypeKeyboardLayout] as CFDictionary,true)?.takeRetainedValue() as? [TISInputSource])
        let source=try XCTUnwrap(list.first { KeyboardLayoutResolver.property($0,kTISPropertyInputSourceID) as String? == "com.apple.keylayout.Turkish-QWERTY-PC" })
        let mods=UInt32(controlKey)
        for code:UInt32 in [10,93] {
            XCTAssertEqual(CaptureShortcut.layoutLabel(keyCode:code,modifiers:mods,source:source,keyboardType:92),"\"")
            let chord=CaptureShortcut(keyCode:code,modifiers:mods,keyLabel:"\"")
            XCTAssertTrue(chord.isValid)
            XCTAssertEqual(chord.title,"⌃\"")
        }
    }

    @MainActor func testPendingPermissionRecordsAnyNativeChordWithoutCompetitorAssumptions() {
        let manager = CaptureHotKeyManager()
        let familiar=CaptureShortcut(keyCode:25,modifiers:UInt32(cmdKey|shiftKey),keyLabel:"9")
        manager.update(familiar)
        XCTAssertNil(manager.error)
        XCTAssertTrue(manager.beginRecording())
        XCTAssertNil(manager.assign(old))
        XCTAssertFalse(manager.active)
        manager.stop()
    }

    func testExactActiveCaptureChordHasPriorityOverMapperWithoutDroppingOtherPairing() throws {
        let mapper=CtrlToCmdMapper()
        let chord=CaptureShortcut(keyCode:8,modifiers:UInt32(controlKey),keyLabel:"C")
        let suite="WinMac.CapturePriority.\(UUID())"
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let target=KeyboardTarget(pid:123,launchDate:Date(timeIntervalSince1970:1),bundleID:"example.editor")
        defaults.set(true,forKey:"ctrlToCmdRemapEnabled")
        func event(_ code:CGKeyCode,_ flags:CGEventFlags,_ down:Bool=true) throws -> CGEvent {
            let e=try XCTUnwrap(CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down))
            e.flags=flags
            return e
        }
        let c=try event(8,.maskControl)
        XCTAssertTrue(mapper.passToNativeCapture(c,chord:chord))
        XCTAssertEqual(c.flags,.maskControl)
        XCTAssertFalse(mapper.hasPendingRelease)
        let v=try event(9,.maskControl)
        XCTAssertFalse(mapper.passToNativeCapture(v,chord:chord))
        XCTAssertEqual(mapper.handleKeyEvent(v,defaults:defaults,target:target,trusted:true,layout:.ansiFixture).flags,.maskCommand)
        XCTAssertTrue(mapper.passToNativeCapture(try event(8,[.maskControl,.maskAlphaShift]),chord:chord))
        XCTAssertTrue(mapper.hasPendingRelease)
        let release=try event(9,[],false)
        XCTAssertFalse(mapper.passToNativeCapture(release,chord:chord))
        XCTAssertTrue(mapper.handleKeyEvent(release,defaults:defaults,target:target,trusted:true,layout:.ansiFixture).flags.contains(.maskCommand))
        XCTAssertFalse(mapper.hasPendingRelease)
        XCTAssertFalse(mapper.passToNativeCapture(try event(8,[.maskControl,.maskShift]),chord:chord))
        XCTAssertFalse(mapper.passToNativeCapture(try event(8,.maskControl),chord:nil))
    }

    func testEditorCommandsLocalExactModifiersAndTextEditingPrecedence() {
        for flags: NSEvent.ModifierFlags in [.command,.control] {
            XCTAssertEqual(CaptureEditorAction.resolve(key: "c", flags: flags, editingText: false), .copy)
            XCTAssertEqual(CaptureEditorAction.resolve(key: "s", flags: flags, editingText: false), .save)
            XCTAssertEqual(CaptureEditorAction.resolve(key: "x", flags: flags, editingText: false), .cancel)
            XCTAssertEqual(CaptureEditorAction.resolve(key: "z", flags: flags, editingText: false), .undo)
            XCTAssertNil(CaptureEditorAction.resolve(key: "c", flags: flags, editingText: true))
        }
        XCTAssertNil(CaptureEditorAction.resolve(key: "c", flags: [.control,.shift], editingText: false))
        XCTAssertNil(CaptureEditorAction.resolve(key: "v", flags: [.command], editingText: false))
    }

    func testPendingSnapshotForegroundAndSecureInputGate() {
        let a = CaptureForegroundIdentity(pid: 1, launch: Date(timeIntervalSince1970: 1))
        let b = CaptureForegroundIdentity(pid: 2, launch: Date(timeIntervalSince1970: 1))
        XCTAssertTrue(CaptureInvocationGate.allowed(permission: true, paused: false, secureInput: false, expected: a, current: a))
        XCTAssertFalse(CaptureInvocationGate.allowed(permission: true, paused: false, secureInput: true, expected: a, current: a))
        XCTAssertFalse(CaptureInvocationGate.allowed(permission: false, paused: false, secureInput: false, expected: a, current: a))
        XCTAssertFalse(CaptureInvocationGate.allowed(permission: true, paused: true, secureInput: false, expected: a, current: a))
        XCTAssertFalse(CaptureInvocationGate.allowed(permission: true, paused: false, secureInput: false, expected: a, current: b))
        XCTAssertTrue(CaptureInvocationGate.invalidated(expected: a, activated: b))
        XCTAssertTrue(CaptureInvocationGate.invalidated(expected: a, activated: nil))
        XCTAssertFalse(CaptureInvocationGate.invalidated(expected: a, activated: a))
    }
}
